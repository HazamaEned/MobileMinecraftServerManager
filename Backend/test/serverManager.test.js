import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { PassThrough } from 'node:stream';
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
  if (trimmed === 'crash') process.exit(1);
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

/**
 * In-process stand-in for the server, so exits and output are deterministic.
 */
function makeFakeManager(overrides = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mcm-mgr-test-'));
  tempDirs.push(dir);
  const batPath = path.join(dir, 'run.bat');
  fs.writeFileSync(batPath, '');

  const children = [];
  const commands = [];
  const manager = new MinecraftServerManager(
    { serverBatPath: batPath, stopCommand: 'stop', stopTimeoutMs: 5000, ...overrides },
    {
      readyPattern: null,
      platform: 'linux',
      spawnImpl: () => {
        const child = new EventEmitter();
        child.pid = 1000 + children.length;
        child.stdout = new EventEmitter();
        child.stderr = new EventEmitter();
        child.stdin = new PassThrough();
        child.print = (line) => child.stdout.emit('data', Buffer.from(`${line}\n`));
        child.exit = (code = 0) => child.emit('close', code, null);
        child.stdin.on('data', (data) => {
          const command = data.toString().trim();
          commands.push(command);
          if (command === 'stop') setImmediate(child.exit);
        });
        children.push(child);
        return child;
      },
    }
  );
  return { manager, children, commands, batPath };
}

const settle = (ms = 40) => new Promise((resolve) => setTimeout(resolve, ms));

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

describe('crash auto-restart', () => {
  const fast = { autoRestart: true, autoRestartDelayMs: 5 };

  it('restarts a crashed .bat server even though its trailing pause hides the exit code', async () => {
    const { batPath } = createMockServerFixture();
    const manager = makeManager(batPath, { autoRestart: true, autoRestartDelayMs: 50 });
    const exits = [];
    manager.on('exit', (exit) => exits.push(exit));

    await manager.start();
    await waitForCondition(() => manager.getStatus().ready);
    manager.sendCommand('crash');
    await waitForCondition(() => exits.length === 1 && manager.getStatus().ready, 10000);
    assert.equal(exits[0].crashed, true);
    assert.equal(manager.getStatus().crashRestarts.count, 1);

    await manager.stop();
    assert.equal(manager.getStatus().lastExit.crashed, false);
  });

  it('tells intentional stops from crashes without trusting chat', async () => {
    const info = '[12:00:00] [Server thread/INFO]: ';
    const cases = [
      [`${info}Stopping the server`, false],
      ['[16Dec2026 12:00:00.123] [Server thread/INFO] [minecraft/MinecraftServer]: Stopping the server', false],
      ['[12:00:00 INFO]: [Steve: Stopping the server]', false],
      ['[12:00:00 INFO]: [[Admin] Steve: Stopping the server]', false],
      [`${info}Stopping server`, true],
      [`${info}<Steve> Stopping the server`, true],
      [`${info}[Steve] Stopping the server`, true],
      [`${info}<Steve> [12:00:00 INFO]: Stopping the server`, true],
      [`${info}<Steve> [Steve: Stopping the server]`, true],
      [`${info}[Not Secure] <Steve> x: Stopping the server]`, true],
    ];
    for (const [line, crashed] of cases) {
      const { manager, children } = makeFakeManager();
      await manager.start();
      children[0].print(line);
      children[0].exit();
      const status = manager.getStatus();
      assert.equal(status.lastExit.crashed, crashed, line);
      // autoRestart is absent from this config, which means disabled.
      assert.equal(status.scheduledRestart, null);
    }
  });

  it('treats a console stop as requested, for that run only', async () => {
    for (const command of ['stop', '/stop']) {
      const { manager, children } = makeFakeManager(fast);
      await manager.start();
      manager.sendCommand(command);
      children[0].exit();
      assert.equal(manager.getStatus().lastExit.requestedStop, true);
      assert.equal(manager.getStatus().lastExit.crashed, false);
      assert.equal(manager.getStatus().scheduledRestart, null);

      await manager.start();
      children[1].exit();
      assert.equal(manager.getStatus().lastExit.crashed, true);
      manager.cancelScheduledRestart();
    }
  });

  it('gives up after the attempt limit until an explicit start', async () => {
    const { manager, children } = makeFakeManager({ ...fast, autoRestartMaxAttempts: 2 });
    const statuses = [];
    manager.on('status', (status) => statuses.push(status));

    await manager.start();
    for (let i = 0; i < 2; i++) {
      children[i].exit(1);
      assert.equal(manager.getStatus().scheduledRestart.reason, 'crash');
      await waitForCondition(() => children.length === i + 2);
    }
    children[2].exit(1);
    const expected = { count: 2, max: 2, gaveUp: true };
    assert.deepEqual(manager.getStatus().crashRestarts, expected);
    assert.deepEqual(statuses.at(-1).crashRestarts, expected);
    assert.equal(manager.getStatus().scheduledRestart, null);
    await settle();
    assert.equal(children.length, 3);

    await manager.start();
    assert.deepEqual(manager.getStatus().crashRestarts, { count: 0, max: 2, gaveUp: false });
    await manager.stop();
  });

  it('forgets attempts older than the window', async () => {
    const { manager, children } = makeFakeManager({
      ...fast,
      autoRestartMaxAttempts: 1,
      autoRestartWindowMs: 30,
    });
    await manager.start();
    children[0].exit(1);
    await waitForCondition(() => children.length === 2);
    await settle(60);
    children[1].exit(1);
    assert.equal(manager.getStatus().crashRestarts.gaveUp, false);
    manager.cancelScheduledRestart();
  });

  it('does not restart after a spawn error', async () => {
    const { manager, children } = makeFakeManager(fast);
    await manager.start();
    children[0].emit('error', new Error('ENOENT'));
    assert.equal(manager.getStatus().lastExit.crashed, false);
    assert.equal(manager.getStatus().scheduledRestart, null);
  });

  it('waits for an exclusive operation, and can be cancelled while waiting', async () => {
    const { manager, children } = makeFakeManager(fast);
    await manager.start();
    let release;
    const hold = () => manager.runExclusive(() => new Promise((resolve) => (release = resolve)));

    const first = hold();
    children[0].exit(1);
    await settle();
    assert.equal(children.length, 1);
    await assert.rejects(manager.start(), { code: 'OPERATION_IN_PROGRESS' });
    assert.equal(manager.getStatus().scheduledRestart.reason, 'crash');
    release();
    await first;
    await waitForCondition(() => children.length === 2);

    const second = hold();
    children[1].exit(1);
    await settle();
    manager.cancelScheduledRestart();
    release();
    await second;
    await settle();
    assert.equal(children.length, 2);
  });

  it('logs a failed automatic restart instead of rejecting', async () => {
    const { manager, children, batPath } = makeFakeManager(fast);
    await manager.start();
    fs.rmSync(batPath);
    children[0].exit(1);
    await assert.rejects(manager.start(), { code: 'INVALID_SERVER_CONFIG' });
    assert.notEqual(manager.getStatus().scheduledRestart, null);
    await waitForCondition(() =>
      manager.getLogs().some((entry) => entry.line.startsWith('Scheduled restart failed'))
    );
    assert.equal(manager.getStatus().status, ServerStatus.OFFLINE);
  });
});

