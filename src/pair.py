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
