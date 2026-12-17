@@PAIR@@
import argparse, json, os, sys, time, shutil, subprocess, platform, socket, getpass, secrets, tempfile
from pathlib import Path

FILES=@@FILES@@
BASE='/opt/meshchatx/'
BUILD='0.1.0-rc4'
class Stop(Exception): pass

def run(*args,inp='',stream=False,ok=True,timeout=100):
    p=subprocess.run(list(map(str,args)),input=inp,text=True,stdout=None if stream else subprocess.PIPE,timeout=timeout)
    if not ok:return p.returncode==0
    if p.returncode:raise Stop('Schritt fehlgeschlagen: '+' '.join(map(str,args[:2])))
    return (p.stdout or '').strip()

def api(path,*opts):
    return json.loads(run('pvesh','get',path,*opts,'--output-format','json'))

def pick(title,choices,value=None,default=None):
    if not choices:raise Stop('Keine gültige Auswahl für '+title)
    if value is None:
        if len(choices)==1:value=choices[0]
        else:
            print(title+' – '+', '.join(choices))
            value=input('Auswahl'+(' ['+default+']' if default else '')+' > ').strip() or default
    if value not in choices:raise Stop('Unbekannte Auswahl für '+title)
    return value

def storages(kind):
    need=(8*1024*1024 if kind=='rootdir' else 256*1024)
    rows=run('pvesm','status','--content',kind).splitlines()[1:]
    return {v[0]:int(v[5]) for v in (l.split() for l in rows)
            if len(v)>=6 and v[2]=='active' and int(v[5])>=need and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]*',v[0])}

def checkid(c):
    if not 100<=c<1000000000:raise Stop('Ungültige CT-ID.')
    if any(int(row['vmid'])==c for row in api('/cluster/resources','--type','vm')):
        raise Stop(f'ID {c} ist belegt. Bestehende Gäste bleiben unverändert.')

def inventory():
    ver=run('pveversion')
    if not ver.startswith('pve-manager/9.'):raise Stop('Diese Version setzt PVE 9 voraus.')
    node=socket.gethostname().split('.')[0]
    bridges=[b['iface'] for b in api('/nodes/'+node+'/network','--type','bridge') if
       b.get('active') and re.fullmatch('[a-zA-Z0-9_.-]{1,15}',b['iface']) and (Path('/sys/class/net')/b['iface']/'bridge').is_dir()]
    disks=storages('rootdir');tpl=storages('vztmpl')
    n=int(run('pvesh','get','/cluster/nextid'))
    print(ver,'| freie ID',n,'| aktive Linux-Bridges',', '.join(bridges))
    for kind,items in [('Containerplatten',disks),('Vorlagen',tpl)]:
        print(kind,'–',', '.join(f'{name} ({size/1048576:.1f} GiB frei)' for name,size in items.items()))
    if not (bridges and disks and tpl):raise Stop('Bridge, Platten- oder Vorlagenspeicher fehlt.')
    return n,bridges,disks,tpl

def template(store,create=False):
    def version(s):return [int(v) for v in re.findall(r'\d+',s.split('standard_')[-1])]
    pattern=r'debian-13-standard_13[.0-9-]*_amd64\.tar\.zst'
    found=[l.split()[0] for l in run('pveam','list',store).splitlines() if l.split() and
        re.fullmatch(re.escape(store)+r':vztmpl/'+pattern,l.split()[0])]
    if found:return max(found,key=version)
    if not create:return 'Download per pveam nach Bestätigung'
    run('pveam','update',timeout=180)
    choices=[l.split()[-1] for l in run('pveam','available','--section','system').splitlines() if l.split() and re.fullmatch(pattern,l.split()[-1])]
    if not choices:raise Stop('Kein offizielles Debian-13-Template für amd64.')
    fn=max(choices,key=version)
    run('pveam','download',store,fn,stream=True,timeout=600)
    return store+':vztmpl/'+fn

def static(addr,gw,dns):
    n=ipaddress.IPv4Interface(addr)
    gateway=ipaddress.IPv4Address(gw)
    nameserver=ipaddress.IPv4Address(dns)
    if not any(n.network.subnet_of(ipaddress.ip_network(c)) for c in ['10.0.0.0/8','172.16.0.0/12','192.168.0.0/16']):
        raise Stop('Ein privates IPv4-Heimnetz ist erforderlich.')
    if n.network.prefixlen>30 or gateway not in n.network or gateway==n.ip or any(a in (n.network.broadcast_address,n.network.network_address) for a in (gateway,n.ip)):
        raise Stop('IP, Netz und Gateway prüfen.')
    if nameserver.is_loopback or nameserver.is_multicast or nameserver.is_unspecified or any(ipaddress.IPv4Address(v) in n.network for v in IP.values()):
        raise Stop('DNS oder Überschneidung mit dem Tunnel prüfen.')
    return 'ip='+str(n)+',gw='+str(gateway),['--nameserver',str(nameserver)]

