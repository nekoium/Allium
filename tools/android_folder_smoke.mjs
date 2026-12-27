// Destructive only inside a dedicated English Pixel 6 AVD named Allium47Saf.
// Uses the real DocumentsUI picker and external-storage provider, not a mock.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { setTimeout as wait } from 'node:timers/promises';
import { promisify } from 'node:util';

const serial = process.argv[2];
assert.match(serial, /^emulator-\d+$/);
const pkg = 'dev.nekoium.allium';
const adb = async (...args) => (await promisify(execFile)('adb', ['-s', serial, ...args],
  { windowsHide: true, timeout: 30000, maxBuffer: 8 << 20 })).stdout.trim();
const shell = (...args) => adb('shell', ...args);
assert.equal(await shell('getprop', 'ro.boot.qemu.avd_name'), 'Allium47Saf');
assert(Number(await shell('getprop', 'ro.build.version.sdk')) >= 35);
assert.match(await shell('wm', 'size'), /1080x2400$/);
assert.match(await shell('wm', 'density'), /420$/);
await shell('run-as', pkg, 'id');
const folder = `Batch${Date.now()}`;
const tree = `/sdcard/Documents/${folder}`;
const xmlPath = `/sdcard/${folder}.xml`;
const running = async () => (await shell('dumpsys', 'activity', 'services', pkg)).includes('isForeground=true');
const home = () => shell('input', 'keyevent', 'HOME');
const launch = () => shell('am', 'start', '-n', pkg + '/.MainActivity');
const count = async () => Number(await shell(`cd ${tree}/files && ls | wc -l`));
const setting = (op, ...args) => shell('device_config', op, 'activity_manager', 'data_sync_fgs_timeout_duration', ...args);
const original = await setting('get');
async function until(probe, description, timeout = 60000) {
  const deadline = Date.now() + timeout;
  do {
    const value = await probe();
    if (value) return value;
    await wait(300);
  } while (Date.now() < deadline);
  throw Error('Timed out waiting for ' + description);
}
async function button(label, tap = true) {
  const node = await until(async () => {
    const xml = await shell(`: > ${xmlPath}; uiautomator dump ${xmlPath} >/dev/null; cat ${xmlPath}`);
    return xml.split('<node ').find(s => s.toLowerCase().includes(`content-desc="${label.toLowerCase()}"`) ||
      s.toLowerCase().includes(`text="${label.toLowerCase()}"`));
  }, label);
  if (!tap) return;
  assert.match(node, /enabled="true"/);
  const [, x, y, r, b] = node.match(/bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]/).map(Number);
  await shell('input', 'tap', (x + r) >> 1, (y + b) >> 1);
}
async function seed(n) {
  // Only 64-hex .bin names older than five minutes are eligible. Leave a live control.
  await shell(`cd ${tree}/files && printf '%064d.bin\\n' $(seq 1 ${n}) | xargs -n 100 touch -t 202001010101`);
  await shell(`cd ${tree}/files && touch ${'e'.repeat(64)}.bin`);
  assert.equal(await count(), n + 1);
}
async function start() {
  await launch();
  await button('Start', false);
  assert.equal(await running(), false, 'resume must not start the service');
  await button('Start');
  await until(running, 'manual foreground service');
  await home();
}
async function inFlight() {
  const initial = await count();
  await until(async () => (await count()) < initial - 2, 'background deletions');
  assert(await running());
  const current = await count();
  assert(current > 1);
  console.log('Active prune after Home:', initial, '→', current);
}
async function assertStopped(reason) {
  await until(async () => !await running(), reason, 22000);
  const remaining = await count();
  assert(remaining > 1, 'must stop mid-batch');
  await wait(5000);
  const later = await count();
  assert(later >= remaining - 1 && later <= remaining, 'old batch continued deleting');
  assert.equal(await running(), false);
  console.log('PASS', reason, 'remaining at stop / five seconds later:', remaining, '/', later);
}
try {
  assert.equal(await shell('pm', 'clear', pkg), 'Success');
  await shell('pm', 'grant', pkg, 'android.permission.POST_NOTIFICATIONS');
  await shell(`mkdir ${tree}`);
  await launch();
  await wait(8000);
  await button('Settings');
  await button('Syncthing');
  await wait(2500);
  await shell('input', 'tap', 952, 977); // Empty directory field, 1080×2400 @ 420 dpi.
  await button('Documents');
  await button(folder);
  await button('Use this folder');
  await button('Allow');
  console.log('Granted test tree', folder);
  await until(async () => (await shell(`test -d ${tree}/files && echo ready || true`)) === 'ready', 'first folder pass');
  assert.equal(await running(), false);
  await home();
  await wait(1500);
  await seed(1200);
  await start();
  await inFlight();
  await shell('cmd', 'statusbar', 'expand-notifications');
  await button('Syncing in background · Up to 15 minutes', false);
  if (!(await shell(`cat ${xmlPath}`)).includes('text="Stop"')) await button('Expand');
  await button('Stop');
  await assertStopped('notification Stop');
  await shell('cmd', 'statusbar', 'collapse');
  await setting('put', '15000');
  await start();
  await inFlight();
  await assertStopped('platform timeout');
  const log = await adb('logcat', '-d', '-t', '1500', '-s', 'ActivityManager');
  assert.match(log, /FGS \(dataSync\) timed out: .*dev.nekoium.allium/);
  if (original === 'null') await setting('delete'); else await setting('put', original);
  // Use a fresh, much smaller batch for the last run. No force-stop between sessions.
  await shell(`cd ${tree} && mv files interrupted && mkdir files`);
  await seed(60);
  await start();
  await until(async () => !await running(), 'new pass completion', 60000);
  assert.equal(await shell(`ls ${tree}/files`), 'e'.repeat(64) + '.bin');
  console.log('PASS new session completed, recent control retained');
} finally {
  if (original === 'null') await setting('delete'); else await setting('put', original);
  await shell('cmd', 'statusbar', 'collapse');
  await shell('rm', '-f', xmlPath);
}
