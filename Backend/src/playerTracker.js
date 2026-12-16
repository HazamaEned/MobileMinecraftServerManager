import { EventEmitter } from 'node:events';

// "[12:00:00] [Server thread/INFO]: ", with extra groups on Forge, or Bukkit's
// "[12:00:00 INFO]: ".
const LOG_PREFIX = /^(?:\[[^\]]*\]\s*)+:\s*/;
const ANSI_CODES = /\u001b\[[0-9;]*m/g;

// Anchored to the whole message: chat is "<Name> text", so players cannot fake these.
const JOINED = /^(\S{1,32})(?: \(formerly known as \S+\))? joined the game$/;
const LEFT = /^(\S{1,32}) left the game$/;
const LIST = /^There are (\d+)(?: of a max(?: of)? |\/)(\d+) players online:?\s*(.*)$/;

/**
 * Follows who is online by reading the server's console output.
 */
export class PlayerTracker extends EventEmitter {
  constructor(manager) {
    super();
    this._online = new Set();
    this._max = null;
    this._namesOnNextLine = false;

    manager.on('log', (entry) => this._handleLog(entry));
    manager.on('status', ({ status }) => {
      if (status === 'offline') this._set([], null);
    });
  }

  getState() {
    return { online: [...this._online], max: this._max };
  }

  _handleLog({ stream, line }) {
    if (stream === 'system') return;
    const plain = line.replace(ANSI_CODES, '').trimEnd();
    const message = plain.replace(LOG_PREFIX, '');
    if (message === plain) return;

    if (this._namesOnNextLine) {
      this._namesOnNextLine = false;
      this._set(parseNames(message), this._max);
      return;
    }

    let match = message.match(JOINED);
    if (match) {
      this._set([...this._online, match[1]], this._max);
      return;
    }

    match = message.match(LEFT);
    if (match) {
      this._set([...this._online].filter((name) => name !== match[1]), this._max);
      return;
    }

    match = message.match(LIST);
    if (match) {
      const [, count, max, names] = match;
      // Before 1.13 the names follow on their own line.
      this._namesOnNextLine = Number(count) > 0 && !names;
      this._set(this._namesOnNextLine ? [...this._online] : parseNames(names), Number(max));
    }
  }

  _set(names, max) {
    const next = new Set(names);
    const unchanged =
      max === this._max &&
      next.size === this._online.size &&
      [...next].every((name) => this._online.has(name));
    if (unchanged) return;
    this._online = next;
    this._max = max;
    this.emit('change', this.getState());
  }
}

function parseNames(text) {
  return text
    .split(',')
    .map((name) => name.trim())
    .filter(Boolean);
}
