#!/bin/bash
# Build install.ign from config.bu + install.bu.
# Then: sudo coreos-installer install /dev/sdX --ignition-file bootstrap/install.ign
set -euo pipefail
cd "$(dirname "$0")"
butane() {
  podman run --rm -i -v "$PWD":/pwd:z -w /pwd quay.io/coreos/butane:release \
    --strict --pretty --files-dir . "$@"
}
butane < config.bu > config.ign
butane < install.bu > install.ign
chmod 600 install.ign
echo "Wrote $PWD/install.ign"
