import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

// abortSession 的分支：空 id / agents 服务可取消 / 空转不可取消 / 无 agents 也无 sessions。
const source = path.dirname(fileURLToPath(import.meta.url));
const code = fs.readFileSync(path.join(source, 'index.js'), 'utf8');
const start = code.indexOf('function resolveService');
const end = code.indexOf('export function apply');
if (start < 0 || end <= start) throw new Error('abort block not found');
const sandbox = { delay: () => Promise.resolve(), console };
vm.createContext(sandbox);
vm.runInContext(code.slice(start, end) + String.fromCharCode(10) + 'this.abortSession = abortSession;', sandbox);
const abortSession = sandbox.abortSession;

const checks = {};
let exitCode = 1;
try {
  await (async () => {
    checks.emptyId = (await abortSession({}, '')).reason === 'no-session-id';

    const calls = [];
    const running = { status: 'running', cancel: (cause, options) => calls.push([cause, options]) };
    const okResult = await abortSession({ agents: { get: () => running } }, 'session-1');
    checks.runningCancelled = okResult.ok === true && okResult.via === 'agent-cancel';
    checks.keepInbox = calls.length === 1 && calls[0][0].kind === 'user' && calls[0][1].keepInbox === true;

    let idleCancel = 0;
    const idle = { status: 'idle', cancel: () => { idleCancel += 1; } };
    const idleResult = await abortSession({ agents: { get: () => idle } }, 'session-1');
    checks.idleNotCancelled = idleResult.reason === 'not-running' && idleCancel === 0;

    checks.missingAgent = (await abortSession({ agents: { get: () => undefined } }, 'session-1')).reason === 'no-agent';
    checks.noService = (await abortSession({ sessions: {} }, 'session-1')).reason === 'no-sessions-service';
  })();
  console.log(JSON.stringify({ checks, all: Object.values(checks).every(Boolean) }, null, 2));
  exitCode = Object.values(checks).every(Boolean) ? 0 : 1;
} finally {
  process.exitCode = exitCode;
}
