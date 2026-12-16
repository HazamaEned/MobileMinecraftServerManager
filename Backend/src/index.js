import os from 'node:os';
import path from 'node:path';
import { createApiServer } from './apiServer.js';
import { BackupManager } from './backupManager.js';
import { initConfigFile, loadConfig } from './config.js';
import { PlayerTracker } from './playerTracker.js';
import { MinecraftServerManager } from './serverManager.js';

function getLanAddresses() {
  const interfaces = os.networkInterfaces();
  const addresses = [];
  for (const entries of Object.values(interfaces)) {
    for (const entry of entries || []) {
      if (entry.family === 'IPv4' && !entry.internal) {
        addresses.push(entry.address);
      }
    }
  }
  return addresses;
}

async function main() {
  const args = process.argv.slice(2);
  const configPath = path.resolve(process.cwd(), 'config.json');

  if (args.includes('--init')) {
    const batIndex = args.indexOf('--bat');
    const serverBatPath = batIndex !== -1 ? args[batIndex + 1] : '';
    const result = initConfigFile({ configPath, serverBatPath });

    if (result.created) {
      console.log(`Created ${result.configPath}`);
      console.log(`Generated authToken: ${result.config.authToken}`);
      console.log('Edit "serverBatPath" in config.json to point to your Minecraft .bat file.');
    } else {
      console.log(`Config already exists at ${result.configPath}`);
    }
    return;
  }

  const config = loadConfig({ configPath });
  const manager = new MinecraftServerManager(config);
  const players = new PlayerTracker(manager);
  const backups = new BackupManager({ config, manager });
  manager.beforeOfflineStart = () => backups.createWhileLocked();
  const apiServer = createApiServer({ config, manager, players, backups });

  await new Promise((resolve, reject) => {
    apiServer.once('error', reject);
    apiServer.listen(config.port, config.host, resolve);
  });

  const lanIps = getLanAddresses();
  console.log(`Minecraft Host Companion listening on http://${config.host}:${config.port}`);
  if (lanIps.length > 0) {
    console.log('Reachable on LAN at:');
    for (const ip of lanIps) {
      console.log(`  http://${ip}:${config.port}`);
    }
  }
  console.log(`Configured .bat script: ${config.serverBatPath}`);

  let shuttingDown = false;
  const handleShutdown = async (signal) => {
    if (shuttingDown) return;
    shuttingDown = true;
    console.log(`\nReceived ${signal}, shutting down...`);
    await manager.shutdown();
    await new Promise((resolve) => apiServer.close(resolve));
    process.exit(0);
  };

  process.on('SIGINT', () => handleShutdown('SIGINT'));
  process.on('SIGTERM', () => handleShutdown('SIGTERM'));
}

main().catch((err) => {
  console.error(err.message || err);
  process.exit(1);
});
