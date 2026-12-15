import { readFileSync } from 'node:fs';
import vm from 'node:vm';
const code = readFileSync('D:/Users/13115/Documents/deepseek-harness/default-workspace/dsh-island-control/client.js', 'utf8');
let mod;
let stateIndex = 0;
const initial = [
  { settings: { enabled: true, backgroundOnly: true, transparent: true, clickThrough: false }, running: true },
  false,
  '',
];
const React = {
  createElement(type, props, ...children) {
    return { type, props: { ...(props || {}), children: children.length ? children : (props && props.children) } };
  },
  useState(init) { const value = stateIndex < initial.length ? initial[stateIndex] : init; stateIndex += 1; return [value, () => {}]; },
  useEffect() {},
  useReducer(init) { return [init, () => {}]; },
};
const sandbox = {
  window: { __ModuleLoader__: { load(entry) { mod = entry.factory((name) => { if (name === 'react') return React; throw new Error('unexpected require: ' + name); }); } } },
  fetch: async () => ({ ok: true, json: async () => initial[0] }),
  console,
  setTimeout,
  clearTimeout,
};
vm.runInNewContext(code, sandbox);
const injections = [];
const registrations = [];
const effectDisposers = [];
let disposed = 0;
mod.apply({
  effect(fn) { const dispose = fn(); if (typeof dispose === 'function') effectDisposers.push(dispose); return dispose; },
  slots: {
    inject(name, callback) { injections.push(name); return callback(); },
    register(spec, comp) { registrations.push({ spec, comp }); return () => { disposed += 1; }; },
  },
});
const section = registrations.find((r) => r.spec.name === 'settings.section');
const bundle = registrations.find((r) => r.spec.name === 'plugins.bundle.config');
if (!section) throw new Error('settings.section was not registered');
if (!bundle) throw new Error('plugins.bundle.config was not registered');
if (section.spec.label() !== '灵动岛 · 思考') throw new Error('settings.section label mismatch');
const component = section.comp;
if (typeof component !== 'function') throw new Error('settings component not registered');
function text(node) {
  if (node === null || node === undefined || node === false) return '';
  if (typeof node === 'string' || typeof node === 'number') return String(node);
  if (Array.isArray(node)) return node.map(text).join(' ');
  if (typeof node.type === 'function') return text(node.type(node.props));
  return text(node.props && node.props.children);
}
stateIndex = 0;
const rendered = text(component());
const checks = [
  ['title', rendered.includes('灵动岛')],
  ['master switch', rendered.includes('启用灵动岛')],
  ['background switch', rendered.includes('仅在 DSH 处于后台时显示')],
  ['transparent switch', rendered.includes('透明模式')],
  ['click-through switch', rendered.includes('鼠标穿透')],
  ['running badge', rendered.includes('运行中')],
  ['thinking section', rendered.includes('思考视图')],
  ['thinking panel switch', rendered.includes('显示「思考」标签页')],
  ['thinking dock switch', rendered.includes('输入框上方显示旁白行')],
  ['thinking raw switch', rendered.includes('显示思考原文')],
  ['thinking rows control', rendered.includes('时间轴行数') && rendered.includes('16') && rendered.includes('24') && rendered.includes('40')],
  ['slot disposers', (() => { for (const dispose of effectDisposers.splice(0)) dispose(); return disposed === 4; })()],
];
console.log(JSON.stringify({ rendered, checks, all: checks.every(([, ok]) => ok) }, null, 2));
if (!checks.every(([, ok]) => ok)) process.exit(1);
