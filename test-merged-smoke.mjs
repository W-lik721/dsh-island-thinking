import assert from 'node:assert/strict';
import path from 'node:path';
import { pathToFileURL, fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const results = [];
function check(name, ok, detail = '') { results.push({ name, pass: !!ok, detail }); }

// ---- 客户端合并冒烟：一个 ModuleLoader 入口，同时挂设置卡、思考标签页与旁白条 ----
const storage = new Map();
let loaded = null;
const listeners = new Map();
globalThis.CustomEvent = class CustomEvent { constructor(type, init = {}) { this.type = type; this.detail = init.detail; } };
globalThis.window = {
  localStorage: {
    getItem: key => (storage.has(key) ? storage.get(key) : null),
    setItem: (key, value) => { storage.set(key, String(value)); },
    removeItem: key => { storage.delete(key); },
  },
  addEventListener: (type, fn) => { if (!listeners.has(type)) listeners.set(type, new Set()); listeners.get(type).add(fn); },
  removeEventListener: (type, fn) => { listeners.get(type)?.delete(fn); },
  dispatchEvent: event => { for (const fn of listeners.get(event.type) || []) fn(event); return true; },
  CustomEvent: globalThis.CustomEvent,
  __ModuleLoader__: { load: descriptor => { loaded = descriptor; } },
};

await import(pathToFileURL(path.join(here, 'client.js')).href + '?merged-smoke=' + Date.now());
check('singleModuleEntry', loaded && loaded.id === 'dsh-island-thinking', loaded && loaded.id);

const react = {
  createElement: (type, props, ...children) => ({ type, props, children }),
  Fragment: Symbol('Fragment'),
  useState: value => [value, () => {}],
  useEffect: () => {},
  useMemo: fn => fn(),
  useRef: value => ({ current: value }),
  useReducer: (reducer, initial) => [initial, () => {}],
  useSyncExternalStore: (_sub, get) => get(),
};
const registrations = [];
const fakeCtx = {
  slots: {
    inject: (name, register) => { registrations.push({ slot: name, phase: 'inject' }); register(); return () => {}; },
    register: (spec) => { registrations.push({ slot: spec.name, id: spec.id, key: spec.key }); return () => {}; },
  },
  effect: fn => fn(),
  inject: (_services, cb) => { cb({ configForms: { get: () => null } }); return () => {}; },
};
const mod = loaded.factory(name => {
  if (name === 'react') return react;
  throw new Error('unexpected require: ' + name);
});
check('combinedInjectsSlots', Array.isArray(mod.inject) && mod.inject.includes('slots'), JSON.stringify(mod.inject));
mod.apply(fakeCtx);
check('islandSettingsSection', registrations.some(r => r.slot === 'settings.section' && r.id === 'dsh-island-thinking'));
check('islandBundleConfig', registrations.some(r => r.slot === 'plugins.bundle.config' && r.key === 'dsh-island-thinking'));
check('thinkingTab', registrations.some(r => r.slot === 'conversation.view' && r.id === 'thinking'));
check('thinkingDock', registrations.some(r => r.slot === 'conversation.input.dock' && r.id === 'thinking-view-summary'));
check('noDuplicateSettingsCard', registrations.filter(r => r.slot === 'plugins.bundle.config' && r.key === 'dsh-island-thinking').length === 1, JSON.stringify(registrations.filter(r => r.slot === 'plugins.bundle.config')));

// ---- 服务端合并冒烟：thinkingLog projection 注册参数与原插件一致 ----
let captured = null;
let disposed = false;
const server = await import(pathToFileURL(path.join(here, 'index.js')).href + '?merged-smoke=' + Date.now());
const dispose = server.registerThinkingProjection({
  inject: (services, cb) => {
    assert.deepEqual(services, ['sessionProjections']);
    cb({ sessionProjections: { register: spec => { captured = spec; return { dispose: () => { disposed = true; } }; } } });
    return () => {};
  },
});
await new Promise(resolve => setTimeout(resolve, 30));
check('projectionRegistered', !!captured);
check('projectionKey', captured && captured.key === 'thinkingLog', captured && captured.key);
check('projectionStateVersion', captured && captured.stateVersion === 5, captured && String(captured.stateVersion));
check('projectionApplyFn', captured && typeof captured.apply === 'function');
check('projectionWireView', captured && captured.wire && captured.wire.summary === false && typeof captured.wire.view === 'function');
dispose();
check('projectionDisposable', disposed === true);

const failed = results.filter(r => !r.pass);
console.log(JSON.stringify({ pass: failed.length === 0, results }, null, 2));
if (failed.length) process.exitCode = 1;
