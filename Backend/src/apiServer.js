import crypto from 'node:crypto';
import http from 'node:http';
import { acceptWebSocketUpgrade } from './websocket.js';

const MAX_BODY_BYTES = 64 * 1024;

/**
 * Creates the HTTP REST + WebSocket server wrapping a MinecraftServerManager.
 */
export function createApiServer({ config, manager, players, backups }) {
  const clients = new Set();

  const onLog = (entry) => {
    broadcast(clients, { type: 'log', entry });
  };
  const onStatus = (status) => {
    broadcast(clients, { type: 'status', status });
  };

  const onPlayers = (state) => {
    broadcast(clients, { type: 'players', players: state });
  };
  const onBackups = (state) => {
    broadcast(clients, { type: 'backups', backups: state });
  };

  manager.on('log', onLog);
  manager.on('status', onStatus);
  players.on('change', onPlayers);
  backups.on('change', onBackups);

  const server = http.createServer(async (req, res) => {
    try {
      await handleHttpRequest(req, res, { config, manager, players, backups });
    } catch (err) {
      const statusCode = err.statusCode || 500;
      sendJson(res, statusCode, {
        error: err.message || 'Internal server error',
        code: err.code || 'INTERNAL_ERROR',
      });
    }
  });

  server.on('upgrade', (req, socket) => {
    const url = parseUrl(req);
    if (url.pathname !== '/ws') {
      socket.write('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }

    if (!isAuthorized(req, url, config.authToken)) {
      socket.write('HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }

    const ws = acceptWebSocketUpgrade(req, socket);
    if (!ws) return;

    clients.add(ws);
    // A phone dropping off Wi-Fi surfaces as ECONNRESET. Without a listener Node
    // rethrows it and takes the whole companion down; 'close' does the cleanup.
    ws.on('error', () => {});
    ws.sendJson({
      type: 'snapshot',
      status: manager.getStatus(),
      logs: manager.getLogs({ limit: 200 }),
      players: players.getState(),
      backups: backups.getState(),
    });

    ws.on('message', (raw) => {
      handleWsMessage(ws, raw, manager);
    });

    ws.on('close', () => {
      clients.delete(ws);
    });
  });

  server.on('close', () => {
    manager.off('log', onLog);
    manager.off('status', onStatus);
    players.off('change', onPlayers);
    backups.off('change', onBackups);
    for (const ws of clients) {
      ws.close(1001, 'Server shutting down');
    }
    clients.clear();
  });

  return server;
}

async function handleHttpRequest(req, res, { config, manager, players, backups }) {
  setCorsHeaders(res);

  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  const url = parseUrl(req);
  const { pathname } = url;

  if (req.method === 'GET' && pathname === '/api/health') {
    sendJson(res, 200, {
      ok: true,
      service: 'mcm-host-companion',
      version: '0.2.0',
    });
    return;
  }

  if (!isAuthorized(req, url, config.authToken)) {
    sendJson(res, 401, {
      error: 'Unauthorized: invalid or missing bearer token.',
      code: 'UNAUTHORIZED',
    });
    return;
  }

  if (req.method === 'GET' && pathname === '/api/status') {
    sendJson(res, 200, manager.getStatus());
    return;
  }

  if (req.method === 'GET' && pathname === '/api/logs') {
    const sinceId = Number(url.searchParams.get('sinceId') || 0);
    const limitParam = url.searchParams.get('limit');
    const limit = limitParam ? Number(limitParam) : undefined;
    sendJson(res, 200, {
      logs: manager.getLogs({
        sinceId: Number.isFinite(sinceId) ? sinceId : 0,
        limit: Number.isInteger(limit) && limit > 0 ? limit : undefined,
      }),
    });
    return;
  }

  if (req.method === 'POST' && pathname === '/api/server/start') {
    const status = await manager.start();
    sendJson(res, 200, status);
    return;
  }

  if (req.method === 'POST' && pathname === '/api/server/stop') {
    const body = await readJsonBody(req);
    const status = await manager.stop({ force: Boolean(body.force) });
    sendJson(res, 200, status);
    return;
  }

  if (req.method === 'POST' && pathname === '/api/server/restart') {
    const body = await readJsonBody(req);
    const { delaySeconds = 0, backup = false } = body;
    // These take longer than a request should, so only scheduling is awaited.
    const status =
      delaySeconds !== 0 || backup
        ? manager.scheduleRestart({ delaySeconds, backup: Boolean(backup) })
        : await manager.restart({ force: Boolean(body.force) });
    sendJson(res, 200, status);
    return;
  }

  if (req.method === 'POST' && pathname === '/api/server/restart/cancel') {
    sendJson(res, 200, manager.cancelScheduledRestart());
    return;
  }

  if (req.method === 'GET' && pathname === '/api/players') {
    sendJson(res, 200, players.getState());
    return;
  }

  if (pathname === '/api/backups' && (req.method === 'GET' || req.method === 'POST')) {
    sendJson(res, 200, req.method === 'POST' ? backups.start() : backups.getState());
    return;
  }

  if (req.method === 'POST' && pathname === '/api/server/command') {
    const body = await readJsonBody(req);
    const result = manager.sendCommand(body.command);
    sendJson(res, 200, result);
    return;
  }

  sendJson(res, 404, {
    error: `Route not found: ${req.method} ${pathname}`,
    code: 'NOT_FOUND',
  });
}

function handleWsMessage(ws, raw, manager) {
  let msg;
  try {
    msg = JSON.parse(raw);
  } catch {
    ws.sendJson({ type: 'error', code: 'INVALID_JSON', error: 'Invalid JSON payload.' });
    return;
  }

  if (msg.type === 'ping') {
    ws.sendJson({ type: 'pong' });
    return;
  }

  if (msg.type === 'command') {
    try {
      const result = manager.sendCommand(msg.command);
      ws.sendJson({ type: 'command_ack', ...result });
    } catch (err) {
      ws.sendJson({
        type: 'error',
        code: err.code || 'COMMAND_ERROR',
        error: err.message,
      });
    }
    return;
  }

  ws.sendJson({
    type: 'error',
    code: 'UNKNOWN_MESSAGE_TYPE',
    error: `Unsupported WebSocket message type "${msg.type}".`,
  });
}

function broadcast(clients, payload) {
  const serialized = JSON.stringify(payload);
  for (const ws of clients) {
    if (!ws.closed) {
      ws.sendText(serialized);
    }
  }
}

function parseUrl(req) {
  return new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
}

function isAuthorized(req, url, expectedToken) {
  const authHeader = req.headers.authorization;
  let candidate = '';

  if (typeof authHeader === 'string' && authHeader.startsWith('Bearer ')) {
    candidate = authHeader.slice('Bearer '.length).trim();
  } else if (url.searchParams.has('token')) {
    candidate = url.searchParams.get('token') || '';
  }

  if (!candidate || !expectedToken) return false;

  const expectedBuf = Buffer.from(expectedToken, 'utf8');
  const candidateBuf = Buffer.from(candidate, 'utf8');
  if (expectedBuf.length !== candidateBuf.length) return false;

  return crypto.timingSafeEqual(expectedBuf, candidateBuf);
}

function setCorsHeaders(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization');
}

function sendJson(res, statusCode, body) {
  res.writeHead(statusCode, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(body));
}

async function readJsonBody(req) {
  const chunks = [];
  let totalBytes = 0;

  for await (const chunk of req) {
    totalBytes += chunk.length;
    if (totalBytes > MAX_BODY_BYTES) {
      const err = new Error('Request body too large.');
      err.statusCode = 413;
      err.code = 'PAYLOAD_TOO_LARGE';
      throw err;
    }
    chunks.push(chunk);
  }

  if (chunks.length === 0) return {};
  const text = Buffer.concat(chunks).toString('utf8').trim();
  if (!text) return {};

  try {
    return JSON.parse(text);
  } catch {
    const err = new Error('Invalid JSON request body.');
    err.statusCode = 400;
    err.code = 'INVALID_JSON';
    throw err;
  }
}
