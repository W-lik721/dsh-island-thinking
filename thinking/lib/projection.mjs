// thinking-view: 把会话事件折叠成"思考旁白 + 思考原文"两类数据。
// 旁白：tool/call 事件（工具名 + 参数里的人话字段）→ 一句"正在做什么"；tool/result 报错时补一句。
// 原文：assistant/message 的 data.message.content 中 { type: 'reasoning', text }，只在步末整段到达。
// 每步的中文一句话由助手（模型）写入 ../thoughts.json，本模块只读、不调模型。

import { readFileSync, statSync } from 'node:fs';

// thoughts.json：每步思考的中文一句话摘要，由助手（模型）离线生成、本模块只读。
// 形状 { v: 2, generatedAt, sessions: { "<sessionId>": { "turn:step": "中文一句话" } } }
// 老形状（v: 1，只有顶层 notes、不分会话）只在文件里还没有任何会话分区时兜底使用。
const THOUGHTS_URL = new URL('../thoughts.json', import.meta.url);
const EMPTY_THOUGHTS = { sessions: {}, legacy: {}, generatedAt: null };
let thoughtCache = { key: '', value: EMPTY_THOUGHTS };
// statSync 本身很便宜，但面板一次渲染会调好多次 viewOf：同一个 200ms 窗口里只 stat 一次。
// 文件真变了最多晚 200ms 生效，补摘要是一分钟级操作，无感。
const THOUGHT_STAT_WINDOW = 200;
let thoughtStat = { at: -Infinity, key: '', value: EMPTY_THOUGHTS };

function parseNoteMap(source) {
  const notes = {};
  if (!isRecord(source)) return notes;
  for (const key of Object.keys(source)) {
    const value = source[key];
    if (typeof value !== 'string') continue;
    const text = value.replace(/\s+/g, ' ').trim();
    if (text === '' || !/^\d+:\d+$/.test(key)) continue;
    notes[key] = text.slice(0, 200);
  }
  return notes;
}

function loadThoughts() {
  const now = Date.now();
  if (thoughtStat.key !== '' && now - thoughtStat.at < THOUGHT_STAT_WINDOW) return thoughtStat.value;
  let stamp = '';
  try {
    const stat = statSync(THOUGHTS_URL);
    stamp = String(stat.mtimeMs) + ':' + String(stat.size);
  } catch {
    thoughtStat = { at: now, key: 'missing', value: EMPTY_THOUGHTS };
    return EMPTY_THOUGHTS;
  }
  if (stamp === thoughtCache.key) {
    thoughtStat = { at: now, key: stamp, value: thoughtCache.value };
    return thoughtCache.value;
  }
  try {
    const parsed = JSON.parse(readFileSync(THOUGHTS_URL, 'utf8'));
    const sessions = {};
    if (isRecord(parsed?.sessions)) {
      for (const sid of Object.keys(parsed.sessions)) {
        const notes = parseNoteMap(parsed.sessions[sid]);
        if (Object.keys(notes).length > 0) sessions[sid] = notes;
      }
    }
    thoughtCache = {
      key: stamp,
      value: {
        sessions,
        legacy: parseNoteMap(parsed?.notes),
        generatedAt: typeof parsed?.generatedAt === 'string' ? parsed.generatedAt : null,
      },
    };
    thoughtStat = { at: now, key: stamp, value: thoughtCache.value };
    return thoughtCache.value;
  } catch {
    thoughtStat = { at: now, key: 'bad', value: EMPTY_THOUGHTS };
    return EMPTY_THOUGHTS;
  }
}

// 只取本会话那一份：两个会话并存时 turn/step 会撞号，混着读就会显示别人的中文。
// 文件里还没迁移出会话分区（只有顶层 notes）时才退回 legacy。
function notesForSession(thoughts, sid) {
  if (typeof sid === 'string' && thoughts.sessions[sid] !== undefined) return thoughts.sessions[sid];
  return Object.keys(thoughts.sessions).length === 0 ? thoughts.legacy : {};
}

