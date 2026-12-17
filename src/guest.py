#!/usr/bin/python3
# Only runs as root in a dedicated guest. No remote input is passed to a shell.
@@PAIR@@
import sys, os, ssl, secrets, socket, time, subprocess, json, tempfile, fcntl, pwd
from pathlib import Path
E=Path('/etc/meshchatx')
STATE=E/'pair.json'
KEY=E/'wg.key'
INITIAL=Path('/root/meshchatx-startpasswort')
LIVE=E/'start.json'
APP=['runuser','-u','meshchatx','--','env','HOME=/var/lib/meshchatx','/opt/meshchatx/venv/bin/python','-IB','/opt/meshchatx/app.py']
MODES=('privat','parallel','public')
WG='wg0'

def run(*a,inp=None,soft=False,timeout=45):
    p=subprocess.run(list(a),input=inp or '',text=True,capture_output=True,timeout=timeout)
    if p.returncode and not soft:
        if a[0]=='nft':print(p.stderr[:320],file=sys.stderr)
        if a[0]=='runuser': print(p.stderr.splitlines()[-1][:130] if p.stderr else 'App-Fehler',file=sys.stderr)
        raise RuntimeError('Fehler bei '+a[0]+' '+a[1]+'. Details lokal prüfen.')
    return p.stdout.strip() if not p.returncode else ''

def write(path,data,mode=0o600):
    path=Path(path)
    fd,t=tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd,'w') as f:
            f.write(data);f.flush();os.fsync(f.fileno());os.fchmod(f.fileno(),mode)
        os.replace(t,path)
    finally:
        if os.path.exists(t):os.unlink(t)

def network():
    nets=[ipaddress.IPv4Interface(x['local']+'/'+str(x['prefixlen'])) for row in json.loads(run('ip','-j','-4','addr','show','dev','eth0')) for x in row['addr_info'] if x['scope']=='global']
    if len(nets)!=1:raise ValueError('Eine LAN-IP erforderlich.')
    n=nets[0]
    if not any(n.network.subnet_of(ipaddress.ip_network(c)) for c in ['192.168.0.0/16','172.16.0.0/12','10.0.0.0/8']):
        raise ValueError('Abbruch. Private LAN-Bridge und Netzmaske prüfen.')
    if any(ipaddress.ip_address(v) in n.network for v in IP.values()):raise ValueError('LAN und Tunnel überschneiden sich.')
    return str(n.ip),str(n.network)

def firewall(role,ip,net,priv,pub):
    uid=pwd.getpwnam('meshchatx').pw_uid
    local=IP[role]; peer=IP[other(role)]
    incoming=(f'iifname "wg0" ip saddr {peer} ip daddr {local} tcp dport 4242 accept' if role=='A' else
        f'iifname "wg0" ip saddr {peer} ip daddr {local} tcp sport 4242 ct state established accept') if priv else ''
    outgoing=(f'oifname "wg0" ip saddr {local} ip daddr {peer} tcp sport 4242 ct state established accept' if role=='A' else
        f'oifname "wg0" ip saddr {local} ip daddr {peer} tcp dport 4242 accept') if priv else ''
    extra=(f'meta skuid {uid} udp dport 53 accept\n  meta skuid {uid} tcp dport 53 accept\n  meta skuid {uid} ip daddr != {net} tcp dport 4242 accept' if pub else '')
    wan='iifname "eth0" ip protocol udp udp dport 51942 accept' if priv else ''
    # Encrypted packets can retain the originating app's skuid.
    # Match only WireGuard's outer packets carrying its kernel mark.
    outer='oifname "eth0" meta mark 51942 udp sport 51942 accept' if priv else ''
    data=f'''#!/usr/sbin/nft -f
add table inet meshchatx
delete table inet meshchatx
table inet meshchatx {{
 chain input {{
  type filter hook input priority 0; policy drop;
  iifname "lo" accept
  {incoming}
  iifname "wg0" drop
  ip daddr {local} drop
  iifname "eth0" udp sport 67 udp dport 68 accept
  {wan}
  iifname "eth0" ip saddr {net} ip daddr {ip} tcp dport 8000 accept
  tcp dport {{ 8000, 4242 }} drop
  ct state established,related accept
 }}
 chain forward {{
  type filter hook forward priority 0; policy drop;
 }}
 chain output {{
  type filter hook output priority 0; policy accept;
  oifname "lo" accept
  {outgoing}
  oifname "wg0" drop
  ip daddr {peer} drop
  {outer}
  ip daddr {net} tcp sport 8000 ct state established accept
  {extra}
  meta skuid {uid} drop
 }}
}}
'''
    p=Path('/etc/nftables.conf')
    if not p.exists() or p.read_text()!=data or not run('nft','list','table','inet','meshchatx',soft=True):
        run('nft','-c','-f','-',inp=data)
        run('nft','-f','-',inp=data)
        write(p,data)
    if run('systemctl','is-enabled','nftables',soft=True)!='enabled':
        run('systemctl','enable','nftables.service')
    if run('systemctl','is-active','nftables',soft=True)!='active': run('systemctl','start','nftables')

