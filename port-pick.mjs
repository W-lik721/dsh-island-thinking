import net from 'node:net';

// Windows 的 WinNAT/Hyper-V 会保留若干动态端口段，随机挑的端口可能直接 listen EACCES，
// 让测试偶发崩溃（不是插件的问题）。这里先真绑一次，只有绑得上的端口才交给 index.js。
export async function pickPort(attempts = 40) {
  for (let i = 0; i < attempts; i++) {
    const port = 49_152 + Math.floor(Math.random() * (65_000 - 49_152));
    const ok = await new Promise(resolve => {
      const probe = net.createServer();
      let settled = false;
      const done = value => { if (!settled) { settled = true; resolve(value); } };
      probe.once('error', () => { try { probe.close(); } catch {} done(false); });
      probe.listen(port, '127.0.0.1', () => probe.close(() => done(true)));
    });
    if (ok) return port;
  }
  throw new Error('no bindable loopback port found');
}