def manual():
    print('Nur eine vorab reservierte, freie LAN-Adresse verwenden.')
    return static(input('Adresse mit Präfix > ').strip(),input('Gateway > ').strip(),input('DNS-Server > ').strip())

def guestname(c,lab):
    return f'mcx-lab-{c}' if lab else 'mesh-chat-x'

def marker(c,lab,expected=None):
    config=run('pct','config',c)
    k=dict(l.split(': ',1) for l in config.splitlines() if ': ' in l)
    kind='lab' if lab else 'node'
    tag=k.get('description','').removesuffix('%0A')
    if (k.get('unprivileged')!='1' or k.get('hostname')!=guestname(c,lab) or
        not re.fullmatch('mcx-'+kind+'-v1-[a-f0-9]{32}',tag) or (expected and tag!=expected)
        or any(re.match(r'^(mp\d|dev\d|unused|lxc\.|hookscript|net[1-9]|features)',q) for q in k)):
        raise Stop('CT gehört nicht eindeutig zu dieser Installation.')
    return k,tag

def inside(c,*args,**kwargs):return run('pct','exec',c,'--',*args,**kwargs)

def guest(c,**d):
    return json.loads(inside(c,'/usr/bin/python3','-IB',BASE+'guest.py',inp=json.dumps(d)+'\n',timeout=160).splitlines()[-1])

def push(c,path,content):
    with tempfile.TemporaryDirectory(prefix='mcx-',dir='/run') as tmp:
        p=Path(tmp)/'file'
        p.write_text(content)
        run('pct','push',c,p,path,'--perms','0644')

def netwait(c):
    probe="""systemctl is-active --quiet networking && ip -4 route show default | grep -q 'dev eth0' && ip -4 -o addr show dev eth0 scope global | grep -q 'inet ' && getent ahostsv4 deb.debian.org >/dev/null && getent ahostsv4 pypi.org >/dev/null"""
    for _ in range(18):
        if inside(c,'timeout','5','sh','-c',probe,ok=False):return True
        time.sleep(2)
    return False

def getip(c):
    rows=json.loads(inside(c,'ip','-j','-4','addr','show','dev','eth0'))
    nets=[ipaddress.IPv4Interface(x['local']+'/'+str(x['prefixlen'])) for row in rows for x in row['addr_info'] if x['scope']=='global']
    if len(nets)!=1:raise Stop('Genau eine private LAN-IP ist erforderlich.')
    n=nets[0]
    if not any(n.network.subnet_of(ipaddress.ip_network(q)) for q in ['192.168.0.0/16','172.16.0.0/12','10.0.0.0/8']) or any(ipaddress.ip_address(t) in n.network for t in IP.values()):
        raise Stop('Nur private LANs ohne Überschneidung mit dem Tunnel.')
    return str(n.ip)

def boot(c):
    if 'stopped' in run('pct','status',c):run('pct','start',c,timeout=120)
    for _ in range(30):
        if inside(c,'test','-e','/run/systemd/private',ok=False):break
        time.sleep(1)
    inside(c,'systemctl','mask','--now','ssh.service','ssh.socket')

