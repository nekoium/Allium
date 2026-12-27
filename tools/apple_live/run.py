"""From the disposable archive root with a real login HOME, not the build HOME."""
import base64
import hashlib
import json
from pathlib import Path
import struct
import subprocess as sp
import time
import uuid
import zlib

if not __debug__ or not Path('.live-archive').is_file() or Path('.git').exists():
    raise RuntimeError('Use normal Python in a fresh disposable build archive')

run = str(uuid.UUID(Path('.live-id').read_text().strip()))
base = 'dev.nekoium.allium.live.' + run
phone = base + '.phone'
mac = base + '.mac'
mac_app = Path('build/macos/Build/Products/Release/allium.app').resolve()
ios_app = Path('build/ios/iphonesimulator/Runner.app').resolve()
evidence = Path('evidence')
evidence.mkdir(exist_ok=True)


def shell(*args):
    return sp.check_output(args, text=True, timeout=90).strip()


def sim(*args):
    return shell('xcrun', 'simctl', *args)


def device():
    path = Path('.live-device')
    name = 'Allium Live ' + run[:8]
    if not path.exists():
        path.write_text(sim('create', name, 'com.apple.CoreSimulator.SimDeviceType.iPhone-17',
                            'com.apple.CoreSimulator.SimRuntime.iOS-26-5'))
    uid = str(uuid.UUID(path.read_text().strip())).upper()
    devices = json.loads(sim('list', 'devices', '-j'))['devices']
    match, = [d for group in devices.values() for d in group if d['udid'] == uid and d['name'] == name]
    if match['state'] == 'Shutdown':
        sim('boot', uid)
    return uid


def start():
    global uid, boxes
    if Path('.live-device').exists() or (evidence/'events.jsonl').exists():
        raise RuntimeError('Create a new archive for each run')
    uid = device()
    for bundle, plist in [(phone, ios_app/'Info.plist'), (mac, mac_app/'Contents/Info.plist')]:
        assert shell('plutil', '-extract', 'CFBundleIdentifier', 'raw', plist) == bundle
    shell('codesign', '--verify', '--deep', '--strict', mac_app)
    sim('install', uid, ios_app)
    data = Path(sim('get_app_container', uid, phone, 'data'))
    boxes = {'Phone': data/'tmp/Live', 'Mac': Path.home()/'Library/Containers'/mac/'Data/tmp/Live'}
    if any(box.exists() for box in boxes.values()):
        raise RuntimeError('Unexpected existing profile')
    launch()


def launch():
    global process
    sim('launch', uid, phone, '--disable-vm-service', '--disable-vm-service-publication')
    with open('live.log', 'ab') as output:
        process = sp.Popen([mac_app/'Contents/MacOS/allium'], stdout=output, stderr=sp.STDOUT)
    Path('.live-pid').write_text(str(process.pid))


def call(side, op='state', arg='', **kwargs):
    box = boxes[side]
    seq = uuid.uuid4().hex
    deadline = time.monotonic() + 25
    while not box.exists():
        if time.monotonic() > deadline:
            raise TimeoutError(side + ' startup')
        time.sleep(.1)
    packet = box/'packet'
    packet.write_text(json.dumps(dict(seq=seq, op=op, arg=arg, **kwargs)))
    packet.replace(box/'command')
    while time.monotonic() < deadline:
        time.sleep(.05)
        if (box/'reply').exists():
            reply = json.loads((box/'reply').read_text())
            if reply['seq'] == seq:
                if 'error' in reply:
                    raise RuntimeError(side, op, reply['error'])
                return reply['result']
    raise TimeoutError(side, op)


