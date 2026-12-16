import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { EventEmitter, once } from 'node:events';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import {
  BackupManager,
  createZipArchive,
  defaultTarPath,
  readLevelName,
} from '../src/backupManager.js';

const tempDirs = [];
const tarVersion = spawnSync(defaultTarPath(), ['--version'], { encoding: 'utf8' }).stdout ?? '';
const skipWithoutBsdtar = tarVersion.includes('bsdtar') ? false : 'bsdtar is not available';
const PREFIX = '[12:00:00] [Server thread/INFO]: ';

class FakeManager extends EventEmitter {
  constructor(workingDirectory, status = 'offline') {
    super();
    this.workingDirectory = workingDirectory;
    this.status = status;
    this.commands = [];
    this.locked = false;
    this.onCommand = (command) => {
      if (command === 'save-all flush') this.log(`${PREFIX}Saved the game`);
    };
  }

  getStatus() {
    return { status: this.status };
  }

  setStatus(status) {
    this.status = status;
    this.emit('status', this.getStatus());
  }

  log(line, stream = 'stdout') {
    this.emit('log', { id: 1, timestamp: new Date().toISOString(), stream, line });
  }

  sendCommand(command) {
    if (this.status !== 'running') throw new Error('not accepting commands');
    this.commands.push(command);
    this.log(`> ${command}`, 'system');
    setImmediate(() => this.onCommand(command));
  }

  async runExclusive(fn) {
    if (this.locked) {
      throw Object.assign(new Error('locked'), { statusCode: 409, code: 'OPERATION_IN_PROGRESS' });
    }
    this.locked = true;
    try {
      return await fn();
    } finally {
      this.locked = false;
    }
  }
}

function makeTempDir() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mcm-backup-test-'));
  tempDirs.push(dir);
  return dir;
}

function setup({ status, level = 'world', properties, config = {}, options = {} } = {}) {
  const dir = makeTempDir();
  fs.writeFileSync(
    path.join(dir, 'server.properties'),
    properties ?? `#Minecraft server properties\r\nlevel-name=${level}\r\npvp=true\r\n`
  );
  writeWorld(dir, level);
  const manager = new FakeManager(dir, status);
  const backups = new BackupManager({ config, manager }, options);
  return { dir, manager, backups, destination: path.join(dir, 'mcm-backups') };
}

function writeWorld(dir, name) {
  fs.mkdirSync(path.join(dir, name, 'region'), { recursive: true });
  fs.writeFileSync(path.join(dir, name, 'level.dat'), `level of ${name}`);
  fs.writeFileSync(path.join(dir, name, 'session.lock'), 'lock');
  fs.writeFileSync(path.join(dir, name, 'region', 'r.0.0.mca'), 'region');
}

const fakeArchive = async ({ outputPath }) => fs.writeFileSync(outputPath, 'zip');

async function startAndWait(backups) {
  const state = backups.start();
  assert.equal(state.running, true);
  return waitUntilFinished(backups);
}

async function waitUntilFinished(backups) {
  for (;;) {
    const [state] = await once(backups, 'change');
    if (!state.running) return state;
  }
}

