// Windows, API 36 Google APIs x86_64 image already installed. Build the
// synthetic entry point first (see docs/APPLE.md); no personal device is used.
const fs = require('node:fs');
const path = require('node:path');
const net = require('node:net');
const {spawn, spawnSync} = require('node:child_process');
const {setTimeout: delay} = require('node:timers/promises');
const sdk = process.env.ANDROID_HOME || path.join(process.env.LOCALAPPDATA, 'Android', 'Sdk');
const adb = path.join(sdk, 'platform-tools', 'adb.exe');
const emu = path.join(sdk, 'emulator', 'emulator.exe');
const apk = path.resolve('build/app/outputs/flutter-apk/app-debug.apk');
const image = 'system-images/android-36/google_apis/x86_64/';
if (!fs.existsSync(path.join(sdk, image, 'system.img'))) throw Error('Install API 36 first');
if (require.main === module) {
  const kernel = spawnSync('unzip', ['-p', apk, 'assets/flutter_assets/kernel_blob.bin'],
    {windowsHide:true, maxBuffer:256*1024*1024});
  if (!kernel.stdout?.includes('ALLIUM_SMOKE_OK')) throw Error('Expected smoke APK');
}
fs.mkdirSync('.tmp', {recursive:true});
const root = fs.mkdtempSync(path.resolve('.tmp/android-smoke-'));
const home = path.join(root, 'profile');
const avd = path.join(home, 'AlliumTest.avd');
fs.mkdirSync(avd, {recursive:true});
const port = 5600, serial = `emulator-${port}`, service = '5167';
const env = {...process.env, ANDROID_HOME:sdk, ANDROID_AVD_HOME:home, ANDROID_USER_HOME:home,
  ANDROID_EMULATOR_HOME:home, ANDROID_SDK_HOME:home, HOME:home, USERPROFILE:home,
  TMP:home, TEMP:home, ANDROID_ADB_SERVER_PORT:service, ANDROID_SERIAL:serial,
  ADB_SERVER_SOCKET:`tcp:localhost:${service}`, ADB_LOCAL_TRANSPORT_MAX_PORT:'5553',
  ADB_MDNS_AUTO_CONNECT:'0', ADB_VENDOR_KEYS:'', ANDROID_EMULATOR_USE_SYSTEM_LIBS:'1'};
const opts = {env, windowsHide:true, cwd:home};
const args = ['-P', service, '-s', serial];
function run(...command) {
  const p = spawnSync(adb, [...args, ...command], {...opts, maxBuffer:8*1024*1024, timeout:command[0]==='install'?120000:command[1]==='am'?60000:12000});
  if (p.status !== 0) {
    const detail = p.error?.message || p.stderr?.toString() || p.stdout?.toString() || `exit ${p.status}`;
    const operation = command[0] === 'shell' ? command.slice(0, 4).join(' ') : command[0];
    throw Error(`adb ${operation}: ${detail.slice(0,220)}`);
  }
  return p.stdout;
}
function free(port) {
  return new Promise((ok,fail)=>{
    const server = net.createServer();
    server.once('error', fail);
    server.listen(port, '127.0.0.1', ()=>server.close(ok));
  });
}
async function main(check) {
  for (const n of [port, port+1, Number(service)]) await free(n);
  fs.writeFileSync(path.join(home,'AlliumTest.ini'),`avd.ini.encoding=UTF-8\npath=${avd}\ntarget=android-36\n`);
  fs.writeFileSync(path.join(avd,'config.ini'), `AvdId=AlliumTest
abi.type=x86_64
hw.cpu.arch=x86_64
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
hw.camera.back=none
hw.camera.front=none
image.sysdir.1=${image}
tag.id=google_apis
disk.dataPartition.size=4G
`);
  const log = fs.openSync(path.join(root,'emulator.log'),'w');
  const server = spawn(adb, ['-P', service, '--one-device', serial, 'server', 'nodaemon'], {...opts, stdio:['ignore',log,log]});
  let emulator;
  try {
    await delay(1000);
    if (server.exitCode !== null) throw Error('Cannot isolate adb');
    emulator = spawn(emu,['-avd','AlliumTest','-port',String(port),'-no-window','-no-sim','-no-snapshot','-no-audio',
      '-no-boot-anim','-crash-report-mode','disabled','-gpu','swiftshader','-feature','-Vulkan','-cores',check?'4':'2','-memory',check?'3072':'2048',
      '-network-user-mode-options','restrict=on,ipv6=off','-wifi-user-mode-options','restrict=on,ipv6=off',
      '-dns-server','127.0.0.1','-http-proxy','http://127.0.0.1:1'], {...opts,stdio:['ignore',log,log]});
    let ready = false;
    for (let i=0; i<(check ? 210 : 85); i++) {
      await delay(2000);
      if (emulator.exitCode !== null || server.exitCode !== null) throw Error('Isolated emulator exited');
      try { ready = run('shell','getprop','sys.boot_completed').toString().trim()==='1'; } catch {}
      if (ready) break;
    }
    if (!ready) throw Error('Boot timed out');
    if (check) return await check(run);
    console.log(run('install',apk).toString().trim());
    run('shell','am','start','-W','-n','dev.nekoium.allium/.MainActivity');
    for (let i=0; i<35; i++) {
      await delay(1000);
      const lines = run('logcat','-d','-s','flutter:I').toString();
      const marker = lines.match(/ALLIUM_SMOKE_(OK|FAILED)[ a-zA-Z]*/);
      if (!marker) continue;
      console.log(marker[0]);
      if (marker[1] !== 'OK') throw Error('Smoke failed');
      fs.writeFileSync(path.join(root,'android.png'),run('exec-out','screencap','-p'));
      return;
    }
    throw Error('No Flutter smoke marker');
  } finally {
    if (emulator && emulator.exitCode===null && server.exitCode===null) {
      try { run('emu','kill'); } catch {}
      for (let i=0; i<15 && emulator.exitCode===null; i++) await delay(1000);
      if (emulator.exitCode===null) spawnSync('taskkill.exe',['/PID',String(emulator.pid),'/T','/F'],opts);
    }
    if (server.exitCode===null) {
      server.kill();
      await new Promise(resolve => server.once('exit', resolve));
    }
    fs.closeSync(log);
    // QEMU's child services can retain their working directories briefly.
    await delay(4000);
    if (home===path.join(root,'profile') && root.startsWith(path.resolve('.tmp/android-smoke-'))) {
      try { fs.rmSync(home,{recursive:true,force:true,maxRetries:8,retryDelay:500}); }
      catch { console.warn('Cleanup needed for this isolated AVD profile.'); }
    }
  }
}
module.exports = main;
if (require.main === module) main().catch(e=>{console.error(e.message); process.exitCode=1});
