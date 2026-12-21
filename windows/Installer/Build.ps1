#requires -Version 7.2
[CmdletBinding()]
param(
    [string] $PublishDir = "$PSScriptRoot/../../build/windows/publish",
    [string] $Compiler,
    [switch] $ValidateOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath "$PSScriptRoot/../..").Path
$version = (Get-Content "$root/VERSION" -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw '请先检查 VERSION。' }
$source = (Resolve-Path -LiteralPath $PublishDir).Path
$base = "NotchBase-v$version-Windows-x64-Setup.exe"

# Read the PE metadata without loading the application into the build process.
function Assert-StandardBuild([string] $Path) {
    $stream = [IO.File]::OpenRead($Path)
    $pe = $null
    try {
        $pe = [Reflection.PortableExecutable.PEReader]::new($stream)
        $reader = [Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
        $assembly = $reader.GetAssemblyDefinition()
        if ($reader.GetString($assembly.Name) -ne 'NotchBase' -or $assembly.Version.ToString() -ne "$version.0") {
            throw 'Windows 的程序名称或版本与 VERSION 不一致。'
        }
        $tags = foreach ($id in $assembly.GetCustomAttributes()) {
            $attr = $reader.GetCustomAttribute($id)
            if ($attr.Constructor.Kind -ne 'MemberReference') { continue }
            $ctor = $reader.GetMemberReference([Reflection.Metadata.MemberReferenceHandle]$attr.Constructor)
            if ($ctor.Parent.Kind -ne 'TypeReference') { continue }
            $kind = $reader.GetTypeReference([Reflection.Metadata.TypeReferenceHandle]$ctor.Parent)
            if ($reader.GetString($kind.Name) -ne 'AssemblyMetadataAttribute') { continue }
            $blob = $reader.GetBlobReader($attr.Value)
            if ($blob.ReadUInt16() -eq 1 -and $blob.ReadSerializedString() -eq 'Distribution') {
                $blob.ReadSerializedString()
            }
        }
        if (@($tags).Count -ne 1 -or $tags -cne 'Standard') { throw '请发布 Standard 标准版。' }
    } finally {
        if ($pe) { $pe.Dispose() }
        $stream.Dispose()
    }
}

function Get-SetupCompiler {
    if ($Compiler) { return (Resolve-Path -LiteralPath $Compiler).Path }
    $found = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($found) { return $found.Source }
    $candidates = @(
        [Environment]::GetFolderPath('ProgramFilesX86')
        [Environment]::GetFolderPath('ProgramFiles')
        "$env:LOCALAPPDATA/Programs"
    )
    foreach ($folder in $candidates) {
        $path = "$folder/Inno Setup 6/ISCC.exe"
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
        throw '请安装 Inno Setup 6.3 或更新版本，或通过 -Compiler 指定 ISCC.exe。'
    }

    # Pin the portable compiler on clean GitHub-hosted runners.
    $directory = Join-Path $root '.deps/innosetup-6.7.3'
    $download = "$directory/compiler.exe"
    New-Item -ItemType Directory -Force $directory | Out-Null
    Invoke-WebRequest 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_3/innosetup-6.7.3.exe' -OutFile $download
    if ((Get-FileHash $download -Algorithm SHA256).Hash -ne '9c73c3bae7ed48d44112a0f48e66742c00090bdb5bef71d9d3c056c66e97b732') {
        throw 'Inno Setup 6.7.3 校验失败。'
    }
    $argsLine = '/PORTABLE=1 /CURRENTUSER /SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /DIR="' + $directory + '\tools"'
    $compilerInstall = Start-Process $download -ArgumentList $argsLine -PassThru -Wait
    if ($compilerInstall.ExitCode -ne 0) { throw "Inno Setup 解压失败，退出码 $($compilerInstall.ExitCode)" }
    return (Resolve-Path -LiteralPath "$directory/tools/ISCC.exe").Path
}

Assert-StandardBuild "$source/NotchBase.dll"
foreach ($file in 'NotchBase.exe','coreclr.dll') {
    $stream = [IO.File]::OpenRead("$source/$file")
    $pe = $null
    try {
        $pe = [Reflection.PortableExecutable.PEReader]::new($stream)
        if ($pe.PEHeaders.CoffHeader.Machine -ne [Reflection.PortableExecutable.Machine]::Amd64) {
            throw "请检查 $file 的架构。标准版面向 Windows x64。"
        }
    } finally {
        if ($pe) { $pe.Dispose() }
        $stream.Dispose()
    }
}
Write-Host 'PASS Windows x64 application host and runtime'
$config = Get-Content "$source/NotchBase.runtimeconfig.json" -Raw | ConvertFrom-Json
$deps = Get-Content "$source/NotchBase.deps.json" -Raw | ConvertFrom-Json -AsHashtable
if ($deps.runtimeTarget.name -notlike '*/win-x64') { throw '请使用 dotnet publish -r win-x64 --self-contained true。' }
$assets = Get-Content "$root/windows/NotchBase/obj/project.assets.json" -Raw | ConvertFrom-Json -AsHashtable
$payloadFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($file in 'NotchBase.exe','NotchBase.dll','NotchBase.Core.dll','NotchBase.SDK.dll','NotchBase.deps.json','NotchBase.runtimeconfig.json') {
    [void]$payloadFiles.Add($file)
}

# Include only the runtime packs referenced by this framework deployment, along with their original licenses.
$licenses = @{}
foreach ($framework in 'Microsoft.NETCore.App','Microsoft.WindowsDesktop.App') {
    $runtime = ($config.runtimeOptions.includedFrameworks | Where-Object name -eq $framework).version
    $package = "$framework.Runtime.win-x64"
    if ($runtime -notmatch '^\d+\.\d+\.\d+$' -or !$deps.libraries.Contains("runtimepack.$package/$runtime")) {
        throw "找不到 $package 的自包含发布记录。"
    }
    $pack = $assets.packageFolders.Keys | ForEach-Object { Join-Path $_ "$($package.ToLowerInvariant())/$runtime" } |
        Where-Object { Test-Path "$_/data/RuntimeList.xml" } | Select-Object -First 1
    if (!$pack) { throw "请在发布使用的 NuGet 缓存中保留 $package $runtime。" }
    $licenseFile = if ($framework -eq 'Microsoft.NETCore.App') { 'LICENSE.TXT' } else { 'LICENSE' }
    $licenses["$framework-LICENSE.txt"] = "$pack/$licenseFile"
    if ($framework -eq 'Microsoft.NETCore.App') {
        $licenses['Microsoft.NETCore.App-THIRD-PARTY-NOTICES.txt'] = "$pack/THIRD-PARTY-NOTICES.TXT"
    }
    [xml]$runtimeList = Get-Content -LiteralPath "$pack/data/RuntimeList.xml" -Raw
    foreach ($entry in $runtimeList.FileList.File) {
        $file = [IO.Path]::GetFileName($entry.Path)
        if ($entry.Type -eq 'Resources') { $file = "$($entry.Culture)/$file" }
        [void]$payloadFiles.Add($file)
    }
}

$stage = Join-Path $root ("build/windows/installer-" + [guid]::NewGuid().ToString('N'))
$payload = Join-Path $stage 'payload'
try {
    New-Item -ItemType Directory -Force "$payload/Licenses", "$payload/SharedCards" | Out-Null
    foreach ($file in Get-ChildItem -LiteralPath $source -Force -Recurse) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "请移除发布目录中的链接 $file。" }
        if ($file.PSIsContainer) { continue }
        $rel = [IO.Path]::GetRelativePath($source, $file.FullName).Replace('\','/')
        if (!$payloadFiles.Remove($rel)) { throw "标准版清单以外的文件 $rel。" }
        $dest = Join-Path $payload $rel
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
        [IO.File]::Copy($file.FullName, $dest)
    }
    if ($payloadFiles.Count) { throw "发布目录缺少 $($payloadFiles -join ', ')。" }
    $licenses['LICENSE'] = "$root/LICENSE"
    $licenses['NOTICE'] = "$root/NOTICE"
    foreach ($item in $licenses.GetEnumerator()) {
        Copy-Item -LiteralPath $item.Value -Destination "$payload/Licenses/$($item.Key)"
    }
    foreach ($name in 'WorldClock','Markdown','NotchBase') {
        $file = Get-Item -LiteralPath "$root/Examples/SharedCards/$name.notchmodule"
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '请使用标准版的示例原件。' }
        Copy-Item -LiteralPath $file.FullName -Destination "$payload/SharedCards/"
    }
    if ($ValidateOnly) { Write-Host "$base 发布清单、版本与许可检查通过"; return }
    if (!$IsWindows) { throw '安装包编译需要 Windows。' }
    $iscc = Get-SetupCompiler
    & $iscc '/Qp' "/DProductVersion=$version" "/DPayload=$payload" "/O$stage" "$PSScriptRoot/NotchBase.iss"
    if ($LASTEXITCODE -ne 0) { throw "安装包编译失败，退出码 $LASTEXITCODE。" }
    $sha = (Get-FileHash -LiteralPath "$stage/$base" -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$stage/$base.sha256", "$sha  $base`n", [Text.Encoding]::ASCII)
    $output = "$root/build/release"
    New-Item -ItemType Directory -Force $output | Out-Null
    Move-Item -LiteralPath "$stage/$base","$stage/$base.sha256" -Destination $output -Force
    Write-Host "$sha  $base"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
