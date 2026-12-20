[Übersicht](../README.md) · [Proxmox VE](02-proxmox.md)

# 6 · PVE-mods

[PVE-mods von Meliox](https://github.com/Meliox/PVE-mods) erweitert die Proxmox-Weboberfläche um optionale Module. Seit Version 2 wird es als Debian-Paket `pve-mods` installiert und über einen interaktiven Assistenten konfiguriert. Auf dem N5 Pro ist insbesondere die Anzeige von Temperatursensoren, Lüfterdrehzahlen, Radeon-GPU-Messwerten und ZFS-/Laufwerkszustand interessant.

**Stand 20.12.2026:** Die zu diesem Zeitpunkt veröffentlichte Version ist [v2.3.3](https://github.com/Meliox/PVE-mods/releases/tag/v2.3.3). Die folgenden Befehle wurden mit der [Upstream-Dokumentation](https://github.com/Meliox/PVE-mods/blob/main/readme.md) abgeglichen. Die Installation dieser Paketversion auf `proxymoxy` wurde noch nicht durch eine Host-Ausgabe bestätigt.

## 6.1 Verfügbare Module

| Modul | Funktion | Empfehlung für den N5 Pro |
|---|---|---|
| [`node_info`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/node_info) | Sensoren, Lüfter, GPU, ZFS/SMART, Systeminformationen | Aktivieren |
| [`nag_screen`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/nag_screen) | Blendet den Abonnementhinweis in der Weboberfläche aus | Optional |
| [`guest_summary`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/guest_summary) | Kompaktere Diagramme für VMs und Container, einschließlich Pressure Stall Information | Aktivieren |
| [`node_search`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/node_search) | Ergänzt Ressourcenliste und Suche um IP, MAC, Hostname und Betriebssystem der Gäste | Aktivieren |
| [`network_topology`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/network_topology) | Visualisiert Schnittstellen, Bridges und angeschlossene Gäste | Aktivieren |
| [`ups`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/ups) | USV-Überwachung und Konfiguration über Network UPS Tools (NUT) | Bei vorhandener USV |
| [`oidc_access_policy`](https://github.com/Meliox/PVE-mods/tree/main/src/modules/oidc_access_policy) | Delegiert ausgewählte administrative Funktionen an vertrauenswürdige Gruppen | Deaktiviert lassen, sofern keine delegierte Administration benötigt wird |

Die Empfehlungen sind eine sinnvolle Ausgangskonfiguration. Die tatsächlich aktivierten Module werden im Assistenten gewählt. OIDC-Delegation für Shell, Upgrades oder USV-Verwaltung kann root-äquivalente Rechte verleihen. Der Nag-Screen-Mod ändert ausschließlich die Darstellung des Hinweises. Lizenz, Abonnement und APT-Repository bleiben unverändert.

## 6.2 Vorbereitung und Migration älterer Skripte

Alle Befehle in diesem Kapitel werden als root **auf dem Proxmox-Host** ausgeführt. Vor dem Patchen der Verwaltungsoberfläche ein wiederherstellbares Backup erstellen und SSH-Zugriff bereithalten.

```bash
pveversion
dpkg --print-architecture
. /etc/os-release
echo "$VERSION_CODENAME"
dpkg-query -W pve-mods
```

Der dokumentierte Host verwendet Proxmox VE 9 auf Debian 13 (trixie), Architektur amd64. Bei `dpkg-query` ist die Meldung über ein fehlendes Paket bei einer Erstinstallation erwartbar. Die [täglichen Kompatibilitätstests](https://github.com/Meliox/PVE-mods/blob/compatibility-data/report.md) beziehen sich auf die dort angegebenen PVE-Paketversionen. Sie sind keine Zusicherung für jede lokale Kombination.

In einer früheren Bestandsaufnahme von `proxymoxy` waren die Dateien `/root/pve-mod-gui-sensors.sh` und `/root/pve-mod-nag-screen.sh` sowie das Verzeichnis `/root/PVE-MODS` vorhanden. Ob die alten Skripte aktuell Änderungen an Systemdateien hinterlassen haben, ist separat zu prüfen.

```bash
ls -ld /root/PVE-MODS
ls -l /root/pve-mod-gui-sensors.sh /root/pve-mod-nag-screen.sh
```

Der neue Konfigurationsassistent verweigert bei erkannter v1-Installation die Ausführung. Wenn die jeweilige alte Modifikation tatsächlich installiert ist, zuerst mit dem ursprünglichen Installationsskript und dessen Sicherungen zurückbauen. Die Upstream-Skripte dokumentieren den Parameter `uninstall`. Vor Ausführung lokaler Skripte deren Inhalt, ursprüngliche Herkunft und Rückbauoption kontrollieren.

```bash
# Nur ausführen, wenn die betreffende alte Modifikation installiert ist.
cd /root
bash ./pve-mod-gui-sensors.sh uninstall
bash ./pve-mod-nag-screen.sh uninstall
```

Bei einer abweichenden Installation den ursprünglichen Pfad und die dortige Version verwenden. Weitere manuelle UI-Patches oder APT-Hooks, die dieselben Dateien ändern, ebenfalls berücksichtigen. [Archiv der Legacy-Skripte](https://github.com/Meliox/PVE-mods/tree/main/legacy-scripts)

## 6.3 Installation über APT (empfohlen)

Das signierte Drittanbieter-Repository mit dem Stable-Kanal `trixie` ermöglicht die Aktualisierung über APT. Es ist unabhängig von den offiziellen Proxmox-Repositories.

### Signaturschlüssel installieren und prüfen

```bash
apt update
apt install ca-certificates curl gnupg

install -d -m 0755 /etc/apt/keyrings
curl -fsSL https://pve-mods-apt.meliox.workers.dev/pve-mods.gpg \
  -o /etc/apt/keyrings/pve-mods.gpg
chmod 0644 /etc/apt/keyrings/pve-mods.gpg

gpg --show-keys --with-fingerprint /etc/apt/keyrings/pve-mods.gpg
```

Vor dem nächsten Schritt den angezeigten Fingerabdruck mit einer unabhängig verifizierten Veröffentlichung des Maintainers vergleichen. Es liegt kein lokal verifizierter Referenzfingerabdruck vor. Die separate Schlüsseldatei beschränkt das Vertrauen auf die damit konfigurierte Paketquelle.

### Paketquelle hinzufügen und Paket installieren

```bash
cat > /etc/apt/sources.list.d/pve-mods.sources <<'EOF'
Types: deb
URIs: https://pve-mods-apt.meliox.workers.dev
Suites: trixie
Components: main
Signed-By: /etc/apt/keyrings/pve-mods.gpg
EOF

apt update
apt-cache policy pve-mods
apt install pve-mods
```

Der Testing-Kanal `trixie-testing` ist für Vorabversionen vorgesehen. Auf dem normalen Betriebsserver den Stable-Kanal verwenden.

## 6.4 Alternative Installation per Installer

Das Upstream-Skript lädt die aktuelle Veröffentlichung herunter und installiert sie als Debian-Paket. Es fügt keine APT-Paketquelle hinzu. Diese Variante ist sinnvoll, wenn das zusätzliche Repository nicht dauerhaft eingerichtet werden soll. Den heruntergeladenen Installer vor Ausführung prüfen. Eine fehlende oder fehlerhafte Prüfsumme nicht übergehen.

```bash
curl -fsSL https://raw.githubusercontent.com/Meliox/PVE-mods/refs/heads/main/install.sh \
  -o /root/pve-mods-install.sh
bash -n /root/pve-mods-install.sh
less /root/pve-mods-install.sh
bash /root/pve-mods-install.sh
```

Die Shell-Syntaxprüfung ist keine Sicherheitsprüfung. Die Alternative nicht zusätzlich zur APT-Installation ausführen. Ein späterer Wechsel zur APT-Variante ist laut Upstream ohne vorherige Deinstallation möglich.

## 6.5 Sensoren und GPU-Monitoring auf dem N5 Pro

Für `node_info` die notwendigen Werkzeuge auf dem Host bereitstellen. `zfsutils-linux` gehört bereits zur dokumentierten ZFS-Installation.

```bash
apt install lm-sensors smartmontools dmidecode
sensors
zpool status -x
ls -l /dev/dri/by-path/
```

| Messwert | Voraussetzung |
|---|---|
| CPU/RAM-Temperaturen und Lüfter | `lm-sensors`, für den jeweiligen Sensor funktionierender Kernel-Treiber |
| HDD-/SATA-SSD-Temperatur | Bei unterstützten Geräten Kernelmodul `drivetemp` (optional: `modprobe drivetemp`) |
| NVMe- und Laufwerkszustand | `smartmontools` |
| ZFS-Zustand | `zfsutils-linux` |
| Radeon 890M | An `amdgpu` gebundene GPU und vorhandene sysfs-Messwerte |
| System-/Mainboarddaten | `dmidecode` |
| Optionale USV | Bei Bedarf `nut-client`, für die USV-Verwaltung zusätzlich `nut-server` |

Für das AMD-GPU-Monitoring liest PVE-mods die Daten des Host-Treibers direkt aus sysfs. Eine zusätzliche ROCm-Installation auf dem Host ist für diese Anzeige nicht erforderlich. Wenn die Radeon an `vfio-pci` gebunden ist, fehlen die entsprechenden amdgpu-Messwerte. Siehe [GPU-Rückbau](05-gpu-rueckbau.md).

PVE-mods liefert die Anzeige, aber keinen Ersatz für die N5-spezifischen Sensortreiber. Fehlende Lüfterwerte zunächst über `sensors` und die vorhandenen hwmon-Geräte untersuchen. Für den IT5571 keine fremden erzwungenen ITE-Chip-IDs übernehmen. Die bestehende Sensor- und Kernel-Konfiguration bleibt durch diese Anleitung unverändert. [Anforderungen von node_info](https://github.com/Meliox/PVE-mods/blob/main/src/modules/node_info/readme.md#requirements)

## 6.6 Module konfigurieren

```bash
pve-mods-configure
```

1. Die gewünschten Module nach Tabelle 6.1 aktivieren.
2. In `node_info` die Temperatur-, Lüfter-, Radeon-GPU- und Speicherzustandsanzeige konfigurieren. Die Anzeige des Speicherzustands muss gegebenenfalls ausdrücklich aktiviert werden.
3. Die Option **Auto re-patch on PVE upgrade** aktivieren, wenn die Module nach Proxmox-Updates automatisch erneut angewendet werden sollen.
4. Einstellungen anwenden und die Weboberfläche mit **Strg+F5** neu laden.

Die Paketdateien liegen unter `/usr/lib/pve-mods/`, die Konfiguration unter `/etc/pve-mods/` und der Paketstatus unter `/var/lib/pve-mods/`. Der Assistent lädt den Verwaltungsdienst `pveproxy` neu. Bei rein manuellen Konfigurationsänderungen kann ebenfalls ein Reload nötig sein:

```bash
systemctl reload-or-try-restart pveproxy
```

### Funktionsprüfung

```bash
dpkg-query -W -f='${Package} ${Version} ${Status}\n' pve-mods
awk '/^\[modules\]/{show=1; print; next} /^\[/{show=0} show' /etc/pve-mods/pve-mods.conf
systemctl is-active pveproxy pvedaemon pvestatd pve-cluster
journalctl -u pveproxy -u pvedaemon --since '-15 min' -p warning --no-pager
sensors
zpool status -x
pct status 604
```

Im Browser die Knotenübersicht öffnen. Angezeigte CPU- und Laufwerkstemperaturen mit `sensors` bzw. den Host-Messwerten vergleichen. GPU-Auslastung während eines [Ollama-Tests](03-ollama.md#test) beobachten. Neue Gastdiagramme, Suche und Netzwerktopologie nach Bedarf prüfen. Fehlende oder nicht unterstützte Messwerte sind separat zu untersuchen. Eine erfolgreiche Paketinstallation allein belegt noch keine korrekte Sensoranzeige.

## 6.7 Updates und Fehlerbehebung

Für die APT-Installation:

```bash
apt update
apt install --only-upgrade pve-mods
apt changelog pve-mods
```

Bei Verwendung des Installers die Schritte aus Abschnitt 6.4 wiederholen, um die aktuelle Release-Datei zu laden und zu installieren.

Ein Update von `pve-manager` oder `proxmox-widget-toolkit` kann die gepatchten Dateien ersetzen. Mit aktivierter Auto-Repatch-Option werden kompatible Patches erneut angewendet. Andernfalls `pve-mods-configure` nach dem Proxmox-Update erneut ausführen. Browser- und gegebenenfalls Reverse-Proxy-Cache leeren.

In `/etc/pve-mods/pve-mods.conf` bedeutet der Modulstatus laut Upstream:

| Wert | Zustand |
|---|---|
| 0 | Deaktiviert |
| 1 | Aktiviert |
| 2 | Inkompatibel |

Bei einem inkompatiblen Patch werden die Änderungen des betreffenden Moduls zurückgenommen. Das Modul wird als inkompatibel gekennzeichnet. Die Warnung benennt die Datei und das zugehörige Paket. Zuerst andere Patch-Skripte und APT-Hooks prüfen. Das betroffene Originalpaket bei Bedarf erneut installieren. Beispielsweise für eine vom Assistenten benannte Datei des Widget-Toolkits:

```bash
apt reinstall proxmox-widget-toolkit
pve-mods-configure
```

Eine Paketneuinstallation nur durchführen, wenn der konkrete Fehler das entsprechende Paket betrifft. Danach erneut die Dienste und die Weboberfläche prüfen. Wenn die Patches mit dem aktualisierten Proxmox-Paket weiterhin inkompatibel sind, das betroffene Modul deaktiviert lassen und auf eine kompatible Version warten. Die [Kompatibilitätsübersicht](https://github.com/Meliox/PVE-mods/blob/compatibility-data/report.md) und die [Releases](https://github.com/Meliox/PVE-mods/releases) helfen bei der Zuordnung.

## 6.8 Deinstallation und Rückweg

Die paketverwaltete Deinstallation nimmt die Patches zurück und behält die Konfiguration.

```bash
apt remove pve-mods
systemctl is-active pveproxy pvedaemon
```

Nur wenn auch die Konfiguration und der Zustand endgültig gelöscht werden sollen, zusätzlich `apt purge pve-mods` ausführen. Zuvor benötigte Einstellungen sichern.

Falls die Drittanbieter-Quelle anschließend ebenfalls entfernt werden soll:

```bash
rm -f /etc/apt/sources.list.d/pve-mods.sources
rm -f /etc/apt/keyrings/pve-mods.gpg
apt update
```

Werkzeuge wie `lm-sensors`, `smartmontools`, NUT und die vorhandenen Kernel-/Sensortreiber nur dann deinstallieren, wenn keine anderen Dienste darauf angewiesen sind. ZFS- und GPU-Konfiguration sowie die Container 604–606 bleiben erhalten.

Quelle: [Meliox/PVE-mods (MIT)](https://github.com/Meliox/PVE-mods) · [Installationsanleitung](https://github.com/Meliox/PVE-mods#install) · [Kompatibilitätsbericht](https://github.com/Meliox/PVE-mods/blob/compatibility-data/report.md)
