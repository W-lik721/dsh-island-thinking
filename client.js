window.__ModuleLoader__.load({
  id: 'dsh-island-thinking',
  factory(require) {
    // 合并插件：灵动岛控制 + 思考视图。两个模块各自保持原有实现，放在独立作用域里避免命名冲突。
    // 两个模块共用同一份思考视图偏好：localStorage 持久化 + 同窗口事件即时同步。
    function createPrefStore() {
      const ROW_CHOICES = [16, 24, 40];
      const prefs = { panel: true, dock: true, showRaw: true, timelineRows: 24 };
      const listeners = new Set();
      const event = 'dsh-thinking-view:prefs';
      const keys = {
        panel: 'dsh-thinking-view.showPanel',
        dock: 'dsh-thinking-view.showDock',
        showRaw: 'dsh-thinking-view.showRaw',
        rows: 'dsh-thinking-view.timelineRows',
      };
      function readBool(key, fallback) {
        try {
          const value = window.localStorage.getItem(key);
          return value === null ? fallback : value === 'on';
        } catch { return fallback; }
      }
      function writeBool(key, on) {
        try { window.localStorage.setItem(key, on ? 'on' : 'off'); } catch {}
      }
      function readRows(fallback) {
        try {
          const rows = Number(window.localStorage.getItem(keys.rows));
          return ROW_CHOICES.indexOf(rows) >= 0 ? rows : fallback;
        } catch { return fallback; }
      }
      function payload() {
        return { showPanel: prefs.panel, showDock: prefs.dock, showRaw: prefs.showRaw, timelineRows: prefs.timelineRows };
      }
      function emit() {
        try {
          if (typeof window === 'undefined' || typeof window.dispatchEvent !== 'function') return;
          const Ctor = (typeof window.CustomEvent === 'function' ? window.CustomEvent : (typeof CustomEvent === 'function' ? CustomEvent : null));
          if (Ctor === null) return;
          window.dispatchEvent(new Ctor(event, { detail: payload() }));
        } catch {}
      }
      function addWindowListener(type, fn) {
        try {
          if (typeof window !== 'undefined' && typeof window.addEventListener === 'function') {
            window.addEventListener(type, fn);
            return () => { try { window.removeEventListener(type, fn); } catch {} };
          }
        } catch {}
        return () => {};
      }
      function notify() {
        for (const fn of Array.from(listeners)) { try { fn(); } catch {} }
      }
      function adopt(section) {
        if (!section || typeof section !== 'object') return;
        if (typeof section.showPanel === 'boolean') { prefs.panel = section.showPanel; writeBool(keys.panel, section.showPanel); }
        if (typeof section.showDock === 'boolean') { prefs.dock = section.showDock; writeBool(keys.dock, section.showDock); }
        if (typeof section.showRaw === 'boolean') { prefs.showRaw = section.showRaw; writeBool(keys.showRaw, section.showRaw); }
        if (ROW_CHOICES.indexOf(section.timelineRows) >= 0) {
          prefs.timelineRows = section.timelineRows;
          try { window.localStorage.setItem(keys.rows, String(section.timelineRows)); } catch {}
        }
      }
      function set(which, value) {
        if (which === 'panel') { prefs.panel = value; writeBool(keys.panel, value); }
        else if (which === 'dock') { prefs.dock = value; writeBool(keys.dock, value); }
        else if (which === 'showRaw') { prefs.showRaw = value; writeBool(keys.showRaw, value); }
        else if (which === 'timelineRows') {
          const rows = ROW_CHOICES.indexOf(value) >= 0 ? value : 24;
          prefs.timelineRows = rows;
          try { window.localStorage.setItem(keys.rows, String(rows)); } catch {}
        }
        emit();
        // 同窗口事件会让两个模块都 adopt + notify；只有没有事件能力时才本地补一次。
        if (typeof window === 'undefined' || typeof window.dispatchEvent !== 'function') notify();
      }
      prefs.panel = readBool(keys.panel, true);
      prefs.dock = readBool(keys.dock, true);
      prefs.showRaw = readBool(keys.showRaw, true);
      prefs.timelineRows = readRows(24);
      return { ROW_CHOICES, prefs, listeners, event, keys, readBool, readRows, addWindowListener, emit, notify, adopt, set, payload };
    }
    const sharedThinkStore = createPrefStore();

    const island = (() => {
    const React = require('react');
    const h = React.createElement;
    // 控制服务固定回环端口；不要再从环境变量或 window 全局制造第二个真值。
    const API = 'http://127.0.0.1:47913';

    const labelStyle = { fontSize: 13, fontWeight: 600, lineHeight: 1.45 };
    const hintStyle = { fontSize: 11.5, lineHeight: 1.5, opacity: 0.62, marginTop: 2 };
    const rowStyle = { display: 'flex', alignItems: 'flex-start', gap: 14, padding: '10px 0', borderTop: '1px solid rgba(127,127,127,0.16)' };

    // 两个设置插槽可能同时挂载同一张卡；短缓存与广播避免重复请求 /state。
    const islandStateCache = { at: 0, value: null, promise: null };
    const ISLAND_STATE_EVENT = 'dsh-island-thinking:state';
    function fetchIslandState(force = false) {
      const now = Date.now();
      if (!force && islandStateCache.value && now - islandStateCache.at < 1000) return Promise.resolve(islandStateCache.value);
      if (islandStateCache.promise) return islandStateCache.promise;
      islandStateCache.promise = fetch(API + '/state', { cache: 'no-store' })
        .then(async (response) => {
          if (!response.ok) throw new Error('HTTP ' + response.status);
          const next = await response.json();
          islandStateCache.value = next;
          islandStateCache.at = Date.now();
          return next;
        })
        .finally(() => { islandStateCache.promise = null; });
      return islandStateCache.promise;
    }
    function broadcastIslandState(next) {
      islandStateCache.value = next;
      islandStateCache.at = Date.now();
      try {
        if (typeof window !== 'undefined' && typeof window.dispatchEvent === 'function' && typeof window.CustomEvent === 'function') {
          window.dispatchEvent(new window.CustomEvent(ISLAND_STATE_EVENT, { detail: next }));
        }
      } catch { /* 广播失败不影响当前卡 */ }
    }

    // ── 思考视图偏好：与 thinking 模块共用 sharedThinkStore ──
    const ROW_CHOICES = sharedThinkStore.ROW_CHOICES;
    const thinkPrefs = sharedThinkStore.prefs;
    const thinkListeners = sharedThinkStore.listeners;
    function setThink(which, value) { sharedThinkStore.set(which, value); }

    function SwitchRow({ label, hint, value, disabled, onChange }) {
      return h('div', { style: rowStyle },
        h('div', { style: { flex: 1, minWidth: 0 } },
          h('div', { style: labelStyle }, label),
          hint ? h('div', { style: hintStyle }, hint) : null,
        ),
        h('button', {
          type: 'button', role: 'switch', 'aria-checked': value ? 'true' : 'false',
          'aria-label': label, disabled,
          title: value ? '已开启，点击关闭' : '已关闭，点击开启',
          style: {
            flex: 'none', marginTop: 3, width: 38, height: 22, padding: 0, position: 'relative',
            borderRadius: 11, border: 'none', cursor: disabled ? 'default' : 'pointer',
            background: value ? 'rgba(64,158,255,0.95)' : 'rgba(127,127,127,0.35)',
            opacity: disabled ? 0.5 : 1, transition: 'background 120ms ease',
          },
          onClick: () => { if (!disabled) onChange(!value); },
        }, h('span', {
          style: {
            position: 'absolute', top: 2, left: value ? 18 : 2, width: 18, height: 18,
            borderRadius: '50%', background: '#fff', boxShadow: '0 1px 2px rgba(0,0,0,0.25)',
            transition: 'left 120ms ease',
          },
        })),
      );
    }

    function SettingsCard() {
      // 两个插槽同时挂载时共用最近一次 /state，首屏不必再闪一次“读取中”。
      const [data, setData] = React.useState(islandStateCache.value || null);
      const [busy, setBusy] = React.useState(false);
      const [error, setError] = React.useState('');
      const [, forceThink] = React.useReducer(value => value + 1, 0);
      const mounted = React.useRef ? React.useRef(true) : { current: true };
      React.useEffect(() => () => { mounted.current = false; }, []);

      React.useEffect(() => {
        const listener = () => forceThink();
        thinkListeners.add(listener);
        return () => { thinkListeners.delete(listener); };
      }, []);

      const load = async () => {
        try {
          const next = await fetchIslandState();
          if (mounted.current) { setData(next); setError(''); }
        } catch (cause) {
          if (mounted.current) setError('控制服务未响应：' + (cause && cause.message ? cause.message : String(cause)));
        }
      };

      React.useEffect(() => { void load(); }, []);
      React.useEffect(() => {
        if (typeof window === 'undefined') return undefined;
        const refresh = () => {
          if (typeof document !== 'undefined' && document.visibilityState === 'hidden') return;
          void load();
        };
        const timer = setInterval(refresh, 3000);
        window.addEventListener('focus', refresh);
        if (typeof document !== 'undefined') document.addEventListener('visibilitychange', refresh);
        return () => {
          clearInterval(timer);
          window.removeEventListener('focus', refresh);
          if (typeof document !== 'undefined') document.removeEventListener('visibilitychange', refresh);
        };
      }, []);
      React.useEffect(() => {
        if (typeof window === 'undefined' || typeof window.addEventListener !== 'function') return undefined;
        const listener = event => { if (event && event.detail) setData(event.detail); };
        window.addEventListener(ISLAND_STATE_EVENT, listener);
        return () => {
          if (typeof window.removeEventListener === 'function') window.removeEventListener(ISLAND_STATE_EVENT, listener);
        };
      }, []);

      const update = async (patch) => {
        setBusy(true);
        try {
          const response = await fetch(API + '/settings', {
            method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Dsh-Island-Client': '1' },
            body: JSON.stringify(patch),
          });
          if (!response.ok) throw new Error('HTTP ' + response.status);
          const next = await response.json();
          broadcastIslandState(next);
          if (mounted.current) { setData(next); setError(''); }
        } catch (cause) {
          if (mounted.current) setError('保存失败：' + (cause && cause.message ? cause.message : String(cause)));
        } finally {
          if (mounted.current) setBusy(false);
        }
      };

      const settings = data && data.settings ? data.settings : { enabled: true, backgroundOnly: true, transparent: true, clickThrough: false, completionPulse: true, scale: 1, hotkey: '', backdrop: 'solid' };
      const running = Boolean(data && data.running);

      return h('div', { style: { display: 'flex', flexDirection: 'column', padding: '2px 0 4px' } },
        h('div', { style: { display: 'flex', alignItems: 'baseline', justifyContent: 'space-between', gap: 12 } },
          h('div', { style: { fontSize: 14, fontWeight: 700 } }, '灵动岛'),
          h('div', { style: { fontSize: 11.5, opacity: 0.6 } }, running ? '运行中' : '已停止'),
        ),
        h('div', { style: { ...hintStyle, marginTop: 4 } }, '控制本机顶部胶囊。关闭总开关后会隐藏并停止进程；重新开启会立即恢复。'),
        h(SwitchRow, {
          label: '启用灵动岛', hint: '总开关。关闭后灵动岛隐藏、停止刷新，并记住这个状态。',
          value: settings.enabled, disabled: busy, onChange: value => void update({ enabled: value }),
        }),
        h(SwitchRow, {
          label: '仅在 DSH 处于后台时显示', hint: '开启后，DSH 在前台时自动隐藏，切到其他应用时再出现；关闭则前台也常显。',
          value: settings.backgroundOnly, disabled: busy, onChange: value => void update({ backgroundOnly: value }),
        }),
        h(SwitchRow, {
          label: '透明模式', hint: '开启时是半透明深色玻璃，关闭时回到不透明深色底；切换时胶囊会临时显示 5 秒，方便当场确认。',
          value: settings.transparent, disabled: busy, onChange: value => void update({ transparent: value }),
        }),
        h(SwitchRow, {
          label: '毛玻璃背景', hint: '开启后改用 DWM 亚克力模糊，能看到桌面颜色透上来；关掉是现在的实心半透明。切换需要重启岛进程，约 1 秒。',
          value: settings.backdrop === 'acrylic', disabled: busy, onChange: value => void update({ backdrop: value ? 'acrylic' : 'solid' }),
        }),
        h(SwitchRow, {
          label: '鼠标穿透', hint: '开启后点击会落到下层窗口，岛上的按钮暂时点不到；按 Ctrl+Alt+I 可切回交互，冲突时依次回退 Ctrl+Alt+Shift+I、Ctrl+Alt+Shift+U。',
          value: settings.clickThrough, disabled: busy, onChange: value => void update({ clickThrough: value }),
        }),
        h(SwitchRow, {
          label: '任务完成时脉冲提示', hint: '任务刚完成时，岛上的状态点会闪烁 3 秒并变绿，方便你没盯着屏幕也能注意到。',
          value: settings.completionPulse, disabled: busy, onChange: value => void update({ completionPulse: value }),
        }),
        h('div', { style: rowStyle },
          h('div', { style: { flex: 1, minWidth: 0 } },
            h('div', { style: labelStyle }, '尺寸'),
            h('div', { style: hintStyle }, '岛的整体缩放，80%–100%。这里是唯一来源，不再跟随市场插件的设置。'),
          ),
          h('div', { style: { display: 'flex', gap: 6, flex: 'none', marginTop: 3 } },
            ...[0.8, 0.9, 1].map(scale => h('button', {
              key: String(scale), type: 'button',
              'aria-pressed': Math.abs(Number(settings.scale ?? 1) - scale) < 0.001 ? 'true' : 'false',
              disabled: busy,
              onClick: () => void update({ scale }),
              style: {
                minWidth: 46, height: 28, padding: '0 9px', borderRadius: 7, cursor: 'pointer',
                border: '1px solid ' + (Math.abs(Number(settings.scale ?? 1) - scale) < 0.001 ? 'rgba(64,158,255,0.95)' : 'rgba(127,127,127,0.35)'),
                background: Math.abs(Number(settings.scale ?? 1) - scale) < 0.001 ? 'rgba(64,158,255,0.16)' : 'transparent',
                color: 'inherit', fontSize: 12,
              },
            }, Math.round(scale * 100) + '%')),
          ),
        ),
        h('div', { style: rowStyle },
          h('div', { style: { flex: 1, minWidth: 0 } },
            h('div', { style: labelStyle }, '鼠标穿透快捷键'),
            h('div', { style: hintStyle }, '留空则自动挑 Ctrl+Alt+I → Ctrl+Alt+Shift+I → Ctrl+Alt+Shift+U 中可用的一个；填了就先试它，如 Ctrl+Alt+F9。改完回车或点「保存」，岛隐藏时最多 8 秒生效。'),
          ),
          h('div', { style: { display: 'flex', gap: 6, flex: 'none', marginTop: 3 } },
            h('input', {
              key: 'hotkey-' + String(settings.hotkey || ''),
              type: 'text', defaultValue: settings.hotkey || '', placeholder: 'Ctrl+Alt+I',
              disabled: busy, spellCheck: false,
              style: { width: 130, height: 28, padding: '0 8px', borderRadius: 7, fontSize: 12, border: '1px solid rgba(127,127,127,0.35)', background: 'transparent', color: 'inherit' },
              onKeyDown: event => { if (event && event.key === 'Enter') { event.preventDefault(); void update({ hotkey: String(event.target.value || '').trim() }); } },
            }),
            h('button', {
              type: 'button', disabled: busy,
              onClick: event => {
                const input = event && event.currentTarget && event.currentTarget.previousElementSibling;
                void update({ hotkey: String((input && input.value) || '').trim() });
              },
              style: { height: 28, padding: '0 10px', borderRadius: 7, fontSize: 12, cursor: 'pointer', border: '1px solid rgba(127,127,127,0.45)', background: 'transparent', color: 'inherit' },
            }, '保存'),
          ),
        ),
        h('div', { style: { marginTop: 16, paddingTop: 12, borderTop: '1px solid rgba(127,127,127,0.16)' } },
          h('div', { style: { fontSize: 12.5, fontWeight: 700, lineHeight: 1.5 } }, '思考视图'),
          h('div', { style: { ...hintStyle, marginTop: 2 } }, '与思考视图插件共用同一份设置；这里改完，右侧「思考」标签页和输入框旁的旁白行会立即同步。'),
        ),
        h(SwitchRow, {
          label: '显示「思考」标签页',
          hint: '关掉后右侧不再出现「思考」标签页；输入框上方的旁白行由下面一项单独控制。',
          value: thinkPrefs.panel, onChange: value => setThink('panel', value),
        }),
        h(SwitchRow, {
          label: '输入框上方显示旁白行',
          hint: '这一行还带着「⏸ 打断」按钮，点开才能给正在跑的这轮发话。',
          value: thinkPrefs.dock, onChange: value => setThink('dock', value),
        }),
        h(SwitchRow, {
          label: '显示思考原文',
          hint: '关掉后只留旁白与时间轴，不显示每步的英文/中文原文卡片。',
          value: thinkPrefs.showRaw, onChange: value => setThink('showRaw', value),
        }),
        h('div', { style: rowStyle },
          h('div', { style: { flex: 1, minWidth: 0 } },
            h('div', { style: labelStyle }, '时间轴行数'),
            h('div', { style: hintStyle }, '面板里「最近的动作与想法」最多显示多少行；按轮分组，太长会先挤掉动作行。'),
          ),
          h('div', { style: { display: 'flex', gap: 6, flex: 'none', marginTop: 3 } },
            ...ROW_CHOICES.map(rows => h('button', {
              key: rows, type: 'button',
              'aria-pressed': thinkPrefs.timelineRows === rows ? 'true' : 'false',
              onClick: () => setThink('timelineRows', rows),
              style: {
                minWidth: 40, height: 28, padding: '0 9px', borderRadius: 7, cursor: 'pointer',
                border: '1px solid ' + (thinkPrefs.timelineRows === rows ? 'rgba(64,158,255,0.95)' : 'rgba(127,127,127,0.35)'),
                background: thinkPrefs.timelineRows === rows ? 'rgba(64,158,255,0.16)' : 'transparent',
                color: 'inherit', fontSize: 12, fontWeight: thinkPrefs.timelineRows === rows ? 600 : 400,
              },
            }, String(rows))),
          ),
        ),
        error ? h('div', { style: { fontSize: 11.5, color: '#ff8080', marginTop: 6 } }, error) : null,
        h('div', { style: { fontSize: 10.5, opacity: 0.45, marginTop: 8 } }, '设置保存在 %APPDATA%\\DshIsland\\settings.json'),
      );
    }

    return {
      inject: ['slots'],
      apply(ctx) {
        const disposers = [];
        const keepDisposer = dispose => { if (typeof dispose === 'function') disposers.push(dispose); };
        if (typeof ctx.effect === 'function') {
          ctx.effect(() => () => {
            for (const dispose of disposers.splice(0)) { try { dispose(); } catch {} }
          });
        }
        keepDisposer(ctx.slots.inject('settings.section', () => ctx.slots.register({
          name: 'settings.section',
          id: 'dsh-island-thinking',
          order: 70,
          label: () => '灵动岛 · 思考',
        }, SettingsCard)));
        keepDisposer(ctx.slots.inject('plugins.bundle.config', () => ctx.slots.register({
          name: 'plugins.bundle.config', key: 'dsh-island-thinking',
        }, SettingsCard)));
      },
    };
    })();

    const thinking = (() => {
    const React = require('react');
    const h = React.createElement;
    const inject = ['slots'];

    // 文案直接写死中文：宿主的 locale 字典按扁平 key 解析，嵌套字典会回落成原始 key。
    const L = {
      label: '思考',
      title: '思考旁白',
      empty: '这个会话还没有旁白。每次调用工具时，这里会出现一句"正在做什么"。',
      currentLabel: '此刻',
      timelineLabel: '最近的动作与想法（最新在上 · 💬 动作 / 💭 刚想到）',
      endedLabel: '这一轮结束了',
      endedPrev: prev => '刚才：' + prev,
      note: '旁白来自工具调用事件（tool/call 的工具名与参数），不调用模型；「刚想到」的中文来自本地 thoughts.json，由助手离线下写，没写过的段落只显示英文原文。思考原文在每步结束后整段到达，所以"在做什么"是实时的，"想了什么"会滞后一步。',
      rawLabel: '思考原文',
      rawEmpty: '还没有落到日志里的思考原文。',
      older: n => '还有更早的 ' + n + ' 段未展示（更早原文不再保留，以控制会话体积）',
      waiting: '刚想完，还没有新动作',
      idle: '安静下来了，等下一步',
      dockIdle: '这一轮结束了',
      errorPrefix: '⚠️ ',
      dockError: '这一步报错了，正在处理',
      steerTitle: '给正在跑的我发一句（会打断当前轮）',
      steerPlaceholder: '例如：先别查了，直接给结论',
      steerToggle: '⏸ 打断',
      steerClose: '收起',
      steerSend: '发送',
      steerSending: '发送中…',
      steerSent: '已发送，我会在当前轮里看到',
      steerNoSession: '拿不到会话 id，发送不可用',
      steerUnavailable: '客户端没有暴露 sessions 服务，发送不可用（宿主接口待确认）',
      sendFailed: reason => '发送失败：' + reason,
      foldOpen: '展开原文',
      foldClose: '收起原文',
      thinking: '正在想…',
      turnDivider: n => '第 ' + n + ' 轮',
      missingZh: n => '其中 ' + n + ' 段还没有中文（助手补过摘要后才会显示）',
      rawOff: '思考原文已在设置里关掉（设置 → 插件 → 思考视图）。',
      stats: (n, chars) => {
        const total = Number.isSafeInteger(n) ? n : 0;
        const c = typeof chars === 'number' && chars > 0 ? chars : 0;
        const human = c >= 10000 ? (c / 10000).toFixed(1) + ' 万字' : c + ' 字';
        return '共 ' + total + ' 段 · 约 ' + human;
      },
    };

    // apply() 里拿到的客户端上下文；插槽组件的 props 只有 sessionId，服务要自己从 ctx 上找。
    let appCtx = null;

    // ── 显示偏好：与 island 模块共用 sharedThinkStore ──
    const PREF_PANEL = sharedThinkStore.keys.panel;
    const PREF_DOCK = sharedThinkStore.keys.dock;
    const PREF_RAW = sharedThinkStore.keys.showRaw;
    const ROW_CHOICES = sharedThinkStore.ROW_CHOICES;
    const prefs = sharedThinkStore.prefs;
    const prefListeners = sharedThinkStore.listeners;
    let syncMounts = () => {};

    const readLS = sharedThinkStore.readBool;
    const readRowsLS = sharedThinkStore.readRows;
    const addWindowListener = sharedThinkStore.addWindowListener;
    const notifyPrefs = sharedThinkStore.notify;
    const adoptSection = sharedThinkStore.adopt;
    const THINK_PREFS_EVENT = sharedThinkStore.event;

    function resolveSessions() {
      const ctx = appCtx;
      if (ctx === null) return null;
      const candidates = [];
      try { candidates.push(ctx.sessions); } catch {}
      try { candidates.push(typeof ctx.get === 'function' ? ctx.get('sessions') : undefined); } catch {}
      try { candidates.push(ctx.reflect && typeof ctx.reflect.get === 'function' ? ctx.reflect.get('sessions') : undefined); } catch {}
      try { candidates.push(ctx.root && ctx.root.sessions); } catch {}
      for (const item of candidates) {
        if (item && typeof item.retain === 'function') return item;
      }
      return null;
    }

    function formatClock(at) {
      if (typeof at !== 'number' || !Number.isFinite(at)) return '';
      try {
        return new Date(at).toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' });
      } catch {
        return '';
      }
    }

    const rootStyle = { display: 'flex', flexDirection: 'column', gap: 10, padding: '12px 14px', height: '100%', boxSizing: 'border-box', overflowY: 'auto', fontSize: 13, lineHeight: 1.65 };
    const headStyle = { display: 'flex', alignItems: 'baseline', justifyContent: 'space-between', gap: 8 };
    const titleStyle = { fontSize: 14, fontWeight: 600 };
    const currentStyle = { borderLeft: '3px solid rgba(127,127,127,0.5)', padding: '6px 0 6px 12px', fontSize: 15, lineHeight: 1.6 };
    const currentLabelStyle = { fontSize: 11, fontWeight: 600, opacity: 0.72, marginBottom: 2 };
    const streamRowStyle = { display: 'flex', gap: 8, fontSize: 12.5, padding: '2px 0', opacity: 0.95 };
    const thoughtRowStyle = { display: 'flex', gap: 8, fontSize: 13, padding: '3px 0', alignItems: 'baseline' };
    const zhStyle = { fontStyle: 'normal', fontSize: 12.5, opacity: 1, margin: '0 0 2px', color: 'inherit' };
    const streamWantStyle = { flex: 'none', width: 14, opacity: 0.62 };
    const blockLabelStyle = { fontSize: 12, fontWeight: 600, opacity: 0.8, margin: '2px 0 4px' };
    const turnDividerStyle = { display: 'flex', alignItems: 'center', gap: 8, margin: '8px 0 2px', fontSize: 11.5, fontWeight: 600, opacity: 0.6 };
    const cardStyle = { border: '1px solid rgba(127,127,127,0.3)', borderRadius: 8, padding: '8px 10px', marginBottom: 8 };
    const textStyle = { whiteSpace: 'pre-wrap', wordBreak: 'break-word', fontFamily: 'inherit', margin: '4px 0 0', maxHeight: 260, overflowY: 'auto' };
    const previewStyle = { whiteSpace: 'pre-wrap', wordBreak: 'break-word', fontFamily: 'inherit', margin: '4px 0 0', opacity: 0.78, maxHeight: 60, overflow: 'hidden' };
    const noteStyle = { marginTop: 'auto', paddingTop: 10, fontSize: 11.5, opacity: 0.7 };
    const metaStyle = { fontSize: 12, opacity: 0.75 };

    // 与输入框同宽的 dock 规范（同宿主 QueueDock / TodoPanel 的写法）。
    // 岛内（DSH Go 的 webview）不一定有这些 --dsh-composer-* 变量：每个 var 都写兜底，
    // 否则 calc 整条失效、宽度塌成 0，整行既看不见也点不到。
    const dockStyle = {
      boxSizing: 'border-box',
      flex: 'none',
      width: 'calc(100% - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))',
      maxWidth: 'calc(var(--dsh-composer-card-max-width, 100%) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))',
      margin: '0 auto',
      padding: '2px var(--dsh-composer-dock-inset, 12px) 6px',
      display: 'flex',
      alignItems: 'center',
      gap: 8,
      fontSize: 12,
      opacity: 0.9,
      minHeight: 18,
      // 宿主的 composer 浮层默认 pointer-events: none，不显式开回来点不动
      pointerEvents: 'auto',
    };
    const ellipsisStyle = { overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' };

    const steerToggleStyle = { flex: 'none', padding: '1px 8px', fontSize: 11.5, lineHeight: 1.6, borderRadius: 999, border: '1px solid rgba(127,127,127,0.4)', background: 'transparent', color: 'inherit', cursor: 'pointer', opacity: 0.9 };
    const steerRowStyle = { boxSizing: 'border-box', width: 'calc(100% - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))', maxWidth: 'calc(var(--dsh-composer-card-max-width, 100%) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))', margin: '0 auto 6px', padding: '0 var(--dsh-composer-dock-inset, 12px)', display: 'flex', gap: 6, pointerEvents: 'auto' };
    const steerInputStyle = { flex: 1, minWidth: 0, padding: '5px 8px', fontSize: 12, borderRadius: 6, border: '1px solid rgba(127,127,127,0.4)', background: 'transparent', color: 'inherit' };
    const steerButtonStyle = { padding: '5px 12px', fontSize: 12, borderRadius: 6, border: '1px solid rgba(127,127,127,0.45)', background: 'transparent', color: 'inherit', cursor: 'pointer', flex: 'none' };
    const steerMsgStyle = { boxSizing: 'border-box', width: 'calc(100% - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-side-clearance, 0px) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))', maxWidth: 'calc(var(--dsh-composer-card-max-width, 100%) - var(--dsh-composer-dock-inset, 0px) - var(--dsh-composer-dock-inset, 0px))', margin: '0 auto 4px', padding: '0 var(--dsh-composer-dock-inset, 12px)', fontSize: 11.5, opacity: 0.8 };
    const foldBtnStyle = { flex: 'none', padding: '0 6px', fontSize: 11.5, lineHeight: 1.6, borderRadius: 6, border: '1px solid rgba(127,127,127,0.35)', background: 'transparent', color: 'inherit', cursor: 'pointer', opacity: 0.85 };
    function withTimeout(promise, ms) {
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('等待会话句柄超时')), ms);
        Promise.resolve(promise).then(
          value => { clearTimeout(timer); resolve(value); },
          error => { clearTimeout(timer); reject(error); },
        );
      });
    }

    // steer 走会话 prompt 的 steer 模式：打断当前轮。
    // 跨打包边界：本文件跑在宿主渲染侧，看不到岛屿进程，'是否在跑/打断' 由控制服务 index.js 负责；
    // 调整 ready 等待或 steer 语义时，请与 index.js 的 abortSession/ready 超时保持同步。
    async function sendPrompt(sessionId, text) {
      const sessions = resolveSessions();
      if (sessions === null) return { ok: false, message: L.steerUnavailable };
      if (typeof sessionId !== 'string' || sessionId === '') return { ok: false, message: L.steerNoSession };
      let ref = null;
      try {
        ref = sessions.retain(sessionId, { source: 'thinking-view' });
        const held = await withTimeout(ref.ready, 4000);
        const session = held && typeof held.prompt === 'function' ? held : held && (held.session ?? held.binding);
        if (!session || typeof session.prompt !== 'function') throw new Error('拿不到会话句柄');
        await session.prompt([{ type: 'text', text }], 'steer');
        return { ok: true, message: L.steerSent };
      } catch (error) {
        return { ok: false, message: L.sendFailed(error && error.message ? error.message : String(error)) };
      } finally {
        try { if (ref && typeof ref.release === 'function') ref.release(); } catch {}
      }
    }

    function useThinkingView(props) {
      const hook = typeof props.useProjection === 'function' ? props.useProjection : () => null;
      return hook('thinkingLog');
    }

    // 设置卡改时间轴行数/原文开关时，已挂载的面板和 dock 也要重渲染。
    function usePrefsVersion() {
      const [, setVersion] = React.useState(0);
      React.useEffect(() => {
        const listener = () => setVersion(value => value + 1);
        prefListeners.add(listener);
        return () => { prefListeners.delete(listener); };
      }, []);
    }

    // 动作行与「刚想到」分开限额：动作密集的一轮里，如果两边抢同一份名额，
    // 💭 会被「正在读文件…」整片挤掉，而看💭才是这个面板的主功能。
    function timelineOf(view) {
      const total = ROW_CHOICES.indexOf(prefs.timelineRows) >= 0 ? prefs.timelineRows : 24;
      const actionLimit = Math.max(4, Math.round((total * 2) / 3));
      const thoughtLimit = Math.max(2, total - actionLimit);
      const rows = [];
      const lines = view && Array.isArray(view.lines) ? view.lines : [];
      for (const line of lines.slice(0, actionLimit)) {
        if (!line || typeof line.text !== 'string' || line.text === '') continue;
        rows.push({
          kind: 'line',
          at: typeof line.at === 'number' ? line.at : 0,
          turn: Number.isSafeInteger(line.turn) ? line.turn : null,
          text: zhText(line.text),
          failed: line.kind === 'error',
        });
      }
      for (const thought of thoughtsOf(view).slice(0, thoughtLimit)) {
        rows.push({ kind: 'thought', at: typeof thought.at === 'number' ? thought.at : 0, turn: Number.isSafeInteger(thought.turn) ? thought.turn : null, text: thought.zh });
      }
      rows.sort((a, b) => b.at - a.at || (a.kind === 'thought' ? -1 : 1));

      // 按轮分组：最新一轮在最上面，轮次变化处插一条分隔，才看得出哪条属于哪一轮
      const out = [];
      let lastTurn = null;
      for (const row of rows) {
        if (Number.isSafeInteger(row.turn) && row.turn !== 0 && row.turn !== lastTurn) {
          out.push({ kind: 'turn', turn: row.turn, at: row.at });
          lastTurn = row.turn;
        }
        out.push(row);
      }
      return out;
    }

    // 旧数据里可能存着"正在调用 mcp__xxx"这种英文工具名，渲染时兜底翻成中文
    function zhText(text) {
      const raw = typeof text === 'string' ? text : '';
      if (!raw.startsWith('正在调用 ')) return raw;
      const tool = raw.slice('正在调用 '.length).trim();
      if (tool === '') return raw;
      return tool.startsWith('mcp__') ? '正在操作桌面窗口' : '正在调用工具';
    }

    function thoughtsOf(view) {
      return view && Array.isArray(view.thoughts) ? view.thoughts : [];
    }

    function narrationText(view) {
      const narration = view && view.narration ? view.narration : null;
      if (narration && typeof narration.text === 'string' && narration.text !== '') {
        return (narration.kind === 'error' ? L.errorPrefix : '') + zhText(narration.text);
      }
      // 一轮结束（idle）后投影不再给 narration，但「刚才：…」还要说清最后做了什么：
      // 退到旁白流水里最新的一条（view.lines 是最新在前），别退成「刚想完，还没有新动作」。
      const lines = view && Array.isArray(view.lines) ? view.lines : [];
      for (const line of lines) {
        if (line && typeof line.text === 'string' && line.text !== '') {
          return (line.kind === 'error' ? L.errorPrefix : '') + zhText(line.text);
        }
      }
      const segments = view && Array.isArray(view.recent) ? view.recent : [];
      if (segments.length > 0) return L.waiting;
      return '';
    }

    // 思考原文卡片：默认折叠，只给一行预览，点「展开原文」才铺开整段。
    function RawCard(props) {
      const segment = props.segment;
      const [open, setOpen] = React.useState(false);
      const text = String(segment.text || '');
      const preview = text.length > 160 ? text.slice(0, 160) + ' …' : text;
      return h('div', { style: cardStyle },
        h('div', { style: { display: 'flex', alignItems: 'baseline', justifyContent: 'space-between', gap: 8 } },
          h('div', { style: metaStyle }, formatClock(segment.at)),
          h('button', { style: foldBtnStyle, onClick: () => setOpen(value => !value) }, open ? L.foldClose : L.foldOpen),
        ),
        typeof segment.zh === 'string' && segment.zh !== '' ? h('div', { style: zhStyle }, '💭 ' + segment.zh) : null,
        open ? h('div', { style: textStyle }, text + (segment.truncated ? ' …' : '')) : h('div', { style: previewStyle }, preview),
      );
    }

    function ThinkingPanel(props) {
      const view = useThinkingView(props);
      usePrefsVersion();
      const segments = view && Array.isArray(view.recent) ? view.recent : [];
      const lines = view && Array.isArray(view.lines) ? view.lines : [];
      const current = narrationText(view);

      if (segments.length === 0 && lines.length === 0) {
        return h('div', { style: { ...rootStyle, opacity: 0.9 } },
          h('div', { style: headStyle }, h('div', { style: titleStyle }, L.title)),
          h('div', { style: metaStyle }, L.empty),
          h('div', { style: noteStyle }, L.note),
        );
      }

      const ended = Boolean(view && view.idle === true);
      const currentBlock = ended
        ? h('div', { key: 'current' },
            h('div', { style: currentLabelStyle }, L.currentLabel),
            h('div', { style: currentStyle }, L.endedLabel),
            current === '' ? null : h('div', { style: { fontSize: 12, opacity: 0.75, paddingLeft: 12 } }, L.endedPrev(current)),
          )
        : current === '' ? null : h('div', { key: 'current' },
            h('div', { style: currentLabelStyle }, L.currentLabel),
            h('div', { style: currentStyle }, current),
          );

      const rows = timelineOf(view);

      const timeline = rows.length === 0 ? null : h('div', { key: 'timeline' },
        h('div', { style: blockLabelStyle }, L.timelineLabel),
        ...rows.map((row, index) => row.kind === 'turn'
          ? h('div', { key: 'tl-' + index, style: turnDividerStyle }, L.turnDivider(row.turn))
          : h('div', { key: 'tl-' + index, style: row.kind === 'thought' ? thoughtRowStyle : streamRowStyle },
            h('span', { style: streamWantStyle }, row.kind === 'thought' ? '💭' : row.failed ? '⚠' : '·'),
            h('span', { style: { flex: 'none', opacity: 0.6, fontSize: 11.5 } }, formatClock(row.at)),
            h('span', { style: { flex: 1, minWidth: 0, opacity: row.kind === 'thought' ? 1 : 0.92 } }, row.text),
          )),
      );

      const turns = [];
      for (const segment of segments) {
        const last = turns[turns.length - 1];
        if (last && last.turn === segment.turn) last.segments.push(segment);
        else turns.push({ turn: segment.turn, segments: [segment] });
      }
      // 中文缺失提示：摘要由助手离线补，界面不提示的话用户看到英文原文会以为坏了
      const missingZh = segments.filter(segment => typeof segment.zh !== 'string' || segment.zh === '').length;

      const raw = segments.length === 0 ? null : h('div', { key: 'raw' },
        h('div', { style: blockLabelStyle }, L.rawLabel),
        missingZh === 0 ? null : h('div', { style: { ...metaStyle, marginBottom: 6 } }, L.missingZh(missingZh)),
        ...turns.map(group => h('div', { key: 'turn-' + group.turn },
          ...group.segments.map(segment => h(RawCard, { key: 'seg-' + group.turn + '-' + segment.step, segment })),
        )),
        view && view.omitted > 0 ? h('div', { style: metaStyle }, L.older(view.omitted)) : null,
      );

      return h('div', { style: rootStyle },
        h('div', { style: headStyle },
          h('div', { style: titleStyle }, L.title),
          view && view.count > 0 ? h('div', { style: metaStyle }, L.stats(view.count, view.totalChars)) : null,
        ),
        currentBlock,
        timeline,
        prefs.showRaw === false
          ? h('div', { key: 'raw-off', style: metaStyle }, L.rawOff)
          : raw === null ? h('div', { key: 'raw-empty', style: metaStyle }, L.rawEmpty) : raw,
        h('div', { style: noteStyle }, L.note),
      );
    }

    // 输入框上方那行：先给旁白，右侧挂一个「⏸ 打断」，点开才展开输入框。
    // 这样面板顶部不再被一个常驻输入框占住，而打断入口仍然贴着输入框、随手可点。
    function ThinkingDock(props) {
      const sessionId = typeof props.sessionId === 'string' ? props.sessionId : '';
      const view = useThinkingView(props);
      usePrefsVersion();
      const [open, setOpen] = React.useState(false);
      const [text, setText] = React.useState('');
      const [sent, setSent] = React.useState(false);
      const [state, setState] = React.useState({ busy: false, message: '', ok: null });

      const narration = view && view.narration ? view.narration : null;
      const thoughts = thoughtsOf(view);
      const latest = thoughts.length === 0 ? null : thoughts[0];
      const idle = Boolean(view && view.idle === true);
      // 打断入口一轮只给一次：发送成功后本轮收起按钮，等这一轮结束（idle）再复位。
      React.useEffect(() => { if (idle) setSent(false); }, [idle]);
      if (!prefs.dock) return null;
      // 宿主自起的后台记账轮（只有 mnemon_* 之类）：别把上一轮的「刚想到」挂上去，说「正在想…」即可
      const quiet = Boolean(view && view.quiet === true);
      // 宿主还在跑旧投影时 narration 可能残留上一轮的话，这一端再兜一次
      const hasNarration = Boolean(!idle && !quiet && narration && typeof narration.text === 'string' && narration.text !== '');
      const segments = view && Array.isArray(view.recent) ? view.recent : [];
      // view.recent 按时间正序（最旧在前），最新一段在末尾；取错端会让「已翻译」判断永不成立
      const newest = segments.length === 0 ? null : segments[segments.length - 1];

      const newestTranslated = Boolean(latest && newest
        && latest.turn === newest.turn && latest.step === newest.step);

      let dockText = '';
      if (idle && !hasNarration) dockText = '💬 ' + L.dockIdle;
      else if (quiet && !hasNarration) dockText = '💬 ' + L.thinking;
      else if (latest && newestTranslated && (!hasNarration || (typeof latest.at === 'number' && typeof narration.at === 'number' && latest.at >= narration.at))) dockText = '💭 ' + latest.zh;
      else if (!hasNarration) dockText = latest ? '💭 ' + latest.zh : segments.length > 0 ? '💬 ' + L.waiting : '';
      else dockText = narration.kind === 'error' ? L.errorPrefix + L.dockError : '💬 ' + zhText(narration.text);

      // 正在跑但还没有旁白也要留一行：一轮刚开头、或这一轮只跑了 mnemon_* 这类后台记账动作，
      // 那几秒（0.9.0 之前是整轮）都点不到「⏸ 打断」。说「正在想…」比显示上一句「正在收子代理结果」诚实。
      // view 为 null 表示宿主根本没有投影（老宿主 / 服务没起来）：此时不留空行，别假装在跑。
      if (dockText === '' && !idle && view) dockText = '💬 ' + L.thinking;

      // 这一轮结束就整行收起：面板上不挂已经过期的那句旁白；没话可说的空行也不占位
      if (idle && !open) return null;
      if (dockText === '' && !open) return null;

      const submit = async () => {
        const value = String(text || '').trim();
        if (value === '' || state.busy) return;
        setState({ busy: true, message: L.steerSending, ok: null });
        const result = await sendPrompt(sessionId, value);
        setState({ busy: false, message: result.message, ok: result.ok });
        if (result.ok) { setText(''); setOpen(false); setSent(true); }
      };

      return h(React.Fragment, null,
        h('div', { style: dockStyle, title: L.steerTitle },
          h('span', { style: { ...ellipsisStyle, flex: 1, minWidth: 0 } }, dockText),
          sent ? null : h('button', { style: steerToggleStyle, title: L.steerTitle, onClick: () => setOpen(value => !value) }, open ? L.steerClose : L.steerToggle),
        ),
        open ? h('div', { style: steerRowStyle },
          h('input', {
            style: steerInputStyle,
            value: text,
            placeholder: L.steerPlaceholder,
            autoFocus: true,
            onChange: event => setText(event && event.target ? event.target.value : ''),
            onKeyDown: event => { if (event.key === 'Enter') { event.preventDefault(); void submit(); } },
          }),
          h('button', { style: steerButtonStyle, disabled: state.busy, onClick: () => { void submit(); } }, L.steerSend),
        ) : null,
        state.message === '' ? null : h('div', { style: steerMsgStyle }, state.message),
      );
    }

    const TAB_SPEC = {
      name: 'conversation.view',
      id: 'thinking',
      order: 41,
      label: () => L.label,
      inject: sessionId => ({ sessionId }),
    };

    const DOCK_SPEC = {
      name: 'conversation.input.dock',
      id: 'thinking-view-summary',
      order: 6,
      inject: sessionId => ({ sessionId }),
    };

    function apply(ctx) {
      appCtx = ctx;

      let disposeTab = null;
      let disposeDock = null;
      const thinkDisposers = [];

      const mountTab = () => {
        if (disposeTab !== null) return;
        disposeTab = ctx.slots.inject(TAB_SPEC.name, () => ctx.slots.register(TAB_SPEC, ThinkingPanel));
      };
      const unmountTab = () => {
        if (disposeTab === null) return;
        try { disposeTab(); } catch {}
        disposeTab = null;
      };
      const mountDock = () => {
        if (disposeDock !== null) return;
        disposeDock = ctx.slots.inject(DOCK_SPEC.name, () => ctx.slots.register(DOCK_SPEC, ThinkingDock));
      };
      const unmountDock = () => {
        if (disposeDock === null) return;
        try { disposeDock(); } catch {}
        disposeDock = null;
      };

      syncMounts = () => {
        try { if (prefs.panel) mountTab(); else unmountTab(); } catch (error) { console.error('[thinking-view] tab toggle failed:', error && error.message); }
        try { if (prefs.dock) mountDock(); else unmountDock(); } catch (error) { console.error('[thinking-view] dock toggle failed:', error && error.message); }
      };

      // 合并后统一使用灵动岛的设置卡，不再注册独立的思考视图设置卡。
      // thinking-view 未注册宿主 configForms 命名空间；偏好以 localStorage + 同窗口事件为准。
      thinkDisposers.push(addWindowListener(THINK_PREFS_EVENT, event => {
        adoptSection(event && event.detail);
        notifyPrefs();
        try { syncMounts(); } catch {}
      }));
      thinkDisposers.push(addWindowListener('storage', event => {
        if (!event || typeof event.key !== 'string' || event.key.indexOf('dsh-thinking-view.') !== 0) return;
        adoptSection({
          showPanel: readLS(PREF_PANEL, prefs.panel),
          showDock: readLS(PREF_DOCK, prefs.dock),
          showRaw: readLS(PREF_RAW, prefs.showRaw),
          timelineRows: readRowsLS(prefs.timelineRows),
        });
        notifyPrefs();
        try { syncMounts(); } catch {}
      }));
      if (typeof ctx.effect === 'function') {
        ctx.effect(() => () => {
          for (const dispose of thinkDisposers.splice(0)) { try { dispose(); } catch {} }
          unmountTab();
          unmountDock();
        });
      }

      try {
        syncMounts();
      } catch (error) {
        console.error('[thinking-view] initial mount failed:', error && error.message);
        // 最后的兜底：按老办法直接注册，至少面板还在；返回值也要纳入卸载。
        try { if (disposeTab === null) disposeTab = ctx.slots.inject(TAB_SPEC.name, () => ctx.slots.register(TAB_SPEC, ThinkingPanel)); } catch {}
        try { if (disposeDock === null) disposeDock = ctx.slots.inject(DOCK_SPEC.name, () => ctx.slots.register(DOCK_SPEC, ThinkingDock)); } catch {}
      }
    }

    return { apply, inject };
    })();

    const applyCombined = ctx => {
      try { island.apply(ctx); } catch (error) { console.error('[dsh-island-thinking] island apply failed:', error && error.message); }
      try { thinking.apply(ctx); } catch (error) { console.error('[dsh-island-thinking] thinking apply failed:', error && error.message); }
    };
    return { inject: ['slots'], apply: applyCombined };
  },
});
