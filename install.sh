#!/bin/bash
# MeshChatX for Proxmox VE 9 · self-contained installer
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8
exec /usr/bin/python3 -IBu /dev/fd/3 "$@" 3<<'MCX_PYTHON'
import base64, binascii, hashlib, ipaddress, re

VERSION="MC1"
PORT=51942
IP={"A":"10.203.42.1","B":"10.203.42.2"}
def other(role):
    if role not in IP: raise ValueError("Rolle A oder B wählen.")
    return "B" if role=="A" else "A"

def validkey(s):
    if not re.fullmatch(r"[A-Za-z0-9+/]{43}=",s): raise ValueError("Schlüsselformat ungültig.")
    try: raw=base64.b64decode(s,validate=True)
    except binascii.Error: raise ValueError("Schlüsselformat ungültig.") from None
    if len(raw)!=32 or not any(raw) or base64.b64encode(raw).decode()!=s:
        raise ValueError("Ungültiger öffentlicher Schlüssel.")
    return s

def host(s,lab=False):
    if not isinstance(s,str) or len(s)>200: raise ValueError("Endpunkt ungültig.")
    try: a=ipaddress.IPv4Address(s)
    except ValueError:
        if (lab or not re.fullmatch(r"[a-z0-9.-]+",s) or "." not in s
          or not re.fullmatch("[a-z]{2,63}",s.split(".")[-1])
          or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?",l) for l in s.split("."))):
            raise ValueError("Bitte öffentliche IPv4 oder DNS-Namen angeben.")
        return s
    private=any(a in ipaddress.ip_network(c) for c in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16"))
    if str(a)!=s or a.is_reserved or a.is_multicast or (not a.is_global and not (lab and private)) or s in IP.values():
        raise ValueError("Diese IPv4 ist für den Endpunkt nicht zulässig.")
    return s

def parse(s,lab=False):
    if not isinstance(s,str) or not 60<=len(s)<=340 or not re.fullmatch(r"[a-zA-Z0-9:/+=.|-]+",s):
        raise ValueError("Nur eine vollständige Verbindungszeile einfügen.")
    f=s.split("|")
    if len(f)!=6 or f[0]!=VERSION or f[1] not in IP or not re.fullmatch("[0-9a-f]{32}",f[3]) or not int(f[3],16):
        raise ValueError("Format, Rolle oder LXMF-Adresse ungültig.")
    validkey(f[2])
    if f[1]=="A":
        host(f[4],lab)
        if f[5]!=str(PORT): raise ValueError("Falscher Port.")
    elif f[4:]!=["-","-"]: raise ValueError("Nur A gibt den Endpunkt vor.")
    return f

def card(role,pub,lxmf,endpoint,lab=False):
    line="|".join([VERSION,role,pub,lxmf,endpoint if role=="A" else "-",str(PORT) if role=="A" else "-"])
    parse(line,lab)
    return line

def code(mine,theirs,lab=False):
    a,b=parse(mine,lab),parse(theirs,lab)
    if a[1]==b[1] or a[2]==b[2] or a[3]==b[3]:
        raise ValueError("Zwei verschiedene Rollen, Schlüssel und Chatadressen nötig.")
    lines=(mine,theirs) if a[1]=="A" else (theirs,mine)
    result=hashlib.sha256(("meshchatx-pair-v1\n"+"\n".join(lines)+"\n").encode("ascii")).hexdigest()[:32].upper()
    return "-".join(result[i:i+4] for i in range(0,32,4))

import argparse, json, os, sys, time, shutil, subprocess, platform, socket, getpass, secrets, tempfile
from pathlib import Path

FILES={'/opt/meshchatx/app.py': "# Runs unprivileged, both for initial identity and for the actual application.\nimport json, os, sys, subprocess, ipaddress, hashlib, ssl, time\nfrom pathlib import Path\n\nROOT=Path('/var/lib/meshchatx')\nDATA=ROOT/'storage'\nCONF=ROOT/'rns'\nTLS=ROOT/'tls'\nBIN='/opt/meshchatx/venv/bin/'\nOPTIONS=Path('/etc/meshchatx/start.json')\n\ndef lan():\n    items=json.loads(subprocess.check_output(['ip','-j','-4','addr','show','dev','eth0']))\n    v=[str(ipaddress.IPv4Address(v['local'])) for n in items for v in n['addr_info'] if v['scope']=='global']\n    if len(v)!=1:raise ValueError('eth0 braucht genau eine LAN-Adresse.')\n    return v[0]\n\ndef cert(ip):\n    TLS.mkdir(mode=0o700,exist_ok=True)\n    crt=TLS/'cert.pem'\n    key=TLS/'key.pem'\n    name=Path('/etc/hostname').read_text().strip()\n    if not name.replace('-','').isalnum(): name='meshchatx'\n    if not key.exists():\n        if crt.exists(): raise RuntimeError('TLS-Schlüssel fehlt.')\n        subprocess.run(['openssl','genpkey','-algorithm','EC','-pkeyopt','ec_paramgen_curve:P-256','-out',key],check=True)\n    if not crt.exists() or subprocess.run(['openssl','x509','-in',crt,'-noout','-checkend','604800'],capture_output=True).returncode or ('IP Address:'+ip+',') not in subprocess.check_output(['openssl','x509','-in',crt,'-noout','-ext','subjectAltName'],text=True):\n        temp=TLS/'cert.tmp'\n        subprocess.run(['openssl','req','-new','-x509','-key',key,'-sha256','-days','365','-subj','/CN='+name,\n          '-addext',f'subjectAltName=IP:{ip},DNS:{name}','-out',temp],check=True)\n        os.replace(temp,crt)\n    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(crt.read_text())).hexdigest()\n\ndef initialize():\n    import bcrypt,RNS\n    from meshchatx.src.backend.database import Database\n    from meshchatx.src.backend.config_manager import ConfigManager\n    params=json.load(sys.stdin)\n    DATA.mkdir(mode=0o700,exist_ok=True)\n    fn=DATA/'identity'\n    if not fn.exists():\n        if (DATA/'identities').exists():raise RuntimeError('Identität fehlt bei vorhandenen Daten.')\n        identity=RNS.Identity()\n        with fn.open('xb') as f:f.write(identity.get_private_key())\n    else:\n        identity=RNS.Identity.from_file(str(fn))\n        if not identity:raise RuntimeError('Identität ist unlesbar.')\n    folder=DATA/'identities'/identity.hash.hex()\n    folder.mkdir(mode=0o700,parents=True,exist_ok=True)\n    db=Database(str(folder/'database.db'))\n    db.initialize()\n    cfg=ConfigManager(db)\n    password=params['password'].encode('utf-8')\n    if not 12<=len(password)<=72:raise ValueError('Passwortlänge')\n    if not cfg.auth_password_hash.get():\n        cfg.auth_password_hash.set(bcrypt.hashpw(password,bcrypt.gensalt()).decode())\n    elif not bcrypt.checkpw(password,cfg.auth_password_hash.get().encode()):\n        raise ValueError('Die Einrichtung wurde begonnen. Bisheriges Passwort verwenden.')\n    cfg.auth_enabled.set(True)\n    cfg.display_name.set(params['alias'])\n    cfg.auto_announce_enabled.set(True)\n    cfg.auto_announce_interval_seconds.set(3600)\n    addr=RNS.Destination.hash_from_name_and_identity('lxmf.delivery',identity).hex()\n    print(json.dumps({'lxmf':addr,'tls':cert(lan())}))\n\ndef serve():\n    profile=json.loads(OPTIONS.read_text())\n    ip=lan()\n    cert(ip)\n    CONF.mkdir(exist_ok=True,mode=0o700)\n    rns='''[reticulum]\n  enable_transport = No\n  share_instance = Yes\n  discover_interfaces = No\n  autoconnect_discovered_interfaces = 0\n  panic_on_interface_error = No\n[logging]\n  loglevel = 4\n[interfaces]\n  [[LAN discovery disabled]]\n    type = AutoInterface\n    enabled = No\n'''\n    if profile['private']:\n        if profile['role']=='A':\n            rns+='''  [[Private tunnel]]\n    type = TCPServerInterface\n    enabled = Yes\n    listen_ip = 10.203.42.1\n    listen_port = 4242\n'''\n        else:\n            rns+='''  [[Private tunnel]]\n    type = TCPClientInterface\n    enabled = Yes\n    target_host = 10.203.42.1\n    target_port = 4242\n'''\n    if profile['public']:\n        for name,dns in [('SWISS RNS','swiss-rns.cl0ud.ch'),('AT Vienna','rns.radical.computer')]:\n            rns+=f'''  [[{name}]]\n    type = TCPClientInterface\n    enabled = Yes\n    target_host = {dns}\n    target_port = 4242\n'''\n    tmp=CONF/'config.tmp'\n    tmp.write_text(rns)\n    os.replace(tmp,CONF/'config')\n    os.execv(BIN+'meshchatx',['meshchatx','--headless','--disable-plugins','--auth','--host',ip,'--port','8000',\n        '--reticulum-config-dir',str(CONF),'--storage-dir',str(DATA),'--ssl-cert',str(TLS/'cert.pem'),'--ssl-key',str(TLS/'key.pem')])\n\nif __name__=='__main__':\n    os.umask(0o077)\n    if sys.argv[1]=='init': initialize()\n    elif sys.argv[1]=='fingerprint': print(hashlib.sha256(ssl.PEM_cert_to_DER_cert((TLS/'cert.pem').read_text())).hexdigest())\n    elif sys.argv[1]=='serve':serve()\n    else: sys.exit(2)\n", '/opt/meshchatx/guest.py': '#!/usr/bin/python3\n# Only runs as root in a dedicated guest. No remote input is passed to a shell.\nimport base64, binascii, hashlib, ipaddress, re\n\nVERSION="MC1"\nPORT=51942\nIP={"A":"10.203.42.1","B":"10.203.42.2"}\ndef other(role):\n    if role not in IP: raise ValueError("Rolle A oder B wählen.")\n    return "B" if role=="A" else "A"\n\ndef validkey(s):\n    if not re.fullmatch(r"[A-Za-z0-9+/]{43}=",s): raise ValueError("Schlüsselformat ungültig.")\n    try: raw=base64.b64decode(s,validate=True)\n    except binascii.Error: raise ValueError("Schlüsselformat ungültig.") from None\n    if len(raw)!=32 or not any(raw) or base64.b64encode(raw).decode()!=s:\n        raise ValueError("Ungültiger öffentlicher Schlüssel.")\n    return s\n\ndef host(s,lab=False):\n    if not isinstance(s,str) or len(s)>200: raise ValueError("Endpunkt ungültig.")\n    try: a=ipaddress.IPv4Address(s)\n    except ValueError:\n        if (lab or not re.fullmatch(r"[a-z0-9.-]+",s) or "." not in s\n          or not re.fullmatch("[a-z]{2,63}",s.split(".")[-1])\n          or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?",l) for l in s.split("."))):\n            raise ValueError("Bitte öffentliche IPv4 oder DNS-Namen angeben.")\n        return s\n    private=any(a in ipaddress.ip_network(c) for c in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16"))\n    if str(a)!=s or a.is_reserved or a.is_multicast or (not a.is_global and not (lab and private)) or s in IP.values():\n        raise ValueError("Diese IPv4 ist für den Endpunkt nicht zulässig.")\n    return s\n\ndef parse(s,lab=False):\n    if not isinstance(s,str) or not 60<=len(s)<=340 or not re.fullmatch(r"[a-zA-Z0-9:/+=.|-]+",s):\n        raise ValueError("Nur eine vollständige Verbindungszeile einfügen.")\n    f=s.split("|")\n    if len(f)!=6 or f[0]!=VERSION or f[1] not in IP or not re.fullmatch("[0-9a-f]{32}",f[3]) or not int(f[3],16):\n        raise ValueError("Format, Rolle oder LXMF-Adresse ungültig.")\n    validkey(f[2])\n    if f[1]=="A":\n        host(f[4],lab)\n        if f[5]!=str(PORT): raise ValueError("Falscher Port.")\n    elif f[4:]!=["-","-"]: raise ValueError("Nur A gibt den Endpunkt vor.")\n    return f\n\ndef card(role,pub,lxmf,endpoint,lab=False):\n    line="|".join([VERSION,role,pub,lxmf,endpoint if role=="A" else "-",str(PORT) if role=="A" else "-"])\n    parse(line,lab)\n    return line\n\ndef code(mine,theirs,lab=False):\n    a,b=parse(mine,lab),parse(theirs,lab)\n    if a[1]==b[1] or a[2]==b[2] or a[3]==b[3]:\n        raise ValueError("Zwei verschiedene Rollen, Schlüssel und Chatadressen nötig.")\n    lines=(mine,theirs) if a[1]=="A" else (theirs,mine)\n    result=hashlib.sha256(("meshchatx-pair-v1\\n"+"\\n".join(lines)+"\\n").encode("ascii")).hexdigest()[:32].upper()\n    return "-".join(result[i:i+4] for i in range(0,32,4))\n\nimport sys, os, ssl, secrets, socket, time, subprocess, json, tempfile, fcntl, pwd\nfrom pathlib import Path\nE=Path(\'/etc/meshchatx\')\nSTATE=E/\'pair.json\'\nKEY=E/\'wg.key\'\nINITIAL=Path(\'/root/meshchatx-startpasswort\')\nLIVE=E/\'start.json\'\nAPP=[\'runuser\',\'-u\',\'meshchatx\',\'--\',\'env\',\'HOME=/var/lib/meshchatx\',\'/opt/meshchatx/venv/bin/python\',\'-IB\',\'/opt/meshchatx/app.py\']\nMODES=(\'privat\',\'parallel\',\'public\')\nWG=\'wg0\'\n\ndef run(*a,inp=None,soft=False,timeout=45):\n    p=subprocess.run(list(a),input=inp or \'\',text=True,capture_output=True,timeout=timeout)\n    if p.returncode and not soft:\n        if a[0]==\'nft\':print(p.stderr[:320],file=sys.stderr)\n        if a[0]==\'runuser\': print(p.stderr.splitlines()[-1][:130] if p.stderr else \'App-Fehler\',file=sys.stderr)\n        raise RuntimeError(\'Fehler bei \'+a[0]+\' \'+a[1]+\'. Details lokal prüfen.\')\n    return p.stdout.strip() if not p.returncode else \'\'\n\ndef write(path,data,mode=0o600):\n    path=Path(path)\n    fd,t=tempfile.mkstemp(dir=path.parent)\n    try:\n        with os.fdopen(fd,\'w\') as f:\n            f.write(data);f.flush();os.fsync(f.fileno());os.fchmod(f.fileno(),mode)\n        os.replace(t,path)\n    finally:\n        if os.path.exists(t):os.unlink(t)\n\ndef network():\n    nets=[ipaddress.IPv4Interface(x[\'local\']+\'/\'+str(x[\'prefixlen\'])) for row in json.loads(run(\'ip\',\'-j\',\'-4\',\'addr\',\'show\',\'dev\',\'eth0\')) for x in row[\'addr_info\'] if x[\'scope\']==\'global\']\n    if len(nets)!=1:raise ValueError(\'Eine LAN-IP erforderlich.\')\n    n=nets[0]\n    if not any(n.network.subnet_of(ipaddress.ip_network(c)) for c in [\'192.168.0.0/16\',\'172.16.0.0/12\',\'10.0.0.0/8\']):\n        raise ValueError(\'Abbruch. Private LAN-Bridge und Netzmaske prüfen.\')\n    if any(ipaddress.ip_address(v) in n.network for v in IP.values()):raise ValueError(\'LAN und Tunnel überschneiden sich.\')\n    return str(n.ip),str(n.network)\n\ndef firewall(role,ip,net,priv,pub):\n    uid=pwd.getpwnam(\'meshchatx\').pw_uid\n    local=IP[role]; peer=IP[other(role)]\n    incoming=(f\'iifname "wg0" ip saddr {peer} ip daddr {local} tcp dport 4242 accept\' if role==\'A\' else\n        f\'iifname "wg0" ip saddr {peer} ip daddr {local} tcp sport 4242 ct state established accept\') if priv else \'\'\n    outgoing=(f\'oifname "wg0" ip saddr {local} ip daddr {peer} tcp sport 4242 ct state established accept\' if role==\'A\' else\n        f\'oifname "wg0" ip saddr {local} ip daddr {peer} tcp dport 4242 accept\') if priv else \'\'\n    extra=(f\'meta skuid {uid} udp dport 53 accept\\n  meta skuid {uid} tcp dport 53 accept\\n  meta skuid {uid} ip daddr != {net} tcp dport 4242 accept\' if pub else \'\')\n    wan=\'iifname "eth0" ip protocol udp udp dport 51942 accept\' if priv else \'\'\n    # Encrypted packets can retain the originating app\'s skuid.\n    # Match only WireGuard\'s outer packets carrying its kernel mark.\n    outer=\'oifname "eth0" meta mark 51942 udp sport 51942 accept\' if priv else \'\'\n    data=f\'\'\'#!/usr/sbin/nft -f\nadd table inet meshchatx\ndelete table inet meshchatx\ntable inet meshchatx {{\n chain input {{\n  type filter hook input priority 0; policy drop;\n  iifname "lo" accept\n  {incoming}\n  iifname "wg0" drop\n  ip daddr {local} drop\n  iifname "eth0" udp sport 67 udp dport 68 accept\n  {wan}\n  iifname "eth0" ip saddr {net} ip daddr {ip} tcp dport 8000 accept\n  tcp dport {{ 8000, 4242 }} drop\n  ct state established,related accept\n }}\n chain forward {{\n  type filter hook forward priority 0; policy drop;\n }}\n chain output {{\n  type filter hook output priority 0; policy accept;\n  oifname "lo" accept\n  {outgoing}\n  oifname "wg0" drop\n  ip daddr {peer} drop\n  {outer}\n  ip daddr {net} tcp sport 8000 ct state established accept\n  {extra}\n  meta skuid {uid} drop\n }}\n}}\n\'\'\'\n    p=Path(\'/etc/nftables.conf\')\n    if not p.exists() or p.read_text()!=data or not run(\'nft\',\'list\',\'table\',\'inet\',\'meshchatx\',soft=True):\n        run(\'nft\',\'-c\',\'-f\',\'-\',inp=data)\n        run(\'nft\',\'-f\',\'-\',inp=data)\n        write(p,data)\n    if run(\'systemctl\',\'is-enabled\',\'nftables\',soft=True)!=\'enabled\':\n        run(\'systemctl\',\'enable\',\'nftables.service\')\n    if run(\'systemctl\',\'is-active\',\'nftables\',soft=True)!=\'active\': run(\'systemctl\',\'start\',\'nftables\')\n\ndef pubkey():\n    return validkey(run(\'wg\',\'pubkey\',inp=KEY.read_text()))\n\ndef active():\n    return WG in run(\'wg\',\'show\',\'interfaces\').split()\n\ndef handshake():\n    rows=run(\'wg\',\'show\',WG,\'latest-handshakes\',soft=True).split()\n    if len(rows)==2 and rows[1]!=\'0\':return max(0,int(time.time())-int(rows[1]))\n    return None\n\ndef endpoint(st,initial):\n    if st[\'role\']!=\'B\':return\n    age=handshake()\n    if not initial and age is not None and age<150:return\n    name=parse(st[\'peer\'],st[\'lab\'])[4]\n    try:\n        addr=socket.getaddrinfo(name,None,socket.AF_INET,socket.SOCK_DGRAM)[0][4][0]\n        host(addr,st[\'lab\'])\n    except (OSError,ValueError):\n        print(\'DNS/Endpunkt noch nicht bereit. Nächster Versuch per Timer.\',file=sys.stderr);return\n    if st[\'lab\'] and ipaddress.ip_address(addr) not in ipaddress.ip_network(network()[1]):\n        raise ValueError(\'Labortest nur im lokalen Subnetz.\')\n    k=parse(st[\'peer\'],st[\'lab\'])[2]\n    run(\'wg\',\'set\',WG,\'peer\',k,\'endpoint\',addr+\':\'+str(PORT),\'persistent-keepalive\',\'25\')\n\nPATHINFO=Path(\'/run/meshchatx-path\')\n\ndef connection(st):\n    if not active():return \'\'\n    local,remote=IP[st[\'role\']],IP[other(st[\'role\'])]\n    for line in run(\'ss\',\'-Htn\',\'state\',\'established\',soft=True).splitlines():\n        fields=line.split()\n        if len(fields)<4:continue\n        src,dst=fields[2:4]\n        if src.startswith(local+\':\') and dst.startswith(remote+\':\') and (src if st[\'role\']==\'A\' else dst).endswith(\':4242\'):\n            return src+\'>\'+dst\n    return \'\'\n\ndef discover(st):\n    link=connection(st)\n    if not link:\n        PATHINFO.unlink(missing_ok=True)\n        return\n    if PATHINFO.is_file() and PATHINFO.read_text()==link:return\n    # A startup announce can precede the TCP connection. Ask RNS for the\n    # verified peer on each new session using the service user\'s shared instance.\n    if \'@rns/default\' not in run(\'ss\',\'-Hxl\',soft=True):return\n    target=parse(st[\'peer\'],st[\'lab\'])[3]\n    result=run(\'runuser\',\'-u\',\'meshchatx\',\'--\',\'env\',\'HOME=/var/lib/meshchatx\',\n        \'timeout\',\'14\',\'/opt/meshchatx/venv/bin/rnpath\',\'--config\',\'/var/lib/meshchatx/rns\',\n        \'-w\',\'8\',target,timeout=18,soft=True)\n    if \'Path found\' in result:\n        write(PATHINFO,link)\n\ndef apply(st,force=False):\n    ip,net=network()\n    role=st[\'role\']\n    lab=st[\'lab\']\n    if pubkey()!=parse(st[\'mine\'],lab)[2]: raise ValueError(\'Lokale Schlüssel stimmen nicht mehr überein.\')\n    if st[\'peer\']: code(st[\'mine\'],st[\'peer\'],lab)\n    priv=bool((role==\'A\' or st[\'peer\']) and st[\'mode\']!=\'public\')\n    pub=bool(st[\'mode\']!=\'privat\' and (st[\'peer\'] or (role==\'A\' and not lab and st[\'mode\']==\'parallel\')))\n    firewall(role,ip,net,priv,pub)\n    ready=False\n    if priv:\n        try:\n            peerkey=parse(st[\'peer\'],lab)[2] if st[\'peer\'] else None\n            new=not active()\n            if new:run(\'ip\',\'link\',\'add\',WG,\'type\',\'wireguard\')\n            elif run(\'wg\',\'show\',WG,\'public-key\') not in (\'\',\'(none)\',pubkey()):raise ValueError(\'Fremde Schnittstelle wg0.\')\n            if not set(run(\'wg\',\'show\',WG,\'peers\').split()).issubset({peerkey}):\n                raise ValueError(\'Unerwartete Gegenstelle.\')\n            dst=IP[other(role)]+\'/32\'\n            args=[\'peer\',peerkey,\'allowed-ips\',dst] if peerkey else []\n            run(\'wg\',\'set\',WG,\'private-key\',str(KEY),\'listen-port\',str(PORT),\'fwmark\',str(PORT),*args)\n            run(\'ip\',\'address\',\'replace\',IP[role]+\'/32\',\'dev\',WG)\n            run(\'ip\',\'link\',\'set\',\'dev\',WG,\'mtu\',\'1380\',\'up\')\n            if peerkey:\n                run(\'ip\',\'route\',\'replace\',dst,\'dev\',WG,\'src\',IP[role])\n                endpoint(st,new or force)\n            ready=True\n        except (RuntimeError,subprocess.TimeoutExpired) as e:\n            print(str(e),file=sys.stderr)\n            if not pub:raise\n    elif active():\n        if run(\'wg\',\'show\',WG,\'public-key\')!=pubkey(): raise ValueError(\'Fremde Schnittstelle wg0.\')\n        run(\'ip\',\'link\',\'del\',WG)\n    profile=json.dumps({\'role\':role,\'private\':ready,\'public\':pub,\'ip\':ip},sort_keys=True)\n    changed=not LIVE.exists() or LIVE.read_text()!=profile\n    if changed:write(LIVE,profile,0o644)\n    if st[\'peer\'] or role==\'A\':\n        if changed or force:\n            run(\'systemctl\',\'restart\',\'meshchatx\')\n        elif run(\'systemctl\',\'is-active\',\'meshchatx\',soft=True)!=\'active\':\n            run(\'systemctl\',\'start\',\'meshchatx\')\n        if ready and st[\'peer\']:discover(st)\n        else:PATHINFO.unlink(missing_ok=True)\n\ndef init(x):\n    if STATE.exists():raise ValueError(\'Bereits eingerichtet. Schlüssel bleiben unverändert.\')\n    role=x[\'role\'];other(role)\n    ip,net=network()\n    if x[\'mode\'] not in (\'parallel\',\'privat\') or type(x[\'lab\'])!=bool:raise ValueError(\'Betriebsart prüfen.\')\n    if not re.fullmatch(r\'[\\w .-]{1,32}\',x[\'alias\']) or not x[\'alias\'].strip():raise ValueError(\'Anzeigename ungültig.\')\n    if role==\'A\':\n        host(x[\'endpoint\'],x[\'lab\'])\n        if x[\'lab\'] and x[\'endpoint\']!=ip:raise ValueError(\'Für den Labortest die lokale IP von A verwenden.\')\n    if active(): raise ValueError(\'wg0 bereits vorhanden.\')\n    firewall(role,ip,net,False,False)\n    run(\'ip\',\'link\',\'add\',\'mc-preflight\',\'type\',\'wireguard\')\n    try:\n        temp=run(\'wg\',\'genkey\')\n        run(\'wg\',\'set\',\'mc-preflight\',\'private-key\',\'/dev/stdin\',inp=temp+\'\\n\')\n        if not run(\'wg\',\'show\',\'mc-preflight\',\'public-key\'):raise RuntimeError(\'WireGuard-Test fehlgeschlagen\')\n    finally:run(\'ip\',\'link\',\'del\',\'mc-preflight\')\n    if not KEY.exists():write(KEY,run(\'wg\',\'genkey\')+\'\\n\')\n    if not x[\'password\']:\n        if not INITIAL.exists():write(INITIAL,secrets.token_urlsafe(24)+\'\\n\')\n        x[\'password\']=INITIAL.read_text().strip()\n    out=json.loads(run(*APP,\'init\',inp=json.dumps(dict(alias=x[\'alias\'],password=x[\'password\'])),timeout=100).splitlines()[-1])\n    mine=card(role,pubkey(),out[\'lxmf\'],x.get(\'endpoint\',\'\'),x[\'lab\'])\n    st=dict(role=role,mode=x[\'mode\'],lab=x[\'lab\'],mine=mine,peer=None)\n    write(STATE,json.dumps(st))\n    if role==\'A\':\n        run(\'systemctl\',\'enable\',\'--now\',\'meshchatx-link.timer\')\n        apply(st,True)\n    return st\n\ndef status(st):\n    ip,net=network()\n    if parse(st[\'mine\'],st[\'lab\'])[2]!=pubkey(): raise ValueError(\'Schlüssel stimmen nicht.\')\n    result=dict(st,ip=ip,initial=INITIAL.exists(),age=handshake(),service=run(\'systemctl\',\'is-active\',\'meshchatx\',soft=True) or \'inactive\')\n    result[\'tls\']=run(*APP,\'fingerprint\')\n    link=connection(st)\n    result[\'linked\']=bool(link)\n    result[\'path\']=bool(link and PATHINFO.exists() and PATHINFO.read_text()==link)\n    return result\n\ndef main():\n    os.umask(0o077)\n    lock=open(\'/run/meshchatx-setup.lock\',\'a\')\n    fcntl.flock(lock,fcntl.LOCK_EX)\n    if len(sys.argv)==2 and sys.argv[1]==\'tick\':\n        if STATE.exists():\n            st=json.loads(STATE.read_text())\n            if st[\'peer\'] or st[\'role\']==\'A\':apply(st)\n        return\n    x=json.load(sys.stdin)\n    if x[\'action\']==\'init\':st=init(x)\n    else:\n        if not STATE.exists():raise ValueError(\'Einrichtung fehlt.\')\n        st=json.loads(STATE.read_text())\n    if x[\'action\']==\'pair\':\n        if st[\'peer\'] and st[\'peer\']!=x[\'peer\']:raise ValueError(\'Die Kopplung besteht bereits.\')\n        if x[\'confirm\']!=code(st[\'mine\'],x[\'peer\'],st[\'lab\']):raise ValueError(\'Prüfwert falsch.\')\n        st[\'peer\']=x[\'peer\']\n        write(STATE,json.dumps(st))\n        run(\'systemctl\',\'enable\',\'--now\',\'meshchatx-link.timer\')\n        apply(st,True)\n    elif x[\'action\']==\'mode\':\n        early=st[\'role\']==\'A\' and not st[\'lab\'] and x[\'mode\'] in (\'privat\',\'parallel\')\n        if (not st[\'peer\'] and not early) or x[\'mode\'] not in MODES:raise ValueError(\'Kopplung oder Modus fehlt.\')\n        if st[\'mode\']!=x[\'mode\']:run(\'systemctl\',\'stop\',\'meshchatx\')\n        st[\'mode\']=x[\'mode\']\n        write(STATE,json.dumps(st))\n        apply(st,True)\n    elif x[\'action\']==\'repair\':\n        if st[\'peer\'] or st[\'role\']==\'A\':\n            run(\'systemctl\',\'enable\',\'--now\',\'meshchatx-link.timer\')\n            apply(st,True)\n    elif x[\'action\'] not in (\'status\',\'init\'):raise ValueError(\'Unbekannte Aktion.\')\n    print(json.dumps(status(st)))\n\nif __name__==\'__main__\':\n    try:main()\n    except (RuntimeError,ValueError,OSError,subprocess.TimeoutExpired,KeyError) as exc:\n        print(\'MeshChatX:\',str(exc)[:240],file=sys.stderr);sys.exit(2)\n', '/opt/meshchatx/prepare': '#!/bin/bash\nset -euo pipefail\numask 022\nexport LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive\ntest "$(dpkg --print-architecture)" = amd64\n. /etc/os-release\ntest "$ID:$VERSION_ID" = debian:13\nsystemctl mask --now ssh.service ssh.socket\npasswd -l root >/dev/null\ncat >/etc/sysctl.d/90-meshchatx.conf <<\'SYS\'\nnet.ipv4.ip_forward=0\nnet.ipv6.conf.all.forwarding=0\nSYS\nsysctl -q -p /etc/sysctl.d/90-meshchatx.conf\napt-get -o Acquire::Retries=2 -o APT::Update::Error-Mode=any update\napt-get -y --no-install-recommends install python3-venv curl wireguard-tools nftables ca-certificates iproute2 openssl libopus0 libogg0 libcodec2-1.2 libsodium23 libasound2t64 libportaudio2 libsndfile1\nif ! id meshchatx >/dev/null 2>&1; then\n    useradd --system --user-group --home-dir /var/lib/meshchatx --create-home --shell /usr/sbin/nologin meshchatx\nfi\ntest "$(id -u meshchatx)" -gt 0\nchmod 0700 /var/lib/meshchatx\ninstall -d -m 0755 /etc/meshchatx\ncd /opt/meshchatx\npython3 -m venv venv\nvenv/bin/python -I -m pip --isolated install --no-cache-dir --disable-pip-version-check --only-binary=:all: --require-hashes -q -r dependent.lock\nvenv/bin/python -I -m pip --isolated check\nsystemctl daemon-reload\ntest ! -e /etc/meshchatx/pair.json\ntouch /opt/meshchatx/ready\n', '/opt/meshchatx/dependent.lock': 'aiohappyeyeballs==2.7.1 --hash=sha256:9243213661e29250eb41368e5daa826fc017156c3b8a11440826b2e3ed376472\naiohttp-session==2.12.1 --hash=sha256:654df46c3c9b73294312795f558c3bca4a85bfd3b01a8b744d984ae3958dce5f\naiohttp==3.14.5 --hash=sha256:1ffa3a523a36d8628f98c06492ae16a31a23d14c0b4ec721757b477319f656d6\naioquic==1.9.2 --hash=sha256:97569cd13011d7b0046bbc8baa20732fd5b6f6f2c5dbc8d622e9431661a44b40\naiosignal==1.4.0 --hash=sha256:053243f8b92b990551949e63930a839ff0cf0b0ebbe0597b0f3fb19e1a0fe82e\nanyio==4.16.0 --hash=sha256:c66ae634e0b8228396b801741beb3294326d4b6102f7bba4041c0dfb58c29026\nattrs==26.1.0 --hash=sha256:c647aa4a12dfbad9333ca4e71fe62ddc36f4e63b2d260a37a8b83d2f043ac309\naudioop-lts==0.2.2 --hash=sha256:51c916108c56aa6e426ce611946f901badac950ee2ddaf302b7ed35d9958970d\nbcrypt==5.0.0 --hash=sha256:611f0a17aa4a25a69362dcc299fda5c8a3d4f160e2abb3831041feb77393a14a\nbleak==3.1.0 --hash=sha256:3cb08e03039f6e477c276252540416b287d4e3de63a86732780ff93a2f6e73ef\ncborx==0.2.6 --hash=sha256:e04a41be85fbe30e6aace0269a3b6ac726efca0ac479100cac20a579e9650120\ncertifi==2026.11.20 --hash=sha256:7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f\ncffi==2.1.1 --hash=sha256:a931079504ecc49efed7744c476a5c343a92fabf66dec2db95edb1b2fdc770e2\ncryptography==50.0.2 --hash=sha256:9dab55f57c74c3cad24c323bacbbd04be4705ba6eb0d92e920b1fc4837ed5079\ndbus-fast==5.2.0 --hash=sha256:da7835ccc6e8cb2b54516558097156da6dbf6636c27033b427135bad693317fb\nfrozenlist==1.8.0 --hash=sha256:fb30f9626572a76dfe4293c7194a09fb1fe93ba94c7d4f720dfae3b646b45027\nh11==0.16.0 --hash=sha256:63cf8bbe7522de3bf65932fda1d9c2772064ffb3dae62d55932da54b31cb6c86\nh2==4.4.1 --hash=sha256:0e25f1462b23c9cb82d9eb02e28bc706dac2a68cb457c6a0d74d63c8a2a5d0e6\nhpack==4.2.0 --hash=sha256:858ac0b02280fa582b5080d68db0899c62a80375e0e5413a74970c5e518b6986\nhttpcore==1.0.9 --hash=sha256:2d400746a40668fc9dec9810239072b40b4484b640a8c38fd654a024c7a1bf55\nhttpx==0.29.0 --hash=sha256:6734dcf742ced6e8018e45d3f9f7728975b6b3e1085a24f3e2c056069d858bd1\nhyperframe==6.1.0 --hash=sha256:b03380493a519fce58ea5af42e4a42317bf9bd425596f7a0835ffce80f1a42e5\nidna==3.20 --hash=sha256:ab7ae7122974553370f0bdb919e1a960b2cd1bc1ef0276416d896db81c14582c\nlandlockpy==0.2.1 --hash=sha256:ec25c9975a6e8a1803f021394cc21debe6c37e1daaa9a790af9cec7c452cc454\nlxmf==1.3.2 --hash=sha256:4246d790d9c06ef695e0d3d2d13238f0f2b8b5cec9b80f5e10db88047569e8f9\nlxst==0.6.1 --hash=sha256:824abfb95a8ed38adf9eb81cf19f8b320ece8376992cc1528fb31e72c8798998\nminiaudio==1.71 --hash=sha256:12bc33e7e61072b4b541c14e10ef76119d5643e6bbb98e2dec0c0738889438fb\nmultidict==7.2.1 --hash=sha256:cd69c99affd1b4debc1f9a53058ea6e3a9b34f2e733840bb45891666cd8ede0a\nnumpy==2.5.5 --hash=sha256:824025655df929268bfe6b47ed91a00d14209a6f760847cf150be446829e1ce4\npackaging==26.3 --hash=sha256:d7193f7c8e4e93f444fde0262bf90af30e16fa0ad0ad44cb553c87339b23cd1c\npropcache==0.5.4 --hash=sha256:f85915e00dcb1cd9f2f890ead064ed40a27df06f0db65be427b29482ae357572\npsutil==7.2.2 --hash=sha256:076a2d2f923fd4821644f5ba89f059523da90dc9014e85f8e45a5774ca5bc6f9\npycodec2==4.1.1 --hash=sha256:dcf861ff0de2d6fd52e13e8a60c5ac3de982f8b5192a7d4506a68fbdcfee8ebc\npycparser==3.12 --hash=sha256:a076f3f489b39b43ed13563a1dafe42447445bec2e294154ec5c57fcdda4c85e\npylsqpack==1.1.3 --hash=sha256:4cac49c32d9f455bea012223b8e2bc64e79d4b94eb8a8a7f60a239947b09df97\npyopenssl==26.4.0 --hash=sha256:f0eb0cb2d581d3ad2b9c489468485e7f2ab6727d08401bcf9d824c3caddf3c1c\npyserial==3.5 --hash=sha256:c4451db6ba391ca6ca299fb3ec7bae67a5c55dde170964c7a14ceefec02f2cf0\nrns==1.6.2 --hash=sha256:37257114f991c6d7717c94a4969dc549e46d1d1635f1c83e9d03065ddb200e16\nseccompy==0.2.0 --hash=sha256:993e14f0175c8c05c11b44e6333a3e40e5e0924b4d7c53154322b1797db7a375\nservice-identity==26.1.0 --hash=sha256:68c32dadbb69135fb951077677e07cd7f6031020f3a8c8f47a28cda8a0742118\ntyping-extensions==4.16.0 --hash=sha256:481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8\nwasmtime==51.0.0 --hash=sha256:e33711a78d289f98cb2302d494eed1f3498585dbdb8c6d86dbfe0c99b6b4bd4c\nwebsockets==17.4 --hash=sha256:25eb661d8ba7e2b85ebb4e7a1bb9f6a3280910ed10b84330a7abfb5ed32d2764\nyarl==1.25.1 --hash=sha256:be80550d9bfe83d9b62398a37081a90434e6df2d978ec345c3d2820de6beddab\nreticulum-meshchatx==4.13.0 --hash=sha256:5b3a1bff87ec601b36f4cc923d598939275f3b4cf8c84949c1d55cfac4c9276f\n', '/etc/systemd/system/meshchatx.service': '[Unit]\nDescription=MeshChatX private LAN interface\nAfter=network-online.target nftables.service\nWants=network-online.target\nRequires=nftables.service\nStartLimitIntervalSec=180\nStartLimitBurst=8\n[Service]\nType=simple\nUser=meshchatx\nGroup=meshchatx\nWorkingDirectory=/var/lib/meshchatx\nEnvironment=HOME=/var/lib/meshchatx\nEnvironment=OPENBLAS_NUM_THREADS=1\nExecStart=/opt/meshchatx/venv/bin/python -I -B /opt/meshchatx/app.py serve\nRestart=on-failure\nRestartSec=8\nUMask=0077\nNoNewPrivileges=yes\nPrivateTmp=yes\nProtectSystem=full\nProtectHome=yes\n[Install]\nWantedBy=multi-user.target\n', '/etc/systemd/system/meshchatx-link.service': '[Unit]\nDescription=MeshChatX bootstrap and link supervision\nWants=network-online.target\nAfter=network-online.target nftables.service\nRequires=nftables.service\n[Service]\nType=oneshot\nExecStart=/usr/bin/python3 -IB /opt/meshchatx/guest.py tick\nTimeoutStartSec=75\nUMask=0077\n', '/etc/systemd/system/meshchatx-link.timer': '[Unit]\nDescription=Check local MeshChatX links and DDNS\n[Timer]\nOnBootSec=12\nOnUnitInactiveSec=30\nAccuracySec=2\n[Install]\nWantedBy=timers.target\n'}
BASE='/opt/meshchatx/'
BUILD='0.1.0-rc5'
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
            print(title+' – '+', '.join(f'{i}) {v}' for i,v in enumerate(choices,1)))
            value=input('Nummer oder Name'+(' ['+default+']' if default else '')+' > ').strip() or default
            if value and value not in choices and value.isdecimal() and 1<=int(value)<=len(choices):
                value=choices[int(value)-1]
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

LABEL=r'[a-z][a-z0-9-]{0,61}[a-z0-9]|[a-z]'
def alias_ok(value):
    if not re.fullmatch(r'[\w .-]{1,32}',value) or not value.strip():
        raise Stop('Anzeigename mit 1 bis 32 Buchstaben, Zahlen, Leerzeichen, Punkt oder Bindestrich wählen.')
    return value.strip()

def ask_endpoint():
    print('Du lädst ein. Unter welchem Namen erreicht dich der andere Router per WireGuard?')
    print('Vollständige öffentliche Adresse, z. B. meshx.example.org oder öffentliche IPv4.')
    print('UDP 51942 muss an diesen Gast gehen. Der Name muss direkt auf den Anschluss zeigen.')
    print('Bei Cloudflare nur DNS verwenden. Für diesen Schritt ist kein Webproxy nötig.')
    while True:
        raw=input('WireGuard-Ziel für deine Einladung > ').strip().lower()
        if not raw:raise Stop('Einrichtung pausiert. Zuerst die öffentliche Adresse klären.')
        try:name=host(raw.removesuffix(':51942').removesuffix('.'))
        except ValueError:
            print('Bitte nur den vollständigen DNS-Namen oder die öffentliche IPv4 eingeben. Kein https:// oder Pfad.')
            continue
        print(f'Die Gegenseite verbindet sich mit {name}:{PORT} über UDP.')
        if not input('Stimmt das Ziel? Enter übernimmt, jede andere Eingabe fragt erneut > ').strip():return name

def identity(a,lan):
    role=pick('A lädt ein, B nimmt eine Einladung an',['A','B'],a.role)
    if role=='A':
        endpoint=lan if a.lab else ask_endpoint()
    else:
        endpoint=''
        print('Du nimmst eine Einladung an. Das WireGuard-Ziel steht in der Zeile MC1|A|…')
        print('Du brauchst dafür keine eigene Domain, keinen Webproxy und normalerweise keine Portfreigabe.')
    suggested=a.alias or ('Lab-'+role if a.lab else 'MeshChat')
    if a.lab:
        alias=alias_ok(suggested)
    else:
        while True:
            try:alias=alias_ok(input(f'Anzeigename, später im Chat änderbar [{suggested}] > ').strip() or suggested)
            except Stop as e:print(e)
            else:break
    if a.join:
        print('Privater Start mit automatisch erzeugtem Webpasswort. Der Dienst startet nach der Kopplung.')
        return role,endpoint,alias,'privat',''
    if a.lab:return role,endpoint,alias,'privat',sys.stdin.readline().rstrip('\n')
    print('Privat nutzt nur WireGuard. Parallel gibt Alias und Chatadresse an öffentliche Knoten weiter.')
    if role=='A':print('Bei Parallel beginnt die öffentliche Verbindung sofort, auch vor der Kopplung.')
    mode=pick('Verbindungswege',['privat','parallel'],default='privat')
    password=getpass.getpass('Webpasswort (12–72 UTF-8-Bytes, Enter erzeugt ein zufälliges Startpasswort) > ')
    if password and password!=getpass.getpass('Passwort wiederholen > '):raise Stop('Passwörter sind verschieden.')
    return role,endpoint,alias,mode,password

def marker(c,lab,expected=None):
    config=run('pct','config',c)
    k=dict(l.split(': ',1) for l in config.splitlines() if ': ' in l)
    kind='lab' if lab else 'node'
    tag=k.get('description','').removesuffix('%0A')
    custom=re.fullmatch('mcx-'+kind+'-v2-[a-f0-9]{32}-('+LABEL+')',tag)
    name=custom.group(1) if custom else guestname(c,lab)
    if (k.get('unprivileged')!='1' or k.get('hostname')!=name or
        not (custom or re.fullmatch('mcx-'+kind+'-v1-[a-f0-9]{32}',tag)) or (expected and tag!=expected)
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
        role,endpoint,alias,mode,password=identity(a,lan)
        if password and not 12<=len(password.encode())<=72:raise Stop('Passwortlänge prüfen.')
        st=guest(c,action='init',role=role,alias=alias,mode=mode,password=password,lab=a.lab,endpoint=endpoint)
    if not a.lab and cfg.get('onboot')!='1':run('pct','set',c,'--onboot','1')
    return st

def show(c,st):
    print(f"CT {c} · {st['role']} · {st['mode']} · LAN {st['ip']} · Dienst {st['service']}")
    print('Deine Verbindungszeile – nur an die Gegenstelle senden')
    print(st['mine'])
    if st['role']=='A' and not st['lab']:
        print('Ziel der Einladung',parse(st['mine'])[4]+':'+str(PORT),'(WireGuard, UDP)')
        print(f"LAN-Adresse reservieren. Nur UDP 51942 an {st['ip']} weiterleiten. WAN-Test erforderlich.")
    if st['role']=='B' and not st['peer']:
        print('Sende die Zeile MC1|B|… an die einladende Person. Halte deren Zeile MC1|A|… bereit.')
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
        want=other(st['role'])
        if want=='B' and not st['lab']:
            print('Vor der Kopplung kannst du auch privat oder parallel eingeben. Parallel veröffentlicht Alias und Chatadresse.')
        while True:
            peer=input(f'Komplette Zeile MC1|{want}|… einfügen > ').strip()
            if not peer:return
            if want=='B' and not st['lab'] and peer in ('privat','parallel'):
                if peer=='parallel' and input('Jetzt öffentlich verbinden? [ja/Nein] > ')!='ja':continue
                st=guest(c,action='mode',mode=peer)
                print('Aktiver Modus',st['mode'])
                continue
            try:check=code(st['mine'],peer,st['lab'])
            except ValueError as e:print(e)
            else:break
        if want=='A':
            print('WireGuard-Ziel aus der Einladung',parse(peer,st['lab'])[4]+':'+str(PORT),'(UDP)')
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
    parser.add_argument('--join',action='store_true',help='Einladung annehmen, privater Schnellstart als B')
    parser.add_argument('--alias',help='Änderbarer Vorschlag für den Anzeigenamen')
    parser.add_argument('--hostname',help='Optionaler fester CT-Name beim Erstellen')
    parser.add_argument('--lab',action='store_true',help='Frisches privates Testsystem, kein Autostart, Passwort nur über Pipe')
    a=parser.parse_args()
    if a.hostname and not re.fullmatch(LABEL,a.hostname):raise Stop('CT-Name mit kleinen Buchstaben, Ziffern und Bindestrich wählen.')
    if a.alias is not None:a.alias=alias_ok(a.alias)
    if a.join:
        if a.role=='A' or a.status is not None or a.resume is not None or a.check:
            raise Stop('--join ist nur zum Anlegen oder Planen als B vorgesehen.')
        a.role='B'
        if not a.plan:a.install=True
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
        if not a.ct and not a.join and sys.stdin.isatty():
            c=int(input(f'CT-ID [{n}] > ').strip() or str(n));checkid(c)
        bridge=pick('Vertrauenswürdiges Heimnetz',b,a.bridge)
        disk=pick('Containerplatte',list(d),a.disk,'local-lvm' if 'local-lvm' in d else None)
        store=pick('Vorlagen',list(t),a.templates,'local' if 'local' in t else None)
        settings,dns='ip=dhcp',[]
        if not (a.lab or a.join) and sys.stdin.isatty() and input('DHCP [Enter] oder feste IP [f] > ').strip()=='f':settings,dns=manual()
        # With Debian 13 ifupdown2, an extra inet6 manual stanza can
        # start a blocking DHCPv6 request alongside IPv4 DHCP.
        net='name=eth0,type=veth,bridge='+bridge+',firewall=1,'+settings
        name=a.hostname or guestname(c,a.lab)
        if a.join:print('Einladung annehmen · B · DHCP · privat · keine eigene Domain erforderlich')
        print(f'CT {c} · {name} · unprivilegiert · Debian 13 · 2 CPU · 2 GiB RAM · 8 GiB auf {disk}\n{net}\n{store} · {template(store)}')
        if a.plan:return
        if not a.lab:
            if not a.join:print('A braucht einen erreichbaren UDP-Port 51942. B verbindet ausgehend. Keine Änderungen am Router.')
            if input('Ist dieses Netz das vertrauenswürdige LAN? Zum Anlegen genau JA eingeben > ')!='JA':
                print('Abgebrochen. Kein neuer Container.');return
        image=template(store,True)
        checkid(c)
        kind='lab' if a.lab else 'node'
        tag='mcx-'+kind+'-v1-'+secrets.token_hex(16)
        if a.hostname:tag='mcx-'+kind+'-v2-'+secrets.token_hex(16)+'-'+name
        print('Anlagekennung',tag,flush=True)
        run('pct','create',c,image,'--hostname',name,'--description',tag,'--unprivileged','1',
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
MCX_PYTHON