describe('scheduled restart', () => {
  it('validates the delay, the server status, and existing schedules', async () => {
    const { manager } = makeFakeManager();
    for (const delaySeconds of [-1, 1.5, 3601, '10', null]) {
      assert.throws(() => manager.scheduleRestart({ delaySeconds }), {
        code: 'INVALID_DELAY',
        statusCode: 400,
      });
    }
    assert.throws(() => manager.scheduleRestart(), { code: 'SERVER_NOT_RUNNING' });
    assert.throws(() => manager.cancelScheduledRestart(), { code: 'NO_RESTART_SCHEDULED' });

    await manager.start();
    const { scheduledRestart } = manager.scheduleRestart({ delaySeconds: 60, backup: true });
    assert.equal(scheduledRestart.reason, 'user');
    assert.equal(scheduledRestart.backup, true);
    assert.ok(scheduledRestart.remainingMs > 50000 && scheduledRestart.remainingMs <= 60000);
    assert.throws(() => manager.scheduleRestart(), { code: 'RESTART_ALREADY_SCHEDULED' });

    await assert.rejects(manager.start(), { code: 'SERVER_ALREADY_ACTIVE' });
    assert.notEqual(manager.getStatus().scheduledRestart, null);
    await manager.stop();
    assert.equal(manager.getStatus().scheduledRestart, null);
  });

  it('announces the countdown and then restarts', async (t) => {
    const { manager, children, commands } = makeFakeManager();
    await manager.start();
    t.mock.timers.enable({ apis: ['setTimeout', 'Date'] });
    const flush = async () => {
      for (let i = 0; i < 5; i++) await new Promise((resolve) => setImmediate(resolve));
    };

    manager.scheduleRestart({ delaySeconds: 300 });
    await flush();
    const expected = ['say Server restarting in 5 minutes'];
    assert.deepEqual(commands, expected);

    t.mock.timers.tick(239999);
    await flush();
    assert.deepEqual(commands, expected);
    t.mock.timers.tick(1);
    await flush();
    expected.push('say Server restarting in 1 minute');
    assert.deepEqual(commands, expected);
    t.mock.timers.tick(50000);
    await flush();
    expected.push('say Server restarting in 10 seconds');
    assert.deepEqual(commands, expected);
    assert.equal(manager.getStatus().scheduledRestart.remainingMs, 10000);

    t.mock.timers.tick(10000);
    await flush();
    expected.push('stop');
    assert.deepEqual(commands, expected);
    assert.equal(children.length, 2);
    assert.equal(manager.getStatus().status, ServerStatus.RUNNING);
    assert.equal(manager.getStatus().scheduledRestart, null);
  });

  it('cancels a countdown and tells players', async () => {
    const { manager, children, commands } = makeFakeManager();
    await manager.start();
    manager.scheduleRestart({ delaySeconds: 1 });
    assert.equal(manager.cancelScheduledRestart().scheduledRestart, null);
    await settle(1100);
    assert.deepEqual(commands, ['say Server restarting in 1 second', 'say Restart cancelled']);
    assert.equal(children.length, 1);
  });

  it('drops the countdown when the server exits', async () => {
    const { manager, children } = makeFakeManager();
    await manager.start();
    manager.scheduleRestart({ delaySeconds: 60 });
    children[0].exit();
    assert.equal(manager.getStatus().scheduledRestart, null);
  });

  it('runs the backup hook offline and locked, between stop and start', async () => {
    const { manager, children } = makeFakeManager();
    await manager.start();
    let during = null;
    let startError = null;
    manager.beforeOfflineStart = async () => {
      during = { status: manager.getStatus(), spawned: children.length };
      startError = await manager.start().catch((err) => err);
    };
    manager.scheduleRestart({ backup: true });
    await waitForCondition(() => children.length === 2);
    assert.equal(during.status.status, ServerStatus.OFFLINE);
    assert.equal(during.status.scheduledRestart, null);
    assert.equal(during.spawned, 1);
    assert.equal(startError.code, 'OPERATION_IN_PROGRESS');

    during = null;
    manager.scheduleRestart();
    await waitForCondition(() => children.length === 3);
    assert.equal(during, null);
  });

  it('starts the server even if the backup hook fails', async () => {
    const { manager, children } = makeFakeManager();
    await manager.start();
    manager.beforeOfflineStart = async () => {
      throw new Error('disk full');
    };
    manager.scheduleRestart({ backup: true });
    await waitForCondition(() => children.length === 2);
    assert.ok(manager.getLogs().some((entry) => entry.line.includes('disk full')));
  });
});

