import { spawn } from 'node:child_process';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import path from 'node:path';
import { DEFAULT_CONFIG } from './config.js';

export const ServerStatus = Object.freeze({
  OFFLINE: 'offline',
  STARTING: 'starting',
  RUNNING: 'running',
  STOPPING: 'stopping',
});

export class ServerConflictError extends Error {
  constructor(message, code) {
    super(message);
    this.name = 'ServerConflictError';
    this.code = code;
    this.statusCode = 409;
  }
}

export class ServerConfigError extends Error {
  constructor(message) {
    super(message);
    this.name = 'ServerConfigError';
    this.code = 'INVALID_SERVER_CONFIG';
    this.statusCode = 500;
  }
}

const DEFAULT_READY_PATTERN = /Done \([^)]+\)! For help, type/i;
const PAUSE_PROMPT_PATTERN = /Press any key to continue/i;

// Feedback of the stop command, alone or as "[Name: ...]" (the name may carry a
// bracketed team prefix). Anchored to the log prefix so chat cannot spoof it.
// "Stopping server" is deliberately not matched: vanilla prints it on crashes too.
const INTENTIONAL_STOP_PATTERN =
  /^(?:\[[^\]]*\]\s*)+: (?:Stopping the server|\[(?:\[[^[\]<>:]*\]|[^[\]<>:])+: Stopping the server\])$/;

const MAX_RESTART_DELAY_SECONDS = 3600;
const RESTART_WARNING_SECONDS = [300, 60, 10];
// setTimeout fires immediately for anything longer than this.
const MAX_TIMER_MS = 2 ** 31 - 1;

/**
 * Manages the lifecycle, console stream, and command input of a Minecraft
 * server launched via a Windows .bat script (or executable in tests).
 */
export class MinecraftServerManager extends EventEmitter {
  constructor(config, options = {}) {
    super();
    this.config = config;
    this.spawnImpl = options.spawnImpl ?? spawn;
    this.killTreeImpl = options.killTreeImpl ?? defaultKillProcessTree;
    this.readyPattern =
      options.readyPattern === undefined ? DEFAULT_READY_PATTERN : options.readyPattern;
    this.platform = options.platform ?? process.platform;

    this._child = null;
    this._status = ServerStatus.OFFLINE;
    this._ready = false;
    this._pid = null;
    this._startedAt = null;
    this._lastExit = null;
    this._operationLock = null;
    this._exitPromise = null;
    this._stopRequested = false;
    this._intentionalStopSeen = false;
    this._shuttingDown = false;

    /**
     * Optional async hook run by a scheduled restart with backup: true, while
     * the server is offline and the operation lock is held.
     */
    this.beforeOfflineStart = null;
    this._schedule = null;
    this._crashRestartTimes = [];
    this._crashRestartGaveUp = false;

    this._logs = [];
    this._nextLogId = 1;
    this._partialStdout = '';
    this._partialStderr = '';
  }

  /**
   * Absolute folder the server runs in.
   */
  get workingDirectory() {
    return this.config.workingDirectory
      ? path.resolve(this.config.workingDirectory)
      : path.dirname(path.resolve(this.config.serverBatPath));
  }

  /**
   * Returns a snapshot of the current server state.
   */
  getStatus() {
    const uptimeMs =
      this._startedAt && this._status !== ServerStatus.OFFLINE
        ? Date.now() - this._startedAt.getTime()
        : 0;

    return {
      status: this._status,
      ready: this._ready,
      pid: this._pid,
      startedAt: this._startedAt ? this._startedAt.toISOString() : null,
      uptimeMs,
      lastExit: this._lastExit,
      batPath: this.config.serverBatPath,
      workingDirectory: this.config.workingDirectory || path.dirname(this.config.serverBatPath),
      scheduledRestart: this._schedule
        ? {
            remainingMs: Math.max(0, this._schedule.dueAt - Date.now()),
            reason: this._schedule.reason,
            backup: this._schedule.backup,
          }
        : null,
      crashRestarts: {
        count: this._recentCrashRestarts().length,
        max: this._setting('autoRestartMaxAttempts'),
        gaveUp: this._crashRestartGaveUp,
      },
    };
  }

  /**
   * Returns buffered log entries, optionally filtered after a log ID.
   */
  getLogs({ sinceId = 0, limit } = {}) {
    let entries = this._logs;
    if (sinceId > 0) {
      entries = entries.filter((entry) => entry.id > sinceId);
    }
    if (Number.isInteger(limit) && limit > 0 && entries.length > limit) {
      entries = entries.slice(-limit);
    }
    return entries;
  }

