[Übersicht](../README.md) · [Hardware](01-hardware-bios.md) · Weiter zu [Ollama](03-ollama.md)

# 2 · Proxmox VE

## 2.1 Erst den Host prüfen

Am 19.12.2026 meldete `pveversion` zunächst **pve-manager 9.2.32** mit `7.0.14-30-pve`. Beim HDMI-Vergleich lief später **7.0.14-35-pve**. Die älteren Angaben 9.2.24 und `7.0.14-26-pve` stammen aus der ZFS-Prüfung.

```bash
pveversion
uname -r
systemctl is-active pveproxy pvedaemon pvestatd pve-cluster
pvesm status
zpool status rpool
proxmox-boot-tool status
bootctl status
cat /proc/cmdline
cat /etc/kernel/cmdline
```

Im Referenzlauf waren alle vier Dienste aktiv. `local` war ein Verzeichnis, `local-zfs` ein ZFS-Speicher. Die Container liefen über `eth0` als veth an `vmbr0`. Nach BIOS-Änderungen die physische Zuordnung der Bridge mit `ip -br link` und `bridge link` prüfen. Vor Netzänderungen lokalen Konsolenzugriff sicherstellen.

### Zugriff von Windows

In PowerShell die private IPv4-Adresse des **Hosts** einsetzen. Für den direkten Zugriff wird die IP bevorzugt.

```powershell
$PveIp = Read-Host 'IPv4 des Proxmox-Hosts'
Test-NetConnection $PveIp -Port 22
Test-NetConnection $PveIp -Port 8006
```

Im Browser `https://PVE_IP:8006/` aufrufen. SSH und Weboberfläche getrennt prüfen. Der Servername und die direkte Adresse erreichten in Windows Port 22. In einer eingeschränkten lokalen Sitzung trat bei beiden Varianten Socketfehler 10013 auf. Erst nach Freigabe des Netzwerkzugriffs für diese Sitzung war der SSH-Banner lesbar. Das bestätigt den Verbindungsaufbau. Anmeldung und Port 8006 wurden dabei nicht getestet. In diesem Fall zuerst die Berechtigung der betroffenen Anwendung prüfen. Eine Freigabe am Router ist dafür unnötig.

## 2.2 Boot und Sicherheitsoptionen

`rpool/ROOT/pve-1` ist das Root-Dataset. Zwei EFI-Systempartitionen enthielten beim Vergleich dieselben Kernel. Die Bootzeile enthielt `root=ZFS=rpool/ROOT/pve-1 boot=zfs`. Das passt zum dokumentierten systemd-boot-Setup. Vor Änderungen den tatsächlich aktiven Bootloader mit `bootctl status` und `proxmox-boot-tool status` bestätigen.

| Beobachtete Option | Bedeutung für den Betrieb |
|---|---|
| `mitigations=off` | **Priorität hoch.** Deaktiviert optionale CPU-Schutzmaßnahmen. Historischer Stand. Nach dem BIOS-Update wurde `mitigations=auto` gemessen. Diesen Wert beibehalten. |
| `amd_iommu=pgtbl_v2` | Im Log waren V2-Seitentabellen aktiv. Keine Voraussetzung für jede andere Maschine ableiten. |
| `acpi_enforce_resources=lax` | Lockerere Prüfung von Ressourcenkonflikten. Abhängigkeit der Sensoren separat klären. |
| `net.ifnames=0 biosdevname=0` | Geänderte Namensvergabe der Netzwerkschnittstellen. Änderung kann die Bridge unbrauchbar machen. |
| `ipv6.disable=1` und `consoleblank=300` | IPv6 am Host deaktiviert, Konsolenabschaltung nach 300 Sekunden. |

**Nur für ältere Installationen mit `mitigations=off`.** Bei bestätigtem systemd-boot zuerst `/etc/kernel/cmdline` sichern. Nur `mitigations=off` aus der einzelnen Zeile entfernen. Root- und Boot-Angaben beibehalten. Vor dem Neustart beide EFI-Partitionen kontrollieren.

```bash
cp -a /etc/kernel/cmdline "/root/cmdline.vor-schutz-$(date +%Y%m%d-%H%M%S)"
nano /etc/kernel/cmdline
proxmox-boot-tool refresh
proxmox-boot-tool status
```