export const KEY = 'thinkingLog';
export const stateVersion = 5;

const MAX_STORE_CHARS = 800; // 每段原文在会话状态里保留的字数上限（前端只拿 MAX_WIRE_CHARS=700，多存无益）
const MAX_FULL_STEPS = 30; // 只有最近这些段在状态里保留 text（=下发给前端的段数）；更早的只留元数据
const MAX_WIRE_CHARS = 700; // 每段原文发给前端的字数上限
const MAX_WIRE_STEPS = 30; // 前端最多拿多少段原文
const MAX_STEPS = 1200; // 状态里最多保留多少段（真实长会话已 302 步，160 会丢掉早期轮次）
const MAX_LINES = 80; // 状态里最多保留多少条旁白（前端只拿 40 条）
const MAX_WIRE_LINES = 40; // 前端最多拿多少条旁白（时间轴按轮分组后要多给一些）
const MAX_HINT = 42; // 旁白里"对象"部分的字数上限

const isRecord = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const asInt = (value, fallback) => (Number.isSafeInteger(value) ? value : fallback);

export function initState(header) {
  // sid 决定读 thoughts.json 的哪一份中文摘要：两个会话的 turn/step 会撞号，必须分开存
  return {
    v: 5,
    sid: typeof header?.id === 'string' ? header.id : null,
    steps: [],
    lines: [],
    turnStartedAt: null,
    turnCursor: 0, // 第几轮：旁白与原文都按它分组
    turnWork: false, // 本轮有没有真正干活的动作（后台记账轮为 false）
    lastTurnEndAt: null,
  };
}

// —— 旁白生成：只用事件里已有字段，不做任何模型调用 ——

const VERB = {
  run_code: '正在跑代码',
  pwsh: '正在执行命令',
  bash: '正在执行命令',
  shell: '正在执行命令',
  read: '正在读文件',
  write: '正在写文件',
  edit: '正在改文件',
  glob: '正在找文件',
  grep: '正在搜索内容',
  web_search: '正在上网找资料',
  web_fetch: '正在打开网页',
  research: '正在多方查证',
  domain_search: '正在查专业库',
  cache_search: '正在翻已抓过的页面',
  task_brief: '正在调整任务卡',
  todo_write: '正在更新步骤清单',
  ask_user: '正在等你做决定',
  ui_card: '正在发卡片',
  project_cards: '正在改项目设定',
  subagent: '正在派一个子代理',
  subagent_fork: '正在派一个子代理',
  send_message: '正在给子代理传话',
  list_agents: '正在看有哪些子代理',
  job_output: '正在看后台任务',
  job_list: '正在看后台任务',
  job_kill: '正在终止后台任务',
  compress: '正在把上下文折叠成摘要',
  decompress: '正在展开压缩内容',
  search_context: '正在翻已压缩的上下文',
  acp_cache: '正在查缓存账本',
  acp_status: '正在看上下文用量',
  present: '正在整理交付文件',
  create_goal: '正在登记长期目标',
  deep_sleep: '正在安排无人值守',
  schedule_create: '正在登记定时任务',
  douyin_search: '正在刷抖音搜索',
  douyin_hot: '正在看抖音热榜',
  claw_searxng: '正在用 searxng 搜索',
  skill: '正在加载技能说明',
  deep_ptc_tools: '正在查有哪些工具',
  mnemon_subagent_result: '正在收子代理结果',
  list_subagent_models: '正在看可用模型',
  load_workspace_dependencies: '正在取运行环境路径',
  plugin_manager: '正在管理插件',
  task: '正在整理任务卡',
  update_goal: '正在更新长期目标',
  get_goal: '正在看长期目标',
  deep_group: '正在和协作代理对接',
  list_mcp_resources: '正在看 MCP 资源',
  read_mcp_resource: '正在读 MCP 资源',
  schedule_list: '正在看定时任务',
  schedule_view: '正在看定时任务',
  schedule_edit: '正在改定时任务',
  mnemon_recall: '正在回忆以前的事',
  mnemon_remember: '正在记下要点',
  mnemon_status: '正在检查记忆服务',
  mnemon_document_create: '正在写项目文档',
  mnemon_document_manage: '正在改项目文档',
  mnemon_document_search: '正在翻项目文档',
  mnemon_memory_bodies: '正在看记忆分区',
  douyin_comments: '正在读抖音评论',
  douyin_config: '正在改抖音插件设置',
  douyin_duty: '正在看抖音自动刷状态',
  douyin_login_start: '正在登录抖音',
  douyin_login_poll: '正在等抖音登录',
  douyin_messages: '正在看抖音私信',
  douyin_note: '正在看抖音图文',
  douyin_notes: '正在看抖音通知',
  douyin_react: '正在点赞抖音',
  douyin_scroll: '正在刷抖音推荐',
  douyin_status: '正在自检抖音插件',
  douyin_setup: '正在装抖音运行环境',
  douyin_transcribe: '正在转写抖音视频',
  douyin_video: '正在看抖音视频',
};