describe('exclusive operations and shutdown', () => {
  it('releases the lock when an exclusive operation throws synchronously', async () => {
    const { manager } = makeFakeManager();
    const boom = () => {
      throw new Error('boom');
    };
    await assert.rejects(manager.runExclusive(boom), /boom/);
    await manager.start();
    await manager.stop();
  });

  it('shutdown cancels a pending crash restart', async () => {
    const { manager, children } = makeFakeManager({ autoRestart: true, autoRestartDelayMs: 5 });
    await manager.start();
    children[0].exit(1);
    await manager.shutdown();
    assert.equal(manager.getStatus().scheduledRestart, null);
    await settle();
    assert.equal(children.length, 1);
  });

  it('shutdown waits for an exclusive operation, then stops the server', async () => {
    const { manager, commands } = makeFakeManager();
    await manager.start();
    let release;
    const operation = manager.runExclusive(() => new Promise((resolve) => (release = resolve)));
    const shutdown = manager.shutdown();
    await settle();
    assert.deepEqual(commands, []);
    release();
    await operation;
    await shutdown;
    assert.deepEqual(commands, ['stop']);
    assert.equal(manager.getStatus().status, ServerStatus.OFFLINE);
  });

  it('shutdown during a scheduled restart leaves the server offline', async () => {
    const { manager, children } = makeFakeManager();
    await manager.start();
    let release;
    manager.beforeOfflineStart = () => new Promise((resolve) => (release = resolve));
    manager.scheduleRestart({ backup: true });
    await waitForCondition(() => release);
    const shutdown = manager.shutdown();
    release();
    await shutdown;
    assert.equal(children.length, 1);
    assert.equal(manager.getStatus().status, ServerStatus.OFFLINE);
  });
});
