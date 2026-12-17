# MeshChatX für Proxmox VE

**0.1.0-rc5 · Vorabversion** für zwei unabhängige Proxmox-Hosts. Jeder Standort erhält einen eigenen unprivilegierten Debian-13-Container mit eigenen Schlüsseln. Lokale Tests ersetzen den noch offenen Internet-Test zwischen den Standorten nicht.

## Schnellstart

**Du hast eine Einladung erhalten?** Deine Seite ist B. Öffne die Shell deines Proxmox-Knotens als Administrator. Du brauchst keine eigene Domain, kein NGINX und normalerweise keine Portweiterleitung. Der folgende Befehl startet eine private Neuinstallation mit DHCP. Prüfe den Quellcode und die erwartete Prüfsumme über einen vertrauenswürdigen zweiten Kanal.

```bash
(set -eu; umask 077; mkdir -p /root/mesh-chat-x; cd /root/mesh-chat-x; f=$(mktemp); trap 'rm -f "$f"' EXIT; curl -fsSL --proto '=https' --retry 2 'https://raw.githubusercontent.com/AshenSage/proxmox-notfallchat/6852ad38ada5f6faccd1c5b0abbd660251eb3e4c/install.sh' -o "$f"; echo "354950a61244beb463bd67228b0a352eea25794e8cd036025b575cebde9e7f1a  $f" | sha256sum -c -; if [ -e install.sh ]; then cmp -s "$f" install.sh || { echo 'Andere Version vorhanden. Bitte zuerst prüfen.'; exit 1; }; else install -m 700 "$f" install.sh; fi; bash install.sh --join)
```

1. Prüfe die angezeigte freie ID, die Netzwerkbrücke und die Speicher. Bei mehreren Optionen kannst du eine Nummer oder den Namen eingeben. Enter übernimmt einen angezeigten Vorschlag. Erst **JA** erstellt den Container.
2. Bestätige oder ändere den Anzeigenamen. Der Assistent erzeugt ein zufälliges Webpasswort im Container. Nur lokal mit dem angezeigten Befehl ablesen.
3. Schicke der einladenden Person nur deine komplette Zeile ab `MC1|B|`. Füge ihre Zeile ab `MC1|A|` ein. Darin stehen die Zieladresse und der UDP-Port bereits. Prüfe das angezeigte Ziel mit der anderen Person.
4. Vergleicht den Prüfwert telefonisch in allen acht Gruppen. Nur bei Übereinstimmung auf beiden Seiten mit `ja` bestätigen. Danach startet der Chat auf B. Öffne die angezeigte lokale HTTPS-Adresse und vergleiche zuerst den Fingerabdruck. Die erste Verbindung kann einige Minuten brauchen.

**Du lädst ein?** Verwende auf A diesen Befehl. Er fragt nach dem vollständigen WireGuard-Ziel. Bei `meshx.example.org:51942` lautet der Name `meshx.example.org`. Verwende den tatsächlichen Namen, unter dem dein Router erreichbar ist. Prüfe die Vorschau vor dem Bestätigen.

```bash
(set -eu; umask 077; mkdir -p /root/mesh-chat-x; cd /root/mesh-chat-x; f=$(mktemp); trap 'rm -f "$f"' EXIT; curl -fsSL --proto '=https' --retry 2 'https://raw.githubusercontent.com/AshenSage/proxmox-notfallchat/6852ad38ada5f6faccd1c5b0abbd660251eb3e4c/install.sh' -o "$f"; echo "354950a61244beb463bd67228b0a352eea25794e8cd036025b575cebde9e7f1a  $f" | sha256sum -c -; if [ -e install.sh ]; then cmp -s "$f" install.sh || { echo 'Andere Version vorhanden. Bitte zuerst prüfen.'; exit 1; }; else install -m 700 "$f" install.sh; fi; bash install.sh --install --role A)
```

