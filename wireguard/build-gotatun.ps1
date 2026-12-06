<#
.SYNOPSIS
    Cross-compile Mullvad's GotaTun (userspace WireGuard in Rust) for NanoKVM-Go (Debian armhf / armv7l) on Windows.
.DESCRIPTION
    Uses wslc (or docker as fallback) to build a stripped ARMv7 binary in <repo>\bin\gotatun-armv7.
#>
[CmdletBinding()]
param(
    [string]$GotaTunRef = "main",
    [string]$RustImage  = "rust:1.95-bookworm",
    [string]$Runtime    = ""
)

$ErrorActionPreference = "Stop"

if (-not $Runtime) {
    if (Get-Command wslc -ErrorAction SilentlyContinue) {
        $Runtime = "wslc"
    } elseif (Get-Command docker -ErrorAction SilentlyContinue) {
        $Runtime = "docker"
    } else {
        throw "Neither 'wslc' nor 'docker' was found in PATH."
    }
}

$RepoRoot = Split-Path -Parent $PSScriptRoot
$OutDir   = Join-Path $RepoRoot "bin"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

Write-Host "[*] Building GotaTun ($GotaTunRef) for armv7-unknown-linux-gnueabihf using $Runtime ($RustImage)..."

$BuildCmd = @'
set -euo pipefail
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
'@ -replace "`r`n", "`n"

& $Runtime run --rm `
    -v "${OutDir}:/out" `
    -e "GOTATUN_REF=${GotaTunRef}" `
    $RustImage `
    bash -c $BuildCmd

if ($LASTEXITCODE -ne 0) {
    throw "Container build failed with exit code $LASTEXITCODE"
}

Write-Host "[+] Done! Binary written to: $(Join-Path $OutDir 'gotatun-armv7')"
