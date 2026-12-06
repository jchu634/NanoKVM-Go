#!/usr/bin/env bash
# Cross-compile Mullvad's GotaTun (userspace WireGuard in Rust) for NanoKVM-Go (Debian armhf / armv7l).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${REPO_ROOT}/bin"
GOTATUN_REF="${GOTATUN_REF:-main}"
RUST_IMAGE="${RUST_IMAGE:-rust:1.95-bookworm}"

mkdir -p "${OUT_DIR}"

echo "[*] Building GotaTun (${GOTATUN_REF}) for armv7-unknown-linux-gnueabihf using ${RUST_IMAGE}..."

docker run --rm \
  -v "${OUT_DIR}:/out" \
  -e "GOTATUN_REF=${GOTATUN_REF}" \
  "${RUST_IMAGE}" \
  bash -euo pipefail -c '
    apt-get update -qq
    apt-get install -y -qq --no-install-recommends \
      gcc-arm-linux-gnueabihf \
      libc6-dev-armhf-cross \
      cmake \
      git \
      ca-certificates

    rustup target add armv7-unknown-linux-gnueabihf

    git clone --depth 1 --branch "${GOTATUN_REF}" https://github.com/mullvad/gotatun.git /src
    cd /src

    export CC_armv7_unknown_linux_gnueabihf=arm-linux-gnueabihf-gcc
    export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER=arm-linux-gnueabihf-gcc

    cargo build --release --bin gotatun --target armv7-unknown-linux-gnueabihf
    arm-linux-gnueabihf-strip target/armv7-unknown-linux-gnueabihf/release/gotatun
    cp target/armv7-unknown-linux-gnueabihf/release/gotatun /out/gotatun-armv7
    ls -lh /out/gotatun-armv7
  '

echo "[+] Done! Binary written to: ${OUT_DIR}/gotatun-armv7"
