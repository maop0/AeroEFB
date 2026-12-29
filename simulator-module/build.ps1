param([string]$Sdk = $env:MSFS2024_SDK)
$ErrorActionPreference = 'Stop'
if (!$Sdk) { $Sdk = 'C:\MSFS 2024 SDK' }
$wasm = Join-Path $Sdk 'WASM'
$root = Split-Path $PSScriptRoot -Parent
$target = Join-Path $root 'dist\aeroefb-route'
$object = Join-Path $root '.local\AeroEFB.obj'
New-Item -Type Directory -Force -Path (Split-Path $object),"$target\modules" | Out-Null
& "$wasm\llvm\bin\clang-cl.exe" --driver-mode=g++ --target=wasm32-wasi "--sysroot=$wasm\wasi-sysroot" "-I$wasm\include" -std=c++17 -fno-exceptions -fno-rtti -fvisibility=hidden -O2 -c "$PSScriptRoot\Route.cpp" -o $object
if ($LASTEXITCODE) { throw 'WASM compilation failed' }
$lib = Join-Path $wasm 'wasi-sysroot\lib\wasm32-wasi'
$binary = "$target\modules\AeroEFB.wasm"
& "$wasm\llvm\bin\wasm-ld.exe" --no-entry --allow-undefined --export-dynamic --export=malloc --export=free --export=__wasm_call_ctors --export-table --strip-debug -z stack-size=1048576 --export=GetExtensionVersionBuffer --export=GetExtensionVersion --export=GetSimConnectVersion "$wasm\WasmVersions\MSFS_WasmVersions.a" $object "$lib\libc.a" "$lib\libclang_rt.builtins-wasm32.a" -o $binary
if ($LASTEXITCODE) { throw 'WASM linking failed' }
Copy-Item -LiteralPath "$PSScriptRoot\manifest.json" -Destination $target -Force
$file = Get-Item -LiteralPath $binary
@{content=@(@{path="modules/AeroEFB.wasm";size=$file.Length;date=$file.LastWriteTimeUtc.ToFileTimeUtc()})} |
    ConvertTo-Json -Depth 4 | Set-Content "$target\layout.json" -Encoding utf8NoBOM
Write-Output $target