def until(side, predicate, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        state = call(side)
        if predicate(state):
            return state
        time.sleep(.25)
    raise TimeoutError(side, state['errors'], len(state['cards']), state.get('window'))


def mark(name, **details):
    line = json.dumps(dict(check=name, **details))
    with (evidence/'events.jsonl').open('a') as log:
        print(line, file=log)
    print(line, flush=True)


def shot(name):
    assert not call('Mac')['pending'] and not call('Phone')['pending']
    call('Mac', 'native', 'show')
    time.sleep(.65)
    sim('io', uid, 'screenshot', str(evidence/(name+'-phone.png')))
    capture_mac(name)


def capture_mac(name):
    assert call('Mac')['window']['visible']
    try:
        call('Mac', 'capture')
    except RuntimeError as e:
        mark('window capture failed', passed=False, error=str(e))
    for kind in ['frame', 'window']:
        path = boxes['Mac']/(kind+'.png')
        if path.exists():
            target = evidence/(name+'-mac-'+kind+'.png')
            target.write_bytes(path.read_bytes())
            path.unlink()
        else:
            mark('missing '+name+' '+kind, passed=False)


def startup():
    start()
    ids = {s: until(s, lambda v: v['lan'])['self'] for s in boxes}
    assert ids['Mac'] != ids['Phone']
    mark('concurrent LAN clients', window=call('Mac')['window'])
    for side in boxes:
        call(side, 'discover')
    for a, b in [('Mac','Phone'), ('Phone','Mac')]:
        until(a, lambda v: v['nearby']==[ids[b]])
    mark('reciprocal UDP discovery')
    shot('00-start')
    return ids


def pair(ids):
    for side in boxes:
        assert call(side,'limits') == 2
    mark('malformed QR and oversized text rejected on both')
    for action in ['reject', 'cancel', 'expire', 'allow']:
        call('Mac','pair',ids['Phone'])
        codes = [until(s, lambda v: v['code'])['code'] for s in boxes]
        assert codes[0] == codes[1]
        if action == 'allow':
            call('Phone',action,codes[0])
            call('Mac',action,codes[0])
            for a,b in [('Mac','Phone'),('Phone','Mac')]:
                until(a,lambda v: not v['pending'] and v['peers']==[ids[b]])
            mark('matching rendered codes, Allow and reciprocal identity')
            return
        if action == 'expire':
            time.sleep(124)
        else:
            call('Phone' if action=='reject' else 'Mac',action)
        for side in boxes:
            until(side,lambda v:not v['peers'] and not v['pending'])
        mark(action+' left both unpaired')


def png(side):
    # Synthetic transfer payload only; screenshots always come from live clients.
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag+data))
    offset = 50 if side == 'Mac' else 110
    pixels = b''.join(b'\0'+b''.join(bytes((x+offset, y+60, 185)) for x in range(128)) for y in range(96))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR',struct.pack('>IIBBBBB',128,96,8,2,0,0,0))
            + chunk(b'IDAT',zlib.compress(pixels)) + chunk(b'IEND',b''))


def card(side, value, digest, shown=True):
    def matches(c):
        return c['value']==value and c['sha']==digest and (not shown or c['shown'])
    state = until(side,lambda v:any(matches(c) for c in v['cards']))
    return next(c for c in state['cards'] if matches(c))


def sha(data):
    return hashlib.sha256(data).hexdigest()


def synced(sender,receiver,value,data):
    digest = sha(data)
    a,b = [card(s,value,digest) for s in (sender,receiver)]
    assert a['id']==b['id'] and a['revision']==b['revision']
    mark('rendered on both', sender=sender, value=value, sha256=digest)
    return a


def direction(sender,receiver):
    prefix = sender.lower()
    shot(prefix+'-before')
    text = sender+' • Saturday walk'
    link = 'https://example.invalid/'+prefix
    call(sender,'text',text)
    note = synced(sender,receiver,text,text.encode())
    call(sender,'text',link)
    synced(sender,receiver,link,link.encode())
    shot(prefix+'-text-link')
    data = png(sender)
    call(sender,'image',base64.b64encode(data).decode())
    synced(sender,receiver,'image',data)
    shot(prefix+'-image')
    call(sender,'files')
    for name in ['notes','map']:
        synced(sender,receiver,sender+'-'+name+'.txt',(sender+' '+name+'\n').encode()*512)
    shot(prefix+'-files')
    updated = sender+' • Sunday walk'
    call(sender,'edit',updated,id=note['id'])
    for side in boxes:
        edited = card(side, updated, sha(updated.encode()), False)
        assert edited['id']==note['id'] and edited['revision']>note['revision']
    call(sender,'delete',note['id'])
    for side in boxes:
        until(side,lambda v:all(c['id']!=note['id'] for c in v['cards']))
    mark('edit then delete propagated',sender=sender)


def restart(ids):
    def contents(s):
        return {c['id']:(c['sha'],c['revision']) for c in s['cards']}
    previous = contents(call('Mac'))
    assert previous and previous==contents(call('Phone'))
    sim('terminate',uid,phone)
    call('Mac','text','Offline draft')
    c = card('Mac','Offline draft',sha(b'Offline draft'))
    for text in ['First edit','Last edit']:
        call('Mac','edit',text,id=c['id'])
    final = card('Mac','Last edit',sha(b'Last edit'))
    assert final['revision']==c['revision']+2
    previous[c['id']]=(final['sha'],final['revision'])
    stop_mac()
    launch()
    for a,b in [('Phone','Mac'),('Mac','Phone')]:
        state = until(a,lambda v:v['lan'] and contents(v)==previous)
        assert state['peers']==[ids[b]] and state['self']==ids[a]
    synced('Mac','Phone','Last edit',b'Last edit')
    mark('both restarted with exact identities, peers, hashes and revisions; offline edits converged')
    shot('restart')
    call('Phone','expiring','A brief note')
    for side in boxes:
        card(side,'A brief note',sha(b'A brief note'),False)
    for side in boxes:
        until(side,lambda v:all(c['value']!='A brief note' for c in v['cards']))
    mark('near-TTL card synced then expired on both')


