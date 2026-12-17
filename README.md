# MeshChatX für Proxmox VE

**0.1.0-rc4 · Vorabversion** für zwei unabhängige Proxmox-Hosts. Beide Seiten erstellen lokal je einen unprivilegierten Debian-13-Container namens `mesh-chat-x`. Der standortübergreifende Test steht noch aus.

## Schnellstart

Auf dem gewünschten Proxmox-Knoten die Shell als Administrator öffnen. Vor der Ausführung den Quellcode und den erwarteten SHA-256-Wert über einen vertrauenswürdigen zweiten Kanal prüfen. Der folgende Befehl lädt eine feste Version und prüft sie vor dem Start. Der Installer fragt vor dem Erstellen des Containers nochmals nach.

```bash
(set -eu; umask 077; mkdir -p /root/mesh-chat-x; cd /root/mesh-chat-x; f=$(mktemp); trap 'rm -f "$f"' EXIT; curl -fsSL --proto '=https' --retry 2 'https://raw.githubusercontent.com/AshenSage/proxmox-notfallchat/3d426927a4098d070d9d0e5025d3cb0fab1b1b0c/install.sh' -o "$f"; echo "e7cf78006d8b95efbc8c456bd214ea8a7055d829bbc7847760be0fdf495d0293  $f" | sha256sum -c -; if [ -e install.sh ]; then cmp -s "$f" install.sh || { echo 'Andere Version vorhanden. Bitte zuerst prüfen.'; exit 1; }; else install -m 700 "$f" install.sh; fi; bash install.sh)
```

Wenn du die Einladung eines Kollegen annimmst, wähle im Assistenten **B**. Dein Router braucht normalerweise keine Portweiterleitung. Schicke dem Kollegen nur deine Verbindungszeile und vergleicht den Prüfwert telefonisch.

Der Installer liegt danach unter `/root/mesh-chat-x/install.sh`. Ein erneuter Aufruf mit der bestehenden Container-ID setzt die Einrichtung fort. Die Dateien im Repository enthalten keine vorkonfigurierten Teilnehmer.

## Was braucht ihr?

Beide brauchen Proxmox VE 9 auf amd64 mit Adminzugang zur Shell des Zielknotens, curl, Python 3, eine aktive Linux-Bridge in einem vertrauenswürdigen privaten IPv4-Netz und Internet zum Installieren. Pro Container sind 2 vCPU, 2 GiB RAM und 8 GiB Platte vorgesehen. Der Installer prüft die Speicher für Container und Vorlagen getrennt. Er nutzt eine lokal vorhandene offizielle Debian-13-Standardvorlage oder lädt sie nach Bestätigung mit Proxmox nach.

**Standort A lädt ein.** Vorher klären, ob eine öffentliche IPv4 mit eingehendem UDP möglich ist. Eine bestehende Webseite oder ein anderer VPN-Port belegt das für UDP 51942 noch nicht. Für eine dynamische Adresse einen DNS-Namen mit aktuellem A-Eintrag verwenden. Hinter CGNAT zuerst eine erreichbare Gegenstelle organisieren. Diese Version unterstützt weder IPv6 als Endpunkt noch einen Vermittlungsserver.

**Standort B nimmt die Einladung an.** B braucht ausgehendes UDP zu A und normalerweise keine Routerregel. Die beiden Heimnetze dürfen gleich adressiert sein. Die Tunneladressen 10.203.42.1 und 10.203.42.2 dürfen vor Ort weder im eigenen LAN liegen noch anderweitig benötigt werden.

## Einmal je Standort

1. Auf beiden Seiten denselben Schnellstart verwenden. Für eine reine Vorprüfung kann man auch nur die geprüfte Datei lokal speichern und `bash install.sh --check` ausführen. Der SHA-256-Wert der Installerdatei lautet `e7cf78006d8b95efbc8c456bd214ea8a7055d829bbc7847760be0fdf495d0293`.

2. Für eine neue Installation Enter drücken. ID, Speicher, Vorlagen und Heimnetz prüfen. Falls mehrere Namen angezeigt werden, den exakten Namen eingeben. DHCP ist voreingestellt. Für eine feste Adresse `f` wählen und eine bereits reservierte IP mit Präfix, Gateway und DNS angeben. Die Zuordnung der Bridge zu einem VLAN muss vor Ort bekannt sein. Bei Unsicherheit abbrechen. Erst **JA** startet die Anlage.
3. Rolle **A** oder **B** wählen. Nur A gibt den öffentlichen DNS-Namen oder die öffentliche IPv4 ohne Port ein. Anzeigenamen wählen, für den ersten Test mit Enter `privat` auswählen und ein eigenes Webpasswort zweimal verdeckt eingeben. Ein langes, eindeutiges Passwort mit 12 bis 72 UTF-8-Bytes verwenden. Alternativ legt Enter bei der Passwortfrage ein zufälliges Startpasswort im Gast unter `/root/meshchatx-startpasswort` an. Die Konsole zeigt den Befehl zum lokalen Ablesen an. Nach dem Ändern des Passworts die Startdatei im Gast löschen. Sie wird nicht automatisch entfernt.
4. A reserviert die LAN-Adresse seines Containers und leitet am Router ausschliesslich **UDP 51942** an diese Adresse auf demselben Port weiter. Die lokale Weboberfläche, Proxmox und TCP 4242 nicht im Internet freigeben.
5. A schickt B die ganze Zeile ab `MC1|A|`. B schickt seine Zeile ab `MC1|B|` zurück. Beide fügen die fremde Zeile in den Assistenten ein. Die Zeile enthält den öffentlichen WireGuard-Schlüssel und die Chatadresse. Bei A kommen Endpunkt und Port hinzu. **Private Schlüssel und Passwörter bleiben am jeweiligen Standort.** Die Zeilen vertraulich behandeln.
6. Den gemeinsamen Prüfwert mit allen acht Vierergruppen telefonisch vergleichen. Nur wenn alles identisch ist, auf beiden Seiten `ja` eingeben. Bei einer Abweichung abbrechen und die Herkunft beider Zeilen prüfen.
7. Ein bis drei Minuten warten. Im lokalen Test brauchte die erste Pfadbestätigung auf beiden Seiten bis zu knapp zwei Minuten. Die angezeigte eigene HTTPS-Adresse im Heimnetz öffnen. Beim selbst signierten Zertifikat den vollständigen SHA-256-Fingerabdruck mit der Ausgabe im Assistenten vergleichen, bevor ihr euch anmeldet. Die angezeigte **Chatadresse der Gegenstelle** in MeshChatX verwenden und eine neue Nachricht mit passender Antwort austauschen.

A kann sich bereits vor der Kopplung im LAN anmelden. WireGuard wartet dann ohne zugelassene Gegenstelle. B startet den Dienst nach der Bestätigung. Öffentliche Ziele werden erst nach der Kopplung und bewusster Auswahl hinzugefügt. Der Installer verändert keine Routerregeln. Nach der Installation braucht der Chat keinen Zugriff auf GitHub.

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

Die öffentlichen Ziele sind `swiss-rns.cl0ud.ch` und `rns.radical.computer`, jeweils TCP 4242. Verfügbarkeit und Vermittlung sind fremdbestimmt. Bei öffentlicher Nutzung können Alias, Chatadresse und weitere Verbindungsdaten sichtbar werden. Den Modus auf beiden Seiten bewusst wählen. Der Dienst verwaltet seine Reticulum-Konfiguration bei jedem Start neu.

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
