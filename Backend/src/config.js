import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const DEFAULT_CONFIG = {
  host: '0.0.0.0',
  port: 8787,
  authToken: '',
  serverBatPath: '',
  workingDirectory: '',
  stopCommand: 'stop',
  stopTimeoutMs: 30000,
  maxLogLines: 500,
  autoDismissPause: true,
  autoRestart: true,
  autoRestartMaxAttempts: 3,
  autoRestartWindowMs: 600000,
  autoRestartDelayMs: 10000,
  backupDirectory: '',
  maxBackups: 10,
};

const PLACEHOLDER_TOKEN = 'CHANGE_ME_TO_A_STRONG_SECRET_TOKEN';

/**
 * Generates a cryptographically random URL-safe bearer token.
 */
export function generateAuthToken() {
  return crypto.randomBytes(24).toString('base64url');
}

/**
 * Resolves and validates configuration from disk and environment overrides.
 */
export function loadConfig({
  configPath = path.resolve(process.cwd(), 'config.json'),
  env = process.env,
} = {}) {
  let fileConfig = {};
  const hasFile = fs.existsSync(configPath);

  if (hasFile) {
    const raw = fs.readFileSync(configPath, 'utf8');
    fileConfig = JSON.parse(raw);
  }

  const merged = {
    ...DEFAULT_CONFIG,
    ...fileConfig,
  };

  if (env.MCM_HOST) merged.host = env.MCM_HOST;
  if (env.MCM_PORT) merged.port = Number(env.MCM_PORT);
  if (env.MCM_AUTH_TOKEN) merged.authToken = env.MCM_AUTH_TOKEN;
  if (env.MCM_BAT_PATH) merged.serverBatPath = env.MCM_BAT_PATH;
  if (env.MCM_WORKING_DIR) merged.workingDirectory = env.MCM_WORKING_DIR;
  if (env.MCM_STOP_COMMAND) merged.stopCommand = env.MCM_STOP_COMMAND;
  if (env.MCM_STOP_TIMEOUT_MS) merged.stopTimeoutMs = Number(env.MCM_STOP_TIMEOUT_MS);
  if (env.MCM_MAX_LOG_LINES) merged.maxLogLines = Number(env.MCM_MAX_LOG_LINES);
  if (env.MCM_AUTO_DISMISS_PAUSE !== undefined) {
    merged.autoDismissPause = env.MCM_AUTO_DISMISS_PAUSE !== 'false';
  }
  if (env.MCM_AUTO_RESTART !== undefined) {
    merged.autoRestart = env.MCM_AUTO_RESTART !== 'false';
  }
  if (env.MCM_AUTO_RESTART_MAX_ATTEMPTS) {
    merged.autoRestartMaxAttempts = Number(env.MCM_AUTO_RESTART_MAX_ATTEMPTS);
  }
  if (env.MCM_AUTO_RESTART_WINDOW_MS) {
    merged.autoRestartWindowMs = Number(env.MCM_AUTO_RESTART_WINDOW_MS);
  }
  if (env.MCM_AUTO_RESTART_DELAY_MS) {
    merged.autoRestartDelayMs = Number(env.MCM_AUTO_RESTART_DELAY_MS);
  }
  if (env.MCM_BACKUP_DIR) merged.backupDirectory = env.MCM_BACKUP_DIR;
  if (env.MCM_MAX_BACKUPS) merged.maxBackups = Number(env.MCM_MAX_BACKUPS);

  validateConfig(merged, { configPath, hasFile });

  if (!merged.workingDirectory && merged.serverBatPath) {
    merged.workingDirectory = path.dirname(merged.serverBatPath);
  }

  return merged;
}

/**
 * Creates a new config.json with a freshly generated authToken if one does not exist.
 */
export function initConfigFile({
  configPath = path.resolve(process.cwd(), 'config.json'),
  serverBatPath = DEFAULT_CONFIG.serverBatPath,
} = {}) {
  if (fs.existsSync(configPath)) {
    return { created: false, configPath, config: JSON.parse(fs.readFileSync(configPath, 'utf8')) };
  }

  const config = {
    host: DEFAULT_CONFIG.host,
    port: DEFAULT_CONFIG.port,
    authToken: generateAuthToken(),
    serverBatPath: serverBatPath || 'C:\\path\\to\\your\\minecraft\\run.bat',
    workingDirectory: '',
    stopCommand: DEFAULT_CONFIG.stopCommand,
    stopTimeoutMs: DEFAULT_CONFIG.stopTimeoutMs,
    maxLogLines: DEFAULT_CONFIG.maxLogLines,
    autoDismissPause: DEFAULT_CONFIG.autoDismissPause,
    autoRestart: DEFAULT_CONFIG.autoRestart,
    autoRestartMaxAttempts: DEFAULT_CONFIG.autoRestartMaxAttempts,
    autoRestartWindowMs: DEFAULT_CONFIG.autoRestartWindowMs,
    autoRestartDelayMs: DEFAULT_CONFIG.autoRestartDelayMs,
    backupDirectory: DEFAULT_CONFIG.backupDirectory,
    maxBackups: DEFAULT_CONFIG.maxBackups,
  };

  fs.mkdirSync(path.dirname(configPath), { recursive: true });
  fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`, 'utf8');

  return { created: true, configPath, config };
}

function validateConfig(config, { configPath, hasFile }) {
  if (!Number.isInteger(config.port) || config.port < 0 || config.port > 65535) {
    throw new Error(`Invalid port "${config.port}". Expected an integer between 0 and 65535.`);
  }

  if (!config.authToken || config.authToken === PLACEHOLDER_TOKEN) {
    const hint = hasFile
      ? `Update "authToken" in ${configPath}`
      : `Run "npm run init-config" to generate ${configPath}`;
    throw new Error(`Missing or placeholder authToken. ${hint} or set MCM_AUTH_TOKEN.`);
  }

  if (!config.serverBatPath) {
    throw new Error(
      `Missing serverBatPath. Set "serverBatPath" in ${configPath} or set MCM_BAT_PATH.`
    );
  }

  if (!Number.isFinite(config.stopTimeoutMs) || config.stopTimeoutMs < 500) {
    throw new Error(`Invalid stopTimeoutMs "${config.stopTimeoutMs}". Must be >= 500 ms.`);
  }

  if (!Number.isInteger(config.maxLogLines) || config.maxLogLines < 10) {
    throw new Error(`Invalid maxLogLines "${config.maxLogLines}". Must be an integer >= 10.`);
  }

  for (const key of ['autoRestartMaxAttempts', 'maxBackups']) {
    if (!Number.isInteger(config[key]) || config[key] < 1) {
      throw new Error(`Invalid ${key} "${config[key]}". Must be an integer >= 1.`);
    }
  }

  for (const key of ['autoRestartWindowMs', 'autoRestartDelayMs']) {
    if (!Number.isFinite(config[key]) || config[key] < 0) {
      throw new Error(`Invalid ${key} "${config[key]}". Must be >= 0 ms.`);
    }
  }
}