def stop_mac():
    box = boxes['Mac']
    packet=box/'packet'
    packet.write_text(json.dumps(dict(seq='exit',op='quit',arg='')))
    packet.replace(box/'command')
    process.wait(timeout=10)
    assert process.returncode==0


def panel():
    def native(op):
        call('Mac','native',op)
        time.sleep(.35)
        return call('Mac')

    def show():
        w = native('show')['window']
        assert w['visible'] and w['key'] and w['active'] and w['floating']

    def result(name, ok, state):
        window = state['window'].copy()
        events = sorted(window.pop('trace') + state['trace'], key=lambda e: e['at'])
        for event in reversed(events):
            event['at'] -= events[0]['at']
        mark(name, passed=ok, window=window, canBlur=state['canBlur'],
             editor=state['editor'], modal=state['modal'], fields=state['fields'],
             committed=any(c['value']=='Unsaved edit' for c in state['cards']), trace_us=events)

    def prepare(mode):
        show()
        call('Mac','unfocus')
        time.sleep(.35)
        call('Mac','reset')
        time.sleep(.2)
        if mode in ['post-create','expired-protection']:
            call('Mac','text','New card')
            if mode=='expired-protection':
                time.sleep(1.35)
        elif mode!='idle':
            call('Mac',mode,'Last edit')
            time.sleep(.4)
            if mode in ['search','editor']:
                call('Mac','draft','Last' if mode=='search' else 'Unsaved edit')
                time.sleep(.25)
        before = call('Mac')
        assert before['window']['key'] and before['window']['visible']
        assert before['canBlur']==(mode in ['idle','expired-protection'])
        if mode in ['search','editor']:
            assert before['editor']==1
            assert ('Last' if mode=='search' else 'Unsaved edit') in before['fields']
        if mode=='modal':
            assert before['modal']
        result(mode+' precondition', True, before)
        return before

    for mode in ['idle','search','editor','modal','post-create','expired-protection']:
        before = prepare(mode)
        if mode!='post-create':
            capture_mac(mode+'-before-blur')
        fixture=sp.Popen(['./focus'],stdout=sp.PIPE)
        try:
            assert fixture.stdout.readline()==b'key\n'
            time.sleep(.45)
            state=call('Mac')
            w=state['window']
            ok=not w['key'] and not w['active'] and w['visible']!=before['canBlur']
            result(mode+' resign',ok,state)
            if w['visible']:
                capture_mac(mode+'-inactive')
            show()
            reopened=call('Mac')
            result(mode+' reactivate',before['fields']==reopened['fields'],reopened)
            if mode in ['search','editor']:
                capture_mac(mode+'-reactivated')
        finally:
            fixture.terminate()
            fixture.wait(timeout=5)
        if mode=='expired-protection':
            continue
        if mode=='post-create':
            call('Mac','text','Newer card')
        if mode=='editor' and reopened['editor']==0:
            current = next(c['value'] for c in reopened['cards'] if c['value'] in ['Last edit','Unsaved edit'])
            call('Mac','editor',current)
            time.sleep(.3)
        if mode=='search' and reopened['editor']==0:
            call('Mac','search')
            time.sleep(.3)
        ready=call('Mac')
        assert ready['canBlur']==before['canBlur'] and ready['editor']==before['editor']
        state=native('escape')
        result(mode+' AppKit Esc',state['window']['visible']==(mode=='modal') and not state['modal'],state)
        if state['modal']:
            call('Mac','dismiss')
        if mode=='editor':
            show()
            reopened=call('Mac')
            intact = reopened['editor']==1 and 'Unsaved edit' in reopened['fields']
            intact = intact and all(c['value']!='Unsaved edit' for c in reopened['cards'])
            result('Esc draft restored', intact, reopened)
            call('Mac','search')  # Deliberate in-app move, not an app suspension.
            time.sleep(.4)
            completed=call('Mac')
            result('explicit in-app completion', intact and len(completed['fields'])==1 and
                   any(c['value']=='Unsaved edit' for c in completed['cards']), completed)
            capture_mac('editor-completed')
    for op in ['commandW','close']:
        show()
        state=native(op)
        result(op+' hides, process responsive',not state['window']['visible'],state)
    show()
    try:
        call('Mac','menu')
        (evidence/'menu.png').write_bytes((boxes['Mac']/'menu.png').read_bytes())
    except RuntimeError:
        mark('menu capture unavailable')


if __name__ == '__main__':
    uid = process = None
    try:
        ids = startup()
        pair(ids)
        direction('Mac', 'Phone')
        direction('Phone', 'Mac')
        restart(ids)
        panel()
        failures = [e['check'] for e in map(json.loads, (evidence/'events.jsonl').read_text().splitlines())
                    if e.get('passed') is False]
        if failures:
            raise SystemExit('Failed: ' + ', '.join(failures))
    finally:
        if process is not None and process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
        if uid:
            sim('shutdown', uid)
            sim('delete', uid)