// 参数里哪些字段是"人话对象"：按优先级取第一个非空
const HINT_KEYS = ['description', 'query', 'pattern', 'url', 'file_path', 'path', 'target', 'card', 'name', 'text', 'message', 'title', 'command'];
// 不认识的工具只能从这些语言中立的字段取对象（路径、查询词、目标名），
// description / name / text 之类很可能是英文文案，贴出来对中文用户没意义。
const HINT_KEYS_UNKNOWN = ['query', 'pattern', 'url', 'file_path', 'path', 'target', 'card'];

function basename(p) {
  const value = String(p || '');
  const parts = value.split(/[\\/]+/).filter(Boolean);
  return parts.length === 0 ? value : parts[parts.length - 1];
}

function shorten(value, max) {
  const text = String(value === null || value === undefined ? '' : value)
    .replace(/\s+/g, ' ')
    .trim();
  if (text.length <= max) return text;
  return text.slice(0, max - 1) + '…';
}

function hintOf(name, args, keys = HINT_KEYS) {
  if (name === 'run_code') {
    // run_code 是 PTC 模式的唯一顶层工具，内层真正干的活由 tool/ptc-dispatch 说
    return '';
  }
  if (name === 'pwsh' || name === 'bash' || name === 'shell') {
    // 命令的 description 常是英文，直接贴出来对中文用户没意义：
    // 有中文就用，没有就从命令里挑一个文件名当落点
    const desc = typeof args.description === 'string' ? args.description.trim() : '';
    if (desc !== '' && /[\u4e00-\u9fff]/.test(desc)) return shorten(desc, MAX_HINT);
    const command = typeof args.command === 'string' ? args.command : '';
    const hit = command.match(/[\w.-]+\.(?:m?js|cjs|json|md|txt|yml|yaml|ps1|py)\b/);
    return hit === null ? '' : hit[0];
  }
  for (const key of keys) {
    const value = args[key];
    if (typeof value === 'string' && value.trim() !== '') {
      if (key === 'url') {
        try { return shorten(new URL(value).host + new URL(value).pathname, MAX_HINT); } catch { return shorten(value, MAX_HINT); }
      }
      if (key === 'file_path' || key === 'path') return shorten(basename(value), MAX_HINT);
      return shorten(value, MAX_HINT);
    }
    if (Array.isArray(value) && value.length > 0 && typeof value[0] === 'string') return shorten(value.join(' '), MAX_HINT);
  }
  return '';
}

// 这些工具是宿主自己起的后台记账轮（一轮结束后收子代理结果、刷记忆），
// 不是用户看到的工作。整轮只有它们时面板不进"正在干活"态，避免 dock 闪一下。
const INTERNAL_TOOLS = ['mnemon_subagent_result', 'mnemon_status', 'mnemon_recall', 'mnemon_remember'];
function isInternalTool(name) {
  return INTERNAL_TOOLS.indexOf(name) >= 0;
}

