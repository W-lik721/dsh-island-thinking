import assert from 'node:assert/strict';
import { cardAction, flushCardCheckpoint } from './index.js';

// 宿主 commands.execute() 返回壳子 { commandId, result: { kind, text } }，桩必须仿真形。
const ok = text => ({ commandId: 'c1', result: { kind: 'success', text } });
const err = text => ({ commandId: 'c2', result: { kind: 'error', text } });

const agent = { status: 'idle', session: { id: 'session-s1' } };
const calls = [];
function ctxWith({ agents = { get: () => agent }, commands } = {}) {
  return {
    get: key => (key === 'agents' ? agents : key === 'commands' ? (commands ?? { execute: async (a, line) => { calls.push(line); return ok('Answer sent to the model. / 已把回答发给模型。'); } }) : undefined),
  };
}
const results = {};
const run = async (name, fn) => { try { results[name] = await fn(); } catch (error) { results[name] = 'THREW: ' + error.message; } };

await run('emptySessionId', () => cardAction(ctxWith(), { id: 'q', rev: 1, action: 'answer', answers: {} }));
await run('noCardId', () => cardAction(ctxWith(), { sessionId: 's1', rev: 1, action: 'answer', answers: {} }));
await run('badRev', () => cardAction(ctxWith(), { sessionId: 's1', id: 'q', rev: 1.5, action: 'answer', answers: {} }));
await run('badAction', () => cardAction(ctxWith(), { sessionId: 's1', id: 'q', rev: 1, action: 'dismiss' }));
await run('actNoKey', () => cardAction(ctxWith(), { sessionId: 's1', id: 'q', rev: 1, action: 'act' }));
await run('noAgentsService', () => cardAction({ get: () => undefined }, { sessionId: 's1', id: 'q', rev: 1, action: 'answer', answers: {} }));
await run('noCommandsService', () => cardAction({ get: key => (key === 'agents' ? { get: () => agent } : undefined) }, { sessionId: 's1', id: 'q', rev: 1, action: 'answer', answers: {} }));
await run('missingAgent', () => cardAction({ get: key => (key === 'agents' ? { get: () => null } : { execute: async () => ok('') }) }, { sessionId: 's1', id: 'q', rev: 1, action: 'answer', answers: {} }));
await run('answer', () => cardAction(ctxWith(), { sessionId: 's1', id: 'qcard', rev: 3, action: 'answer', answers: { pick: 'a' } }));
await run('act', () => cardAction(ctxWith(), { sessionId: 's1', id: 'c1', rev: 2, action: 'act', key: 'skip' }));
await run('rejected', () => cardAction(ctxWith({ commands: { execute: async () => err('Card action in progress.') } }), { sessionId: 's1', id: 'qcard', rev: 3, action: 'answer', answers: { pick: 'a' } }));
await run('unresolved', () => cardAction(ctxWith({ commands: { execute: async () => undefined } }), { sessionId: 's1', id: 'qcard', rev: 3, action: 'answer', answers: { pick: 'a' } }));
await run('throws', () => cardAction(ctxWith({ commands: { execute: async () => { throw new Error('boom'); } } }), { sessionId: 's1', id: 'qcard', rev: 3, action: 'answer', answers: { pick: 'a' } }));

// 等待卡事件立刻 checkpoint：岛靠文件 mtime 感知卡片出现/消失，不能等宿主 5s 节流。
const writes = [];
const fakeSession = { id: 'session-s1' };
const flushCtx = { get: key => (key === 'sessionProjectionCache' ? { write: s => { writes.push(s); } } : undefined) };
const flushOther = flushCardCheckpoint(flushCtx, fakeSession, { type: 'assistant/delta' });
const flushCard = flushCardCheckpoint(flushCtx, fakeSession, { type: 'plugin:dsh-deep-ptc-mode/cards' });
const flushProposal = flushCardCheckpoint(flushCtx, fakeSession, { type: 'plugin:dsh-deep-ptc-mode/project-proposal' });
const flushNoCache = flushCardCheckpoint({ get: () => undefined }, fakeSession, { type: 'plugin:dsh-deep-ptc-mode/cards' });
await new Promise(resolve => setImmediate(resolve));

const answerLine = calls[0] || '';
const actLine = calls[1] || '';
const payloadOf = line => JSON.parse(line.slice(line.indexOf(' ') + 1));
const answerPayload = payloadOf(answerLine);
const actPayload = payloadOf(actLine);
const checks = {
  emptySessionId: results.emptySessionId.reason === 'no-session-id',
  noCardId: results.noCardId.reason === 'no-card-id',
  badRev: results.badRev.reason === 'no-rev',
  badAction: results.badAction.reason === 'bad-action',
  actNoKey: results.actNoKey.reason === 'no-key',
  noAgentsService: results.noAgentsService.reason === 'no-agents-service',
  noCommandsService: results.noCommandsService.reason === 'no-commands-service',
  missingAgent: results.missingAgent.reason === 'no-agent',
  // 与宿主同一入口，via 固定 island，且不能带 sessionId（裸 uuid 会被判成另一条会话）。
  answerCommand: answerLine.startsWith('/deep-ptc-card-act '),
  answerPayload: answerPayload.id === 'qcard' && answerPayload.rev === 3 && answerPayload.action === 'answer' && answerPayload.via === 'island' && answerPayload.answers.pick === 'a' && !('sessionId' in answerPayload),
  answerOk: results.answer.ok === true && results.answer.text.includes('已把回答发给模型'),
  actPayload: actPayload.id === 'c1' && actPayload.rev === 2 && actPayload.action === 'act' && actPayload.via === 'island' && actPayload.key === 'skip' && !('answers' in actPayload),
  rejected: results.rejected.ok === false && results.rejected.reason === 'rejected' && results.rejected.text === 'Card action in progress.',
  unresolved: results.unresolved.ok === false && results.unresolved.reason === 'no-command',
  throws: results.throws.ok === false && results.throws.reason === 'boom',
  flushIgnoresOtherEvents: flushOther === false,
  flushCardEvent: flushCard === true && writes.length === 2 && writes.every(s => s === fakeSession),
  flushProposalEvent: flushProposal === true,
  flushWithoutCache: flushNoCache === false,
};
checks.all = Object.entries(checks).every(([k, v]) => k === 'all' || v === true);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);