  /**
   * Starts the configured Minecraft .bat file if offline.
   */
  async start() {
    return this._runExclusive(async () => {
      if (this._status !== ServerStatus.OFFLINE) {
        throw new ServerConflictError(
          `Cannot start server while status is "${this._status}".`,
          'SERVER_ALREADY_ACTIVE'
        );
      }
      // Throws on a bad config, in which case a pending schedule must survive.
      this._startInternal();
      this._resetCrashRestarts();
      this._clearSchedule();
      return this.getStatus();
    });
  }

  /**
   * Stops the server gracefully (using stopCommand) and falls back to killing
   * the process tree if stopTimeoutMs elapses or force is true.
   */
  async stop({ force = false } = {}) {
    return this._runExclusive(async () => {
      if (this._status === ServerStatus.OFFLINE || !this._child) {
        throw new ServerConflictError('Server is already offline.', 'SERVER_NOT_RUNNING');
      }
      this._clearSchedule();
      return this._stopInternal({ force });
    });
  }

  /**
   * Restarts the server: stops cleanly if active, then starts again.
   */
  async restart({ force = false } = {}) {
    return this._runExclusive(async () => {
      this._resetCrashRestarts();
      this._clearSchedule();
      if (this._status !== ServerStatus.OFFLINE && this._child) {
        await this._stopInternal({ force });
      }
      return this._startInternal();
    });
  }

  /**
   * Schedules a graceful restart, warning players in chat during the countdown.
   */
  scheduleRestart({ delaySeconds = 0, backup = false } = {}) {
    if (
      !Number.isInteger(delaySeconds) ||
      delaySeconds < 0 ||
      delaySeconds > MAX_RESTART_DELAY_SECONDS
    ) {
      const error = new Error(
        `delaySeconds must be an integer between 0 and ${MAX_RESTART_DELAY_SECONDS}.`
      );
      error.statusCode = 400;
      error.code = 'INVALID_DELAY';
      throw error;
    }
    if (
      this._shuttingDown ||
      (this._status !== ServerStatus.STARTING && this._status !== ServerStatus.RUNNING)
    ) {
      throw new ServerConflictError(
        `Cannot schedule a restart while server status is "${this._status}".`,
        'SERVER_NOT_RUNNING'
      );
    }
    if (this._schedule) {
      throw new ServerConflictError(
        'A restart is already scheduled.',
        'RESTART_ALREADY_SCHEDULED'
      );
    }

    const schedule = this._setSchedule({
      delayMs: delaySeconds * 1000,
      reason: 'user',
      backup: Boolean(backup),
    });
    this._emitStatus();

    if (delaySeconds > 0) {
      this._announceRestart(delaySeconds);
      for (const seconds of RESTART_WARNING_SECONDS) {
        if (seconds < delaySeconds) {
          schedule.timers.push(
            setTimeout(() => this._announceRestart(seconds), (delaySeconds - seconds) * 1000)
          );
        }
      }
    }
    return this.getStatus();
  }

  /**
   * Cancels a restart countdown or a pending restart after a crash.
   */
  cancelScheduledRestart() {
    if (!this._schedule) {
      throw new ServerConflictError('No restart is scheduled.', 'NO_RESTART_SCHEDULED');
    }
    const { reason } = this._schedule;
    this._clearSchedule();
    this._appendLog('system', 'Scheduled restart cancelled.');
    if (reason === 'user') {
      this._say('Restart cancelled');
    }
    return this.getStatus();
  }

  /**
   * Runs fn while holding the lifecycle lock, so start/stop/restart are
   * rejected until it settles.
   */
  runExclusive(fn) {
    return this._runExclusive(fn);
  }

