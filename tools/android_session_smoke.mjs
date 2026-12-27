// Run only on the disposable Allium47 emulator described in docs/ANDROID-SESSIONS.md.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { setTimeout as wait } from 'node:timers/promises';
import { promisify } from 'node:util';

const serial = process.argv[2];
assert.match(serial, /^emulator-\d+$/);
const pkg = 'dev.nekoium.allium';
const adb = async (...args) => (await promisify(execFile)('adb', ['-s', serial, ...args],
  { windowsHide: true, maxBuffer: 8 << 20, timeout: 20000 })).stdout.trim();
const shell = (...args) => adb('shell', ...args);
assert.match(await shell('getprop', 'ro.boot.qemu.avd_name'), /^Allium47(Batch)?$/);
const cap = process.argv.includes('--cap');
await shell('run-as', pkg, 'id'); // Refuse a non-debuggable install before pm clear.
const api = Number(await shell('getprop', 'ro.build.version.sdk'));
const running = async () => (await shell('dumpsys', 'activity', 'services', pkg)).includes('isForeground=true');
const launch = () => shell('am', 'start', '-n', pkg + '/.MainActivity');
const home = () => shell('input', 'keyevent', 'HOME');
async function until(probe, description, ms = 20000) {
  const end = Date.now() + ms;
  do {
    if (await probe()) return;
    await wait(400);
  } while (Date.now() < end);
  throw Error('Timed out waiting for ' + description);
}
async function button(label, tap = true) {
  let node;
  await until(async () => {
    const xml = await shell(': > /sdcard/allium47.xml; uiautomator dump /sdcard/allium47.xml >/dev/null; cat /sdcard/allium47.xml');
    node = xml.split('<node ').find(s => s.includes(`content-desc="${label}"`) || s.includes(`text="${label}"`));
    return node;
  }, label);
  if (tap) {
    assert.match(node, /enabled="true"/);
    const [, x, y, r, b] = node.match(/bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]/).map(Number);
    await shell('input', 'tap', (x + r) >> 1, (y + b) >> 1);
  }
  return node;
}
async function start() {
  assert.equal(await running(), false);
  await button('Start');
  await until(running, 'foreground service');
}
const stopped = ms => until(async () => !await running(), 'service removal', ms);
const timeout = 'data_sync_fgs_timeout_duration';
const setting = (...args) => shell('device_config', args[0], 'activity_manager', timeout, ...args.slice(1));
const original = await setting('get');
const port = 'tcp:19477';
assert(!(await adb('reverse', '--list')).includes(port));
const file = Buffer.alloc(24 << 20, 47);
const hash = createHash('sha256').update(file).digest('hex');
const card = { schema: 1, id: randomUUID(), writer: randomUUID(), revision: 1, timestamp: Date.now(),
  kind: 'file', deleted: false, name: 'Fixture.bin', file: hash + '.bin', size: file.length };
