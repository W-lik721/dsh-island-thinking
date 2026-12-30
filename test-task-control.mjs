import assert from 'node:assert/strict';
import { taskControl } from './index.js';

// commands.execute() 的真实返回是这个壳子：{ commandId, result: { kind, text } }。
// 早先的桩直接返回 { kind, text }，于是「读 out.kind 拿不到东西」这个 bug 被桩掩盖了 —— 桩必须仿真形。
const ok = text => ({ commandId: 'c1', result: { kind: 'success', text } });
const err = text => ({ commandId: 'c2', result: { kind: 'error', text } });

const agent = { status: 'idle' };
const calls = [];
function ctxWith({ agents = { get: () => agent }, commands } = {}) {
  return {
    get: key => (key === 'agents' ? agents : key === 'commands' ? (commands ?? { execute: async (a, line) => { calls.push(line); return ok('已暂停（rev 3）。'); } }) : undefined),
  };
}
const results = {};
const run = async (name, fn) => { try { results[name] = await fn(); } catch (error) { results[name] = 'THREW: ' + error.message; } };

await run('emptySessionId', () => taskControl(ctxWith(), { op: 'pause' }));
await run('badOp', () => taskControl(ctxWith(), { sessionId: 's1', op: 'drop' }));
await run('noAgentsService', () => taskControl({ get: () => undefined }, { sessionId: 's1', op: 'pause' }));
await run('noCommandsService', () => taskControl({ get: key => (key === 'agents' ? { get: () => agent } : undefined) }, { sessionId: 's1', op: 'pause' }));
await run('missingAgent', () => taskControl({ get: key => (key === 'agents' ? { get: () => null } : { execute: async () => ok('') }) }, { sessionId: 's1', op: 'pause' }));
await run('pause', () => taskControl(ctxWith(), { sessionId: 's1', op: 'pause' }));
await run('resumeNoRev', () => taskControl(ctxWith(), { sessionId: 's1', op: 'resume' }));
await run('resume', () => taskControl(ctxWith(), { sessionId: 's1', op: 'resume', rev: 7 }));
await run('rejected', () => taskControl(ctxWith({ commands: { execute: async () => err('任务已变化') } }), { sessionId: 's1', op: 'resume', rev: 7 }));
await run('unresolved', () => taskControl(ctxWith({ commands: { execute: async () => undefined } }), { sessionId: 's1', op: 'pause' }));
await run('throws', () => taskControl(ctxWith({ commands: { execute: async () => { throw new Error('boom'); } } }), { sessionId: 's1', op: 'pause' }));

const checks = {
  emptySessionId: results.emptySessionId.reason === 'no-session-id',
  badOp: results.badOp.reason === 'bad-op',
  noAgentsService: results.noAgentsService.reason === 'no-agents-service',
  noCommandsService: results.noCommandsService.reason === 'no-commands-service',
  missingAgent: results.missingAgent.reason === 'no-agent',
  // 与面板同一条命令行：/deep-ptc-task-control + JSON（via 只能是 panel/tui）。
  pauseLine: calls[0] === '/deep-ptc-task-control {"op":"pause","sessionId":"s1","via":"panel"}',
  pauseOk: results.pause.ok === true && results.pause.text.includes('rev 3'),
  resumeNoRev: results.resumeNoRev.reason === 'no-rev',
  resumeLine: calls[1] === '/deep-ptc-task-control {"op":"resume","sessionId":"s1","via":"panel","rev":7}',
  // 关键回归：处理器报错必须变成 ok:false，否则按钮会把 stale 说成「已暂停」。
  rejected: results.rejected.ok === false && results.rejected.reason === 'rejected' && results.rejected.text === '任务已变化',
  unresolved: results.unresolved.ok === false && results.unresolved.reason === 'no-command',
  throws: results.throws.ok === false && results.throws.reason === 'boom',
};
checks.all = Object.entries(checks).every(([k, v]) => k === 'all' || v === true);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);