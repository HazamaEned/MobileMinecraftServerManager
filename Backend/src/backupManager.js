import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';

const DEFAULT_LEVEL_NAME = 'world';
const DEFAULT_BACKUP_FOLDER = 'mcm-backups';
const DEFAULT_MAX_BACKUPS = 10;
const DEFAULT_SAVE_TIMEOUT_MS = 120_000;
// Only a safety net: a hung tar would otherwise hold the lifecycle lock forever.
const DEFAULT_ARCHIVE_TIMEOUT_MS = 60 * 60 * 1000;
const MAX_STDERR_CHARS = 500;

// Only bracketed groups may precede the message, so chat ("<Steve> Saved the
// game") and /say ("[Steve] Saved the game") cannot fake a completed save.
const SAVED_PATTERN = /^(?:(?:\[[^\]]*\]\s*)+:\s+)?Saved the (?:game|world)\s*$/;
const ANSI_PATTERN = /\u001b\[[0-9;]*m/g;

export class BackupError extends Error {
  constructor(message, { code = 'BACKUP_FAILED', statusCode = 500 } = {}) {
    super(message);
    this.name = 'BackupError';
    this.code = code;
    this.statusCode = statusCode;
  }
}

/**
 * Creates, lists, and prunes zip backups of the Minecraft world folders.
 */
export class BackupManager extends EventEmitter {
  constructor({ config, manager }, options = {}) {
    super();
    this.config = config;
    this.manager = manager;
    this.archiveImpl = options.archiveImpl ?? createZipArchive;
    this.saveTimeoutMs = options.saveTimeoutMs ?? DEFAULT_SAVE_TIMEOUT_MS;
    this.archiveTimeoutMs = options.archiveTimeoutMs ?? DEFAULT_ARCHIVE_TIMEOUT_MS;
    this.now = options.now ?? (() => new Date());

    this._running = false;
    this._percent = null;
    this._lastError = null;
  }

  /**
   * Returns the backup state, with existing backups newest first. percent is
   * null while nothing has been archived yet, or when it cannot be determined.
   */
  getState() {
    return {
      running: this._running,
      percent: this._percent,
      lastError: this._lastError,
      items: this._listItems(),
    };
  }

  /**
   * Starts a backup in the background. Conflicts throw; later failures are
   * reported through lastError.
   */
  start() {
    this._assertNotRunning();
    this._assertServerReady();

    this._begin();
    const run = async () => this.manager.runExclusive(() => this._backup());
    run()
      .then(
        () => this._finish(null),
        (error) => this._finish(error)
      )
      // A throwing 'change' listener must not take the companion down.
      .catch(() => {});
    return this.getState();
  }

  /**
   * Runs a backup for a caller that already holds the manager's lifecycle lock.
   */
  async createWhileLocked() {
    this._assertNotRunning();
    this._begin();
    try {
      await this._backup();
    } catch (error) {
      this._finish(error);
      throw error;
    }
    this._finish(null);
    return this.getState();
  }

  _assertNotRunning() {
    if (this._running) {
      throw new BackupError('A backup is already in progress.', {
        code: 'BACKUP_IN_PROGRESS',
        statusCode: 409,
      });
    }
  }

  _assertServerReady() {
    const { status } = this.manager.getStatus();
    if (status !== 'offline' && status !== 'running') {
      throw new BackupError(`Cannot back up while server status is "${status}".`, {
        code: 'SERVER_BUSY',
        statusCode: 409,
      });
    }
    return status;
  }

  _begin() {
    this._running = true;
    this._percent = null;
    this._lastError = null;
    this.emit('change', this.getState());
  }

  _finish(error) {
    this._running = false;
    this._percent = null;
    this._lastError = error ? error.message || String(error) : null;
    this.emit('change', this.getState());
  }

  _reportProgress(fraction) {
    const percent = Math.min(100, Math.floor(fraction * 100));
    // Only whole steps, so clients get at most about a hundred updates.
    if (percent === this._percent) return;
    this._percent = percent;
    try {
      this.emit('change', this.getState());
    } catch {
      // A throwing listener must not fail the backup.
    }
  }

  async _backup() {
    const startedAt = this.now();
    const target = this._resolveTarget();
    const folders = findWorldFolders(target);
    await fs.promises.mkdir(target.destination, { recursive: true });

    // An ASCII name, because Windows' tar cannot open paths outside the ANSI code page.
    const partialPath = path.join(
      target.destination,
      `mcm-${crypto.randomBytes(6).toString('hex')}.partial`
    );
    const archive = (signal) =>
      this.archiveImpl({
        cwd: target.workingDirectory,
        folders,
        outputPath: partialPath,
        signal,
        onProgress: (fraction) => this._reportProgress(fraction),
      });

    let finalName;
    try {
      if (this._assertServerReady() === 'running') {
        await this._archiveOnline(archive);
      } else {
        await this._archiveWithTimeout(archive, new AbortController());
      }
      finalName = pickFreeName(target, startedAt);
      await fs.promises.rename(partialPath, path.join(target.destination, finalName));
    } catch (error) {
      await fs.promises.rm(partialPath, { force: true }).catch(() => {});
      throw error;
    }

    await this._prune(target, finalName);
  }

  async _archiveOnline(archive) {
    const abort = new AbortController();
    const onStatus = ({ status }) => {
      if (status !== 'running') {
        abort.abort(new BackupError('The server stopped while the backup was being made.'));
      }
    };
    this.manager.on('status', onStatus);
    try {
      this.manager.sendCommand('save-off');
      await this._flushWorld(abort.signal);
      await this._archiveWithTimeout(archive, abort);
    } finally {
      this.manager.off('status', onStatus);
      try {
        this.manager.sendCommand('save-on');
      } catch {
        // The server is already gone; autosave is on again at its next start.
      }
    }
  }

  async _flushWorld(signal) {
    let onLog;
    let onAbort;
    let timer;
    try {
      await new Promise((resolve, reject) => {
        onLog = ({ stream, line }) => {
          if (stream !== 'system' && SAVED_PATTERN.test(line.replace(ANSI_PATTERN, ''))) resolve();
        };
        onAbort = () => reject(signal.reason);
        timer = setTimeout(
          () => reject(new BackupError('Timed out waiting for the server to save the world.')),
          this.saveTimeoutMs
        );
        signal.addEventListener('abort', onAbort, { once: true });
        if (signal.aborted) onAbort();
        // Listen before sending so a fast reply is not missed.
        this.manager.on('log', onLog);
        this.manager.sendCommand('save-all flush');
      });
    } finally {
      clearTimeout(timer);
      signal.removeEventListener('abort', onAbort);
      this.manager.off('log', onLog);
    }
  }

  async _archiveWithTimeout(archive, abort) {
    abort.signal.throwIfAborted();
    const timer = setTimeout(
      () => abort.abort(new BackupError('Timed out while archiving the world.')),
      this.archiveTimeoutMs
    );
    try {
      await archive(abort.signal);
      abort.signal.throwIfAborted();
    } finally {
      clearTimeout(timer);
    }
  }

  async _prune(target, createdName) {
    const configured = this.config.maxBackups;
    const keep = Number.isInteger(configured) && configured > 0 ? configured : DEFAULT_MAX_BACKUPS;
    try {
      // The new backup is kept explicitly: a clock change can make it look old.
      const others = listBackups(target).filter((item) => item.name !== createdName);
      for (const item of others.slice(keep - 1)) {
        await fs.promises.unlink(path.join(target.destination, item.name)).catch(() => {});
      }
    } catch {
      // The backup itself succeeded; pruning is retried after the next one.
    }
  }

  _resolveTarget() {
    const workingDirectory = path.resolve(this.manager.workingDirectory);
    const level = readLevelName(workingDirectory);
    const levelPath = path.resolve(workingDirectory, level);
    if (
      !isStrictlyInside(workingDirectory, levelPath) ||
      realPath(workingDirectory) === realPath(levelPath)
    ) {
      throw new BackupError(`Invalid level-name "${level}": it must be inside the server folder.`);
    }

    const destination = path.resolve(
      workingDirectory,
      this.config.backupDirectory || DEFAULT_BACKUP_FOLDER
    );
    const realDestination = realPath(destination);
    const folders = [levelPath, `${levelPath}_nether`, `${levelPath}_the_end`];
    for (const folder of folders.map(realPath)) {
      if (
        path.relative(folder, realDestination) === '' ||
        isStrictlyInside(folder, realDestination)
      ) {
        throw new BackupError(`backupDirectory must not be inside a world folder: ${destination}`);
      }
    }
    return { workingDirectory, level, folders, destination };
  }

  _listItems() {
    try {
      return listBackups(this._resolveTarget());
    } catch {
      // Invalid settings are reported when a backup is attempted.
      return [];
    }
  }
}

/**
 * Reads level-name from server.properties, defaulting to "world".
 */
export function readLevelName(workingDirectory) {
  let raw;
  try {
    raw = fs.readFileSync(path.join(workingDirectory, 'server.properties'));
  } catch (error) {
    if (error.code === 'ENOENT') return DEFAULT_LEVEL_NAME;
    throw error;
  }

  let text;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(raw);
  } catch {
    // Older Minecraft versions write the file as ISO-8859-1.
    text = raw.toString('latin1');
  }
  return parseProperties(text).get('level-name')?.trim() || DEFAULT_LEVEL_NAME;
}