function extractedFiles(archivePath) {
  const out = makeTempDir();
  fs.copyFileSync(archivePath, path.join(out, 'a.zip'));
  const result = spawnSync(defaultTarPath(), ['-xf', 'a.zip'], { cwd: out, encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  fs.rmSync(path.join(out, 'a.zip'));
  return fs
    .readdirSync(out, { recursive: true })
    .filter((name) => fs.statSync(path.join(out, name)).isFile())
    .map((name) => name.split(path.sep).join('/'))
    .sort();
}

afterEach(() => {
  while (tempDirs.length) {
    fs.rmSync(tempDirs.pop(), { recursive: true, force: true, maxRetries: 5 });
  }
});

describe('BackupManager with real tar', { skip: skipWithoutBsdtar }, () => {
  it('archives all dimensions without session.lock', async () => {
    const { dir, backups, destination } = setup();
    writeWorld(dir, 'world_nether');
    writeWorld(dir, 'world_the_end');
    writeWorld(dir, 'world_other');

    const state = await startAndWait(backups);
    assert.equal(state.lastError, null);
    assert.equal(state.items.length, 1);
    const [item] = state.items;
    assert.match(item.name, /^world_\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d\.zip$/);
    assert.ok(Math.abs(Date.now() - Date.parse(item.createdAt)) < 60_000);
    assert.equal(item.sizeBytes, fs.statSync(path.join(destination, item.name)).size);
    assert.deepEqual(fs.readdirSync(destination), [item.name]);
    assert.deepEqual(
      extractedFiles(path.join(destination, item.name)),
      ['world', 'world_nether', 'world_the_end'].flatMap((name) => [
        `${name}/level.dat`,
        `${name}/region/r.0.0.mca`,
      ])
    );
  });

  for (const level of ['-my world', '@world', 'a[b] & c', 'wörld', 'worlds/main']) {
    it(`archives a level named "${level}"`, async () => {
      const { backups, destination } = setup({ level });
      const state = await startAndWait(backups);
      assert.equal(state.lastError, null);
      assert.deepEqual(extractedFiles(path.join(destination, state.items[0].name)), [
        `${level}/level.dat`,
        `${level}/region/r.0.0.mca`,
      ]);
    });
  }

  it('supports a server folder with a name outside the ANSI code page', async () => {
    const server = path.join(makeTempDir(), 'サーバー');
    writeWorld(server, 'world');
    const backups = new BackupManager({ config: {}, manager: new FakeManager(server) });
    const state = await backups.createWhileLocked();
    assert.equal(state.lastError, null);
    assert.equal(state.items.length, 1);
  });

  it('never reports success or leaves a partial when tar cannot read a name', async () => {
    const { dir, backups, destination } = setup();
    fs.writeFileSync(path.join(dir, 'world', '日本😀.txt'), 'x');
    const state = await startAndWait(backups);
    // Depends on the system code page: either it is archived or it fails clearly.
    if (state.lastError) {
      assert.match(state.lastError, /tar/i);
      assert.deepEqual(fs.readdirSync(destination), []);
    } else {
      assert.equal(extractedFiles(path.join(destination, state.items[0].name)).length, 3);
    }
  });

  // tar prints "ö" garbled and "€" as octal.
  for (const level of ['wörld', 'w€rld']) {
    it(`reports progress by size for a level named "${level}"`, async () => {
      const dir = makeTempDir();
      writeWorld(dir, level);
      fs.writeFileSync(path.join(dir, level, 'big.dat'), Buffer.alloc(100_000));
      fs.writeFileSync(path.join(dir, level, 'session.lock'), Buffer.alloc(100_000));
      const fractions = [];
      await createZipArchive({
        cwd: dir,
        folders: [level],
        outputPath: path.join(dir, 'a.partial'),
        onProgress: (fraction) => fractions.push(fraction),
      });
      assert.equal(fractions.length, 4);
      assert.equal(fractions[0], 0);
      assert.equal(fractions.at(-1), 1);
      assert.deepEqual(
        fractions,
        [...fractions].sort((a, b) => a - b)
      );
      assert.ok(fractions.some((value, i) => i > 0 && value - fractions[i - 1] > 0.9));
    });
  }

  it('reports the tar error output, capped', async () => {
    const dir = makeTempDir();
    const folders = Array.from({ length: 30 }, (_, i) => `missing-folder-with-a-long-name-${i}`);
    await assert.rejects(
      createZipArchive({ cwd: dir, folders, outputPath: path.join(dir, 'a.partial') }),
      (error) => /exit code 1\): .*No such file/.test(error.message) && error.message.length < 600
    );
  });
});

describe('BackupManager online backups', () => {
  it('pauses saving, flushes, archives, then resumes saving', async () => {
    let commandsAtArchive;
    const { manager, backups } = setup({
      status: 'running',
      options: {
        archiveImpl: async (request) => {
          commandsAtArchive = [...manager.commands];
          await fakeArchive(request);
        },
      },
    });
    const state = await startAndWait(backups);
    assert.equal(state.lastError, null);
    assert.deepEqual(commandsAtArchive, ['save-off', 'save-all flush']);
    assert.deepEqual(manager.commands, ['save-off', 'save-all flush', 'save-on']);
    assert.equal(manager.listenerCount('log') + manager.listenerCount('status'), 0);
  });

  it('accepts the saved message in common log formats', async () => {
    for (const line of [
      '[12:00:00 INFO]: Saved the game',
      '[16Dec2026 12:00:00.123] [Server thread/INFO] [net.minecraft.server.MinecraftServer/]: Saved the game',
      '[12:00:00] [Server thread/INFO]: Saved the world',
    ]) {
      const { manager, backups } = setup({
        status: 'running',
        options: { archiveImpl: fakeArchive, saveTimeoutMs: 2000 },
      });
      manager.onCommand = (command) => command === 'save-all flush' && manager.log(line);
      assert.equal((await startAndWait(backups)).lastError, null, line);
    }
  });

  it('is not fooled by chat or companion messages, and times out', async () => {
    const { manager, backups } = setup({
      status: 'running',
      options: { archiveImpl: fakeArchive, saveTimeoutMs: 60 },
    });
    manager.onCommand = (command) => {
      if (command !== 'save-all flush') return;
      manager.log(`${PREFIX}<Steve> Saved the game`);
      manager.log(`${PREFIX}<Steve> [x]: Saved the game`);
      manager.log(`${PREFIX}[Steve] Saved the game`);
      manager.log(`${PREFIX}* Steve Saved the game`);
      manager.log(`${PREFIX}Saved the game`, 'system');
    };
    const state = await startAndWait(backups);
    assert.match(state.lastError, /Timed out waiting/);
    assert.deepEqual(state.items, []);
    assert.equal(manager.commands.at(-1), 'save-on');
  });

  it('resumes saving and removes the partial file after a failed archive', async () => {
    const { manager, backups, destination } = setup({
      status: 'running',
      options: {
        archiveImpl: async (request) => {
          await fakeArchive(request);
          throw new Error('disk full');
        },
      },
    });
    const state = await startAndWait(backups);
    assert.equal(state.lastError, 'disk full');
    assert.equal(manager.commands.at(-1), 'save-on');
    assert.deepEqual(fs.readdirSync(destination), []);
    assert.equal(manager.locked, false);
  });

  it('fails when the server goes offline while saving', async () => {
    const { manager, backups } = setup({
      status: 'running',
      options: { archiveImpl: fakeArchive },
    });
    manager.onCommand = (command) => command === 'save-all flush' && manager.setStatus('offline');
    const state = await startAndWait(backups);
    assert.match(state.lastError, /server stopped/);
  });

  it('fails when the server goes offline while archiving', async () => {
    const { manager, backups, destination } = setup({
      status: 'running',
      options: {
        archiveImpl: async (request) => {
          await fakeArchive(request);
          manager.setStatus('offline');
        },
      },
    });
    const state = await startAndWait(backups);
    assert.match(state.lastError, /server stopped/);
    assert.deepEqual(fs.readdirSync(destination), []);
  });
});

describe('BackupManager progress', () => {
  it('stops measuring file sizes once aborted', async (t) => {
    const dir = makeTempDir();
    writeWorld(dir, 'world');
    const abort = new AbortController();
    const reason = new Error('aborted');
    const stat = t.mock.method(fs.promises, 'stat', async () => {
      abort.abort(reason);
      return { size: 1 };
    });
    await assert.rejects(
      createZipArchive({
        cwd: dir,
        folders: ['world'],
        outputPath: path.join(dir, 'a.partial'),
        signal: abort.signal,
      }),
      reason
    );
    assert.equal(stat.mock.callCount(), 1);
  });

  it('emits whole percent steps and resets when finished', async () => {
    const { backups } = setup({
      options: {
        archiveImpl: async (request) => {
          for (const fraction of [0, 0.421, 0.429, 1.2]) request.onProgress(fraction);
          await fakeArchive(request);
        },
      },
    });
    const percents = [];
    backups.on('change', ({ running, percent }) => percents.push([running, percent]));
    const state = await startAndWait(backups);
    assert.equal(state.lastError, null);
    assert.deepEqual(percents, [
      [true, null],
      [true, 0],
      [true, 42],
      [true, 100],
      [false, null],
    ]);
  });

  it('survives a throwing listener', async () => {
    const { backups } = setup({
      options: {
        archiveImpl: async (request) => {
          request.onProgress(0.5);
          await fakeArchive(request);
        },
      },
    });
    backups.on('change', ({ percent }) => {
      if (percent === 50) throw new Error('listener');
    });
    assert.equal((await backups.createWhileLocked()).lastError, null);
  });
});

describe('BackupManager conflicts', () => {
  it('rejects a second backup and busy server states', async () => {
    const { manager, backups } = setup({ options: { archiveImpl: fakeArchive } });
    backups.start();
    const finished = once(backups, 'change');
    const inProgress = { statusCode: 409, code: 'BACKUP_IN_PROGRESS' };
    assert.throws(() => backups.start(), inProgress);
    await assert.rejects(backups.createWhileLocked(), inProgress);
    await finished;
    for (const status of ['starting', 'stopping']) {
      manager.status = status;
      assert.throws(() => backups.start(), { statusCode: 409, code: 'SERVER_BUSY' });
    }
    assert.equal(backups.getState().running, false);
  });

  it('reports a lock held by another operation through lastError', async () => {
    const { manager, backups } = setup({ options: { archiveImpl: fakeArchive } });
    manager.locked = true;
    assert.equal((await startAndWait(backups)).lastError, 'locked');
  });

  it('createWhileLocked does not take the lock, and rethrows failures', async () => {
    const { dir, manager, backups } = setup({ options: { archiveImpl: fakeArchive } });
    manager.locked = true;
    assert.equal((await backups.createWhileLocked()).items.length, 1);
    fs.rmSync(path.join(dir, 'world'), { recursive: true });
    await assert.rejects(backups.createWhileLocked(), /World folder "world" does not exist/);
    const state = backups.getState();
    assert.match(state.lastError, /does not exist/);
    assert.equal(state.running, false);
  });
});

describe('BackupManager retention', () => {
  it('keeps the newest backups and leaves unrelated files alone', async () => {
    const { backups, destination } = setup({
      config: { maxBackups: 2 },
      options: { archiveImpl: fakeArchive, now: () => new Date(2026, 4, 6, 7, 8, 9) },
    });
    const unrelated = [
      'world_nether_2020-01-01_00-00-00.zip',
      'world_2020-01-01_00-00-00 (1).zip',
      'world_2020-13-41_00-00-00.zip',
      'my world_2020-01-01_00-00-00.zip',
      'notes.txt',
    ];
    const old = ['world_2020-01-01_00-00-00.zip', 'world_2021-01-01_00-00-00.zip'];
    const folder = 'world_2019-01-01_00-00-00.zip';
    fs.mkdirSync(path.join(destination, folder), { recursive: true });
    for (const name of [...unrelated, ...old]) fs.writeFileSync(path.join(destination, name), 'x');

    const state = await startAndWait(backups);
    assert.equal(state.lastError, null);
    const kept = ['world_2026-05-06_07-08-09.zip', 'world_2021-01-01_00-00-00.zip'];
    assert.deepEqual(
      state.items.map((item) => item.name),
      kept
    );
    assert.deepEqual(fs.readdirSync(destination).sort(), [...unrelated, ...kept, folder].sort());
  });

  it('never overwrites, and keeps the new backup when the clock moved back', async () => {
    const { backups, destination } = setup({
      config: { maxBackups: 2 },
      options: { archiveImpl: fakeArchive, now: () => new Date(2026, 4, 6, 7, 8, 59) },
    });
    fs.mkdirSync(destination);
    const future = 'world_2030-01-01_00-00-00.zip';
    fs.writeFileSync(path.join(destination, 'world_2026-05-06_07-08-59.zip'), 'old');
    fs.writeFileSync(path.join(destination, future), 'future');
    const state = await startAndWait(backups);
    assert.deepEqual(
      state.items.map((item) => item.name),
      [future, 'world_2026-05-06_07-09-00.zip']
    );
  });
});

describe('BackupManager paths', () => {
  it('rejects level names outside or equal to the server folder', async () => {
    const outside = path.join(os.tmpdir(), 'elsewhere').replaceAll('\\', '\\\\');
    for (const name of ['..', '../other', '.', 'world/..', outside]) {
      const { backups } = setup({
        properties: `level-name=${name}\n`,
        options: { archiveImpl: fakeArchive },
      });
      assert.match((await startAndWait(backups)).lastError, /Invalid level-name/, name);
    }
  });

  it('rejects a destination inside a world folder', async () => {
    for (const backupDirectory of ['world', 'world/backups', 'world_nether/backups']) {
      const { dir, backups } = setup({
        config: { backupDirectory },
        options: { archiveImpl: fakeArchive },
      });
      assert.match((await startAndWait(backups)).lastError, /inside a world folder/);
      assert.equal(fs.existsSync(path.join(dir, 'world', 'backups')), false);
    }
  });

  it('resolves a relative backupDirectory against the server folder', async () => {
    const { dir, backups } = setup({
      config: { backupDirectory: 'my backups' },
      options: { archiveImpl: fakeArchive },
    });
    assert.deepEqual(backups.getState(), {
      running: false,
      percent: null,
      lastError: null,
      items: [],
    });
    const state = await startAndWait(backups);
    assert.ok(fs.existsSync(path.join(dir, 'my backups', state.items[0].name)));
  });

  it('parses level-name from server.properties', () => {
    const dir = makeTempDir();
    assert.equal(readLevelName(dir), 'world');
    for (const [content, expected] of [
      ['#level-name=nope\r\n  level-name = My World  \r\npvp=true', 'My World'],
      ['level-name:caf\\u00e9\\ \\:x', 'café :x'],
      ['level-name=wörld', 'wörld'],
      [Buffer.from('level-name=wörld', 'latin1'), 'wörld'],
      ['level-name=a\\\r\n   b', 'ab'],
      ['level-name=\r\nmotd=x', 'world'],
      ['motd=level-name=x', 'world'],
    ]) {
      fs.writeFileSync(path.join(dir, 'server.properties'), content);
      assert.equal(readLevelName(dir), expected);
    }
  });
});