function parseArgs(raw) {
  if (isRecord(raw)) return raw;
  if (typeof raw !== 'string' || raw.trim() === '') return {};
  try {
    const parsed = JSON.parse(raw);
    return isRecord(parsed) ? parsed : {};
  } catch {
    return {};
  }
}

export function narrate(name, rawArgs) {
  const tool = typeof name === 'string' ? name : '';
  if (tool === '') return '';
  const known = VERB[tool];
  // 未知工具名（含 MCP 的 mcp__xxx__yyy）不能说英文原名，只能给一句笼统的中文动作
  const verb = known || (tool.startsWith('mcp__') ? '正在操作桌面窗口' : '正在调用工具');
  // MCP 工具名（mcp__wincu__windows_computer_use_click 这类）精确匹配不上 VERB，但参数里
  // 同样有人话对象（窗口标题、查询词、元素 id），照样取出来，别只说一句「正在操作桌面窗口」
  // 认出来的工具照常用全部字段；认不出来的只取语言中立的对象（插件名、路径、查询词），
  // 别把英文 description 贴给中文用户。
  const args = parseArgs(rawArgs);
  const hint = known !== undefined || tool.startsWith('mcp__')
    ? hintOf(tool, args)
    : hintOf(tool, args, HINT_KEYS_UNKNOWN);
  return hint === '' ? verb : verb + ' · ' + hint;
}

function parseSteps(value) {
  const steps = [];
  for (const step of value) {
    if (!isRecord(step)) continue;
    if (!Number.isSafeInteger(step.turn) || !Number.isSafeInteger(step.step)) continue;
    if (typeof step.text !== 'string') continue;
    steps.push({
      turn: step.turn,
      step: step.step,
      at: Number.isSafeInteger(step.at) ? step.at : null,
      chars: Number.isSafeInteger(step.chars) ? step.chars : step.text.length,
      blocks: Number.isSafeInteger(step.blocks) ? step.blocks : 1,
      text: step.text.slice(0, MAX_STORE_CHARS),
    });
  }
  return steps;
}

function parseLines(value) {
  const lines = [];
  for (const line of value) {
    if (!isRecord(line)) continue;
    if (typeof line.text !== 'string' || line.text === '') continue;
    const kept = {
      text: line.text.slice(0, 240),
      kind: line.kind === 'error' ? 'error' : 'call',
      at: Number.isSafeInteger(line.at) ? line.at : null,
      turn: Number.isSafeInteger(line.turn) ? line.turn : null,
    };
    if (line.internal === true) kept.internal = true;
    if (typeof line.runId === 'string') kept.runId = line.runId;
    if (typeof line.root === 'string') kept.root = line.root;
    lines.push(kept);
  }
  return lines;
}

export function parseState(value) {
  if (!isRecord(value)) return initState();
  if (value.v !== 1 && value.v !== 2 && value.v !== 3 && value.v !== 4 && value.v !== 5) return initState();
  if (!Array.isArray(value.steps)) return initState();
  return {
    v: 5,
    sid: typeof value.sid === 'string' ? value.sid : null,
    steps: stubOldSteps(parseSteps(value.steps).slice(-MAX_STEPS)),
    // 旧版本状态里没有旁白，从装上之后的调用开始积累
    lines: Array.isArray(value.lines) ? parseLines(value.lines).slice(-MAX_LINES) : [],
    idle: value.idle === true,
    turnStartedAt: Number.isSafeInteger(value.turnStartedAt) ? value.turnStartedAt : null,
    turnCursor: asInt(value.turnCursor, 0),
    turnWork: value.turnWork === true,
    lastTurnEndAt: Number.isSafeInteger(value.lastTurnEndAt) ? value.lastTurnEndAt : null,
  };
}