function parseProperties(text) {
  const properties = new Map();
  const lines = text.split(/\r\n|\r|\n/);
  for (let i = 0; i < lines.length; i += 1) {
    let line = lines[i].trimStart();
    if (!line || line.startsWith('#') || line.startsWith('!')) continue;

    // An odd number of trailing backslashes continues onto the next line.
    while (/(?:^|[^\\])(?:\\\\)*\\$/.test(line)) {
      i += 1;
      line = line.slice(0, -1) + (lines[i] ?? '').trimStart();
    }
    const match = /^((?:\\.|[^\\=:\s])*)\s*[=:]?\s*(.*)$/.exec(line);
    if (match) properties.set(unescapeProperty(match[1]), unescapeProperty(match[2]));
  }
  return properties;
}

function unescapeProperty(value) {
  const control = { t: '\t', n: '\n', r: '\r', f: '\f' };
  return value.replace(/\\(?:u([0-9a-fA-F]{4})|(.))/g, (_, hex, char) =>
    hex ? String.fromCharCode(parseInt(hex, 16)) : (control[char] ?? char)
  );
}

function findWorldFolders({ workingDirectory, level, folders }) {
  const existing = folders.filter((folder) =>
    fs.statSync(folder, { throwIfNoEntry: false })?.isDirectory()
  );
  if (existing[0] !== folders[0]) {
    throw new BackupError(`World folder "${level}" does not exist in ${workingDirectory}.`);
  }
  return existing.map((folder) => path.relative(workingDirectory, folder));
}