  /**
   * Sends a console command to the running server's stdin.
   */
  sendCommand(rawCommand) {
    const command = typeof rawCommand === 'string' ? rawCommand.trim() : '';
    if (!command) {
      const error = new Error('Command must be a non-empty string.');
      error.statusCode = 400;
      error.code = 'EMPTY_COMMAND';
      throw error;
    }

    if (
      !this._child ||
      !this._child.stdin ||
      this._child.stdin.destroyed ||
      this._status === ServerStatus.OFFLINE ||
      this._status === ServerStatus.STOPPING
    ) {
      throw new ServerConflictError(
        `Cannot send command while server status is "${this._status}".`,
        'SERVER_NOT_ACCEPTING_COMMANDS'
      );
    }

    const stopCommand = this.config.stopCommand || 'stop';
    if (command.replace(/^\//, '') === stopCommand.replace(/^\//, '')) {
      this._stopRequested = true;
    }

    this._appendLog('system', `> ${command}`);
    const eol = this.platform === 'win32' ? '\r\n' : '\n';
    this._child.stdin.write(`${command}${eol}`);
    return { ok: true, command };
  }

  /**
   * Used during companion shutdown to stop the Minecraft server cleanly.
   */
  async shutdown() {
    this._shuttingDown = true;
    this._clearSchedule();
    await this._waitForLock();

    if (this._status !== ServerStatus.OFFLINE && this._child) {
      try {
        await this.stop();
      } catch {
        // Ignore conflict errors if already transitioning offline.
      }
    }
  }

  async _runExclusive(fn) {
    if (this._operationLock) {
      throw new ServerConflictError(
        'Another server lifecycle operation is already in progress.',
        'OPERATION_IN_PROGRESS'
      );
    }
    this._operationLock = (async () => {
      try {
        // The wrapper keeps a synchronous throw from clearing the lock before it is set.
        return await (async () => fn())();
      } finally {
        this._operationLock = null;
      }
    })();
    return this._operationLock;
  }

  async _waitForLock() {
    while (this._operationLock) {
      try {
        await this._operationLock;
      } catch {
        // Reported to whoever started that operation.
      }
    }
  }

  _setting(key) {
    return this.config[key] ?? DEFAULT_CONFIG[key];
  }

  _setSchedule({ delayMs, reason, backup }) {
    const schedule = { reason, backup, dueAt: Date.now() + delayMs, timers: [] };
    schedule.timers.push(
      setTimeout(() => this._runSchedule(schedule), Math.min(delayMs, MAX_TIMER_MS))
    );
    this._schedule = schedule;
    return schedule;
  }

  _clearSchedule({ emit = true } = {}) {
    if (!this._schedule) return;
    for (const timer of this._schedule.timers) clearTimeout(timer);
    this._schedule = null;
    if (emit) this._emitStatus();
  }

  async _runSchedule(schedule) {
    try {
      await this._waitForLock();
      // It may have been cancelled while waiting.
      if (this._schedule !== schedule) return;

      await this._runExclusive(async () => {
        if (schedule.reason === 'user') this._resetCrashRestarts();
        this._clearSchedule();
        if (this._child) {
          await this._stopInternal({ force: false });
        }
        if (schedule.backup && this.beforeOfflineStart) {
          try {
            await this.beforeOfflineStart();
          } catch (err) {
            this._appendLog(
              'system',
              `Backup before restart failed: ${err?.message ?? err}. Starting anyway.`
            );
          }
        }
        if (!this._shuttingDown) this._startInternal();
      });
    } catch (err) {
      this._appendLog('system', `Scheduled restart failed: ${err?.message ?? err}`);
    }
  }

  _announceRestart(seconds) {
    this._say(`Server restarting in ${formatDuration(seconds)}`);
  }

  _say(message) {
    try {
      this.sendCommand(`say ${message}`);
    } catch {
      // Announcements are best effort; the server may be going down already.
    }
  }

  _recentCrashRestarts() {
    const cutoff = Date.now() - this._setting('autoRestartWindowMs');
    return this._crashRestartTimes.filter((time) => time > cutoff);
  }

  _resetCrashRestarts() {
    if (this._crashRestartTimes.length === 0 && !this._crashRestartGaveUp) return;
    this._crashRestartTimes = [];
    this._crashRestartGaveUp = false;
    this._emitStatus();
  }

  _scheduleCrashRestart() {
    if (!this.config.autoRestart || this._shuttingDown) return;

    const max = this._setting('autoRestartMaxAttempts');
    this._crashRestartTimes = this._recentCrashRestarts();
    if (this._crashRestartTimes.length >= max) {
      this._crashRestartGaveUp = true;
      this._appendLog(
        'system',
        `Server crashed again after ${max} automatic restart(s); staying offline.`
      );
      return;
    }

    this._crashRestartTimes.push(Date.now());
    const delayMs = this._setting('autoRestartDelayMs');
    this._setSchedule({ delayMs, reason: 'crash', backup: false });
    this._appendLog(
      'system',
      `Server crashed; restarting in ${delayMs / 1000}s (attempt ${this._crashRestartTimes.length} of ${max}).`
    );
  }

  _startInternal() {
    const batPath = path.resolve(this.config.serverBatPath);
    if (!fs.existsSync(batPath)) {
      throw new ServerConfigError(`Configured serverBatPath does not exist: ${batPath}`);
    }

    const cwd = this.workingDirectory;

    if (!fs.existsSync(cwd)) {
      throw new ServerConfigError(`Configured workingDirectory does not exist: ${cwd}`);
    }

    const { command, args, spawnOptions } = buildSpawnSpec({
      batPath,
      cwd,
      platform: this.platform,
    });

    this._stopRequested = false;
    this._intentionalStopSeen = false;
    this._ready = this.readyPattern === null;
    this._startedAt = new Date();
    this._partialStdout = '';
    this._partialStderr = '';
    this._setStatus(this.readyPattern === null ? ServerStatus.RUNNING : ServerStatus.STARTING);
    this._appendLog('system', `Starting server: ${batPath}`);

    const child = this.spawnImpl(command, args, spawnOptions);
    this._child = child;
    this._pid = child.pid ?? null;
    this._emitStatus();

    // Writing to a process that just died must not crash the companion.
    child.stdin?.on('error', () => {});

    this._exitPromise = new Promise((resolve) => {
      child.stdout?.on('data', (chunk) => this._handleOutput('stdout', chunk));
      child.stderr?.on('data', (chunk) => this._handleOutput('stderr', chunk));

      child.on('error', (err) => {
        this._appendLog('system', `Failed to start process: ${err.message}`);
        if (this._child !== child) return;
        this._flushPartialLines();
        this._child = null;
        this._pid = null;
        this._ready = false;
        this._clearSchedule({ emit: false });
        this._lastExit = {
          code: null,
          signal: null,
          at: new Date().toISOString(),
          requestedStop: this._stopRequested,
          crashed: false,
          error: err.message,
        };
        this._setStatus(ServerStatus.OFFLINE);
        this.emit('exit', this._lastExit);
        resolve(this._lastExit);
      });

      child.on('close', (code, signal) => {
        if (this._child !== child) return;
        this._flushPartialLines();
        this._child = null;
        this._pid = null;
        this._ready = false;
        this._clearSchedule({ emit: false });
        // Exit codes cannot tell: a .bat ending in "pause" exits 0 after a crash.
        const crashed = !this._stopRequested && !this._intentionalStopSeen;
        this._lastExit = {
          code,
          signal,
          at: new Date().toISOString(),
          requestedStop: this._stopRequested,
          crashed,
        };
        this._appendLog(
          'system',
          `Server process exited (code=${code ?? 'null'}, signal=${signal ?? 'null'}).`
        );
        if (crashed) this._scheduleCrashRestart();
        this._setStatus(ServerStatus.OFFLINE);
        this.emit('exit', this._lastExit);
        resolve(this._lastExit);
      });
    });

    return this.getStatus();
  }

  async _stopInternal({ force }) {
    const child = this._child;
    const exitPromise = this._exitPromise;
    if (!child || !exitPromise) {
      return this.getStatus();
    }

    this._stopRequested = true;
    this._setStatus(ServerStatus.STOPPING);

    if (force) {
      this._appendLog('system', 'Force stopping server process tree...');
      await this.killTreeImpl(child, this.platform);
      await exitPromise;
      return this.getStatus();
    }

    const stopCommand = this.config.stopCommand || 'stop';
    this._appendLog('system', `Sending graceful stop command ("${stopCommand}")...`);

    if (child.stdin && !child.stdin.destroyed) {
      const eol = this.platform === 'win32' ? '\r\n' : '\n';
      child.stdin.write(`${stopCommand}${eol}`);
    }

    const exitedGracefully = await waitForExit(exitPromise, this.config.stopTimeoutMs);
    if (!exitedGracefully && this._child) {
      this._appendLog(
        'system',
        `Graceful stop timed out after ${this.config.stopTimeoutMs}ms; terminating process tree...`
      );
      await this.killTreeImpl(this._child, this.platform);
      await exitPromise;
    }

    return this.getStatus();
  }

  _handleOutput(stream, chunk) {
    const text = chunk.toString('utf8');
    const prevPartial = stream === 'stdout' ? this._partialStdout : this._partialStderr;
    const combined = prevPartial + text;
    const parts = combined.split(/\r?\n/);
    const trailing = parts.pop() ?? '';

    if (stream === 'stdout') {
      this._partialStdout = trailing;
    } else {
      this._partialStderr = trailing;
    }

    for (const line of parts) {
      this._onCompleteLine(stream, line);
    }

    // "pause" in Windows .bat scripts prints without a trailing newline.
    if (this.config.autoDismissPause && PAUSE_PROMPT_PATTERN.test(trailing)) {
      if (stream === 'stdout') {
        this._partialStdout = '';
      } else {
        this._partialStderr = '';
      }
      this._onCompleteLine(stream, trailing);
    }
  }

  _flushPartialLines() {
    if (this._partialStdout) {
      this._onCompleteLine('stdout', this._partialStdout);
      this._partialStdout = '';
    }
    if (this._partialStderr) {
      this._onCompleteLine('stderr', this._partialStderr);
      this._partialStderr = '';
    }
  }

  _onCompleteLine(stream, rawLine) {
    const line = rawLine.replace(/\r$/, '');
    this._appendLog(stream, line);

    if (INTENTIONAL_STOP_PATTERN.test(line)) {
      this._intentionalStopSeen = true;
    }

    if (
      this.config.autoDismissPause &&
      PAUSE_PROMPT_PATTERN.test(line)
    ) {
      this._dismissPausePrompt();
    }

    if (
      !this._ready &&
      this._status === ServerStatus.STARTING &&
      this.readyPattern &&
      this.readyPattern.test(line)
    ) {
      this._ready = true;
      this._setStatus(ServerStatus.RUNNING);
    }
  }

  _dismissPausePrompt() {
    if (this._child && this._child.stdin && !this._child.stdin.destroyed) {
      this._appendLog('system', 'Detected batch "pause" prompt; continuing so process can exit.');
      this._child.stdin.write('\r\n');
    }
  }

  _appendLog(stream, line) {
    const entry = {
      id: this._nextLogId++,
      timestamp: new Date().toISOString(),
      stream,
      line,
    };

    this._logs.push(entry);
    const maxLines = this.config.maxLogLines || 500;
    if (this._logs.length > maxLines) {
      this._logs.splice(0, this._logs.length - maxLines);
    }

    this.emit('log', entry);
  }

  _setStatus(nextStatus) {
    if (this._status === nextStatus) return;
    this._status = nextStatus;
    this._emitStatus();
  }

  _emitStatus() {
    this.emit('status', this.getStatus());
  }
}

function formatDuration(totalSeconds) {
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  const parts = [];
  if (minutes > 0) parts.push(`${minutes} minute${minutes === 1 ? '' : 's'}`);
  if (seconds > 0) parts.push(`${seconds} second${seconds === 1 ? '' : 's'}`);
  return parts.join(' ');
}

export function buildSpawnSpec({ batPath, cwd, platform = process.platform }) {
  if (platform === 'win32') {
    const comspec = process.env.ComSpec || 'cmd.exe';
    // /d disables AutoRun registry commands; /c runs the batch script and exits.
    return {
      command: comspec,
      args: ['/d', '/c', 'call', batPath],
      spawnOptions: {
        cwd,
        stdio: ['pipe', 'pipe', 'pipe'],
        windowsHide: true,
      },
    };
  }

  return {
    command: batPath,
    args: [],
    spawnOptions: {
      cwd,
      stdio: ['pipe', 'pipe', 'pipe'],
    },
  };
}

async function waitForExit(exitPromise, timeoutMs) {
  let timer;
  try {
    return await Promise.race([
      exitPromise.then(() => true),
      new Promise((resolve) => {
        timer = setTimeout(() => resolve(false), timeoutMs);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

export async function defaultKillProcessTree(child, platform = process.platform) {
  if (!child || !child.pid) return;

  if (platform === 'win32') {
    await new Promise((resolve) => {
      const killer = spawn('taskkill', ['/PID', String(child.pid), '/T', '/F'], {
        stdio: 'ignore',
        windowsHide: true,
      });
      killer.on('exit', () => resolve());
      killer.on('error', () => {
        try {
          child.kill('SIGKILL');
        } catch {
          // Ignore already-exited process.
        }
        resolve();
      });
    });
    return;
  }

  try {
    child.kill('SIGKILL');
  } catch {
    // Ignore already-exited process.
  }
}