// 只给最近 MAX_FULL_STEPS 段留全文，更早的压成存根：状态体积从 ~290KB 降到 ~100KB，
// 面板只显示最近 MAX_WIRE_STEPS 段，更早的原文本来也不显示（会话日志里仍是完整的）。
// 状态瘦身：前端只拿最近 MAX_WIRE_STEPS 段原文（每段 ≤ MAX_WIRE_CHARS 字），
// 所以状态里也只有最近 MAX_FULL_STEPS 段需要保留 text；更早段落只留 turn/step/at/chars/blocks
// 用于按轮统计和中文摘要索引，text 清空并打上 stubbed 标记。实测 373 段从 424KB 降到 ~55KB。
function stubOldSteps(steps) {
  if (steps.length <= MAX_FULL_STEPS) return steps;
  const cut = steps.length - MAX_FULL_STEPS;
  let changed = false;
  const next = steps.map((row, index) => {
    if (index >= cut) return row;
    if (row.text === '' && row.stubbed === true) return row;
    changed = true;
    return { ...row, text: '', stubbed: true };
  });
  return changed ? next : steps;
}

function pushLine(state, line) {
  const lines = Array.isArray(state.lines) ? state.lines : [];
  const entry = { ...line, turn: asInt(state.turnCursor, 0) };
  const last = lines.length === 0 ? null : lines[lines.length - 1];
  // 连续同一条旁白（dispatch-start 与 dispatch 的重复、连着几步都在跑代码）只留一行
  if (last !== null && last.text === entry.text && last.kind === entry.kind) {
    const merged = lines.slice(0, -1).concat([{ ...last, at: entry.at ?? last.at, turn: entry.turn }]);
    return { ...state, lines: merged };
  }
  const next = lines.concat([entry]);
  return { ...state, lines: next.slice(-MAX_LINES) };
}

function tidyError(text) {
  return text
    .replace(/^Error:\s*/, '')
    .replace(/^code run failed \(exception\):\s*/, '代码执行失败：')
    .replace(/^Verify and mark the finished goal[^.]*\.\s*/, '要先标记完成才能归档：')
    .replace(/\s+/g, ' ')
    .trim();
}

function foldToolCall(state, data, event) {
  const name = typeof data.name === 'string' ? data.name : '';
  const text = narrate(name, data.arguments);
  if (text === '') return state;
  const internal = isInternalTool(name);
  const nextState = internal ? state : { ...state, turnWork: true };
  // PTC 模式：run_code 的 tool/call 先到，内层真正的调用随后以 tool/ptc-dispatch-start 到达，
  // 其 rootCallId 就是本 run_code 的 callId（实测 45/45 相等）。那时会把这条「正在跑代码」
  // 占位撤掉；只有纯计算、没有内层工具说话的 run_code 才把它留在面板上。
  if (name === 'run_code') {
    const runId = typeof data.callId === 'string' && data.callId !== '' ? data.callId : '';
    return pushLine(nextState, { text, kind: 'call', at: asInt(event.time, null), runId });
  }
  return pushLine(nextState, internal ? { text, kind: 'call', at: asInt(event.time, null), internal: true } : { text, kind: 'call', at: asInt(event.time, null) });
}

function dropRunLine(state, rootCallId) {
  const lines = Array.isArray(state.lines) ? state.lines : [];
  if (lines.length === 0) return state;
  // 内层调用已经能说话了，撤掉 run_code 留下的「正在跑代码」占位（按 callId 精确匹配，连续多步已并成一条）
  let cut = lines.length;
  while (cut > 0) {
    const line = lines[cut - 1];
    const isRun = line.text === '正在跑代码' || (typeof rootCallId === 'string' && line.runId === rootCallId);
    if (!isRun) break;
    cut -= 1;
  }
  if (cut === lines.length) return state;
  return { ...state, lines: lines.slice(0, cut) };
}

// 同一次内层失败会同时来 tool/ptc-dispatch 与 tool/result 两条 isError（实测间隔 30-50ms、
// rootCallId 相同）：只留先到的那条（内层原文更具体），否则面板一步连打两行报错。
function rootOf(data, message) {
  if (typeof data?.toolCallId === 'string' && data.toolCallId !== '') return data.toolCallId;
  const source = isRecord(message?.source) ? message.source : null;
  if (source !== null && typeof source.callId === 'string' && source.callId !== '') return source.callId;
  if (typeof data?.rootCallId === 'string' && data.rootCallId !== '') return data.rootCallId;
  return '';
}

