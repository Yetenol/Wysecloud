#!/bin/bash
# Build bootstrap/config.ign from bootstrap/config.bu. Commit the result: the
# installer fetches it from GitHub. Rebuild whenever bootstrap/ or etc/ changes.
set -euo pipefail
cd "$(dirname "$0")/.."
podman run --rm -i -v "$PWD":/pwd:z -w /pwd quay.io/coreos/butane:release \
  --strict --pretty --files-dir . < bootstrap/config.bu > bootstrap/config.ign
echo "Wrote bootstrap/config.ign"
