import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-settings-'));
const code = fs.readFileSync(path.join(source, 'index.js'), 'utf8');
const defaultsStart = code.indexOf('const DEFAULTS =');
const defaultsEnd = code.indexOf(String.fromCharCode(10), defaultsStart);
const settingsStart = code.indexOf('function normalizeSettings');
const settingsEnd = code.indexOf('function buildPidScript');
if (defaultsStart < 0 || defaultsEnd < 0 || settingsStart < 0 || settingsEnd <= settingsStart) throw new Error('settings block not found');
const defaultsLine = code.slice(defaultsStart, defaultsEnd);
const settingsBlock = code.slice(settingsStart, settingsEnd);
const stateDir = path.join(root, 'DshIsland');
const settingsFile = path.join(stateDir, 'settings.json');
const NL = String.fromCharCode(10);
const header = 'const STATE_DIR = ' + JSON.stringify(stateDir) + ';' + NL + 'const SETTINGS_FILE = ' + JSON.stringify(settingsFile) + ';' + NL;
const snippet = header + defaultsLine + NL + settingsBlock + NL + 'this.settingsApi = { DEFAULTS, readSettings, writeSettings, ensureSettings, SETTINGS_FILE };';
const sandbox = { fs, path, process: { env: { APPDATA: root, USERPROFILE: root } }, console };
vm.runInNewContext(snippet, sandbox);
const api = sandbox.settingsApi;
const checks = {};
let exitCode = 1;
try {
  checks.defaultFalse = api.DEFAULTS.clickThrough === false;
  checks.missingFileFalse = api.readSettings().clickThrough === false;
  api.writeSettings({ ...api.readSettings(), clickThrough: true });
  checks.persistedTrue = JSON.parse(fs.readFileSync(api.SETTINGS_FILE, 'utf8')).clickThrough === true;
  checks.readTrue = api.readSettings().clickThrough === true;
  // 类型写错只保住当前值，不能把别的键（或自己）打回 defaults —— BUG-2 的回归点。
  api.writeSettings({ ...api.readSettings(), transparent: false });
  api.writeSettings({ ...api.readSettings(), clickThrough: 'yes' });
  checks.invalidKeepsCurrent = api.readSettings().clickThrough === true;
  checks.siblingKept = api.readSettings().transparent === false;
  // 文件里缺的键仍然落回 defaults。
  fs.writeFileSync(api.SETTINGS_FILE, JSON.stringify({ clickThrough: true }));
  const partial = api.readSettings();
  checks.partialFileDefaults = partial.clickThrough === true && partial.transparent === api.DEFAULTS.transparent;
  api.writeSettings({ ...api.readSettings(), clickThrough: false });
  checks.readFalse = api.readSettings().clickThrough === false;
  console.log(JSON.stringify({ checks, all: Object.values(checks).every(Boolean) }, null, 2));
  exitCode = Object.values(checks).every(Boolean) ? 0 : 1;
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
process.exitCode = exitCode;
