# 5 · Radeon 890M nach dem Passthrough-Test wieder für Ollama nutzen

**19. Dezember 2026 · Bootkonfiguration auf dem Host wiederhergestellt.** Eine Leerzeile am Dateiende löste beim ersten Versuch den Abbruch aus. Das [korrigierte Skript](../scripts/n5-restore-gpu.sh) (Stand `6fbefa4`) hat die bisherige Datei gesichert, die VFIO-Zuweisung und die Treibersperre aus der Bootzeile entfernt und `amd_iommu=pgtbl_v2` wiederhergestellt. Beide EFI-Partitionen wurden mit denselben drei Kerneln synchronisiert. VM 501, VM 518 und CT 604 waren gestoppt.

**Offen** sind der Neustart, die Kontrolle der aktiven Treiber und der Inferenztest. Nach erfolgreichem `--apply` bei Schritt 3 fortsetzen.

## Vom Testbetrieb zurück zum Host

Ziel ist der gemessene Hostzustand nach dem BIOS-Update und vor der exklusiven VFIO-Bindung. Auf dem F8NAA mit BIOS 1.05, EC 0.14, Proxmox VE 9.3.1 und Kernel 7.0.14-35-pve verwendete die Radeon am Host amdgpu. Die PCI-Adressen haben sich gegenüber BIOS 1.04 verschoben.

| Hostgerät | ID | Normalbetrieb |
|---|---|---|
| cc:00.0 | 1002:150e | amdgpu |
| cc:00.1 | 1002:1640 | snd_hda_intel |
| cd:00.1 | 1022:17f0 | amdxdna |

1. In der UEFI-Shell von VM 518 mit `reset -s` ausschalten. VM 501 ebenfalls ausgeschaltet lassen. Beide VMs behalten ihre Testkonfiguration. Ein manueller Start kann die GPU erneut vom Host trennen. Vor dem normalen Einsatz dieser VMs Passthrough entfernen und eine virtuelle Anzeige einrichten.
2. Im Repository auf dem Host als root prüfen und anwenden. Das Skript sichert die Bootdatei unter einem individuellen Pfad in /root, prüft die beiden EFI-Partitionen und ruft `proxmox-boot-tool refresh` auf. Die laufende Kernelzeile bleibt bis zum Neustart unverändert.

```bash
bash scripts/n5-restore-gpu.sh --check &&
bash scripts/n5-restore-gpu.sh --apply
```

Entfernt werden genau `module_blacklist=amdgpu,snd_hda_intel` und `vfio-pci.ids=1002:150e,1002:1640`. Der Testwert `amd_iommu=pgtbl_v1` wechselt zurück auf `amd_iommu=pgtbl_v2`. Die vorhandenen Werte `mitigations=auto` und `initcall_blacklist=sysfb_init` bleiben erhalten. Letzterer kann die frühe Bildausgabe einschränken. Beim früheren Hoststart war die Radeon damit card0. Das garantiert keine feste Nummer. Bereits vor dem Test vorhandene VFIO-Module, auskommentierte Regeln, ROMs und VM-Platten bleiben erhalten.

3. Nur bei erfolgreicher Synchronisierung beider ESPs im Wartungsfenster neu starten. Laufende Gäste mit `qm list` und `pct list` erfassen, Dienste geordnet beenden und Autostart prüfen. Ein Hostneustart unterbricht auch andere Gäste. Bei Fehlern vor dem Neustart die ausgegebene Sicherung nach /etc/kernel/cmdline zurückkopieren und die Synchronisierung wiederholen.
4. Nach dem Neustart prüfen. Falls CT 604 schon läuft, entfällt der Start.

```bash
bash scripts/n5-restore-gpu.sh --verify &&
if [ "$(pct status 604)" = 'status: stopped' ]; then pct start 604; fi
pct exec 604 -- systemctl is-active ollama
bash scripts/n5-check.sh
```

Bei fehlenden Geräten zuerst [DRM-Zuordnung prüfen](02-proxmox.md#hdmi). Falls Ollama manuell gestoppt blieb, mit `pct exec 604 -- systemctl start ollama` starten. Danach [Inferenz aus CT 605](03-ollama.md#test) und `pct exec 604 -- ollama ps` prüfen. Erst ein geladenes Modell mit GPU-Nutzung bestätigt den Betrieb.

## Was der Versuch gezeigt hat

- Kubuntu in VM 518 erkannte die Radeon über RADV und radeonsi mit beschleunigtem OpenGL 4.6. HDMI lieferte am zweiten Monitor ein Bild mit 256 Byte EDID. Der erste Monitor wurde als getrennt gemeldet.
- Windows in VM 501 meldete Code 43 mit Treiber 32.0.32031.5009. Frühe VFIO-Bindung, beide IOMMU-Seitentabellenvarianten und ausgeblendetes Hypervisor-Bit beseitigten den Fehler nicht. Für die frische Windows-Installation in 518 fehlt ein abschließender Treibertest.
- OVMF in 518 lud AMD GOP 3.10.9. GetHealthStatus lieferte Healthy. Ohne virtuelle VGA fehlten GraphicsOutput, EdidActive und EdidDiscovered. Damit fehlte der Firmware eine grafische Ausgabe für das Startlogo. Der Zusammenhang mit Code 43 bleibt offen.
- Getrennte und kombinierte ROMs, PCI-Remove/Rescan sowie GPU und HDMI-Audio als Funktionen desselben virtuellen Slots brachten keine UEFI-Ausgabe. Der zusätzliche analoge Audiocontroller cc:00.6 führte in 501 zu einer Reset-Warnung mit Gruppe 29. Keine pauschale Übergabe aller Funktionen von cc:00 am Produktivhost.

[Proxmox-Handbuch zum Bootloader](https://pve.proxmox.com/pve-docs/chapter-sysadmin.html#sysboot)
