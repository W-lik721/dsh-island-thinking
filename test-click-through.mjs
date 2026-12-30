import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const source = path.dirname(fileURLToPath(import.meta.url));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-ct-'));
const stateDir = path.join(root, 'state');
const cacheDir = path.join(root, 'sessions');
fs.mkdirSync(stateDir, { recursive: true });
fs.mkdirSync(cacheDir, { recursive: true });

const pwsh = 'C:/Program Files/PowerShell/7/pwsh.exe';
const script = path.join(source, 'island', 'DshIsland.ps1');
const env = {
  ...process.env,
  DSH_ISLAND_STATE_DIR: stateDir,
  DSH_ISLAND_CACHE: cacheDir,
  DSH_ISLAND_WORKSPACE_FILE: path.join(root, 'workspace.json'),
  DSH_ISLAND_MARKET_SETTINGS: path.join(root, 'market.json'),
  DSH_ISLAND_MUTEX: 'DshIslandClickThroughTest',
  DSH_ISLAND_DEBUG: '0',
};
delete env.DSH_ISLAND_CONTROL_PORT;

const pollRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-island-ct-poll-'));
const pollState = path.join(pollRoot, 'state');
fs.mkdirSync(pollState, { recursive: true });
const pollEnv = {
  ...env,
  DSH_ISLAND_STATE_DIR: pollState,
  DSH_ISLAND_CACHE: path.join(pollRoot, 'sessions'),
  DSH_ISLAND_WORKSPACE_FILE: path.join(pollRoot, 'workspace.json'),
  DSH_ISLAND_MARKET_SETTINGS: path.join(pollRoot, 'market.json'),
  DSH_ISLAND_MUTEX: 'DshIslandClickThroughPollTest',
};
delete pollEnv.DSH_ISLAND_CONTROL_PORT;

let output = '';
let checks = {};
let exitCode = 1;
try {
  try {
    output = execFileSync(pwsh, ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-ClickThroughSmoke'], {
      encoding: 'utf8', windowsHide: true, timeout: 30000, env,
    });
  } catch (error) {
    output = String(error.stdout || '') + String(error.stderr || '');
    console.error(output || error.message);
    throw error;
  }
  const line = String(output).split(/\r?\n/).find((item) => item.startsWith('CLICK_THROUGH_SMOKE '));
  if (!line) throw new Error('CLICK_THROUGH_SMOKE output missing');
  const result = JSON.parse(line.slice('CLICK_THROUGH_SMOKE '.length));
  const settings = JSON.parse(fs.readFileSync(path.join(stateDir, 'settings.json'), 'utf8'));
  let pollOutput = '';
  try {
    pollOutput = execFileSync(pwsh, ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-ClickThroughPollSmoke'], {
      encoding: 'utf8', windowsHide: true, timeout: 30000, env: pollEnv,
    });
  } catch (error) {
    pollOutput = String(error.stdout || '') + String(error.stderr || '');
    console.error(pollOutput || error.message);
    throw error;
  }
  // 顺序无关性：-ClickThroughSmoke 会把 clickThrough 写成 true，若紧接着在同一个状态目录跑
  // -ClickThroughPollSmoke，旧版本会从「先关一次」开始而全报 false，并把用户的真实开关改掉。
  const orderEnv = { ...env };
  const orderOutput = execFileSync(pwsh, ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, '-ClickThroughPollSmoke'], {
    encoding: 'utf8', windowsHide: true, timeout: 30000, env: orderEnv,
  });
  const orderLine = String(orderOutput).split(/\r?\n/).find((item) => item.startsWith('CLICK_THROUGH_POLL_SMOKE '));
  if (!orderLine) throw new Error('CLICK_THROUGH_POLL_SMOKE (after style smoke) output missing');
  const orderPoll = JSON.parse(orderLine.slice('CLICK_THROUGH_POLL_SMOKE '.length));
  const pollLine = String(pollOutput).split(/\r?\n/).find((item) => item.startsWith('CLICK_THROUGH_POLL_SMOKE '));
  if (!pollLine) throw new Error('CLICK_THROUGH_POLL_SMOKE output missing');
  const poll = JSON.parse(pollLine.slice('CLICK_THROUGH_POLL_SMOKE '.length));
  const pollSettings = JSON.parse(fs.readFileSync(path.join(pollState, 'settings.json'), 'utf8'));
  checks = {
    styleOn: result.on === true,
    styleOff: result.off === true,
    exOnHasBit: (Number(result.exOn) & 0x20) !== 0,
    exOffCleared: (Number(result.exOff) & 0x20) === 0,
    hotkeyRegistered: result.hotkey === true,
    hotkeyName: ['Ctrl+Alt+I', 'Ctrl+Alt+Shift+I', 'Ctrl+Alt+Shift+U'].includes(result.hotkeyName),
    hookToggled: result.hook === true,
    hookStyle: result.hookStyle === true,
    persisted: settings.clickThrough === true,
    noError: !result.error,
    pollOn: poll.on === true,
    pollOff: poll.off === true,
    pollQuick: poll.quick === true,
    pollVk: poll.vk === 0x55,
    pollPersisted: pollSettings.clickThrough === false,
    smokeStateIsolated: /elseif \(\$Smoke -or \$UiSmoke -or \$ClickThroughSmoke -or \$ClickThroughPollSmoke\) \{ Join-Path/.test(fs.readFileSync(script, 'utf8')),
    pollAfterStyleSmoke: orderPoll.on === true && orderPoll.off === true,
  };
  console.log(JSON.stringify({ result, settings, poll, pollSettings, checks, all: Object.values(checks).every(Boolean) }, null, 2));
  exitCode = Object.values(checks).every(Boolean) ? 0 : 1;
} finally {
  fs.rmSync(root, { recursive: true, force: true });
  fs.rmSync(pollRoot, { recursive: true, force: true });
}
process.exitCode = exitCode;
