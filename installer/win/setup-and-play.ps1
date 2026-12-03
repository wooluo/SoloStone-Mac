# SoloStone on Windows: one-command build and install from your own Hearthstone client.
# Run by double-clicking setup-and-play.bat, or from PowerShell:
#   powershell -ExecutionPolicy Bypass -File .\installer\win\setup-and-play.ps1
param(
    [string]$HearthstoneDir = '',
    [switch]$NoSetup,
    [switch]$NoLaunchInstaller
)

$ErrorActionPreference = 'Stop'

# Resolve paths: works both from an extracted release archive (solostone-win-release/)
# and from a repository checkout root.
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (Test-Path -LiteralPath (Join-Path $scriptDir 'source\plugin\OfflineProbe.csproj')) {
    $releaseRoot = $scriptDir
    $repo = Join-Path $scriptDir 'source'
    $staged = Join-Path $scriptDir 'staged'
} else {
    $repo = Split-Path -Parent (Split-Path -Parent $scriptDir)
    $releaseRoot = Split-Path -Parent $repo
    $candidateStaged = Join-Path $releaseRoot 'staged'
    $staged = if (Test-Path -LiteralPath (Join-Path $candidateStaged 'release.json')) { $candidateStaged } else { '' }
}

Set-Location -LiteralPath $repo

Write-Host ''
Write-Host '=== SoloStone Windows 一键编译安装 ===' -ForegroundColor Cyan
Write-Host ''

# ---- 1. Check .NET SDK matching global.json
$dotnetCmd = Get-Command dotnet -ErrorAction SilentlyContinue
if (-not $dotnetCmd) {
    Write-Host 'ERROR: 未找到 .NET SDK。请先安装 global.json 指定的 .NET 10 SDK (https://dotnet.microsoft.com)。' -ForegroundColor Red
    exit 1
}
$dotnet = $dotnetCmd.Source
& $dotnet --version *> $null
if ($LASTEXITCODE -ne 0) {
    $globalJson = Get-Content -LiteralPath (Join-Path $repo 'global.json') -Raw | ConvertFrom-Json
    $wantedSdk = $globalJson.sdk.version
    Write-Host "ERROR: 当前 .NET SDK 版本与 global.json 不匹配，请安装 .NET SDK $wantedSdk (https://dotnet.microsoft.com)。" -ForegroundColor Red
    exit 1
}

# ---- 2. Locate Hearthstone installation
function Find-Hearthstone {
    if ($HearthstoneDir -and (Test-Path -LiteralPath (Join-Path $HearthstoneDir 'Hearthstone.exe'))) {
        return $HearthstoneDir
    }
    $regPaths = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Hearthstone',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Hearthstone',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Hearthstone'
    )
    foreach ($rp in $regPaths) {
        if (Test-Path -LiteralPath $rp) {
            $loc = (Get-ItemProperty -LiteralPath $rp -ErrorAction SilentlyContinue).InstallLocation
            if ($loc -and (Test-Path -LiteralPath (Join-Path $loc 'Hearthstone.exe'))) {
                return $loc
            }
        }
    }
    $common = @(
        'C:\Program Files (x86)\Hearthstone',
        'C:\Program Files\Hearthstone',
        'D:\Games\Hearthstone',
        'D:\Hearthstone',
        'E:\Games\Hearthstone'
    )
    foreach ($dir in $common) {
        if (Test-Path -LiteralPath (Join-Path $dir 'Hearthstone.exe')) {
            return $dir
        }
    }
    return ''
}

