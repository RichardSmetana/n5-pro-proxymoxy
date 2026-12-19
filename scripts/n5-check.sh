#!/usr/bin/env bash
# Auf dem Proxmox-Host ausführen. Keine Änderungen, Downloads oder Inferenz.
set -u
export LC_ALL=C
if (( EUID != 0 )); then echo 'Bitte als root auf dem PVE-Host starten.' >&2; exit 2; fi
for cmd in pveversion pct proxmox-boot-tool zpool; do
  command -v "$cmd" >/dev/null || { echo "Fehlt: $cmd" >&2; exit 2; }
done
shopt -s nullglob
section() { printf '\n== %s ==\n' "$1"; }
section 'Plattform'
date -Is
pveversion
uname -r
for key in product_name board_name bios_version bios_date; do
  p="/sys/class/dmi/id/$key"
  [[ -r $p ]] && printf '%s: %s\n' "$key" "$(<"$p")"
done
lscpu | grep -E '^Model name:|^CPU\(s\):|^Virtualization:'
if grep -qw svm /proc/cpuinfo && [[ -c /dev/kvm ]]; then
  echo 'SVM und /dev/kvm vorhanden'
else
  echo 'PRÜFEN: SVM oder /dev/kvm fehlt'
fi
groups_iommu=(/sys/kernel/iommu_groups/[0-9]*)
echo "IOMMU-Gruppen: ${#groups_iommu[@]}"
free -h
for f in /sys/devices/system/cpu/amd_pstate/status /sys/devices/system/cpu/cpu0/cpufreq/{scaling_driver,scaling_governor,energy_performance_preference}; do
  [[ -r $f ]] && printf '%s: %s\n' "$f" "$(<"$f")"
done
section 'Boot und ZFS'
tr ' ' '\n' </proc/cmdline | grep -E '^(mitigations|amd_iommu|initcall_blacklist|acpi_enforce_resources)='
proxmox-boot-tool status 2>&1 | sed -E 's/[[:xdigit:]]{4}-[[:xdigit:]]{4}/ESP/g'
zpool status -x
for unit in pveproxy pvedaemon pvestatd pve-cluster; do
  printf '%s: ' "$unit"
  systemctl is-active "$unit"
done
section 'Grafik und HDMI'
for link in /dev/dri/by-path/*; do
  printf '%s -> %s\n' "$link" "$(readlink -f "$link")"
done
for card in /sys/class/drm/card[0-9]*; do
  [[ -e $card/device/driver && $card != *-* ]] || continue
  printf '%s: %s\n' "$card" "$(basename "$(readlink -f "$card/device/driver")")"
  for f in "$card"/device/mem_info_{vram,gtt}_total; do
    [[ -r $f ]] && printf '%s: %s MiB\n' "${f##*/}" "$(( $(<"$f") / 1048576 ))"
  done
done
for port in /sys/class/drm/card*-HDMI-*; do
  [[ -r $port/status ]] || continue
  printf '%s: %s' "$port" "$(<"$port/status")"
  [[ -r $port/edid ]] && printf ' EDID=%s Bytes' "$(wc -c <"$port/edid")"
  printf '\n'
done
journalctl -k -b --no-pager -o cat | grep -Ei 'Initialized (simpledrm|amdgpu|amdxdna)' | tail -n 8
for id in 604 605 606; do
  section "CT $id"
  state=$(pct status "$id") || { echo 'Status nicht verfügbar'; continue; }
  echo "$state"
  cfg=$(pct config "$id") || continue
  printf '%s\n' "$cfg" | grep -E '^(cores|memory|swap|unprivileged|onboot|dev[0-9]+):'
  while read -r slot spec; do
    [[ $slot =~ ^dev[0-9]+:$ ]] || continue
    path=${spec%%,*}
    path=${path#path=}
    [[ -c $path || -b $path ]] || echo "PRÜFEN: $slot $path fehlt auf Host"
  done <<< "$cfg"
  [[ $state == 'status: running' ]] || continue
  case $id in
    604)
      pct exec 604 -- systemctl is-active ollama
      pct exec 604 -- /usr/local/bin/ollama ps
      pct exec 604 -- journalctl -b -u ollama -n 400 --no-pager -o cat |
        grep 'inference compute' | tail -n 1 |
        grep -Eo '(library|compute|libdirs)=[^ ]+'
      ;;
    605)
      pct exec 605 -- systemctl is-active open-webui
      pct exec 605 -- curl -sS -o /dev/null -w 'WebUI HTTP %{http_code}\n' --max-time 5 http://127.0.0.1:8080/
      ;;
    606)
      pct exec 606 -- ss -H -ltn 'sport = :8888' | awk 'END {print "Listener auf 8888:", NR}'
      ;;
  esac
done
echo 'Ende der Bestandsaufnahme. Meldungen und übersprungene Tests einzeln prüfen.'
