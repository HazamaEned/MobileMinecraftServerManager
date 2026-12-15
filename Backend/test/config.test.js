import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, describe, it } from 'node:test';
import { initConfigFile, loadConfig } from '../src/config.js';

const tempDirs = [];

function makeTempDir() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mcm-config-test-'));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop(), { recursive: true, force: true });
  }
});

describe('config', () => {
  it('initConfigFile creates a config with a generated token and does not overwrite existing', () => {
    const dir = makeTempDir();
    const configPath = path.join(dir, 'config.json');

    const first = initConfigFile({
      configPath,
      serverBatPath: 'C:\\Minecraft\\run.bat',
    });
    assert.equal(first.created, true);
    assert.ok(first.config.authToken.length >= 20);
    assert.equal(first.config.serverBatPath, 'C:\\Minecraft\\run.bat');

    const second = initConfigFile({
      configPath,
      serverBatPath: 'C:\\Other\\run.bat',
    });
    assert.equal(second.created, false);
    assert.equal(second.config.authToken, first.config.authToken);
    assert.equal(second.config.serverBatPath, 'C:\\Minecraft\\run.bat');
  });

  it('loadConfig applies defaults, derives workingDirectory, and respects env overrides', () => {
    const dir = makeTempDir();
    const configPath = path.join(dir, 'config.json');
    fs.writeFileSync(
      configPath,
      JSON.stringify({
        authToken: 'secret-token',
        serverBatPath: 'C:\\Server\\run.bat',
      }),
      'utf8'
    );

    const loaded = loadConfig({
      configPath,
      env: {
        MCM_PORT: '9090',
        MCM_STOP_TIMEOUT_MS: '15000',
      },
    });

    assert.equal(loaded.port, 9090);
    assert.equal(loaded.stopTimeoutMs, 15000);
    assert.equal(loaded.workingDirectory, 'C:\\Server');
    assert.equal(loaded.autoDismissPause, true);
  });

  it('loadConfig rejects placeholder or missing authToken', () => {
    const dir = makeTempDir();
    const configPath = path.join(dir, 'config.json');
    fs.writeFileSync(
      configPath,
      JSON.stringify({
        authToken: 'CHANGE_ME_TO_A_STRONG_SECRET_TOKEN',
        serverBatPath: 'C:\\Server\\run.bat',
      }),
      'utf8'
    );

    assert.throws(() => loadConfig({ configPath, env: {} }), /authToken/i);
  });
});