let connected = false, requests = 0, sent = 0, slow = true;
const peer = createServer((req, res) => {
  requests++;
  req.resume();
  if (!connected) return res.writeHead(503).end();
  if (req.url === '/v1/records') {
    res.setHeader('x-allium-files', '1');
    res.setHeader('x-allium-large-files', '1');
    return res.end(req.method === 'GET' ? JSON.stringify([card]) : '');
  }
  if (req.url !== '/v1/files/' + card.file) return res.writeHead(404).end();
  res.setHeader('Content-Length', file.length);
  if (!slow) return res.end(file);
  const timer = setInterval(() => {
    res.write(file.subarray(sent, sent += cap ? 16384 : 65536));
    if (sent >= file.length) res.end();
  }, cap ? 700 : 150);
  res.on('close', () => clearInterval(timer));
});
await new Promise((resolve, reject) => peer.once('error', reject).listen(19477, '127.0.0.1', resolve));
async function exercise() {
  console.log('API', api, 'disposable AVD: clearing debug app data');
  assert.equal(await shell('pm', 'clear', pkg), 'Success');
  const permission = action => shell('pm', action, pkg, 'android.permission.POST_NOTIFICATIONS');
  if (api >= 33) await permission('grant');
  await launch();
  await button('Settings');
  assert.match(await button('Start', false), /enabled="false"/);
  const config = 'files/Allium/config.json';
  for (const chosen of [false, true]) {
    await shell('am', 'force-stop', pkg);
    const data = JSON.parse(await shell('run-as', pkg, 'cat', config));
    Object.assign(Object.values(data)[0], { peers: [{ address: 'http://127.0.0.1:19477', key: 't'.repeat(32) }],
      port: 19478, backgroundSync: true, backgroundSyncChosen: chosen });
    const bytes = Buffer.from(JSON.stringify(data)).toString('base64');
    await shell(`run-as ${pkg} sh -c 'echo ${bytes} | base64 -d > ${config}'`);
    await launch();
    await button('Settings');
    await button('Start', false);
    assert.equal(await running(), false);
  }
  console.log('PASS setup and upgrade (inferred and explicit)');
  if (cap) {
    assert.equal(original, 'null', 'Use the unmodified Android time budget');
    await start();
    const started = Date.now();
    await home();
    connected = true;
    await until(() => sent > 0, 'first chunk');
    console.log('Cap test started', new Date(started).toISOString());
    let previous = 0;
    while (Date.now() - started < 890000) {
      await wait(Math.min(60000, 890000 - (Date.now() - started)));
      assert(await running());
      assert(sent > previous && sent < file.length);
      previous = sent;
      console.log('active', Date.now() - started, 'ms;', sent, 'bytes');
    }
    await stopped(25000);
    const elapsed = Date.now() - started;
    assert(elapsed >= 898000 && elapsed < 915000);
    await wait(2500);
    const snapshot = [sent, requests];
    await wait(5000);
    assert.deepEqual([sent, requests], snapshot);
    assert.match(await shell('run-as', pkg, 'ls', 'files/Allium/cards'), new RegExp(card.id));
    console.log('PASS hard cap', elapsed, 'ms;', sent, 'bytes; pending, no further traffic');
    return;
  }
  if (api >= 33) {
    await permission('revoke');
    await shell('pm', 'set-permission-flags', pkg, 'android.permission.POST_NOTIFICATIONS', 'user-fixed');
    await launch();
    await button('Settings');
    assert.match(await button('Start', false), /enabled="false"/);
    assert.equal(await running(), false);
    await shell('pm', 'clear-permission-flags', pkg, 'android.permission.POST_NOTIFICATIONS', 'user-fixed');
    await permission('grant');
    await home();
    await wait(1200);
    await launch();
    console.log('PASS denied; granting alone does not start');
  }
  await start();
  await button('Stop');
  await stopped();
  console.log('PASS app Stop');
  await start();
  await home();
  const idle = Date.now();
  await stopped(70000);
  assert(Date.now() - idle > 50000);
  console.log('PASS idle', Date.now() - idle, 'ms');
  await launch();
  if (api >= 35) {
    await setting('put', '7000');
    await start();
    await home();
    await stopped(15000);
    const log = await adb('logcat', '-d', '-t', '1500', '-s', 'ActivityManager');
    assert.match(log, /FGS \(dataSync\) timed out: .*dev.nekoium.allium/);
    console.log('PASS Android timeout');
    if (original === 'null') await setting('delete'); else await setting('put', original);
    await launch();
  }
  await start();
  await home();
  connected = true;
  await until(() => sent > 1048576, 'payload');
  await shell('cmd', 'statusbar', 'expand-notifications');
  // A separate incoming card may take the expanded slot in the shade.
  await button('Syncing in background · Up to 15 minutes', false);
  const shade = await shell('cat /sdcard/allium47.xml');
  assert.match(shade, /Fixture.bin/);
  if (!shade.includes('text="Stop"')) await button('Expand');
  await button('Stop');
  await stopped();
  await button('Fixture.bin', false);
  await shell('cmd', 'statusbar', 'collapse');
  await wait(2500);
  const before = requests;
  await wait(4500);
  assert.equal(requests, before);
  assert.match(await shell('run-as', pkg, 'ls', 'files/Allium/cards'), new RegExp(card.id));
  console.log('PASS notification Stop during transfer, pending retained, no polling;', sent, 'bytes sent');
  connected = false;
  await launch();
  await start();
  await home();
  slow = false;
  connected = true;
  await stopped(45000);
  const digest = await shell('run-as', pkg, 'sha256sum', 'files/Allium/files/' + card.file);
  assert.equal(digest.split(' ')[0], hash);
  await launch();
  await button('Start', false);
  assert.equal(await running(), false);
  console.log('PASS deliberate restart, verified 24 MiB, completion and resume');
}
try {
  await adb('reverse', port, port);
  await exercise();
} finally {
  peer.closeAllConnections();
  peer.close();
  if (!cap && api >= 35) {
    if (original === 'null') await setting('delete'); else await setting('put', original);
  }
  await shell('cmd', 'statusbar', 'collapse');
  await shell('rm', '-f', '/sdcard/allium47.xml');
  await adb('reverse', '--remove', port);
}
