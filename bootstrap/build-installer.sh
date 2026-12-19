#!/bin/bash
# Build an unattended installer ISO: the stable FCOS live ISO with
# bootstrap/installer.bu (which embeds bootstrap/config.ign) as live config.
# Usage: bootstrap/build-installer.sh <work-dir>   (outside the repo; ~1 GB)
# Write <work-dir>/wysecloud-installer.iso to a USB stick (dd, Rufus in DD mode).
set -euo pipefail
work=$(realpath "$1")
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: don't rewrite container paths
host_path() { if command -v cygpath >/dev/null; then cygpath -w "$1"; else echo "$1"; fi; }

podman run --rm -i -v "$(host_path "$PWD")":/pwd -w /pwd quay.io/coreos/butane:release \
  --strict --files-dir . < bootstrap/installer.bu > "$work/installer.ign"

rm -f "$work"/fedora-coreos-*-live-iso.x86_64.iso*
podman run --rm -v "$(host_path "$work")":/data -w /data quay.io/coreos/coreos-installer:release \
  download -s stable -p metal -f iso -C /data
iso=$(cd "$work" && ls fedora-coreos-*-live-iso.x86_64.iso)

rm -f "$work/wysecloud-installer.iso"
podman run --rm -v "$(host_path "$work")":/data -w /data quay.io/coreos/coreos-installer:release \
  iso customize --live-ignition installer.ign -o wysecloud-installer.iso "$iso"
echo "Wrote $work/wysecloud-installer.iso"
