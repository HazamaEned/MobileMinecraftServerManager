import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { describe, it } from 'node:test';
import { PlayerTracker } from '../src/playerTracker.js';

function setup() {
  const manager = new EventEmitter();
  const tracker = new PlayerTracker(manager);
  const say = (line, stream = 'stdout') => manager.emit('log', { stream, line });
  return { manager, tracker, say };
}

const VANILLA = '[12:00:00] [Server thread/INFO]: ';

describe('PlayerTracker', () => {
  it('follows joins and leaves across log formats and clears when offline', () => {
    const { manager, tracker, say } = setup();
    let changes = 0;
    tracker.on('change', () => changes++);

    say(`${VANILLA}Steve joined the game`);
    say('[16Dec2026 12:00:00.123] [Server thread/INFO] [minecraft/MinecraftServer]: Alex joined the game');
    say('[12:00:00 INFO]: .Bedrock (formerly known as Old) joined the game');
    assert.deepEqual(tracker.getState().online, ['Steve', 'Alex', '.Bedrock']);

    say(`${VANILLA}Steve left the game`);
    say(`${VANILLA}Steve left the game`);
    assert.deepEqual(tracker.getState().online, ['Alex', '.Bedrock']);
    assert.equal(changes, 4);

    manager.emit('status', { status: 'offline' });
    assert.deepEqual(tracker.getState(), { online: [], max: null });
  });

  it('ignores chat, server messages and companion lines that look like joins', () => {
    const { tracker, say } = setup();
    say(`${VANILLA}<Steve> Alex joined the game`);
    say(`${VANILLA}[Server] Alex joined the game`);
    say(`${VANILLA}[Not Secure] <Steve> Alex joined the game`);
    say('> Alex joined the game', 'system');
    assert.deepEqual(tracker.getState().online, []);
  });

  it('resyncs from the list command in new and old formats', () => {
    const { tracker, say } = setup();
    say(`${VANILLA}Ghost joined the game`);
    say(`${VANILLA}There are 2 of a max of 20 players online: Steve, Alex`);
    assert.deepEqual(tracker.getState(), { online: ['Steve', 'Alex'], max: 20 });

    say(`${VANILLA}There are 0 of a max of 20 players online: `);
    assert.deepEqual(tracker.getState(), { online: [], max: 20 });

    say(`${VANILLA}There are 1/10 players online:`);
    say(`${VANILLA}Steve`);
    assert.deepEqual(tracker.getState(), { online: ['Steve'], max: 10 });
  });
});