function isDuplicateError(state, root) {
  if (typeof root !== 'string' || root === '') return false;
  const lines = Array.isArray(state.lines) ? state.lines : [];
  const last = lines.length === 0 ? null : lines[lines.length - 1];
  return last !== null && last.kind === 'error' && last.root === root;
}

function foldToolResult(state, data, event) {
  const message = isRecord(data.message) ? data.message : null;
  if (message === null || message.isError !== true) return state;
  const root = rootOf(data, message);
  if (isDuplicateError(state, root)) return state;
  let detail = '';
  if (Array.isArray(message.content)) {
    for (const block of message.content) {
      if (isRecord(block) && typeof block.text === 'string' && block.text.trim() !== '') { detail = block.text; break; }
    }
  }
  const text = detail === '' ? '上一步报错了' : '报错 · ' + shorten(tidyError(detail), MAX_HINT);
  return pushLine(state, { text, kind: 'error', at: asInt(event?.time, null), root });
}

function foldDispatchStart(state, data, event) {
  // PTC 模式：顶层只有 run_code，真正的工具调用记在 tool/ptc-dispatch-start
  const name = typeof data.name === 'string' ? data.name : '';
  if (name === '' || name === 'run_code') return state;
  const text = narrate(name, data.arguments);
  if (text === '') return state;
  const internal = isInternalTool(name);
  const base = dropRunLine(internal ? state : { ...state, turnWork: true }, data.rootCallId);
  return pushLine(base, internal ? { text, kind: 'call', at: asInt(event.time, null), internal: true } : { text, kind: 'call', at: asInt(event.time, null) });
}

function foldDispatch(state, data, event) {
  const name0 = typeof data.name === 'string' ? data.name : '';
  const internal0 = isInternalTool(name0);
  const base0 = internal0 ? state : { ...state, turnWork: true };
  let next = dropRunLine(base0, data.rootCallId);
  if (name0 !== '' && name0 !== 'run_code') {
    const spoken = narrate(name0, data.arguments);
    if (spoken !== '') next = pushLine(next, internal0 ? { text: spoken, kind: 'call', at: asInt(event.time, null), internal: true } : { text: spoken, kind: 'call', at: asInt(event.time, null) });
  }
  if (data.isError !== true) return next;
  state = next;
  const root = rootOf(data, null);
  if (isDuplicateError(state, root)) return state;
  let detail = '';
  if (Array.isArray(data.content)) {
    for (const block of data.content) {
      if (isRecord(block) && typeof block.text === 'string' && block.text.trim() !== '') { detail = block.text; break; }
    }
  }
  const name = typeof data.name === 'string' && data.name !== '' ? data.name : '工具';
  const text = detail === '' ? name + ' 报错了' : '报错 · ' + shorten(tidyError(detail), MAX_HINT);
  return pushLine(state, { text, kind: 'error', at: asInt(event.time, null), root });
}

// —— 停下来的两种真实原因：模型重试、等你批准 ——

const RETRY_REASON = {
  soft_rate: '账号并发已满',
  rate_limit: '被限流',
  timeout: '请求超时',
  server: '服务端出错',
  transport: '网络中断',
  empty_response: '返回为空',
  malformed_response: '返回格式不对',
};

function retryReason(failure) {
  if (!isRecord(failure)) return '';
  // failure.message 里常嵌着上游 JSON（例如 429: {"type":"soft_rate"}），比外层 code=RATE_LIMIT 更具体
  const message = typeof failure.message === 'string' ? failure.message : '';
  const inner = /"(?:code|type)"\s*:\s*"([^"]+)"/.exec(message);
  if (inner !== null) {
    const mapped = RETRY_REASON[inner[1].toLowerCase()];
    if (mapped !== undefined) return mapped;
  }
  for (const key of ['code', 'type']) {
    const raw = typeof failure[key] === 'string' ? failure[key] : '';
    if (raw === '') continue;
    const mapped = RETRY_REASON[raw.toLowerCase()];
    if (mapped !== undefined) return mapped;
  }
  return '';
}