def setup(c,a,tag):
    cfg,_=marker(c,a.lab,tag)
    boot(c)
    ready=inside(c,'test','-f',BASE+'ready',ok=False)
    if not ready:
        if inside(c,'test','-e','/etc/meshchatx/pair.json',ok=False):raise Stop('Installationszustand prüfen.')
        if not netwait(c):
            if a.lab or input('DHCP, Route oder DNS fehlt. Feste IP eintragen? [ja/Nein] > ')!='ja':raise Stop('LAN-Einstellungen prüfen.')
            settings,dns=manual()
            parts=cfg['net0'].split(',')
            net=','.join([s for s in parts if not s.startswith(('ip=','gw='))]+[settings])
            marker(c,a.lab,tag)
            run('pct','shutdown',c,'--timeout',40)
            run('pct','set',c,'--net0',net,*dns)
            boot(c)
            if not netwait(c):raise Stop('Gateway oder DNS fehlt weiterhin.')
        lan=getip(c)
        print(f'CT {c} – LAN {lan}, installiere geprüfte Pakete …')
        inside(c,'install','-d','-m','0755',BASE)
        for fn,v in FILES.items():push(c,fn,v)
        inside(c,'/bin/bash',BASE+'prepare',timeout=1200,stream=True)
    lan=getip(c)
    if inside(c,'test','-f','/etc/meshchatx/pair.json',ok=False):
        st=guest(c,action='status')
    else:
        if a.lab:
            role=a.role;mode='privat';alias='Lab-'+role;endpoint=lan if role=='A' else ''
            password=sys.stdin.readline().rstrip('\n')
        else:
            role=pick('A lädt ein, B nimmt an',['A','B'],a.role)
            endpoint=host(input('Öffentlicher DNS-Name oder IPv4 von A > ').strip().lower()) if role=='A' else ''
            alias=input('Dein Anzeigename > ').strip()
            print('Parallel verbindet zusätzlich mit öffentlichen Knoten. Alias und Chatadresse können sichtbar werden.')
            mode=pick('Verbindungswege',['privat','parallel'],default='privat')
            password=getpass.getpass('Webpasswort (12–72 UTF-8-Bytes, Enter erzeugt ein zufälliges Startpasswort) > ')
            if password and password!=getpass.getpass('Passwort wiederholen > '):raise Stop('Passwörter sind verschieden.')
        if password and not 12<=len(password.encode())<=72:raise Stop('Passwortlänge prüfen.')
        st=guest(c,action='init',role=role,alias=alias,mode=mode,password=password,lab=a.lab,endpoint=endpoint)
    if not a.lab and cfg.get('onboot')!='1':run('pct','set',c,'--onboot','1')
    return st

def show(c,st):
    print(f"CT {c} · {st['role']} · {st['mode']} · LAN {st['ip']} · Dienst {st['service']}")
    print('Deine Verbindungszeile – nur an die Gegenstelle senden')
    print(st['mine'])
    if st['role']=='A' and not st['lab']:
        print(f"LAN-Adresse reservieren. Nur UDP 51942 an {st['ip']} weiterleiten. WAN-Test erforderlich.")
    print('SHA-256 des HTTPS-Zertifikats',st['tls'])
    if st.get('initial'):
        print(f'Startpasswort im Gast. Nur lokal ablesen: pct exec {c} -- cat /root/meshchatx-startpasswort')
        print('Nach der Anmeldung Passwort ändern und die Startdatei im Gast löschen.')
    if st['role']=='A' and not st['peer']:
        print('WireGuard wartet ohne zugelassene Gegenstelle. HTTPS im LAN nach Dienststart:')
        print(f"https://{st['ip']}:8000/")
    if st['peer']:
        print('Chatadresse der Gegenstelle',parse(st['peer'],st['lab'])[3])
        print('Gemeinsamer Prüfwert',code(st['mine'],st['peer'],st['lab']))
        print('Lokale Anmeldung',f"https://{st['ip']}:8000/")
        print('Letzter Handshake in Sekunden',st['age'] if st['age'] is not None else 'noch keiner','| TCP 4242', 'verbunden' if st['linked'] else 'nicht bestätigt')
        print('Reticulum-Pfad', 'gefunden' if st['path'] else 'noch nicht bestätigt')
        print('Nach der Kopplung beider Seiten ein bis drei Minuten warten. Die Verbindung mit Nachricht und Antwort prüfen.')

def manage(c,st):
    show(c,st)
    if not st['peer']:
        print('Eine leere Eingabe unterbricht. Später mit derselben Datei und --resume',c,'weiterfahren.')
        peer=input('Verbindungszeile der Gegenstelle hier einfügen > ').strip()
        if not peer:return
        check=code(st['mine'],peer,st['lab'])
        print('Vollständigen Prüfwert telefonisch vergleichen\n'+check)
        if input('Stimmen alle Gruppen auf beiden Seiten überein? [ja/Nein] > ')!='ja':
            print('Keine Verbindung aktiviert.');return
        st=guest(c,action='pair',peer=peer,confirm=check)
    else:
        print('privat = nur Tunnel, parallel = beide Wege, public = nur öffentlich. Öffentliche Wege können Namen und Adresse bekanntgeben.')
        v=input('Modus ändern, reparieren oder Enter für Ende [privat/parallel/public/reparieren] > ').strip()
        if not v:return
        if v=='reparieren':st=guest(c,action='repair')
        elif v in ('privat','parallel','public'):st=guest(c,action='mode',mode=v)
        else:raise Stop('Auswahl unbekannt.')
    show(c,st)