function isStrictlyInside(parent, child) {
  const relative = path.relative(parent, child);
  return (
    relative !== '' &&
    relative !== '..' &&
    !relative.startsWith(`..${path.sep}`) &&
    !path.isAbsolute(relative)
  );
}

/**
 * Resolves links and 8.3 names, also for paths whose last parts do not exist yet.
 */
function realPath(target) {
  try {
    return fs.realpathSync.native(target);
  } catch {
    const parent = path.dirname(target);
    return parent === target ? target : path.join(realPath(parent), path.basename(target));
  }
}

/**
 * Percent-encodes characters that Windows forbids in file names, so that two
 * different levels never share a backup prefix.
 */
function backupPrefix(level) {
  return level.replace(
    /[%<>:"/\\|?*\u0000-\u001f]/g,
    (char) => `%${char.charCodeAt(0).toString(16).toUpperCase().padStart(2, '0')}`
  );
}

function backupName(level, date) {
  const pad = (value, length = 2) => String(value).padStart(length, '0');
  const day = [pad(date.getFullYear(), 4), pad(date.getMonth() + 1), pad(date.getDate())];
  const time = [pad(date.getHours()), pad(date.getMinutes()), pad(date.getSeconds())];
  return `${backupPrefix(level)}_${day.join('-')}_${time.join('-')}.zip`;
}

function pickFreeName({ destination, level }, startedAt) {
  const date = new Date(startedAt);
  while (fs.existsSync(path.join(destination, backupName(level, date)))) {
    date.setTime(date.getTime() + 1000);
  }
  return backupName(level, date);
}

function listBackups({ destination, level }) {
  let entries;
  try {
    entries = fs.readdirSync(destination, { withFileTypes: true });
  } catch (error) {
    if (error.code === 'ENOENT') return [];
    throw error;
  }

  const items = [];
  for (const entry of entries) {
    const match = /_(\d{4})-(\d\d)-(\d\d)_(\d\d)-(\d\d)-(\d\d)\.zip$/.exec(entry.name);
    if (!match || !entry.isFile()) continue;
    const [year, month, ...rest] = match.slice(1).map(Number);
    const createdAt = new Date(year, month - 1, ...rest);
    // Rebuilding the name rejects other levels as well as impossible dates.
    if (backupName(level, createdAt) !== entry.name) continue;
    const stats = fs.statSync(path.join(destination, entry.name), { throwIfNoEntry: false });
    if (!stats) continue;
    items.push({ name: entry.name, createdAt: createdAt.toISOString(), sizeBytes: stats.size });
  }
  return items.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

/**
 * Returns the bsdtar binary. Git Bash's GNU tar cannot write zip files and may
 * come first on PATH, so Windows uses the absolute system path.
 */
export function defaultTarPath(platform = process.platform) {
  return platform === 'win32'
    ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe')
    : 'tar';
}

/**
 * Zips folders (relative to cwd) into outputPath, leaving out session.lock.
 * onProgress receives the fraction of the input bytes archived so far.
 */
export async function createZipArchive({
  cwd,
  folders,
  outputPath,
  signal,
  tarPath,
  onProgress = () => {},
}) {
  const toTarPath = (value) => value.split(path.sep).join('/');
  const args = [
    '-c',
    // Prints "a <path>" per entry, ending the line once the entry is written.
    '-v',
    // Follows a world folder that is itself a link.
    '-H',
    '-f',
    // Relative, as Windows' tar cannot open paths outside the ANSI code page.
    // Stays absolute when the backups are on another drive.
    toTarPath(path.relative(cwd, outputPath)),
    '--format',
    'zip',
    '--options',
    'zip:hdrcharset=UTF-8',
    // Java holds this file locked on Windows, which would fail the archive.
    '--exclude',
    'session.lock',
    '--',
    // "./" keeps names starting with "-" or "@" from being read as options.
    ...folders.map((folder) => `./${toTarPath(folder)}`),
  ];

  const sizes = await measureFiles(cwd, folders.map(toTarPath), signal);
  signal?.throwIfAborted();
  const tracker = createProgressTracker(sizes, onProgress);
  const child = spawn(tarPath ?? defaultTarPath(), args, {
    cwd,
    stdio: ['ignore', 'ignore', 'pipe'],
    windowsHide: true,
  });
  let stderr = '';
  let pending = '';
  const onLine = (line) => {
    const entry = /^a (\.\/.*)$/.exec(line)?.[1];
    if (entry === undefined) {
      stderr = `${stderr}${line}\n`.slice(0, MAX_STDERR_CHARS);
      return;
    }
    // An error while reading a file is appended to that file's own line.
    const failure = /^(.*?)(?:bsd)?tar(?:\.exe)?: (.*)$/.exec(entry);
    if (failure) {
      stderr = `${stderr}${failure[1]}: ${failure[2]}\n`.slice(0, MAX_STDERR_CHARS);
    } else {
      tracker(entry);
    }
  };
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', (chunk) => {
    const lines = (pending + chunk).split(/\r?\n/);
    pending = lines.pop();
    lines.forEach(onLine);
  });

  const onAbort = () => child.kill('SIGKILL');
  signal?.addEventListener('abort', onAbort, { once: true });
  try {
    // "close" rather than "exit", so the file is released before it is renamed or deleted.
    const code = await new Promise((resolve, reject) => {
      child.on('error', (error) => reject(new BackupError(`Could not run tar: ${error.message}`)));
      child.on('close', resolve);
    });
    signal?.throwIfAborted();
    if (pending) onLine(pending);
    if (code !== 0) {
      throw new BackupError(describeTarFailure(code, stderr.trim()));
    }
  } finally {
    signal?.removeEventListener('abort', onAbort);
  }
}