Beide Befehle laden dieselbe feste Version und prüfen SHA-256 vor dem Start. Sie überschreiben keine abweichende Datei. Fortsetzen mit `bash /root/mesh-chat-x/install.sh --resume 123` und der eigenen ID. Zur Erstinstallation mit freier Rollenwahl oder fester IP kannst du die geprüfte Datei auch ohne Argumente ausführen.

| Option beim Anlegen | Wirkung |
|---|---|
| `--join` | Einladung annehmen, freie ID, DHCP, privater Modus, automatisch erzeugtes Webpasswort |
| `--alias 'Mein Chat'` | Vorschlag für den Anzeigenamen im Chat. In der App später änderbar |
| `--hostname mein-chat` | Optionaler fester Name des Proxmox-Containers. Standard ist `mesh-chat-x` |
| `--plan --join` | Schnellstart vorab prüfen, ohne einen Gast anzulegen |

## Was braucht ihr?

Beide brauchen Proxmox VE 9 auf amd64 mit Adminzugang zur Shell des Zielknotens, curl, Python 3, eine aktive Linux-Bridge in einem vertrauenswürdigen privaten IPv4-Netz und Internet zum Installieren. Pro Container sind 2 vCPU, 2 GiB RAM und 8 GiB Platte vorgesehen. Der Installer prüft die Speicher für Container und Vorlagen getrennt. Er nutzt eine lokal vorhandene offizielle Debian-13-Standardvorlage oder lädt sie nach Bestätigung mit Proxmox nach.

**Standort A lädt ein.** Vorher klären, ob eine öffentliche IPv4 mit eingehendem UDP möglich ist. Eine bestehende Webseite oder ein anderer VPN-Port belegt das für UDP 51942 noch nicht. Für eine dynamische Adresse einen DNS-Namen mit aktuellem A-Eintrag verwenden. Hinter CGNAT zuerst eine erreichbare Gegenstelle organisieren. Diese Version unterstützt weder IPv6 als Endpunkt noch einen Vermittlungsserver.

**Standort B nimmt die Einladung an.** B braucht ausgehendes UDP zu A und normalerweise keine Routerregel. Die beiden Heimnetze dürfen gleich adressiert sein. Die Tunneladressen 10.203.42.1 und 10.203.42.2 dürfen vor Ort weder im eigenen LAN liegen noch anderweitig benötigt werden.

## Einrichtung mit manueller Auswahl

1. Für die vollständige Auswahl die geprüfte Datei mit `bash install.sh` starten. Für eine reine Vorprüfung kann man auch nur die geprüfte Datei lokal speichern und `bash install.sh --check` ausführen. Der SHA-256-Wert der Installerdatei lautet `354950a61244beb463bd67228b0a352eea25794e8cd036025b575cebde9e7f1a`.