$hs = Find-Hearthstone
while (-not $hs -or -not (Test-Path -LiteralPath (Join-Path $hs 'Hearthstone.exe'))) {
    Write-Host '未自动找到炉石传说安装目录。' -ForegroundColor Yellow
    $hs = Read-Host '请输入你的炉石传说目录（包含 Hearthstone.exe，例如 C:\Program Files (x86)\Hearthstone）'
    $hs = $hs.Trim().Trim('"')
}
$hs = [IO.Path]::GetFullPath($hs).TrimEnd('\')
Write-Host "[1/5] 已找到炉石目录: $hs"

# ---- 3. Copy reference DLLs from player's own Hearthstone + loader
$managed = Join-Path $hs 'Hearthstone_Data\Managed'
$requiredGameDlls = @(
    'Assembly-CSharp.dll',
    'blizzard.bgsclient.dll',
    'blizzard.bgssdk.dll',
    'Blizzard.T5.Core.dll',
    'Blizzard.T5.JobQueue.dll',
    'Blizzard.T5.MiniJSON.dll',
    'Blizzard.T5.ServiceLocator.dll',
    'UnityEngine.dll',
    'UnityEngine.CoreModule.dll',
    'UnityEngine.IMGUIModule.dll',
    'UnityEngine.InputLegacyModule.dll',
    'UnityEngine.PhysicsModule.dll',
    'UnityEngine.ScreenCaptureModule.dll'
)

$refRoot = Join-Path $repo 'references'
$refGame = Join-Path $refRoot 'game'
$refBep = Join-Path $refRoot 'bepinex'
New-Item -ItemType Directory -Path $refGame, $refBep -Force | Out-Null

Write-Host '[2/5] 正在从本机炉石客户端提取参考 DLL...'
foreach ($dll in $requiredGameDlls) {
    $src = Join-Path $managed $dll
    if (-not (Test-Path -LiteralPath $src)) {
        Write-Host "ERROR: 缺少文件 $src，请确认炉石传说已通过 Battle.net 完整安装。" -ForegroundColor Red
        exit 1
    }
    Copy-Item -LiteralPath $src -Destination (Join-Path $refGame $dll) -Force
}

$loaderDir = ''
if ($staged -and (Test-Path -LiteralPath (Join-Path $staged 'loader\BepInEx\core\BepInEx.dll'))) {
    $loaderDir = Join-Path $staged 'loader'
} else {
    $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue
    if (-not $pyCmd) { $pyCmd = Get-Command python -ErrorAction SilentlyContinue }
    if (-not $pyCmd) {
        Write-Host 'ERROR: 未找到预置加载器且缺少 Python 3，无法拉取 BepInEx/Doorstop。请使用官方 Release 压缩包或安装 Python 3。' -ForegroundColor Red
        exit 1
    }
    $loaderDir = Join-Path $env:TEMP 'solostone-win-loader'
    & $pyCmd.Source (Join-Path $repo 'installer\loader_inputs.py') fetch --out $loaderDir
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

foreach ($dll in @('BepInEx.dll', '0Harmony.dll')) {
    Copy-Item -LiteralPath (Join-Path $loaderDir "BepInEx\core\$dll") -Destination (Join-Path $refBep $dll) -Force
}

# ---- 4. Build SoloStone plugin (Release, no test hooks)
Write-Host '[3/5] 正在编译 SoloStone 插件与规则引擎（首次编译会拉取 NuGet 依赖，请稍候）...'
$pluginArtifacts = Join-Path $env:TEMP 'solostone-win-plugin-build'
if (Test-Path -LiteralPath $pluginArtifacts) { Remove-Item -LiteralPath $pluginArtifacts -Recurse -Force }
& $dotnet build (Join-Path $repo 'plugin\OfflineProbe.csproj') `
    -c Debug `
    -p:EngineSource=true `
    -p:Installer=true `
    -p:NuGetAudit=false `
    -p:Deterministic=true `
    -p:DebugType=none `
    -p:DebugSymbols=false `
    "-p:GameReferences=$refGame" `
    "-p:BepInExReferences=$refBep" `
    --artifacts-path $pluginArtifacts
if ($LASTEXITCODE -ne 0) {
    Write-Host 'ERROR: 插件编译失败。请检查 .NET SDK 与炉石客户端版本。' -ForegroundColor Red
    exit 1
}

$builtPlugin = @(Get-ChildItem -LiteralPath (Join-Path $pluginArtifacts 'bin\OfflineProbe') -Filter 'SoloStone.Plugin.dll' -Recurse)
if ($builtPlugin.Count -ne 1) {
    Write-Host 'ERROR: 未找到编译产物 SoloStone.Plugin.dll。' -ForegroundColor Red
    exit 1
}
$pluginFile = $builtPlugin[0].FullName
$engineFile = Join-Path (Split-Path -Parent $pluginFile) 'SabberStoneCore.dll'

# ---- 5. Check Battle.net
Write-Host '[4/5] 正在检查 Battle.net 状态...'
if (Get-Process -Name 'Battle.net' -ErrorAction SilentlyContinue) {
    Write-Host '  ⚠ 检测到 Battle.net 正在运行。请先完全退出 Battle.net（右键托盘图标 -> 退出），再按回车继续。' -ForegroundColor Yellow
    Read-Host | Out-Null
}

# ---- 6. Build installer / app bundle via installer/build.ps1
Write-Host '[5/5] 正在打包 SoloStone Windows 安装程序...'
$outDir = Join-Path $releaseRoot 'out'
$buildArgs = @(
    '-ExecutionPolicy', 'Bypass',
    '-File', (Join-Path $repo 'installer\build.ps1'),
    '-Dotnet', $dotnet,
    '-ClientReference', $hs,
    '-OutDir', $outDir
)

if ($staged) {
    $stagedPluginDir = Join-Path $staged 'plugin'
    New-Item -ItemType Directory -Path $stagedPluginDir -Force | Out-Null
    Copy-Item -LiteralPath $pluginFile -Destination (Join-Path $stagedPluginDir 'SoloStone.Plugin.dll') -Force
    Copy-Item -LiteralPath $engineFile -Destination (Join-Path $stagedPluginDir 'SabberStoneCore.dll') -Force
    $releaseMeta = Get-Content -LiteralPath (Join-Path $staged 'release.json') -Raw | ConvertFrom-Json
    $version = $releaseMeta.version
    $buildArgs += @('-Staged', $staged, '-Version', $version)
} else {
    $manifest = Get-Content -LiteralPath (Join-Path $repo 'release-manifest.json') -Raw | ConvertFrom-Json
    $version = $manifest.latest.version
    $buildArgs += @('-LoaderRoot', $loaderDir, '-References', $refRoot, '-Version', $version)
}

if ($NoSetup) { $buildArgs += '-NoSetup' }

& powershell.exe @buildArgs
if ($LASTEXITCODE -ne 0) {
    Write-Host 'ERROR: 安装包构建失败。' -ForegroundColor Red
    exit 1
}

$setupExe = Join-Path $outDir "SoloStone-Setup-$version.exe"
Write-Host ''
Write-Host '=== ✅ SoloStone Windows 构建完成！ ===' -ForegroundColor Green
if (Test-Path -LiteralPath $setupExe) {
    Write-Host "安装程序已生成: $setupExe"
    if (-not $NoLaunchInstaller) {
        $ans = Read-Host '是否立即运行安装程序？[Y/n]'
        if (-not $ans -or $ans -match '^[Yy]') {
            Start-Process -FilePath $setupExe
        }
    }
} else {
    Write-Host "便携程序目录已生成: $(Join-Path $outDir 'app')"
    Write-Host "可运行: $(Join-Path $outDir 'app\SoloStone.exe')"
}
