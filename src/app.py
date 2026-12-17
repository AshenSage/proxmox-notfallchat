# Runs unprivileged, both for initial identity and for the actual application.
import json, os, sys, subprocess, ipaddress, hashlib, ssl, time
from pathlib import Path

ROOT=Path('/var/lib/meshchatx')
DATA=ROOT/'storage'
CONF=ROOT/'rns'
TLS=ROOT/'tls'
BIN='/opt/meshchatx/venv/bin/'
OPTIONS=Path('/etc/meshchatx/start.json')

def lan():
    items=json.loads(subprocess.check_output(['ip','-j','-4','addr','show','dev','eth0']))
    v=[str(ipaddress.IPv4Address(v['local'])) for n in items for v in n['addr_info'] if v['scope']=='global']
    if len(v)!=1:raise ValueError('eth0 braucht genau eine LAN-Adresse.')
    return v[0]

def cert(ip):
    TLS.mkdir(mode=0o700,exist_ok=True)
    crt=TLS/'cert.pem'
    key=TLS/'key.pem'
    name=Path('/etc/hostname').read_text().strip()
    if not name.replace('-','').isalnum(): name='meshchatx'
    if not key.exists():
        if crt.exists(): raise RuntimeError('TLS-Schlüssel fehlt.')
        subprocess.run(['openssl','genpkey','-algorithm','EC','-pkeyopt','ec_paramgen_curve:P-256','-out',key],check=True)
    if not crt.exists() or subprocess.run(['openssl','x509','-in',crt,'-noout','-checkend','604800'],capture_output=True).returncode or ('IP Address:'+ip+',') not in subprocess.check_output(['openssl','x509','-in',crt,'-noout','-ext','subjectAltName'],text=True):
        temp=TLS/'cert.tmp'
        subprocess.run(['openssl','req','-new','-x509','-key',key,'-sha256','-days','365','-subj','/CN='+name,
          '-addext',f'subjectAltName=IP:{ip},DNS:{name}','-out',temp],check=True)
        os.replace(temp,crt)
    return hashlib.sha256(ssl.PEM_cert_to_DER_cert(crt.read_text())).hexdigest()

def initialize():
    import bcrypt,RNS
    from meshchatx.src.backend.database import Database
    from meshchatx.src.backend.config_manager import ConfigManager
    params=json.load(sys.stdin)
    DATA.mkdir(mode=0o700,exist_ok=True)
    fn=DATA/'identity'
    if not fn.exists():
        if (DATA/'identities').exists():raise RuntimeError('Identität fehlt bei vorhandenen Daten.')
        identity=RNS.Identity()
        with fn.open('xb') as f:f.write(identity.get_private_key())
    else:
        identity=RNS.Identity.from_file(str(fn))
        if not identity:raise RuntimeError('Identität ist unlesbar.')
    folder=DATA/'identities'/identity.hash.hex()
    folder.mkdir(mode=0o700,parents=True,exist_ok=True)
    db=Database(str(folder/'database.db'))
    db.initialize()
    cfg=ConfigManager(db)
    password=params['password'].encode('utf-8')
    if not 12<=len(password)<=72:raise ValueError('Passwortlänge')
    if not cfg.auth_password_hash.get():
        cfg.auth_password_hash.set(bcrypt.hashpw(password,bcrypt.gensalt()).decode())
    elif not bcrypt.checkpw(password,cfg.auth_password_hash.get().encode()):
        raise ValueError('Die Einrichtung wurde begonnen. Bisheriges Passwort verwenden.')
    cfg.auth_enabled.set(True)
    cfg.display_name.set(params['alias'])
    cfg.auto_announce_enabled.set(True)
    cfg.auto_announce_interval_seconds.set(3600)
    addr=RNS.Destination.hash_from_name_and_identity('lxmf.delivery',identity).hex()
    print(json.dumps({'lxmf':addr,'tls':cert(lan())}))

def serve():
    profile=json.loads(OPTIONS.read_text())
    ip=lan()
    cert(ip)
    CONF.mkdir(exist_ok=True,mode=0o700)
    rns='''[reticulum]
  enable_transport = No
  share_instance = Yes
  discover_interfaces = No
  autoconnect_discovered_interfaces = 0
  panic_on_interface_error = No
[logging]
  loglevel = 4
[interfaces]
  [[LAN discovery disabled]]
    type = AutoInterface
    enabled = No
'''
    if profile['private']:
        if profile['role']=='A':
            rns+='''  [[Private tunnel]]
    type = TCPServerInterface
    enabled = Yes
    listen_ip = 10.203.42.1
    listen_port = 4242
'''
        else:
            rns+='''  [[Private tunnel]]
    type = TCPClientInterface
    enabled = Yes
    target_host = 10.203.42.1
    target_port = 4242
'''
    if profile['public']:
        for name,dns in [('SWISS RNS','swiss-rns.cl0ud.ch'),('AT Vienna','rns.radical.computer')]:
            rns+=f'''  [[{name}]]
    type = TCPClientInterface
    enabled = Yes
    target_host = {dns}
    target_port = 4242
'''
    tmp=CONF/'config.tmp'
    tmp.write_text(rns)
    os.replace(tmp,CONF/'config')
    os.execv(BIN+'meshchatx',['meshchatx','--headless','--disable-plugins','--auth','--host',ip,'--port','8000',
        '--reticulum-config-dir',str(CONF),'--storage-dir',str(DATA),'--ssl-cert',str(TLS/'cert.pem'),'--ssl-key',str(TLS/'key.pem')])

if __name__=='__main__':
    os.umask(0o077)
    if sys.argv[1]=='init': initialize()
    elif sys.argv[1]=='fingerprint': print(hashlib.sha256(ssl.PEM_cert_to_DER_cert((TLS/'cert.pem').read_text())).hexdigest())
    elif sys.argv[1]=='serve':serve()
    else: sys.exit(2)
