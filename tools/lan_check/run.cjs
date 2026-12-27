// Windows only. --build-only never starts adb, an emulator, or the app.
const fs = require('node:fs');
const path = require('node:path');
const {randomBytes} = require('node:crypto');
const {spawn, spawnSync} = require('node:child_process');
const {setTimeout: delay} = require('node:timers/promises');
const mode = process.argv[2];
if (!['--build-only', '--device'].includes(mode) || process.platform !== 'win32' || !process.env.FLUTTER_ROOT) {
  throw Error('Set FLUTTER_ROOT on Windows and specify --build-only or --device');
}
const repo = path.resolve(__dirname, '../..');
process.chdir(repo);
const id = randomBytes(8).toString('hex');
const root = path.join(repo, '.tmp', 'lan-' + id);
const stage = path.join(root, 'android-source');
const host = path.join(root, 'host');
const pkg = 'dev.nekoium.allium.lancheck';
const sdk = process.env.ANDROID_HOME || path.join(process.env.LOCALAPPDATA, 'Android', 'Sdk');
const cache = path.resolve(process.env.FLUTTER_ROOT, 'bin/cache');
const dart = path.join(cache, 'dart-sdk/bin/dart.exe');
const flutter = path.join(cache, 'flutter_tools.snapshot');
const legacy = path.join(root,'v1.apk');
const apk = path.join(root,'v2.apk');
const upgrade = path.join(root,'upgrade.apk');
const env = {...process.env, CI:'true', ANDROID_HOME:sdk, JAVA_TOOL_OPTIONS:'-Djava.awt.headless=true'};
for (const key of Object.keys(env)) if (key.startsWith('ALLIUM_SIGNING_')) delete env[key];
const options = {windowsHide:true, env, encoding:'utf8'};
function command(program, args, cwd = repo) {
  const r = spawnSync(program, args, {...options, cwd, timeout:600000, maxBuffer:8*1024*1024});
  if (r.status !== 0) throw r.error || Error((r.stdout + r.stderr).slice(-2400));
  return r.stdout;
}
function build() {
  fs.mkdirSync(stage, {recursive:true});
  const source = command('git', ['ls-files','-z','--','android','assets','lib','tools/lan_check','third_party/qr_code_scanner_plus','pubspec.yaml','pubspec.lock']);
  for (const file of source.split('\0').filter(Boolean)) {
    const target = path.join(stage, file);
    fs.mkdirSync(path.dirname(target), {recursive:true});
    fs.copyFileSync(file, target);
  }
  const old = path.join(root,'v1-source');
  fs.mkdirSync(old);
  const archive=path.join(root,'v0.2.4.tar');
  command('git',['archive','--format=tar','--output='+archive,'v0.2.4','lib','android','pubspec.yaml','pubspec.lock','assets']);
  command(path.join(process.env.SystemRoot,'System32','tar.exe'),['xf','v0.2.4.tar','-C','v1-source'],root);
  fs.copyFileSync('tools/lan_check/legacy.dart.in',path.join(old,'legacy.dart'));
  const main=path.join(stage,'android/app/src/main');
  const manifest=path.join(main,'AndroidManifest.xml');
  fs.copyFileSync('tools/lan_check/FixtureProvider.kt',path.join(main,'kotlin/dev/nekoium/allium/FixtureProvider.kt'));
  fs.writeFileSync(manifest,fs.readFileSync(manifest,'utf8').replace('</application>',`<provider android:name="dev.nekoium.allium.FixtureProvider" android:authorities="${pkg}.docs" android:exported="true" android:permission="android.permission.MANAGE_DOCUMENTS" android:grantUriPermissions="true" /></application>`));
  for (const work of [stage,old]) isolate(work);
  compile(stage,'tools/lan_check/android.dart',9,apk);
  compile(stage,'tools/lan_check/android.dart',10,upgrade);
  compile(old,'legacy.dart',8,legacy);
}
function isolate(work) {
  const gradle = path.join(work, 'android/app/build.gradle.kts');
  const original = fs.readFileSync(gradle, 'utf8');
  const changed = original.replace('applicationId = "dev.nekoium.allium"', `applicationId = "${pkg}"`);
  if (original === changed) throw Error('Cannot isolate application ID');
  fs.writeFileSync(gradle, changed);
}
function compile(work,target,version,destination) {
  command(dart, [flutter,'build','apk','--debug','--target-platform=android-x64','--build-number='+version,'-t',target], work);
  fs.copyFileSync(path.join(work,'build/app/outputs/flutter-apk/app-debug.apk'),destination);
  const aapt = path.join(sdk, 'build-tools', process.env.ALLIUM_BUILD_TOOLS || '36.0.0','aapt.exe');
  const info = command(aapt, ['dump','badging',destination]);
  if (!info.includes(`package: name='${pkg}'`) || !info.includes(`versionCode='${version}'`) || !info.includes('application-debuggable')) throw Error('Unexpected APK');
  console.log('Built isolated debug fixture: ' + destination);
}
async function check(adb) {
  const shell = (...args) => adb('shell', ...args).toString().trim();
  const app = (...args) => shell('run-as',pkg,...args);
  const gate = 'no_backup/lan-check';
  const launch = () => shell('am','start','-W','-n',pkg+'/dev.nekoium.allium.MainActivity');
  if (shell('pm','list','packages',pkg).includes('package:'+pkg)) throw Error('Fixture must be a fresh install');
  adb('install',legacy);
  app('mkdir','-p',gate);
  fs.writeFileSync(path.join(root,'driver'),id);
  const log = fs.openSync(path.join(root,'windows.log'),'w');
  const worker = spawn(dart, [flutter,'test','--no-pub','--reporter=expanded','--dart-define=ALLIUM_LAN_RUN='+id,'test/lan_acceptance_test.dart'],
    {...options, stdio:['ignore',log,log]});
  fs.closeSync(log);
  async function wait(name, device=false) {
    const until = Date.now()+380000;
    while(Date.now()<until) {
      if(device) {
        const files = app('ls',gate).split(/\s+/);
        if(files.includes('failed')) throw Error('Android failed: '+app('cat',gate+'/failed'));
        if(files.includes(name)) return app('cat',gate+'/'+name);
      } else if (fs.existsSync(path.join(host,name))) return fs.readFileSync(path.join(host,name),'utf8');
      if(worker.exitCode!==null) throw Error('Host exited before '+name+'; inspect windows.log');
      await delay(400);
    }
    throw Error('Timeout: '+name);
  }
  let reverse;
  try {
    const endpoint = await wait('endpoint');
    if(!/^\d{1,5} [a-f0-9-]{36} [a-f0-9]{64}$/.test(endpoint)) throw Error('Invalid fixture endpoint');
    const port = 'tcp:'+endpoint.split(' ')[0];
    adb('reverse','--no-rebind',port,port);
    reverse = port;
    app('sh','-c',`'echo ${endpoint} > ${gate}/endpoint'`);
    launch();
    if(await wait('legacy',true)!=='v1-refused') throw Error('Legacy connection was not rejected');
    console.log('PASS: v0.2.4 plaintext client refused, legacy content and settings seeded');
    shell('am','force-stop',pkg);
    adb('install','-r',apk);
    launch();
    await wait('migrated',true);
    console.log('PASS: upgrade preserved legacy content, Keystore rejected tampering, SAF cleanup + rewrite + unrelated document');
    const code = await wait('comparison',true);
    if(!/^[a-f0-9]{64}$/.test(code) || code!==await wait('comparison')) throw Error('Comparison mismatch');
    async function capture(name) {
      await delay(1000);
      if(!shell('dumpsys','window').split('\n').some(line=>line.includes('mCurrentFocus') && line.includes(pkg))) throw Error('Fixture window not focused');
      fs.writeFileSync(path.join(root,name+'.png'),adb('exec-out','screencap','-p'));
    }
    await capture('confirmation');
    app('touch',gate+'/allow');
    await wait('approved',true);
    await capture('waiting');
    fs.writeFileSync(path.join(host,'allow'),'ok');
    await wait('received',true); await wait('received');
    console.log('PASS: matching code digests and bidirectional text, image and large file hashes');
    app('touch',gate+'/both');
    fs.writeFileSync(path.join(host,'both'),'ok');
    await wait('closed',true); await wait('listening');
    shell('am','force-stop',pkg);
    adb('install','-r',upgrade);
    launch();
    await wait('reopened',true);
    await wait('removed'); await wait('done',true);
    fs.writeFileSync(path.join(host,'finish'),'ok');
    await wait('done');
    const exit = worker.exitCode ?? await new Promise(resolve=>worker.once('exit',resolve));
    if (exit !== 0) throw Error('Host failed; inspect windows.log');
    console.log('PASS: matching codes, both directions text/image/large file, in-place reinstall, reconnect and revocation');
  } finally {
    if (worker.exitCode===null) worker.kill();
    if (reverse) adb('reverse','--remove',reverse);
  }
}
async function main() {
  build();
  if (mode==='--device') await require('../check-android-smoke.cjs')(check);
}
main().catch(error=>{console.error(error.message);process.exitCode=1;});