def main():
    global created
    parser=argparse.ArgumentParser(prog='install.sh',description='MeshChatX auf Proxmox VE 9 – '+BUILD)
    g=parser.add_mutually_exclusive_group()
    for k in ('check','plan','install'):g.add_argument('--'+k,action='store_true')
    for k in ('resume','status'):g.add_argument('--'+k,type=int,metavar='ID')
    parser.add_argument('--ct',type=int)
    for k in ('bridge','disk','templates'):parser.add_argument('--'+k)
    parser.add_argument('--role',choices=['A','B'])
    parser.add_argument('--lab',action='store_true',help='Frisches privates Testsystem, kein Autostart, Passwort nur über Pipe')
    a=parser.parse_args()
    if os.geteuid()!=0 or platform.machine()!='x86_64' or not all(shutil.which(k) for k in ['pct','pvesh','pveam','pvesm','pveversion']):
        raise Stop('Auf dem Proxmox-Knoten als root ausführen. PVE 9, amd64 und Python 3 sind erforderlich.')
    if a.lab and not (a.status or a.resume or (a.install and a.ct and a.bridge and a.disk and a.templates and a.role and not sys.stdin.isatty())):
        raise Stop('Labormodus nur mit vollständigen Parametern.')
    if not a.lab and not (a.check or a.status or a.plan) and not sys.stdin.isatty():raise Stop('Interaktive Proxmox-Shell erforderlich.')
    if not any([a.check,a.plan,a.install,a.resume,a.status]):
        print('MeshChatX',BUILD)
        choice=input('Neue Installation [Enter], bestehende ID eingeben oder p für Vorprüfung > ').strip()
        if choice=='p':a.check=True
        elif choice:a.resume=int(choice)
    if a.resume is not None or a.status is not None:
        c=a.resume if a.resume is not None else a.status
        if not 100<=c<=999999999:raise Stop('Ungültige CT-ID.')
        _,tag=marker(c,a.lab)
        if a.status:show(c,guest(c,action='status'));return
        if not run('pveversion').startswith('pve-manager/9.'):raise Stop('PVE 9 erforderlich.')
        created=c
        st=setup(c,a,tag)
    else:
        n,b,d,t=inventory()
        c=a.ct if a.ct is not None else n
        checkid(c)
        if a.check:
            for s in t:print(s,template(s))
            print('Privates LAN und DHCP vor Ort prüfen. Ein externer Handshake belegt die Erreichbarkeit von UDP 51942.')
            return
        if not a.ct and sys.stdin.isatty():
            c=int(input(f'CT-ID [{n}] > ').strip() or str(n));checkid(c)
        bridge=pick('Vertrauenswürdiges Heimnetz',b,a.bridge)
        disk=pick('Containerplatte',list(d),a.disk)
        store=pick('Vorlagen',list(t),a.templates)
        settings,dns='ip=dhcp',[]
        if not a.lab and sys.stdin.isatty() and input('DHCP [Enter] oder feste IP [f] > ').strip()=='f':settings,dns=manual()
        # With Debian 13 ifupdown2, an extra inet6 manual stanza can
        # start a blocking DHCPv6 request alongside IPv4 DHCP.
        net='name=eth0,type=veth,bridge='+bridge+',firewall=1,'+settings
        print(f'CT {c} · {guestname(c,a.lab)} · unprivilegiert · Debian 13 · 2 CPU · 2 GiB RAM · 8 GiB auf {disk}\n{net}\n{store} · {template(store)}')
        if a.plan:return
        if not a.lab:
            print('A braucht einen erreichbaren UDP-Port 51942. B verbindet ausgehend. Keine Änderungen am Router.')
            if input('Ist dieses Netz das vertrauenswürdige LAN? Zum Anlegen genau JA eingeben > ')!='JA':
                print('Abgebrochen. Kein neuer Container.');return
        image=template(store,True)
        checkid(c)
        kind='lab' if a.lab else 'node'
        tag='mcx-'+kind+'-v1-'+secrets.token_hex(16)
        print('Anlagekennung',tag,flush=True)
        run('pct','create',c,image,'--hostname',guestname(c,a.lab),'--description',tag,'--unprivileged','1',
            '--memory','2048','--cores','2','--rootfs',disk+':8','--cmode','tty','--onboot','0','--net0',net,*dns,timeout=480,stream=True)
        created=c
        st=setup(c,a,tag)
    if a.lab:show(c,st)
    else:manage(c,st)

if __name__=='__main__':
    created=None
    os.umask(0o022) # pct's unprivileged unpacker must be able to traverse its own directories
    try:main()
    except (Stop,ValueError,EOFError,KeyboardInterrupt,KeyError,OSError,subprocess.TimeoutExpired) as ex:
        print('Angehalten.',str(ex)[:190] if not isinstance(ex,subprocess.TimeoutExpired) else 'Zeitüberschreitung.',file=sys.stderr)
        if created:print('Nach Korrektur mit derselben Datei und --resume',created,'fortsetzen. Es wurde nichts gelöscht.',file=sys.stderr)
        sys.exit(1)