Nur nach erfolgreicher Synchronisierung und geordnetem Herunterfahren der Gäste neu starten. Danach `cat /proc/cmdline` und `grep -H . /sys/devices/system/cpu/vulnerabilities/*` auswerten. Bei Problemen die gesicherte Zeile wiederherstellen und erneut synchronisieren. Bei GRUB gilt ein anderer Weg über `/etc/default/grub` und `update-grub`. [Proxmox-Handbuch](https://pve.proxmox.com/pve-docs/pve-admin-guide.pdf) · [Kernelparameter](https://docs.kernel.org/admin-guide/kernel-parameters.html)

## 2.3 Container und Geräte

| CT | Aufgabe | Kerne | RAM / Swap in MiB | Root-Disk laut Erstkonfiguration |
|---|---|---:|---:|---|
| 604 | Ubuntu 24.04.5 LTS, Ollama | 4 | 16384 / 2048 | 64G auf local-zfs |
| 605 | Debian 13, Open WebUI | 4 | 8192 / 512 | 54G auf local-zfs |
| 606 | SearXNG, Port 8888 | 2 | 2048 / 512 | nicht belegt |
| 613 | Debian 13, [LiteLLM und PostgreSQL](07-litellm.md) | nicht gemessen | nicht gemessen | 16 GiB laut `df -h` (20.12.2026) |

604 begann mit 4096/512 MiB. Die Tabelle verwendet die spätere Messung. CT 602 war der alte Testcontainer. Für 604 und 605 war ursprünglich `onboot: 1` gesetzt. 605 und 606 waren unprivilegiert. Bei 604 vor Änderungen den Privilegierungsmodus lokal prüfen. Auf dem Host war zum Messzeitpunkt kein Swap aktiv. Ein Swap-Limit im Gast schafft keinen zusätzlichen Speicher auf dem Host.

```bash
for id in 604 605 606 613; do
  pct status "$id"
  pct config "$id" | grep -E '^(cores|memory|swap|rootfs|onboot|unprivileged|features|dev[0-9]+):'
done
```

Historischer Ausschnitt von 604 vor der HDMI-Korrektur:

```ini
dev0: /dev/dri/renderD128,gid=993
dev1: /dev/dri/card0,gid=44
dev2: /dev/kfd,gid=44
dev3: /dev/accel/accel0
```

`dev0` ist der Render-Knoten, `dev2` die ROCm-Schnittstelle. `dev3` stellt die NPU bereit. Ein Nachweis, dass Ollama die NPU verwendet, liegt nicht vor. In 604 war `render` die Gruppe 993 und `video` die Gruppe 44. Beim früheren 605 hatte `render` die 992. Die GIDs immer im Zielcontainer ermitteln.

```bash
pct exec 604 -- getent group render video
pct exec 604 -- ls -l /dev/kfd /dev/dri /dev/accel
pct exec 604 -- systemctl show ollama -p User -p Group -p SupplementaryGroups
pct exec 604 -- id ollama
```

Bei abweichendem Dienstkonto dessen Gruppen prüfen. Die alte Konfiguration enthielt außerdem eine pauschale Gerätefreigabe, USB- und serielle Mounts sowie `nesting` und `mknod`. Für einen Neuaufbau nur die tatsächlich benötigten Geräte freigeben. Vor Änderungen an vorhandenen Freigaben die anderen Verbraucher prüfen. [Proxmox-Geräteoptionen](https://github.com/proxmox/pve-docs/blob/master/generated/pct.conf.5-opts.adoc)

<a id="hdmi"></a>
## 2.4 CT 604 startet abhängig vom Monitor

**Symptom** – `Device /dev/dri/card0 does not exist`. Beim älteren Versuch mit umgekehrter Zuordnung fehlte `card1`. In beiden Fällen bricht Proxmox vor dem Start des Ollama-Dienstes ab.

| Test mit BIOS 1.05 | Radeon | Render-Knoten | HDMI / EDID |
|---|---|---|---|
| Adapter beim Boot angeschlossen | card1 | renderD128 | verbunden, 256 Bytes |
| Boot ohne Adapter | card0 | renderD128 | getrennt, 0 Bytes |
| Adapter später angeschlossen | card0 | renderD128 | verbunden, 256 Bytes |

Mit Bildschirm initialisierte `simpledrm` zuerst auf Minor 0 und `amdgpu` auf Minor 1. Die Radeon lag in diesen drei Messungen auf `cc:00.0`. Das spätere Anstecken funktionierte. Ein HDMI-Dummy war hierfür entbehrlich.

```bash
ls -l /dev/dri/by-path/ /dev/kfd
journalctl -k -b --no-pager | grep -Ei 'Initialized (simpledrm|amdgpu|amdxdna)'
pct config 604 | grep '^dev'
```

**Vorschlag, noch nicht als erfolgreich bestätigt.** Für reine ROCm-Inferenz zunächst testen, ob der primäre Kartenknoten entfallen kann. [AMD dokumentiert die Kombination aus KFD und Render-Geräten](https://rocm.docs.amd.com/_/downloads/install-on-linux/en/latest/pdf/). Der konkrete LXC benötigt einen eigenen Test.

1. Nur bei gestopptem CT 604 und der oben gezeigten Belegung fortfahren. Zuerst prüfen, dass `dev1` wirklich der Eintrag für `card0` ist. Den folgenden Block als Einheit in Bash ausführen.

```bash
(
  set -e
  test "$(pct status 604)" = 'status: stopped'
  pct config 604 | grep -Fx 'dev1: /dev/dri/card0,gid=44'
  test -c /dev/dri/renderD128 && test -c /dev/kfd || exit 1
  backup="/root/604.conf.vor-hdmi-$(date +%Y%m%d-%H%M%S)"
  cp -a /etc/pve/lxc/604.conf "$backup"
  echo "Gesichert in $backup"
  pct set 604 -delete dev1
  pct start 604
)
```

2. [Modell anfragen und GPU prüfen](03-ollama.md#test). Nur ein erfolgreicher Containerstart genügt nicht. Bei Gelegenheit mit und ohne angeschlossenen Adapter erneut booten und die Prüfung wiederholen.
3. **Rückweg** bei Problemen im gestoppten Zustand mit `pct set 604 -dev1 /dev/dri/card0,gid=44` den Originaleintrag zurücksetzen. Dieser startet nur, wenn der Pfad zur Radeon passt. Beim dokumentierten Boot ohne Monitor war das der Fall. Falls die Radeon gerade `card1` ist, erst den zutreffenden Pfad prüfen.

Mit `initcall_blacklist=sysfb_init` und aktivem amdgpu wurde nach dem BIOS-Update `card0` beobachtet. Das kann die frühe Bildausgabe beeinträchtigen und garantiert keine feste DRM-Nummer. Beim [Rückbau des VFIO-Tests](05-gpu-rueckbau.md) den vorhandenen Wert beibehalten.

## 2.5 ZFS, VM-Speicher und Wartung

- **rpool** war ONLINE, beide NVMe-Mitglieder fehlerfrei. Der protokollierte Scrub meldete 0 B repariert und 0 Fehler. Ein Hinweis auf noch nicht aktivierte Features allein verlangt kein `zpool upgrade`. Vor neuen Features die Kompatibilität der Boot- und Rettungsumgebung prüfen. [OpenZFS Feature Flags](https://openzfs.github.io/openzfs-docs/Basic%20Concepts/Pool%20Structure/Feature%20Flags.html)
- **Alte Kernel** zuerst mit `uname -r`, `proxmox-boot-tool kernel list` und `apt -s autoremove --purge` prüfen. Laufenden Kernel, einen geprüften Rückfallkernel und die Proxmox-Metapakete erhalten. Nach Änderungen beide EFI-Partitionen abgleichen.
- **VM-Platz** mit `zfs list -t volume -o name,volsize,used,refer,refreservation` und `zfs list -t snapshot -o name,used,refer` vergleichen. 113G in einer USED-Spalte sind keine sichere neue Plattengröße. Bei passender VM-Konfiguration Discard aktivieren und im Gast TRIM bzw. Windows ReTrim ausführen. Snapshots und Reservierungen können weiter Platz belegen. Ein ZVOL mit bestehendem Dateisystem niemals blind kürzen.
- **Virtuelle Maschinen** nutzten in einem Beispiel OVMF, q35, VirtIO SCSI single, IO-Thread, Discard und QEMU Guest Agent. SSD-Emulation pro virtueller Festplatte prüfen. Vor einem Controllerwechsel die VirtIO-Treiber im Gast sicherstellen. Änderungen an VM-Hardware sind für CT 604 nicht erforderlich.

## 2.6 Erweiterungen der Weboberfläche

Für zusätzliche Hardware- und GPU-Messwerte, Sensoren, ZFS-/SMART-Zustand, Gastinformationen und Netzwerktopologie siehe [6 · PVE-mods](06-pve-mods.md). Das Kapitel beschreibt die Installation unter Proxmox VE 9, die Migration der bisherigen Sensor- und Nag-Screen-Skripte, Konfiguration, Funktionsprüfung und Rückbau.
