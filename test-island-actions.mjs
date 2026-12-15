import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const code = readFileSync(path.join(here, 'island', 'DshIsland.ps1'), 'utf8');
const stopStart = code.indexOf('function Stop-DshGeneration');
const stopEnd = code.indexOf('\nfunction ', stopStart + 10);
const stopBlock = stopStart >= 0 && stopEnd > stopStart ? code.slice(stopStart, stopEnd) : '';
const stopGuard = stopBlock.indexOf('Test-DshStopPoint');
const stopClick = stopBlock.indexOf('[W32]::Click');
const checks = {
  stopPointCheckExists: code.includes('function Test-DshStopPoint'),
  oldPauseProbeGone: !code.includes('Test-DshPaused') && !code.includes('pausedProbe'),
  genericContinueMatchGone: !code.includes("Find-DshButtonByNames $h @('继续', '恢复', 'resume', 'Resume', 'Continue')"),
  stopValidatedBeforeClick: stopGuard >= 0 && stopClick > stopGuard,
  stopRefusesUnverified: stopBlock.includes('未找到可验证的停止按钮'),
  statusFlashExists: code.includes('function Set-IslandStatus') && code.includes('Set-IslandStatus (Stop-DshGeneration)'),
  headerUsesFlash: code.includes('$script:flashText') && code.includes('$script:flashUntil'),
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