2. Für eine neue Installation Enter drücken. ID, Speicher, Vorlagen und Heimnetz prüfen. Bei mehreren Optionen eine Nummer oder den genauen Namen eingeben. DHCP ist voreingestellt. Für eine feste Adresse `f` wählen und eine bereits reservierte IP mit Präfix, Gateway und DNS angeben. Die Zuordnung der Bridge zu einem VLAN muss vor Ort bekannt sein. Bei Unsicherheit abbrechen. Erst **JA** startet die Anlage.
3. Rolle **A** oder **B** wählen. Nur A gibt den vollständigen öffentlichen DNS-Namen oder die öffentliche IPv4 ein. Der Zusatz `:51942` ist optional. Bei Cloudflare für WireGuard einen DNS-Eintrag ohne HTTP-Proxy verwenden. Kontrolliere das Ziel in der Vorschau. Anzeigenamen wählen, für den ersten Test mit Enter `privat` auswählen und ein eigenes Webpasswort zweimal verdeckt eingeben. Ein langes, eindeutiges Passwort mit 12 bis 72 UTF-8-Bytes verwenden. Alternativ legt Enter bei der Passwortfrage ein zufälliges Startpasswort im Gast unter `/root/meshchatx-startpasswort` an. Die Konsole zeigt den Befehl zum lokalen Ablesen an. Nach dem Ändern des Passworts die Startdatei im Gast löschen. Sie wird nicht automatisch entfernt.
4. A reserviert die LAN-Adresse seines Containers und leitet am Router ausschliesslich **UDP 51942** an diese Adresse auf demselben Port weiter. Die lokale Weboberfläche, Proxmox und TCP 4242 nicht im Internet freigeben.
5. A schickt B die ganze Zeile ab `MC1|A|`. B schickt seine Zeile ab `MC1|B|` zurück. Beide fügen die fremde Zeile in den Assistenten ein. Die Zeile enthält den öffentlichen WireGuard-Schlüssel und die Chatadresse. Bei A kommen Endpunkt und Port hinzu. **Private Schlüssel und Passwörter bleiben am jeweiligen Standort.** Die Zeilen vertraulich behandeln.
6. Den gemeinsamen Prüfwert mit allen acht Vierergruppen telefonisch vergleichen. Nur wenn alles identisch ist, auf beiden Seiten `ja` eingeben. Bei einer Abweichung abbrechen und die Herkunft beider Zeilen prüfen.
7. Ein bis drei Minuten warten. Im lokalen Test brauchte die erste Pfadbestätigung auf beiden Seiten bis zu knapp zwei Minuten. Die angezeigte eigene HTTPS-Adresse im Heimnetz öffnen. Beim selbst signierten Zertifikat den vollständigen SHA-256-Fingerabdruck mit der Ausgabe im Assistenten vergleichen, bevor ihr euch anmeldet. Die angezeigte **Chatadresse der Gegenstelle** in MeshChatX verwenden und eine neue Nachricht mit passender Antwort austauschen.

A kann sich bereits vor der Kopplung im LAN anmelden. WireGuard wartet dann ohne zugelassene Gegenstelle. B startet den Dienst nach der Bestätigung. Bei ausdrücklicher Wahl von `parallel` verbindet sich A bereits vor der Kopplung mit öffentlichen Knoten. Vor der Kopplung kann A anstelle der Verbindungszeile auch `privat` oder `parallel` eingeben. B startet mit `--join` immer privat. Für einen eindeutigen Tunneltest beide Seiten auf `privat` stellen. Der Installer verändert keine Routerregeln. Nach der Installation braucht der Chat keinen Zugriff auf GitHub.

## Bei Unterbrechungen und im Betrieb

Für die folgenden Befehle zuerst `cd /root/mesh-chat-x` ausführen. Die folgende ID ist ein Beispiel. Die eigene Container-ID einsetzen. Für eine Fortsetzung genügt auch der normale Start mit anschliessender Eingabe der bestehenden ID. Die Kennung in der Proxmox-Beschreibung und den Hostnamen des Containers unverändert lassen.

| Aufruf in der Proxmox-Shell | Wirkung |
|---|---|
| `bash install.sh --check` | Rechte, Version, aktive Bridges, Speicher, Vorlagen und freie ID prüfen |
| `bash install.sh --plan` | Auswahl anzeigen, ohne einen Gast anzulegen |
| `bash install.sh --resume 123` | Angefangene Einrichtung fortsetzen oder Modus und Reparatur aufrufen |
| `bash install.sh --status 123` | Verbindungszeile, Fingerabdruck, Handshake-Alter, TCP-Verbindung und letzte erfolgreiche Pfadsuche anzeigen |

Ein erneuter Aufruf für die vorhandene ID behält die Schlüssel. Das Programm ersetzt keine bestehende Gegenstelle. Bei einer falschen Kopplung, verlorenen Schlüsseln oder einem nötigen Wechsel des fest eingetragenen Endpunkts zuerst sichern und die Neukopplung planen. Ein automatisches Löschen bestehender Gäste ist nicht enthalten.

## Verbindungswege

