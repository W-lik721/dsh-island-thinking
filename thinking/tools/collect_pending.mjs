// 从会话日志里挑出还没有中文摘要的思考段落，写成 pending.json 交给模型离线翻译。
// 中文按会话分区（thoughts.json 的 sessions[<sessionId>]），避免两个会话的同号步骤互相串味。
// 用法：node tools/collect_pending.mjs <session.v4.jsonl.zstd> [limit]
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { zstdDecompressSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { dirname, resolve, basename } from 'node:path';
import { fold, initState } from '../lib/projection.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const logPath = process.argv[2];
const limit = Number(process.argv[3] || 40);
if (!logPath) {
  console.error('usage: node tools/collect_pending.mjs <session.v4.jsonl.zstd> [limit]');
  process.exit(2);
}

// 会话 id 就是日志所在目录名本身（形如 session-<uuid>），和宿主 header.id 逐字一致 —— 不要剥掉前缀
const sessionId = basename(dirname(resolve(logPath)));

const MAGIC = Buffer.from([0x28, 0xb5, 0x2f, 0xfd]);
const raw = readFileSync(logPath);
const offsets = [];
for (let i = 0; i < raw.length - 3; i += 1) {
  if (raw[i] === 0x28 && raw[i + 1] === 0xb5 && raw[i + 2] === 0x2f && raw[i + 3] === 0xfd) offsets.push(i);
}

let state = initState({ id: sessionId });
let events = 0;
for (let i = 0; i < offsets.length; i += 1) {
  const end = i + 1 < offsets.length ? offsets[i + 1] : raw.length;
  let text;
  try {
    text = zstdDecompressSync(raw.subarray(offsets[i], end)).toString('utf8');
  } catch {
    continue;
  }
  for (const line of text.split('\n')) {
    const trimmed = line.trim();
    if (trimmed === '') continue;
    let event;
    try { event = JSON.parse(trimmed); } catch { continue; }
    events += 1;
    state = fold(state, event);
  }
}

const thoughtsPath = resolve(here, '../thoughts.json');
let notes = {};
if (existsSync(thoughtsPath)) {
  try {
    const parsed = JSON.parse(readFileSync(thoughtsPath, 'utf8'));
    const sessions = parsed && typeof parsed.sessions === 'object' && parsed.sessions !== null ? parsed.sessions : null;
    if (sessions && sessions[sessionId]) notes = sessions[sessionId];
    else if (!sessions && parsed && typeof parsed.notes === 'object' && parsed.notes !== null) notes = parsed.notes;
  } catch {}
}

const pending = [];
for (const row of state.steps) {
  if (notes[row.turn + ':' + row.step]) continue;
  pending.push({
    key: row.turn + ':' + row.step,
    turn: row.turn,
    step: row.step,
    at: row.at,
    chars: row.chars,
    text: row.text.slice(0, 1200),
  });
}

const picked = pending.slice(-limit);
const out = { session: sessionId, generatedFrom: logPath, events, steps: state.steps.length, covered: state.steps.length - pending.length, pending: pending.length, items: picked };
const outPath = resolve(here, 'pending.json');
writeFileSync(outPath, JSON.stringify(out, null, 2));
console.log('session ' + sessionId + ', events ' + events + ', steps ' + state.steps.length + ', covered ' + out.covered + ', pending ' + pending.length + ' -> ' + outPath);
