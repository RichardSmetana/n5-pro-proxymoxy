[Übersicht](../README.md) · Weiter zu [Proxmox](02-proxmox.md)

# 1 · Hardware und BIOS

## 1.1 Gerät eindeutig bestimmen

| Bauteil | Am N5 Pro ermittelt |
|---|---|
| System | Minisforum N5 PRO, DMI-Systemhersteller Micro Computer (HK) Tech Limited |
| Mainboard | F8NAA, Revision 1.0, AMI-UEFI |
| CPU | AMD Ryzen AI 9 HX PRO 370, 12 Kerne, 24 Threads, 1 NUMA-Knoten |
| RAM | 2 × 64 GB DDR5, konfiguriert mit 5600 MT/s. Linux zeigte rund 123 GiB nutzbar. |
| iGPU | Radeon 890M, PCI-ID `1002:150e`, Treiber `amdgpu`, ROCm-Ziel `gfx1150` |
| NPU | PCI-ID `1022:17f0`, Treiber `amdxdna`, Gerät `/dev/accel/accel0` |
| Systemlaufwerke | Zwei NVMe-Laufwerke, je Partition 3 im ZFS-Mirror. Zwei EFI-Systempartitionen. |
| Sensoren | Unter anderem `minisforum_n5_it5571`, `k10temp`, `amdgpu` und NVMe |

```bash
for key in system-product-name baseboard-product-name baseboard-version bios-version bios-release-date; do
  printf '%s: ' "$key"
  dmidecode -s "$key"
done
lscpu | grep -Ei 'Model name|Modellname|Virtualization|Virtualisierung|NUMA'
dmidecode -t 17 | grep -E '^\s+(Size|Type|Configured Memory Speed):'
lspci -nnk | grep -EA3 '1002:150e|1022:17f0'
```

Die PCI-**Adresse** der Grafik war vor dem Update `0000:cd:00.0` und im späteren Boot `0000:cc:00.0`. Auch bei einer Zuordnung über `by-path` nach Firmwareänderungen neu prüfen. Die PCI-ID und der Treiber helfen dabei, die richtige Funktion zu finden.

## 1.2 Firmwarestand und Update

Am 19.12. wurde zunächst **1.04 vom 13.06.2025** mit EC 0.13 ausgelesen. Die spätere DMI-Ausgabe bestätigt **1.05 vom 31.03.2026**. Laut damaliger Auswertung der Datei `Release_Note.txt` nennt das Paket EC 0.14 und AMD PI 1.1.0.0c. Die EC-Version nach dem Flash wurde hier nicht separat nachgemessen.

1. Im [Minisforum-Support](https://www.minisforum.com/pages/product-info) N5 Pro, F8NAA und CPU-Serie 3xx abgleichen. Das damals untersuchte Archiv hieß `F8NAA_STX_1.05_260331.zip`. Eine höhere Version allein belegt keine Kompatibilität.
2. Vor einem Update Einstellungen fotografieren, Bootreihenfolge und Netzwerkkarten festhalten, Wiederherstellung und lokale Konsole vorbereiten. Gäste geordnet herunterfahren und stabile Stromversorgung sicherstellen.
3. Das damalige Paket enthielt `F8NAA.BIN`, `AfuEfix64.efi` und `EfiFlash.nsh`. Für ein künftiges Update die zum konkreten Paket gehörende Herstelleranleitung verwenden. Keine Flash-Optionen aus einem anderen Modell übernehmen.
4. Nach dem Neustart DMI-Werte und UEFI-Boot prüfen. Anschließend die folgenden Einstellungen und die [Gerätepfade der Container](02-proxmox.md#hdmi) vergleichen, bevor der Host wieder unbeaufsichtigt startet.

## 1.3 Welche Einstellungen sind belegt?

| Bereich | Messung | Empfehlung für dieses Gerät |
|---|---|---|
| SVM / AMD-V | AMD-V und `/dev/kvm` vorhanden | Funktionierenden Wert beibehalten, bei fehlendem KVM SVM aktivieren. SVM Lock zunächst Auto. |
| AMD IOMMU | 41 Gruppen vor dem Update. Später AMD-Vi mit Interrupt Remapping und V2-Seitentabellen. | Aktiviert lassen. |
| SMT | 2 Threads pro Kern | Auto oder aktiviert |
| iGPU / UMA | 2048 MiB VRAM, 65536 MiB GTT in beiden Messungen | Für Gemma 12B bei 2 GiB bleiben. Falls manuell nötig, `UMA_SPECIFIED` und `2G` prüfen. |
| Global C-state Control | UEFI-Wert offen | Auto als Ausgangspunkt. Nur bei reproduzierbaren Problemen gezielt vergleichen. |
| ReBAR / Hybrid Graphics | UEFI-Werte offen | Funktionierende Vorgaben beibehalten. Kein Nachweis eines Vorteils durch Umschalten. |
| Secure Boot | Vor dem Update deaktiviert | Istwert vor dem Update. Den aktuellen Status gesondert prüfen. |

Menüpfade aus der bisherigen Recherche, je nach Firmware abweichend: **Advanced → AMD CBS → NBIO Common Options → GFX Configuration** für UMA und **Advanced → AMD CBS → CPU Common Options** für C-States. Der gemessene VRAM-Wert verrät nicht, ob Auto oder ein fester Wert ausgewählt wurde.

**Speicher richtig lesen.** GTT beschreibt den für GPU-Zugriffe nutzbaren Bereich im gemeinsamen Arbeitsspeicher. Die 64 GiB kommen aus dem vorhandenen RAM. Eine größere feste UMA-Reservierung reduziert den für Host, ZFS und Gäste verfügbaren Speicher. Das getestete Modell lief bereits mit 2 GiB fest ausgewiesenem VRAM vollständig auf der GPU.

## 1.4 Plausibilitätsprüfung unter Linux

```bash
grep -qw svm /proc/cpuinfo && echo 'SVM vorhanden'
test -c /dev/kvm && echo 'KVM vorhanden'
find /sys/kernel/iommu_groups/ -mindepth 1 -maxdepth 1 -type d | wc -l
cat /sys/devices/system/cpu/amd_pstate/status
grep -h . /sys/devices/system/cpu/cpu*/cpufreq/{scaling_driver,scaling_governor,energy_performance_preference} | sort | uniq -c
journalctl -k -b --no-pager | grep -Ei 'AMD-Vi|Interrupt remapping'
```

Der frühere SVM-Test erzeugte `grep: invalid max count`. Die anschließende Warnung zu fehlendem SVM war damit unzuverlässig. Das neue [Prüfskript](../scripts/n5-check.sh) prüft CPU-Flag und KVM-Gerät gemeinsam.

**Energieprofil.** Gemessen wurden `amd_pstate=active`, Treiber `amd-pstate-epp`, Governor `powersave` und EPP `performance` auf 24 Threads. Den Governor allein als Beleg für gedrosselte Leistung zu lesen wäre irreführend. Für einen Vergleich EPP, Leistungsaufnahme und Generierungsrate bei gleichem Modell und Prompt erfassen. Eine Momentaufnahme ergab CPU Tctl 50,1 °C, GPU 30 °C und beide NVMe rund 25 °C. Das sind keine Grenzwerte.