def pubkey():
    return validkey(run('wg','pubkey',inp=KEY.read_text()))

def active():
    return WG in run('wg','show','interfaces').split()

def handshake():
    rows=run('wg','show',WG,'latest-handshakes',soft=True).split()
    if len(rows)==2 and rows[1]!='0':return max(0,int(time.time())-int(rows[1]))
    return None

def endpoint(st,initial):
    if st['role']!='B':return
    age=handshake()
    if not initial and age is not None and age<150:return
    name=parse(st['peer'],st['lab'])[4]
    try:
        addr=socket.getaddrinfo(name,None,socket.AF_INET,socket.SOCK_DGRAM)[0][4][0]
        host(addr,st['lab'])
    except (OSError,ValueError):
        print('DNS/Endpunkt noch nicht bereit. Nächster Versuch per Timer.',file=sys.stderr);return
    if st['lab'] and ipaddress.ip_address(addr) not in ipaddress.ip_network(network()[1]):
        raise ValueError('Labortest nur im lokalen Subnetz.')
    k=parse(st['peer'],st['lab'])[2]
    run('wg','set',WG,'peer',k,'endpoint',addr+':'+str(PORT),'persistent-keepalive','25')

PATHINFO=Path('/run/meshchatx-path')

def connection(st):
    if not active():return ''
    local,remote=IP[st['role']],IP[other(st['role'])]
    for line in run('ss','-Htn','state','established',soft=True).splitlines():
        fields=line.split()
        if len(fields)<4:continue
        src,dst=fields[2:4]
        if src.startswith(local+':') and dst.startswith(remote+':') and (src if st['role']=='A' else dst).endswith(':4242'):
            return src+'>'+dst
    return ''

def discover(st):
    link=connection(st)
    if not link:
        PATHINFO.unlink(missing_ok=True)
        return
    if PATHINFO.is_file() and PATHINFO.read_text()==link:return
    # A startup announce can precede the TCP connection. Ask RNS for the
    # verified peer on each new session using the service user's shared instance.
    if '@rns/default' not in run('ss','-Hxl',soft=True):return
    target=parse(st['peer'],st['lab'])[3]
    result=run('runuser','-u','meshchatx','--','env','HOME=/var/lib/meshchatx',
        'timeout','14','/opt/meshchatx/venv/bin/rnpath','--config','/var/lib/meshchatx/rns',
        '-w','8',target,timeout=18,soft=True)
    if 'Path found' in result:
        write(PATHINFO,link)

def apply(st,force=False):
    ip,net=network()
    role=st['role']
    lab=st['lab']
    if pubkey()!=parse(st['mine'],lab)[2]: raise ValueError('Lokale Schlüssel stimmen nicht mehr überein.')
    if st['peer']: code(st['mine'],st['peer'],lab)
    priv=bool((role=='A' or st['peer']) and st['mode']!='public')
    pub=bool(st['mode']!='privat' and (st['peer'] or (role=='A' and not lab and st['mode']=='parallel')))
    firewall(role,ip,net,priv,pub)
    ready=False
    if priv:
        try:
            peerkey=parse(st['peer'],lab)[2] if st['peer'] else None
            new=not active()
            if new:run('ip','link','add',WG,'type','wireguard')
            elif run('wg','show',WG,'public-key') not in ('','(none)',pubkey()):raise ValueError('Fremde Schnittstelle wg0.')
            if not set(run('wg','show',WG,'peers').split()).issubset({peerkey}):
                raise ValueError('Unerwartete Gegenstelle.')
            dst=IP[other(role)]+'/32'
            args=['peer',peerkey,'allowed-ips',dst] if peerkey else []
            run('wg','set',WG,'private-key',str(KEY),'listen-port',str(PORT),'fwmark',str(PORT),*args)
            run('ip','address','replace',IP[role]+'/32','dev',WG)
            run('ip','link','set','dev',WG,'mtu','1380','up')
            if peerkey:
                run('ip','route','replace',dst,'dev',WG,'src',IP[role])
                endpoint(st,new or force)
            ready=True
        except (RuntimeError,subprocess.TimeoutExpired) as e:
            print(str(e),file=sys.stderr)
            if not pub:raise
    elif active():
        if run('wg','show',WG,'public-key')!=pubkey(): raise ValueError('Fremde Schnittstelle wg0.')
        run('ip','link','del',WG)
    profile=json.dumps({'role':role,'private':ready,'public':pub,'ip':ip},sort_keys=True)
    changed=not LIVE.exists() or LIVE.read_text()!=profile
    if changed:write(LIVE,profile,0o644)
    if st['peer'] or role=='A':
        if changed or force:
            run('systemctl','restart','meshchatx')
        elif run('systemctl','is-active','meshchatx',soft=True)!='active':
            run('systemctl','start','meshchatx')
        if ready and st['peer']:discover(st)
        else:PATHINFO.unlink(missing_ok=True)