function foldRetry(state, data, event) {
  const reason = retryReason(data.failure);
  const retry = asInt(data.retry, 0);
  const head = retry > 0 ? '正在重试上一次请求 · 第 ' + retry + ' 次' : '正在重试上一次请求';
  return pushLine(state, {
    text: reason === '' ? head : head + '（' + reason + '）',
    kind: 'call',
    at: asInt(event.time, null),
  });
}

function approvalHint(data) {
  const name = typeof data.toolName === 'string' && data.toolName !== '' ? data.toolName : '一个操作';
  const reason = typeof data.reason === 'string' ? data.reason : '';
  if (!/[\u4e00-\u9fa5]/.test(reason)) return name;
  const clean = reason.replace(/^escalate sandbox to [\w-]+:\s*/i, '');
  return name + ' · ' + shorten(clean, MAX_HINT);
}

function foldApprovalAsked(state, data, event) {
  return pushLine(state, { text: '等你批准 · ' + approvalHint(data), kind: 'call', at: asInt(event.time, null) });
}

function foldApprovalDecided(state, data, event) {
  const outcome = typeof data.outcome === 'string' ? data.outcome : '';
  const denied = /deny|reject|cancel|abort/i.test(outcome);
  return pushLine(state, {
    text: denied ? '批准被拒绝，得换个办法' : '批准了，继续',
    kind: denied ? 'error' : 'call',
    at: asInt(event.time, null),
  });
}

function foldTurnEnd(state, event) {
  // 这一轮结束：dock 收起，不要一直挂着上一句旁白
  return {
    ...dropRunLine(state, null),
    idle: true,
    turnWork: false,
    lastTurnEndAt: asInt(event?.time, state.lastTurnEndAt ?? null),
  };
}

export function fold(state, event) {
  if (!isRecord(event)) return state;
  const data = isRecord(event.data) ? event.data : {};

  // 新一轮开头清掉上一轮最后一条旁白：只把「此刻」的起点挪到本轮，历史行仍留给时间轴
  if (event.type === 'turn/start') {
    const at = asInt(event.time, null);
    return {
      ...state,
      idle: false,
      turnWork: false,
      turnCursor: asInt(state.turnCursor, 0) + 1,
      turnStartedAt: at ?? (Number.isSafeInteger(state.turnStartedAt) ? state.turnStartedAt : null),
    };
  }
  if (event.type === 'turn/end') return foldTurnEnd(state, event);
  if (event.type === 'llm/retry') return foldRetry(state, data, event);
  if (event.type === 'approval/asked') return foldApprovalAsked(state, data, event);
  if (event.type === 'approval/decided') return foldApprovalDecided(state, data, event);
  if (event.type === 'tool/ptc-dispatch-start') return foldDispatchStart(state, data, event);
  if (event.type === 'tool/ptc-dispatch') return foldDispatch(state, data, event);
  if (event.type === 'tool/call') return foldToolCall(state, data, event);
  if (event.type === 'tool/result') return foldToolResult(state, data, event);
  if (event.type !== 'assistant/message') return state;

  const message = data.message;
  if (!isRecord(message) || !Array.isArray(message.content)) return state;

  const parts = [];
  for (const block of message.content) {
    if (!isRecord(block) || block.type !== 'reasoning') continue;
    if (typeof block.text !== 'string' || block.text.trim() === '') continue;
    parts.push(block.text);
  }
  if (parts.length === 0) return state;

  const text = parts.join('\n\n');
  const turn = asInt(data.turn, 0);
  const step = asInt(data.step, state.steps.length + 1);
  const at = asInt(event.time, null);
  const kept = state.steps.filter(row => !(row.turn === turn && row.step === step));
  kept.push({ turn, step, at, chars: text.length, blocks: parts.length, text: text.slice(0, MAX_STORE_CHARS) });
  return { ...state, idle: false, turnWork: true, steps: stubOldSteps(kept.slice(-MAX_STEPS)) };
}

