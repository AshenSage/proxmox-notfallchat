from pathlib import Path
from hashlib import sha256
src=Path(__file__).resolve().parent/'src'
def read(name):
    return (src/name).read_text().replace('@@PAIR@@',(src/'pair.py').read_text())
files={}
for name in ('app.py','guest.py','prepare','dependent.lock'):
    files['/opt/meshchatx/'+name]=read(name)
for name,suffix in [('service','.service'),('controller','-link.service'),('timer','-link.timer')]:
    files['/etc/systemd/system/meshchatx'+suffix]=read(name)
host=read('host.py').replace('@@FILES@@',repr(files))
for name,value in list(files.items())+[('host.py',host)]:
    if name.endswith('.py'):compile(value,name,'exec')
out=src.parent/'install.sh'
out.write_text("""#!/bin/bash
# MeshChatX for Proxmox VE 9 · self-contained installer
set -eu
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C.UTF-8
exec /usr/bin/python3 -IBu /dev/fd/3 "$@" 3<<'MCX_PYTHON'
"""+host+'MCX_PYTHON\n')
out.chmod(0o755)
print(out.name,len(out.read_bytes()),sha256(out.read_bytes()).hexdigest())
