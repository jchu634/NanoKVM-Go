<#
.SYNOPSIS
    Cross-compile NanoKVM-Server, Web UI, and kvm_ui from this NanoKVM-Go WireGuard fork on Windows.
.DESCRIPTION
    Uses wslc (or docker as fallback) with Sipeed's official ARMv7 CI container to build directly
    from the local fork working tree and output artifacts into <repo>\bin\custom-ui.
#>
[CmdletBinding()]
param(
    [string]$BuildImage = "ghcr.io/sipeed/nanokvm-go-armv7-ci:img-832160830608",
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
$OutDir   = Join-Path $RepoRoot "bin\custom-ui"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

Write-Host "[*] Building NanoKVM-Server, Web UI, and kvm_ui from fork tree using $Runtime ($BuildImage)..."

$BuildCmd = @'
set -euo pipefail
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
'@ -replace "`r`n", "`n"

& $Runtime run --rm `
    -v "${RepoRoot}:/repo" `
    -v "${OutDir}:/out" `
    $BuildImage `
    bash -c $BuildCmd

if ($LASTEXITCODE -ne 0) {
    throw "Container UI build failed with exit code $LASTEXITCODE"
}

Write-Host "[+] Done! Custom UI artifacts written to: $OutDir"
