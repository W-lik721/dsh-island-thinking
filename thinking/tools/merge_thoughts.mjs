// 把模型翻译好的中文一句话并进 thoughts.json（按会话分区）。
// 用法：node tools/merge_thoughts.mjs [sessionId]
//   sessionId 省略时取 tools/pending.json 里记录的会话；都没有就报错，不会瞎猜。
// 元素形如 {"turn":15,"step":3,"zh":"…"}（放在 tools/summaries.json）。
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';

const here = dirname(fileURLToPath(import.meta.url));
const thoughtsPath = resolve(here, '../thoughts.json');
const summariesPath = resolve(here, 'summaries.json');
const pendingPath = resolve(here, 'pending.json');

let sessionId = process.argv[2] || '';
if (!sessionId && existsSync(pendingPath)) {
  try {
    const pending = JSON.parse(readFileSync(pendingPath, 'utf8'));
    if (typeof pending.session === 'string') sessionId = pending.session;
  } catch {}
}
if (!sessionId) {
  console.error('需要会话 id：先跑 collect_pending.mjs，或把 id 作为第二个参数传进来');
  process.exit(2);
}

const incoming = JSON.parse(readFileSync(summariesPath, 'utf8'));
const list = Array.isArray(incoming) ? incoming : Array.isArray(incoming.items) ? incoming.items : [];

let parsedFile = {};
if (existsSync(thoughtsPath)) {
  try { parsedFile = JSON.parse(readFileSync(thoughtsPath, 'utf8')) || {}; } catch {}
}
const sessions = parsedFile && typeof parsedFile.sessions === 'object' && parsedFile.sessions !== null
  ? { ...parsedFile.sessions }
  : {};
let notes = { ...(sessions[sessionId] || {}) };

// 老格式（只有顶层 notes）迁进本会话分区：分不清是谁的，就归给当前这次使用
if (Object.keys(notes).length === 0 && parsedFile && typeof parsedFile.notes === 'object' && parsedFile.notes !== null) {
  notes = { ...parsedFile.notes };
}

let added = 0;
let replaced = 0;
for (const item of list) {
  const turn = Number(item.turn);
  const step = Number(item.step);
  const zh = typeof item.zh === 'string' ? item.zh.replace(/\s+/g, ' ').trim() : '';
  if (!Number.isSafeInteger(turn) || !Number.isSafeInteger(step) || zh === '') continue;
  const key = turn + ':' + step;
  if (notes[key] !== undefined) replaced += 1;
  else added += 1;
  notes[key] = zh.slice(0, 200);
}

const MAX_NOTES = 200;

const sorted = {};
for (const key of Object.keys(notes).sort((a, b) => {
  const [ta, sa] = a.split(':').map(Number);
  const [tb, sb] = b.split(':').map(Number);
  return ta === tb ? sa - sb : ta - tb;
})) sorted[key] = notes[key];

sessions[sessionId] = sorted;

// 只保留最近 200 条，避免 thoughts.json 无限膨胀
const keys = Object.keys(sorted);
let pruned = 0;
if (keys.length > MAX_NOTES) {
  const keep = {};
  for (const key of keys.slice(keys.length - MAX_NOTES)) keep[key] = sorted[key];
  pruned = keys.length - MAX_NOTES;
  sessions[sessionId] = keep;
  console.log('pruned ' + pruned + ' old entries for ' + sessionId);
}
writeFileSync(thoughtsPath, JSON.stringify({ v: 2, generatedAt: new Date().toISOString(), sessions }, null, 2));
console.log('session ' + sessionId + ', added ' + added + ', replaced ' + replaced + ', total ' + Object.keys(sorted).length + ' -> ' + thoughtsPath);