/**
 * tar prints names in the system code page, or bytes it considers unprintable as
 * octal ("\200"), so only their ASCII part is compared.
 */
function progressKey(name) {
  return name.replace(/[^\x20-\x7e]/g, '');
}

function printedProgressKey(entry) {
  return progressKey(entry.replace(/\\[0-7]{3}/g, ''));
}

/**
 * Returns file sizes by progress key, for folders given with forward slashes.
 */
async function measureFiles(cwd, folders, signal) {
  const sizes = new Map();
  const visit = async (folder) => {
    // Unreadable entries are left for tar to report.
    const entries = await fs.promises
      .readdir(path.join(cwd, folder), { withFileTypes: true })
      .catch(() => []);
    for (const entry of entries) {
      signal?.throwIfAborted();
      const name = `${folder}/${entry.name}`;
      if (entry.isDirectory()) {
        await visit(name);
      } else if (entry.isFile() && entry.name !== 'session.lock') {
        const stats = await fs.promises.stat(path.join(cwd, name)).catch(() => null);
        const key = progressKey(name);
        sizes.set(key, (sizes.get(key) ?? 0) + (stats?.size ?? 0));
      }
    }
  };
  for (const folder of folders) await visit(`./${folder}`);
  return sizes;
}

function createProgressTracker(sizes, onProgress) {
  let total = 0;
  for (const size of sizes.values()) total += size;
  let done = 0;
  if (total > 0) onProgress(0);
  return (entry) => {
    const key = printedProgressKey(entry);
    const size = sizes.get(key);
    if (!size) return;
    sizes.delete(key);
    done += size;
    onProgress(done / total);
  };
}

function describeTarFailure(code, stderr) {
  // Windows' tar crashes without a message on names outside the ANSI code page.
  if (code === 0xc0000005) {
    return (
      'Windows tar crashed while archiving. A world folder or file name probably contains ' +
      'characters that the Windows system language does not support.'
    );
  }
  return `Archiving failed (tar exit code ${code}): ${stderr || 'no details'}`;
}
