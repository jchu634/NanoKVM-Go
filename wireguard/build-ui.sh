#!/usr/bin/env bash
# Cross-compile NanoKVM-Server, Web UI, and kvm_ui directly from this NanoKVM-Go WireGuard fork.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${REPO_ROOT}/bin/custom-ui"
BUILD_IMAGE="${BUILD_IMAGE:-ghcr.io/sipeed/nanokvm-go-armv7-ci:img-832160830608}"

mkdir -p "${OUT_DIR}"

echo "[*] Building NanoKVM-Server, Web UI, and kvm_ui from fork tree using ${BUILD_IMAGE}..."

docker run --rm \
  -v "${REPO_ROOT}:/repo" \
  -v "${OUT_DIR}:/out" \
  "${BUILD_IMAGE}" \
  bash -euo pipefail -c '
    cd /repo

    mkdir -p support/toolchains
    rm -rf support/toolchains/armv7-toolchain
    ln -s /opt/armv7-toolchain support/toolchains/armv7-toolchain
    ./support/scripts/toolchain_setup_components.sh --config support/scripts/nanokvm-go.ini --switch
    conan profile detect --force
    conan remote disable conancenter

    echo "=== [1/4] Building web ==="
    (cd web && pnpm install --frozen-lockfile && pnpm build)
    rm -rf /out/web
    cp -a web/dist /out/web

    echo "=== [2/4] Building libkvm ==="
    python3 build.py libkvm

    echo "=== [3/4] Building NanoKVM-Server ==="
    python3 build.py server
    cp -f build/NanoKVM-Server /out/NanoKVM-Server

    echo "=== [4/4] Building kvm_ui ==="
    python3 build.py kvm_ui
    cp -f build/kvm_ui /out/kvm_ui

    ls -lh /out/NanoKVM-Server /out/kvm_ui /out/web/index.html
  '

echo "[+] Done! Custom UI artifacts written to: ${OUT_DIR}"
