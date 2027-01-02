const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert');
assert.equal(process.env.RUNNER_ENVIRONMENT,'github-hosted');
const template = fs.readFileSync('tools/verify030/capture.dart.in','utf8');
for (const stage of ['before','ten','after']) {
  const old = stage === 'before';
  const code = template.replace('/*PIN*/',old ? '' : ", pin:'a'*64").replace('/*LOCAL*/',old ? '' : ", 'b'*64").replace('/*MIGRATE*/', old ? `
    await store.addText(sample);
    store.config.notifications = false;
    store.config.peers.add(Peer('http://192.0.2.8:9527','o'*32,id:peerId,name:'River'));
    await store.saveConfig();` : `
    check(store.cards.single.text == sample && !store.config.notifications,'card and preference');
    if (stage == 'ten') {
      check(store.config.peers.isEmpty && store.config.needsPairing,'legacy peers must be removed');
      await marker.writeAsString(store.identity.pin,flush:true);
      store.config.peers.add(Peer('https://192.0.2.8:9527','n'*32,pin:'a'*64,id:peerId,name:'River'));
      store.config.needsPairing = false;
      await store.saveConfig();
    } else {
      check(await marker.readAsString() == store.identity.pin,'identity continuity');
      check(!store.config.needsPairing && store.config.peers.single.key == 'n'*32,'new grant continuity');
    }`);
  const dir = path.join(process.env.RUNNER_TEMP,stage);
  fs.writeFileSync(path.join(dir,'lib','verify030.dart'),code);
  const file = path.join(dir,'pubspec.yaml');
  if(stage === 'ten') fs.writeFileSync(file,fs.readFileSync(file,'utf8').replace('0.3.0+11','0.3.0+10'));
  assert(fs.readFileSync(file,'utf8').includes('version: '+({before:'0.2.4+8',ten:'0.3.0+10',after:'0.3.0+11'})[stage]));
}
