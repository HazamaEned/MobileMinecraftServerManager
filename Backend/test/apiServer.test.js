import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import { createApiServer } from '../src/apiServer.js';
import { MinecraftServerManager, ServerStatus } from '../src/serverManager.js';

const cleanups = [];

function createFixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mcm-api-test-'));
  const mockJavaScript = path.join(dir, 'mock-server.mjs');
  fs.writeFileSync(
    mockJavaScript,
    `
import readline from 'node:readline';
console.log('Done (0.050s)! For help, type "help"');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  const cmd = line.trim();
  console.log('CMD:' + cmd);
  if (cmd === 'stop') {
    rl.close();
    process.exit(0);
  }
});
`,
    'utf8'
  );

  const isWin = process.platform === 'win32';
  const batPath = path.join(dir, isWin ? 'run.bat' : 'run.sh');
  if (isWin) {
    fs.writeFileSync(
      batPath,
      `@echo off\r\n"${process.execPath}" "${mockJavaScript}"\r\npause\r\n`,
      'utf8'
    );
  } else {
    fs.writeFileSync(
      batPath,
      `#!/usr/bin/env sh\n"${process.execPath}" "${mockJavaScript}"\n`,
      { mode: 0o755 }
    );
  }

  const config = {
    host: '127.0.0.1',
    port: 0,
    authToken: 'test-token-12345',
    serverBatPath: batPath,
    workingDirectory: dir,
    stopCommand: 'stop',
    stopTimeoutMs: 5000,
    maxLogLines: 200,
    autoDismissPause: true,
  };

  const manager = new MinecraftServerManager(config);
  const server = createApiServer({ config, manager });

  return { dir, config, manager, server };
}

async function startTestServer() {
  const fixture = createFixture();
  await new Promise((resolve) => fixture.server.listen(0, '127.0.0.1', resolve));
  const address = fixture.server.address();
  const baseUrl = `http://127.0.0.1:${address.port}`;
  const wsUrl = `ws://127.0.0.1:${address.port}/ws`;

  cleanups.push(async () => {
    await fixture.manager.shutdown();
    await new Promise((resolve) => fixture.server.close(resolve));
    fs.rmSync(fixture.dir, { recursive: true, force: true });
  });

  return { ...fixture, baseUrl, wsUrl };
}

afterEach(async () => {
  while (cleanups.length > 0) {
    const fn = cleanups.pop();
    await fn();
  }
});

describe('apiServer', () => {
  it('enforces bearer authentication and serves health/status/lifecycle endpoints', async () => {
    const { baseUrl, config } = await startTestServer();
    const authHeaders = {
      Authorization: `Bearer ${config.authToken}`,
      'Content-Type': 'application/json',
    };

    const healthRes = await fetch(`${baseUrl}/api/health`);
    assert.equal(healthRes.status, 200);
    const healthJson = await healthRes.json();
    assert.equal(healthJson.ok, true);

    const unauthStatus = await fetch(`${baseUrl}/api/status`);
    assert.equal(unauthStatus.status, 401);

    const statusRes = await fetch(`${baseUrl}/api/status`, { headers: authHeaders });
    assert.equal(statusRes.status, 200);
    assert.equal((await statusRes.json()).status, ServerStatus.OFFLINE);

    const startRes = await fetch(`${baseUrl}/api/server/start`, {
      method: 'POST',
      headers: authHeaders,
    });
    assert.equal(startRes.status, 200);

    // Wait briefly until server prints Done (...) and accepts commands
    for (let i = 0; i < 40; i++) {
      const check = await fetch(`${baseUrl}/api/status`, { headers: authHeaders });
      const data = await check.json();
      if (data.status === ServerStatus.RUNNING) break;
      await new Promise((r) => setTimeout(r, 50));
    }

    const cmdRes = await fetch(`${baseUrl}/api/server/command`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({ command: 'list' }),
    });
    assert.equal(cmdRes.status, 200);

    const stopRes = await fetch(`${baseUrl}/api/server/stop`, {
      method: 'POST',
      headers: authHeaders,
      body: JSON.stringify({}),
    });
    assert.equal(stopRes.status, 200);
    assert.equal((await stopRes.json()).status, ServerStatus.OFFLINE);
  });

  it('streams snapshot, live logs, and commands over WebSocket', async () => {
    const { wsUrl, baseUrl, config } = await startTestServer();

    const ws = new WebSocket(`${wsUrl}?token=${encodeURIComponent(config.authToken)}`);
    const received = [];

    await new Promise((resolve, reject) => {
      const timeout = setTimeout(() => reject(new Error('WebSocket open timeout')), 3000);
      ws.addEventListener('open', () => {
        clearTimeout(timeout);
        resolve();
      });
      ws.addEventListener('error', (err) => {
        clearTimeout(timeout);
        reject(err);
      });
    });

    ws.addEventListener('message', (event) => {
      received.push(JSON.parse(event.data));
    });

    // Wait for initial snapshot
    for (let i = 0; i < 40; i++) {
      if (received.some((m) => m.type === 'snapshot')) break;
      await new Promise((r) => setTimeout(r, 25));
    }
    assert.ok(received.some((m) => m.type === 'snapshot'));

    ws.send(JSON.stringify({ type: 'ping' }));
    for (let i = 0; i < 40; i++) {
      if (received.some((m) => m.type === 'pong')) break;
      await new Promise((r) => setTimeout(r, 25));
    }
    assert.ok(received.some((m) => m.type === 'pong'));

    // Start via REST, send command via WebSocket, observe live log
    await fetch(`${baseUrl}/api/server/start`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${config.authToken}` },
    });

    for (let i = 0; i < 60; i++) {
      if (received.some((m) => m.type === 'status' && m.status.status === ServerStatus.RUNNING)) {
        break;
      }
      await new Promise((r) => setTimeout(r, 30));
    }

    ws.send(JSON.stringify({ type: 'command', command: 'ws-hello' }));

    for (let i = 0; i < 60; i++) {
      if (received.some((m) => m.type === 'log' && m.entry.line.includes('CMD:ws-hello'))) {
        break;
      }
      await new Promise((r) => setTimeout(r, 30));
    }
    assert.ok(received.some((m) => m.type === 'log' && m.entry.line.includes('CMD:ws-hello')));

    ws.close();
  });

  it('survives a WebSocket client resetting its connection', async () => {
    const { server, baseUrl, config } = await startTestServer();
    const socket = net.connect(server.address().port, '127.0.0.1');
    socket.write(
      [
        `GET /ws?token=${config.authToken} HTTP/1.1`,
        'Host: localhost',
        'Upgrade: websocket',
        'Connection: Upgrade',
        'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
        '\r\n',
      ].join('\r\n')
    );
    await new Promise((resolve) => socket.once('data', resolve));
    socket.resetAndDestroy();
    await new Promise((r) => setTimeout(r, 100));

    assert.equal((await fetch(`${baseUrl}/api/health`)).status, 200);
  });
});
