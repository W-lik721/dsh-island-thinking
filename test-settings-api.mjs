import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { fileURLToPath, pathToFileURL } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-api-'));
const stateDir = path.join(root, 'DshIsland');
fs.mkdirSync(stateDir, { recursive: true });
const settingsFile = path.join(stateDir, 'settings.json');
fs.writeFileSync(settingsFile, JSON.stringify({ enabled: false, backgroundOnly: true, transparent: true, clickThrough: false }, null, 2));

const getFreePort = () => new Promise((resolve, reject) => {
  const probe = net.createServer();
  probe.once('error', reject);
  probe.listen(0, '127.0.0.1', () => {
    const port = probe.address().port;
    probe.close(() => resolve(port));
  });
});
const port = await getFreePort();
process.env.APPDATA = root;
process.env.USERPROFILE = root;
process.env.DSH_ISLAND_TEST_MODE = '1';
process.env.DSH_ISLAND_CONTROL_PORT = String(port);

const checks = {};
let exitCode = 1;
try {
  const mod = await import(pathToFileURL(path.join(source, 'index.js')).href);
  mod.apply({ effect() {} });
  const server = globalThis.__dshIslandControlServer;
  if (!server) throw new Error('control server missing');
  await new Promise((resolve, reject) => {
    if (server.listening) return resolve();
    const timer = setTimeout(() => reject(new Error('control server listen timeout')), 5000);
    server.once('listening', () => { clearTimeout(timer); resolve(); });
    server.once('error', reject);
  });
  const base = 'http://127.0.0.1:' + port;
  const getState = async () => (await fetch(base + '/state')).json();
  const post = async (patch, fast = false) => {
    const url = base + '/settings' + (fast ? '?fast=1' : '');
    const response = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(patch) });
    return { status: response.status, body: await response.json() };
  };
  const initial = await getState();
  checks.initialFalse = initial.settings.clickThrough === false;
  checks.initialEnabledFalse = initial.settings.enabled === false;
  checks.initialBackground = initial.settings.backgroundOnly === true;
  checks.initialTransparent = initial.settings.transparent === true;
  const fast = await post({ clickThrough: true }, true);
  checks.fastStatus = fast.status === 200;
  checks.fastSettings = fast.body.settings.clickThrough === true;
  checks.fastNoRunning = !Object.prototype.hasOwnProperty.call(fast.body, 'running');
  checks.fastPersisted = JSON.parse(fs.readFileSync(settingsFile, 'utf8')).clickThrough === true;
  const enable = await post({ clickThrough: true });
  checks.postStatus = enable.status === 200;
  checks.postTrue = enable.body.settings.clickThrough === true;
  checks.persistedTrue = JSON.parse(fs.readFileSync(settingsFile, 'utf8')).clickThrough === true;
  checks.stateTrue = (await getState()).settings.clickThrough === true;
  checks.mergeEnabled = enable.body.settings.enabled === false;
  checks.mergeBackground = enable.body.settings.backgroundOnly === true;
  checks.mergeTransparent = enable.body.settings.transparent === true;
  const disable = await post({ clickThrough: false });
  checks.postFalse = disable.body.settings.clickThrough === false;
  checks.persistedFalse = JSON.parse(fs.readFileSync(settingsFile, 'utf8')).clickThrough === false;
  checks.stateFalse = (await getState()).settings.clickThrough === false;
  checks.disableKeepsEnabled = disable.body.settings.enabled === false;
  checks.disableKeepsBackground = disable.body.settings.backgroundOnly === true;
  console.log(JSON.stringify({ checks, all: Object.values(checks).every(Boolean) }, null, 2));
  exitCode = Object.values(checks).every(Boolean) ? 0 : 1;
} finally {
  try { if (typeof globalThis.__dshIslandControlCleanup === 'function') await globalThis.__dshIslandControlCleanup(); } catch {}
  fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
}
process.exitCode = exitCode;
