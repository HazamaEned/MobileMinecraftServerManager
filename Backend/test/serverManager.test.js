import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import {
  MinecraftServerManager,
  ServerConflictError,
  ServerStatus,
} from '../src/serverManager.js';

const tempDirs = [];

function createMockServerFixture({ ignoreStop = false } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mcm-mgr-test-'));
  tempDirs.push(dir);

  const mockJavaScript = path.join(dir, 'mock-server.mjs');
  fs.writeFileSync(
    mockJavaScript,
    `
import readline from 'node:readline';
console.log('[Server thread/INFO]: Starting mock Minecraft server...');
setTimeout(() => {
  console.log('[Server thread/INFO]: Done (0.123s)! For help, type "help"');
}, 40);

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  const trimmed = line.trim();
  console.log('[Server thread/INFO]: ECHO:' + trimmed);
  if (trimmed === 'stop' && ${ignoreStop ? 'false' : 'true'}) {
    console.log('[Server thread/INFO]: Stopping server');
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

  return { dir, batPath };
}

function makeManager(batPath, overrides = {}) {
  return new MinecraftServerManager({
    serverBatPath: batPath,
    workingDirectory: path.dirname(batPath),
    stopCommand: 'stop',
    stopTimeoutMs: 5000,
    maxLogLines: 100,
    autoDismissPause: true,
    ...overrides,
  });
}

async function waitForCondition(predicate, timeoutMs = 5000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (predicate()) return;
    await new Promise((r) => setTimeout(r, 25));
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for condition.`);
}

afterEach(() => {
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop(), { recursive: true, force: true });
  }
});

describe('MinecraftServerManager', () => {
  it('starts a .bat server with trailing pause, sends commands, and stops gracefully', async () => {
    const { batPath } = createMockServerFixture();
    const manager = makeManager(batPath);

    assert.equal(manager.getStatus().status, ServerStatus.OFFLINE);

    const startStatus = await manager.start();
    assert.ok(
      startStatus.status === ServerStatus.STARTING || startStatus.status === ServerStatus.RUNNING
    );

    await waitForCondition(() => manager.getStatus().status === ServerStatus.RUNNING);
    assert.equal(manager.getStatus().ready, true);

    manager.sendCommand('say hello');
    await waitForCondition(() =>
      manager.getLogs().some((entry) => entry.line.includes('ECHO:say hello'))
    );

    const stopStatus = await manager.stop();
    assert.equal(stopStatus.status, ServerStatus.OFFLINE);
    assert.equal(stopStatus.lastExit.requestedStop, true);

    if (process.platform === 'win32') {
      assert.ok(
        manager.getLogs().some((entry) => entry.line.includes('Detected batch "pause" prompt')),
        'Expected auto-dismissal of batch pause prompt'
      );
    }
  });

  it('restarts cleanly and rejects concurrent start calls', async () => {
    const { batPath } = createMockServerFixture();
    const manager = makeManager(batPath);

    await manager.start();
    await waitForCondition(() => manager.getStatus().status === ServerStatus.RUNNING);

    await assert.rejects(() => manager.start(), ServerConflictError);

    const restarted = await manager.restart();
    assert.ok(
      restarted.status === ServerStatus.STARTING || restarted.status === ServerStatus.RUNNING
    );
    await waitForCondition(() => manager.getStatus().status === ServerStatus.RUNNING);

    await manager.stop();
    assert.equal(manager.getStatus().status, ServerStatus.OFFLINE);
  });

  it('force-kills the process tree when graceful stop times out', async () => {
    const { batPath } = createMockServerFixture({ ignoreStop: true });
    const manager = makeManager(batPath, { stopTimeoutMs: 500 });

    await manager.start();
    await waitForCondition(() => manager.getStatus().status === ServerStatus.RUNNING);

    const stopped = await manager.stop();
    assert.equal(stopped.status, ServerStatus.OFFLINE);
    assert.ok(
      manager.getLogs().some((entry) => entry.line.includes('terminating process tree'))
    );
  });

  it('caps buffered log lines at maxLogLines and filters by sinceId', async () => {
    const { batPath } = createMockServerFixture();
    const manager = makeManager(batPath, { maxLogLines: 10 });

    await manager.start();
    await waitForCondition(() => manager.getStatus().status === ServerStatus.RUNNING);

    for (let i = 1; i <= 12; i++) {
      manager.sendCommand(`cmd-${i}`);
    }

    await waitForCondition(() =>
      manager.getLogs().some((entry) => entry.line.includes('ECHO:cmd-12'))
    );

    const logs = manager.getLogs();
    assert.ok(logs.length <= 10);

    const latestId = logs[logs.length - 1].id;
    assert.deepEqual(manager.getLogs({ sinceId: latestId }), []);
    assert.equal(manager.getLogs({ sinceId: latestId - 1 }).length, 1);

    await manager.stop();
  });
});
