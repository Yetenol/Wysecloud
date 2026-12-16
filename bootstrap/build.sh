#!/bin/bash
# Build bootstrap/install.ign from config.bu + install.bu.
# Then: sudo coreos-installer install /dev/sdX --ignition-file bootstrap/install.ign
set -euo pipefail
cd "$(dirname "$0")/.."
butane() {
  podman run --rm -i -v "$PWD":/pwd:z -w /pwd quay.io/coreos/butane:release \
    --strict --pretty --files-dir . "$@"
}
butane < bootstrap/config.bu > bootstrap/config.ign
butane < bootstrap/install.bu > bootstrap/install.ign
chmod 600 bootstrap/install.ign
echo "Wrote $PWD/bootstrap/install.ign"