def init(x):
    if STATE.exists():raise ValueError('Bereits eingerichtet. Schlüssel bleiben unverändert.')
    role=x['role'];other(role)
    ip,net=network()
    if x['mode'] not in ('parallel','privat') or type(x['lab'])!=bool:raise ValueError('Betriebsart prüfen.')
    if not re.fullmatch(r'[\w .-]{1,32}',x['alias']) or not x['alias'].strip():raise ValueError('Anzeigename ungültig.')
    if role=='A':
        host(x['endpoint'],x['lab'])
        if x['lab'] and x['endpoint']!=ip:raise ValueError('Für den Labortest die lokale IP von A verwenden.')
    if active(): raise ValueError('wg0 bereits vorhanden.')
    firewall(role,ip,net,False,False)
    run('ip','link','add','mc-preflight','type','wireguard')
    try:
        temp=run('wg','genkey')
        run('wg','set','mc-preflight','private-key','/dev/stdin',inp=temp+'\n')
        if not run('wg','show','mc-preflight','public-key'):raise RuntimeError('WireGuard-Test fehlgeschlagen')
    finally:run('ip','link','del','mc-preflight')
    if not KEY.exists():write(KEY,run('wg','genkey')+'\n')
    if not x['password']:
        if not INITIAL.exists():write(INITIAL,secrets.token_urlsafe(24)+'\n')
        x['password']=INITIAL.read_text().strip()
    out=json.loads(run(*APP,'init',inp=json.dumps(dict(alias=x['alias'],password=x['password'])),timeout=100).splitlines()[-1])
    mine=card(role,pubkey(),out['lxmf'],x.get('endpoint',''),x['lab'])
    st=dict(role=role,mode=x['mode'],lab=x['lab'],mine=mine,peer=None)
    write(STATE,json.dumps(st))
    if role=='A':
        run('systemctl','enable','--now','meshchatx-link.timer')
        apply(st,True)
    return st

def status(st):
    ip,net=network()
    if parse(st['mine'],st['lab'])[2]!=pubkey(): raise ValueError('Schlüssel stimmen nicht.')
    result=dict(st,ip=ip,initial=INITIAL.exists(),age=handshake(),service=run('systemctl','is-active','meshchatx',soft=True) or 'inactive')
    result['tls']=run(*APP,'fingerprint')
    link=connection(st)
    result['linked']=bool(link)
    result['path']=bool(link and PATHINFO.exists() and PATHINFO.read_text()==link)
    return result

def main():
    os.umask(0o077)
    lock=open('/run/meshchatx-setup.lock','a')
    fcntl.flock(lock,fcntl.LOCK_EX)
    if len(sys.argv)==2 and sys.argv[1]=='tick':
        if STATE.exists():
            st=json.loads(STATE.read_text())
            if st['peer'] or st['role']=='A':apply(st)
        return
    x=json.load(sys.stdin)
    if x['action']=='init':st=init(x)
    else:
        if not STATE.exists():raise ValueError('Einrichtung fehlt.')
        st=json.loads(STATE.read_text())
    if x['action']=='pair':
        if st['peer'] and st['peer']!=x['peer']:raise ValueError('Die Kopplung besteht bereits.')
        if x['confirm']!=code(st['mine'],x['peer'],st['lab']):raise ValueError('Prüfwert falsch.')
        st['peer']=x['peer']
        write(STATE,json.dumps(st))
        run('systemctl','enable','--now','meshchatx-link.timer')
        apply(st,True)
    elif x['action']=='mode':
        early=st['role']=='A' and not st['lab'] and x['mode'] in ('privat','parallel')
        if (not st['peer'] and not early) or x['mode'] not in MODES:raise ValueError('Kopplung oder Modus fehlt.')
        if st['mode']!=x['mode']:run('systemctl','stop','meshchatx')
        st['mode']=x['mode']
        write(STATE,json.dumps(st))
        apply(st,True)
    elif x['action']=='repair':
        if st['peer'] or st['role']=='A':
            run('systemctl','enable','--now','meshchatx-link.timer')
            apply(st,True)
    elif x['action'] not in ('status','init'):raise ValueError('Unbekannte Aktion.')
    print(json.dumps(status(st)))

if __name__=='__main__':
    try:main()
    except (RuntimeError,ValueError,OSError,subprocess.TimeoutExpired,KeyError) as exc:
        print('MeshChatX:',str(exc)[:240],file=sys.stderr);sys.exit(2)
