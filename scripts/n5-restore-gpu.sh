#!/usr/bin/env bash
# N5 Pro F8NAA, Proxmox mit ZFS und systemd-boot. Keine automatischen Neustarts.
set -euo pipefail
umask 077
die() { echo "ABBRUCH: $*" >&2; exit 1; }
mode=${1:---check}
case "$mode" in --apply|--check|--verify) ;; *) die "Optionen: --check | --apply | --verify";; esac
[[ $EUID == 0 ]] || die "Als root ausführen"
[[ $(cat /sys/class/dmi/id/board_name) == F8NAA ]] || die "Anderes Board"
cd /etc/kernel
[[ -f cmdline && ! -L cmdline ]] || die "cmdline prüfen"
for id in 501 518; do
    [[ $(qm status "$id") == 'status: stopped' ]] || die "VM $id zuerst regulär herunterfahren"
    cfg=$(qm config "$id")
    if grep -Eq '^onboot: (1|yes|true|on)$' <<<"$cfg"; then die "Autostart VM $id prüfen"; fi
done
if [[ $mode == --verify ]]; then
    cat /proc/cmdline
    for pair in cc:00.0:amdgpu cc:00.1:snd_hda_intel; do
        p=/sys/bus/pci/devices/0000:${pair%:*}
        driver=$(readlink "$p/driver" || true)
        echo "$p -> ${driver##*/}"
        [[ ${driver##*/} == "${pair##*:}" ]] || die "Treiberbindung prüfen"
    done
    [[ $(readlink -f /sys/class/drm/card0/device) == "$(readlink -f /sys/bus/pci/devices/0000:cc:00.0)" ]] || die "card0 ist nicht die Radeon"
    for dev in /dev/dri/card0 /dev/dri/renderD128 /dev/kfd /dev/accel/accel0; do
        [[ -c $dev ]] || die "$dev fehlt"
        ls -l "$dev"
    done
    zpool status -x
    pct status 604
    exit 0
fi
[[ -d /sys/firmware/efi ]] || die "Kein EFI"
esp=$(proxmox-boot-tool status)
echo "$esp"
[[ $(grep -c 'is configured with: uefi' <<<"$esp") == 2 ]] || die "Beide EFI-Partitionen prüfen"
if grep -rEn '^[[:space:]]*(blacklist|install)[[:space:]]+(amdgpu|snd_hda_intel)([[:space:]]|$)|^[[:space:]]*options[[:space:]]+vfio[-_]pci.*(1002:150e|1002:1640)' /etc/modprobe.d; then
    die "Weitere Treiberregeln prüfen"
fi
mapfile -t lines < cmdline
idx=-1
for i in "${!lines[@]}"; do
    [[ ${lines[i]} =~ ^[[:space:]]*$ ]] && continue
    if (( idx >= 0 )); then
        sed -n 'l' cmdline >&2
        die "Mehrere belegte Zeilen in /etc/kernel/cmdline. Keine Änderung."
    fi
    idx=$i
done
(( idx >= 0 )) || die "Leere Bootdatei"
old=${lines[idx]%$'\r'}
read -ra args <<<"$old"
new=()
for a in "${args[@]}"; do
    case "$a" in
      module_blacklist=amdgpu,snd_hda_intel|vfio-pci.ids=1002:150e,1002:1640) continue ;;
      amd_iommu=pgtbl_v1) a=amd_iommu=pgtbl_v2 ;;
      amd_iommu=pgtbl_v2|mitigations=auto) ;;
      module_blacklist=*|vfio-pci.ids=*|vfio_pci.ids=*|amd_iommu=*|mitigations=*|modprobe.blacklist=*|rd.driver.blacklist=*) die "Abweichender Parameter $a" ;;
    esac
    new+=("$a")
done
target=${new[*]}
for key in root=ZFS=rpool/ROOT/pve-1 boot=zfs mitigations=auto amd_iommu=pgtbl_v2; do
    [[ " $target " == *" $key "* ]] || die "$key fehlt"
done
printf 'Aktiver Kernel: %s\nDatei: %s\nZiel: %s\n' "$(cat /proc/cmdline)" "$old" "$target"
[[ $mode == --apply ]] || exit 0
backup=$(mktemp -d /root/n5-gpu.XXXXXXXX)
cp -a cmdline "$backup/cmdline"
echo "Sicherung: $backup/cmdline"
if [[ $target != "${lines[0]}" ]]; then
    tmp=$(mktemp /etc/kernel/.n5-XXXXXXXX)
    trap 'rm -f "$tmp"' EXIT
    cp -a cmdline "$tmp"
    # Bootparameter immer in Zeile 1, übrige Leerzeilen beibehalten.
    lines[idx]=${lines[0]}
    lines[0]=$target
    printf '%s\n' "${lines[@]}" > "$tmp"
    cmp -s cmdline "$backup/cmdline" || die "Datei zwischenzeitlich geändert"
    mv -T "$tmp" cmdline
fi
proxmox-boot-tool refresh || die "Synchronisierung fehlgeschlagen. Nicht neu starten!"
proxmox-boot-tool status
echo "Beide ESPs und Meldungen kontrollieren. Kein Neustart ausgelöst."
