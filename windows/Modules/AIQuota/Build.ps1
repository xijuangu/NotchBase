# Use a separately extracted public SDK for release builds.
param([string] $Kit = (Join-Path $PSScriptRoot '../..'))
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$sdk = (Resolve-Path -LiteralPath $Kit).Path
$release = [IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot '../../../build/release')).FullName
$name = 'NotchBase-AIQuota-v1.0.0-Windows-x64.notchplugin'
$target = Join-Path $release $name
$project = Join-Path $PSScriptRoot 'NotchBase.AIQuota.csproj'
dotnet build $project -c Release "-p:ModuleKit=$sdk" --nologo
if ($LASTEXITCODE) { throw 'AI quota module build failed.' }
$dll = Join-Path $PSScriptRoot 'bin/Release/net10.0-windows/NotchBase.AIQuota.dll'
& (Join-Path $sdk 'Build-Plugin.ps1') -Source $dll -Manifest (Join-Path $PSScriptRoot 'module.json') -Output $target
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$target.sha256", "$hash  $name`n", [Text.Encoding]::ASCII)
