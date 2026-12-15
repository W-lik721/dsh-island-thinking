import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const code = readFileSync(path.join(here, 'client.js'), 'utf8');
const start = code.indexOf('function ThinkingDock');
const end = code.indexOf('const TAB_SPEC', start);
if (start < 0 || end < 0) throw new Error('ThinkingDock block not found');
const block = code.slice(start, end);
const guard = block.indexOf('if (!prefs.dock) return null;');
const lastEffect = block.lastIndexOf('React.useEffect');
const checks = {
  blockFound: block.length > 100,
  guardAfterAllHooks: guard > lastEffect && lastEffect >= 0,
  noEarlyVisibleReturn: !block.includes('const visible = prefs.dock;') && !block.includes('if (!visible) return null;'),
  singleGuard: block.split('if (!prefs.dock) return null;').length === 2,
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