export function viewOf(state) {
  const steps = Array.isArray(state?.steps) ? state.steps : [];
  const lines = Array.isArray(state?.lines) ? state.lines : [];
  const totalChars = steps.reduce((sum, row) => sum + row.chars, 0);

  const byTurn = new Map();
  for (const row of steps) {
    const entry = byTurn.get(row.turn) ?? { turn: row.turn, chars: 0, count: 0 };
    entry.chars += row.chars;
    entry.count += 1;
    byTurn.set(row.turn, entry);
  }

  const tail = steps.slice(-MAX_WIRE_STEPS);

  // 「此刻」只看本轮开始之后的旁白：上一轮最后一条不能挂在新一轮头上
  const floor = Number.isSafeInteger(state?.turnStartedAt) ? state.turnStartedAt : null;
  let latest = null;
  for (let i = lines.length - 1; i >= 0; i -= 1) {
    const line = lines[i];
    if (floor === null || !Number.isSafeInteger(line.at) || line.at >= floor) { latest = line; break; }
  }

  // 每步的中文一句话（thoughts.json），只认还在状态里的步，避免文件里留着已淘汰的旧段
  const thoughts = loadThoughts();
  const notes = notesForSession(thoughts, state?.sid);
  const rows = [];
  for (const row of steps) {
    const zh = notes[row.turn + ':' + row.step];
    if (typeof zh === 'string' && zh !== '') rows.push({ turn: row.turn, step: row.step, at: row.at, zh });
  }
  const latestThought = rows.length === 0 ? null : rows[rows.length - 1];

  // 后台记账轮：本轮只有 mnemon_* 这类宿主自起的动作，且还没真正干活 → 不当成"正在做什么"。
  // 否则一轮结束宿主立刻起后台轮，dock 会闪一句「正在收子代理结果」，看着像没结束。
  const cursor = asInt(state?.turnCursor, 0);
  const curLines = lines.filter(line => line.turn === cursor);
  const quiet = state?.turnWork !== true && curLines.length > 0 && curLines.every(line => line.internal === true);

  return {
    v: 5,
    idle: state?.idle === true,
    quiet,
    turn: cursor,
    turnWork: state?.turnWork === true,
    thoughts: rows.slice(-MAX_WIRE_LINES).reverse(),
    latestThought,
    thoughtAt: thoughts.generatedAt,
    count: steps.length,
    totalChars,
    lastTurn: steps.length > 0 ? steps[steps.length - 1].turn : 0,
    // 一轮已经结束（idle）就不再挂旁白：否则最后一条「正在改项目设定」会一直挂在面板上
    narration: state?.idle === true || quiet || latest === null ? null : { text: latest.text, kind: latest.kind, at: latest.at },
    lines: lines.slice(-MAX_WIRE_LINES).reverse().map(line => ({
      text: line.text,
      kind: line.kind,
      at: Number.isSafeInteger(line.at) ? line.at : null,
      turn: Number.isSafeInteger(line.turn) ? line.turn : null,
    })),
    turns: [...byTurn.values()].sort((a, b) => a.turn - b.turn),
    recent: tail.map(row => ({
      turn: row.turn,
      step: row.step,
      at: row.at,
      chars: row.chars,
      zh: notes[row.turn + ':' + row.step] ?? null,
      text: row.text.slice(0, MAX_WIRE_CHARS),
      truncated: row.chars > Math.min(row.text.length, MAX_WIRE_CHARS),
    })),
    omitted: Math.max(0, steps.length - tail.length),
  };
}

export function parseView(value) {
  if (!isRecord(value) || !Array.isArray(value.recent)) {
    return { v: 5, count: 0, totalChars: 0, turns: [], recent: [], omitted: 0, narration: null, lines: [], quiet: false, turn: 0, turnWork: false };
  }
  return value;
}
