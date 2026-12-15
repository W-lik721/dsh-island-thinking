import { readFileSync } from 'node:fs';
import vm from 'node:vm';
const code = readFileSync('D:/Users/13115/Documents/deepseek-harness/default-workspace/dsh-island-control/client.js', 'utf8');
let mod;
const React = {
  createElement(type, props, ...children) {
    return { type, props: { ...(props || {}), children: children.length ? children : (props && props.children) } };
  },
  useState(init) { return [init, () => {}]; },
  useEffect() {},
  useReducer(init) { return [init, () => {}]; },
};
const listeners = new Map();
const store = new Map();
store.set('dsh-thinking-view.showPanel', 'off');
store.set('dsh-thinking-view.showDock', 'on');
store.set('dsh-thinking-view.showRaw', 'off');
store.set('dsh-thinking-view.timelineRows', '16');
const windowStub = {
  __ModuleLoader__: { load(entry) { mod = entry.factory((name) => { if (name === 'react') return React; throw new Error('unexpected require: ' + name); }); } },
  localStorage: {
    getItem: key => (store.has(key) ? store.get(key) : null),
    setItem: (key, value) => { store.set(key, String(value)); },
  },
  addEventListener(type, fn) { if (!listeners.has(type)) listeners.set(type, []); listeners.get(type).push(fn); },
  removeEventListener(type, fn) { const list = listeners.get(type) || []; const i = list.indexOf(fn); if (i >= 0) list.splice(i, 1); },
  dispatchEvent(event) { (listeners.get(event.type) || []).slice().forEach(fn => fn(event)); return true; },
  CustomEvent: class CustomEvent { constructor(type, options) { this.type = type; this.detail = options && options.detail; } },
};
const emitted = [];
windowStub.addEventListener('dsh-thinking-view:prefs', event => emitted.push(event.detail));
const sandbox = {
  window: windowStub,
  fetch: async () => ({ ok: true, json: async () => ({ settings: { enabled: true, backgroundOnly: true }, running: true }) }),
  console, setTimeout, clearTimeout,
};
vm.runInNewContext(code, sandbox);
const registrations = [];
const injected = [];
const effectCleanups = [];
mod.apply({
  effect(fn) { const cleanup = fn(); effectCleanups.push(cleanup); return cleanup; },
  slots: {
    inject(name, callback) { injected.push(name); return callback(); },
    register(spec, comp) { registrations.push({ spec, comp }); return () => {}; },
  },
});
const section = registrations.find(r => r.spec.name === 'settings.section');
if (!section) throw new Error('settings.section missing');
function walk(node, out = []) {
  if (node === null || node === undefined || node === false) return out;
  if (Array.isArray(node)) { node.forEach(item => walk(item, out)); return out; }
  if (typeof node !== 'object') return out;
  if (typeof node.type === 'function') return walk(node.type(node.props), out);
  out.push(node);
  walk(node.props && node.props.children, out);
  return out;
}
function findByLabel(root, label) {
  return walk(root).find(node => node.type === 'button' && node.props && node.props['aria-label'] === label);
}
function findButtonText(root, expected) {
  return walk(root).find(node => {
    if (node.type !== 'button' || !node.props) return false;
    const value = Array.isArray(node.props.children) ? node.props.children.join('') : String(node.props.children == null ? '' : node.props.children);
    return value === expected;
  });
}
const tree = section.comp();
const panel = findByLabel(tree, '显示「思考」标签页');
const dock = findByLabel(tree, '输入框上方显示旁白行');
const raw = findByLabel(tree, '显示思考原文');
if (!panel || !dock || !raw) throw new Error('thinking switches missing');
if (panel.props['aria-checked'] !== 'false') throw new Error('initial showPanel not adopted');
if (dock.props['aria-checked'] !== 'true') throw new Error('initial showDock not adopted');
if (raw.props['aria-checked'] !== 'false') throw new Error('initial showRaw not adopted');
panel.props.onClick();
if (store.get('dsh-thinking-view.showPanel') !== 'on') throw new Error('showPanel not written to localStorage');
if (!emitted.length || emitted[emitted.length - 1].showPanel !== true) throw new Error('prefs event was not emitted after panel toggle');
if (store.get('dsh-thinking-view.showDock') !== 'on' || store.get('dsh-thinking-view.showRaw') !== 'off' || store.get('dsh-thinking-view.timelineRows') !== '16') throw new Error('unrelated thinking preference overwritten');
const rows40 = findButtonText(tree, '40');
if (!rows40) throw new Error('timeline rows 40 button missing');
rows40.props.onClick();
if (store.get('dsh-thinking-view.timelineRows') !== '40') throw new Error('timelineRows not written to localStorage');
const after = section.comp();
const panelAfter = findByLabel(after, '显示「思考」标签页');
if (panelAfter.props['aria-checked'] !== 'true') throw new Error('panel did not refresh after preference change');
windowStub.dispatchEvent(new windowStub.CustomEvent('dsh-thinking-view:prefs', { detail: { showPanel: false, showDock: false, showRaw: true, timelineRows: 24 } }));
const external = section.comp();
const dockExternal = findByLabel(external, '输入框上方显示旁白行');
const rawExternal = findByLabel(external, '显示思考原文');
if (dockExternal.props['aria-checked'] !== 'false' || rawExternal.props['aria-checked'] !== 'true') throw new Error('external preference update not adopted');
const prefsBefore = (listeners.get('dsh-thinking-view:prefs') || []).length;
const storageBefore = (listeners.get('storage') || []).length;
if (!effectCleanups.length || effectCleanups.some(fn => typeof fn !== 'function')) throw new Error('client effect cleanup missing');
for (const cleanup of effectCleanups) cleanup();
const prefsAfter = (listeners.get('dsh-thinking-view:prefs') || []).length;
const storageAfter = (listeners.get('storage') || []).length;
console.log(JSON.stringify({
  checks: {
    settingsSection: Boolean(section),
    noConfigForms: !injected.includes('configForms') && !code.includes("configForms.get('thinking-view')"),
    initialAdopt: true,
    panelWrite: store.get('dsh-thinking-view.showPanel') === 'off',
    rowsWrite: store.get('dsh-thinking-view.timelineRows') === '24',
    externalAdopt: true,
    eventEmit: emitted.length > 0 && emitted[0].showPanel === true,
    eventAdopt: true,
    localStorage: store.get('dsh-thinking-view.showPanel') === 'off' && store.get('dsh-thinking-view.timelineRows') === '24',
    apiShape: typeof mod.apply === 'function' && emitted.length >= 2,
    listenerCleanup: prefsBefore > 0 && storageBefore > 0 && prefsAfter < prefsBefore && storageAfter === 0,
  },
}, null, 2));