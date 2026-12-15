import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const { controlPortForEnv, CONTROL_PORT } = await import('./index.js?port-single=' + Date.now());
const client = readFileSync(path.join(here, 'client.js'), 'utf8');
const checks = {
  productionFixed: CONTROL_PORT === 47913 && controlPortForEnv({}) === 47913,
  productionIgnoresEnv: controlPortForEnv({ DSH_ISLAND_CONTROL_PORT: '51234' }) === 47913,
  testModeUsesEnv: controlPortForEnv({ DSH_ISLAND_TEST_MODE: '1', DSH_ISLAND_CONTROL_PORT: '51234' }) === 51234,
  testModeRejectsBadPort: controlPortForEnv({ DSH_ISLAND_TEST_MODE: '1', DSH_ISLAND_CONTROL_PORT: '0' }) === 47913,
  clientUsesFixedApi: client.includes("const API = 'http://127.0.0.1:47913';"),
  clientHasNoRuntimeOverride: !client.includes('__DSH_ISLAND_CONTROL_API__') && !client.includes('DSH_ISLAND_CONTROL_PORT'),
};
checks.all = Object.values(checks).every(Boolean);
console.log(JSON.stringify(checks, null, 2));
process.exit(checks.all ? 0 : 1);