| Modus | Verhalten |
|---|---|
| `privat` | Nur WireGuard. Bei Ausfall kein öffentlicher Ersatzweg. |
| `parallel` | Zusätzlich ausgehende TCP-Verbindungen zu zwei öffentlichen Reticulum-Knoten. Es gibt keine garantierte Bevorzugung eines bestimmten Weges. |
| `public` | Nur öffentliche Knoten, ohne WireGuard. Erst nach Kopplung als Betriebsart wählbar. |

Die öffentlichen Ziele sind `swiss-rns.cl0ud.ch` und `rns.radical.computer`, jeweils TCP 4242. Verfügbarkeit und Vermittlung sind fremdbestimmt. Bei öffentlicher Nutzung können Alias, Chatadresse und weitere Verbindungsdaten sichtbar werden. Den Modus auf beiden Seiten bewusst wählen. Der Dienst verwaltet seine Reticulum-Konfiguration bei jedem Start neu. Unter **Nachrichten → Ankündigungen** erscheinen empfangene Chatadressen. Ein Eintrag beweist keine aktuelle Erreichbarkeit.

## Technik und Grenzen

- Proxmox erstellt einen unprivilegierten Gast ohne Nesting. Das Dienstkonto `meshchatx` hat keine Login-Shell. Das Root-Passwort im Gast ist gesperrt, SSH-Dienst und Socket sind maskiert. Die Proxmox-Shell erlaubt einem Administrator weiterhin vollständigen Zugriff. Es gibt kein automatisches Root-Login in der Gastkonsole.
- HTTPS auf TCP 8000 ist auf das unmittelbar angeschlossene LAN-Subnetz beschränkt. Dieses gesamte Subnetz muss vertrauenswürdig sein. Bei IP-Wechsel kann sich das Zertifikat ändern. Fingerabdruck erneut über die lokale Konsole vergleichen.
- A verwendet 10.203.42.1/32, B 10.203.42.2/32. Nur die jeweils andere Adresse ist als Peer erlaubt. B verbindet zu A auf TCP 4242 im Tunnel und sendet alle 25 Sekunden WireGuard-Keepalives. Die Firewall sperrt Weiterleitung und fremde Dienste. Reticulum-Transport für Dritte ist ausgeschaltet.
- Der Systemd-Timer prüft ungefähr alle 30 Sekunden Dienst und Tunnel. B löst den A-Endpunkt bei fehlendem oder veraltetem Handshake erneut auf. Ein frischer Handshake allein beweist keine erfolgreiche Chatübertragung.
- Die Anwendungsinstallation ist auf MeshChatX 4.13.0 und 44 weitere Python-Pakete mit SHA-256-Prüfung festgelegt. Debian-Pakete kommen aus den signierten Debian-Quellen des Gasts. Sicherheitsupdates und Versionswechsel separat planen.
- Autostart wird für die normale Einrichtung aktiviert. Das Testprofil lässt ihn aus. Das Skript richtet keine automatischen Backups ein. Vor produktiver Nutzung die Proxmox-Backupauswahl prüfen. Verschlüsselte persönliche Sicherungen mit getrennt verwahrtem Wiederherstellungsschlüssel und geprüfter Rücksicherung sind erforderlich, bevor ihr euch auf gespeicherte Identitäten verlasst. Personalisierte Container nie untereinander teilen.

## Quellcode und Prüfungen

`install.sh` ist das vollständige Installationsprogramm. Für eine Prüfung ohne Proxmox führt `python3 test_offline.py` die lokalen Tests aus. Im Quellpaket baut `python3 build.py` das Skript aus `src/` neu. `sha256sum -c SHA256SUMS` prüft die Dateien des Pakets. Eine Prüfsummenliste im selben Archiv belegt für sich allein nicht die Herkunft.

[MeshChatX](https://github.com/Quad4-Software/MeshChatX) · [Reticulum](https://reticulum.network/manual/interfaces.html) · [WireGuard](https://www.wireguard.com/quickstart/) · [Proxmox LXC](https://pve.proxmox.com/pve-docs/pct.1.html)
