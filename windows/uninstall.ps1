#Requires -Version 5.1
<#
.SYNOPSIS
    卸载 yushang-egress 在本机留下的产物。
.DESCRIPTION
    默认 dry-run，只列出将要删除的内容；加 -Apply 才执行。
    设计上不碰系统级组件：WARP 应用本身、.wslconfig 只提示，不自动修改。
    hosts 备份默认保留（它是安全网），只有显式 -PurgeBackups 才清。
.PARAMETER Apply
    实际执行删除。不加则只预览。
.PARAMETER FolderName
    开始菜单文件夹名，需与安装时一致，默认 "WARP 出口"。
.PARAMETER PurgeBackups
    同时删除 hosts 备份目录 %USERPROFILE%\yushang-egress-backup。
.EXAMPLE
    .\uninstall.ps1
.EXAMPLE
    .\uninstall.ps1 -Apply
.EXAMPLE
    .\uninstall.ps1 -Apply -PurgeBackups
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [switch]$Apply,
    [string]$FolderName = 'WARP 出口',
    [switch]$PurgeBackups
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$yushangStartDir = Join-Path $env:APPDATA ("Microsoft\Windows\Start Menu\Programs\$FolderName")
$yushangBinRoot = Join-Path $env:LOCALAPPDATA 'yushang-egress'
$yushangBackupDir = Join-Path $env:USERPROFILE 'yushang-egress-backup'
$yushangWslConfig = Join-Path $env:USERPROFILE '.wslconfig'
$yushangDockerConfig = Join-Path $env:USERPROFILE '.docker\config.json'

Write-Host '=== yushang-egress uninstall ===' -ForegroundColor Cyan
if (-not $Apply) {
    Write-Host 'dry-run: nothing will be changed. add -Apply to execute.' -ForegroundColor Yellow
}

# ---------- 1. 开始菜单入口 ----------
Write-Host "`n[1/4] start menu entries" -ForegroundColor Cyan
if (Test-Path -LiteralPath $yushangStartDir) {
    $yushangFiles = @(Get-ChildItem -LiteralPath $yushangStartDir -File -ErrorAction SilentlyContinue)
    Write-Host ('  {0}  ({1} file(s))' -f $yushangStartDir, $yushangFiles.Count)
    foreach ($yushangFile in $yushangFiles) { Write-Host ('    - ' + $yushangFile.Name) }
    if ($Apply -and $PSCmdlet.ShouldProcess($yushangStartDir, 'remove start menu folder')) {
        Remove-Item -LiteralPath $yushangStartDir -Recurse -Force
        Write-Host '  removed' -ForegroundColor Green
    }
} else {
    Write-Host '  not found, skipped'
}

# ---------- 2. 包装器目录 ----------
Write-Host "`n[2/4] wrapper scripts" -ForegroundColor Cyan
if (Test-Path -LiteralPath $yushangBinRoot) {
    $yushangBins = @(Get-ChildItem -LiteralPath $yushangBinRoot -File -Recurse -ErrorAction SilentlyContinue)
    Write-Host ('  {0}  ({1} file(s))' -f $yushangBinRoot, $yushangBins.Count)
    foreach ($yushangBin in $yushangBins) { Write-Host ('    - ' + $yushangBin.Name) }
    if ($Apply -and $PSCmdlet.ShouldProcess($yushangBinRoot, 'remove wrapper directory')) {
        Remove-Item -LiteralPath $yushangBinRoot -Recurse -Force
        Write-Host '  removed' -ForegroundColor Green
    }
} else {
    Write-Host '  not found, skipped'
}

# ---------- 3. Docker 代理 ----------
Write-Host "`n[3/4] docker proxy" -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $yushangDockerConfig)) {
    Write-Host '  config.json not found, skipped'
} else {
    $yushangRaw = Get-Content -LiteralPath $yushangDockerConfig -Raw
    $yushangObj = $null
    try {
        if ($yushangRaw -and $yushangRaw.Trim()) { $yushangObj = $yushangRaw | ConvertFrom-Json }
    } catch {
        $yushangObj = $null
    }

    if (-not $yushangObj -or -not $yushangObj.PSObject.Properties['proxies']) {
        Write-Host '  no proxies section, skipped'
    } else {
        $yushangProxies = ConvertTo-YushangOrderedDict -InputObject $yushangObj.proxies
        if (-not $yushangProxies.Contains('default')) {
            Write-Host '  no default proxy entry, skipped'
        } else {
            Write-Host ('  remove proxies.default from {0}' -f $yushangDockerConfig)
            if ($Apply -and $PSCmdlet.ShouldProcess($yushangDockerConfig, 'remove proxies.default')) {
                $yushangProxies.Remove('default')
                $yushangNew = ConvertTo-YushangOrderedDict -InputObject $yushangObj
                if ($yushangProxies.Count -eq 0) {
                    $yushangNew.Remove('proxies')
                } else {
                    $yushangNew['proxies'] = $yushangProxies
                }
                $yushangStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                Copy-Item -LiteralPath $yushangDockerConfig -Destination ($yushangDockerConfig + '.bak.' + $yushangStamp) -Force
                Write-YushangTextAtomic -Path $yushangDockerConfig -Content ($yushangNew | ConvertTo-Json -Depth 8)
                Write-Host '  written (restart Docker Desktop to apply)' -ForegroundColor Green
            }
        }
    }
}

# ---------- 4. hosts 备份 ----------
Write-Host "`n[4/4] hosts backups" -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $yushangBackupDir)) {
    Write-Host '  not found, skipped'
} elseif (-not $PurgeBackups) {
    Write-Host ('  kept by default: {0}' -f $yushangBackupDir)
    Write-Host '  add -PurgeBackups to delete as well'
} else {
    $yushangBackups = @(Get-ChildItem -LiteralPath $yushangBackupDir -File -ErrorAction SilentlyContinue)
    Write-Host ('  {0}  ({1} file(s))' -f $yushangBackupDir, $yushangBackups.Count)
    if ($Apply -and $PSCmdlet.ShouldProcess($yushangBackupDir, 'remove hosts backups')) {
        Remove-Item -LiteralPath $yushangBackupDir -Recurse -Force
        Write-Host '  removed' -ForegroundColor Green
    }
}

# ---------- 人工处理项 ----------
Write-Host "`n[manual] left untouched by design:" -ForegroundColor Cyan
if (Test-Path -LiteralPath $yushangWslConfig) {
    Write-Host ('  {0}  (delete manually if no longer needed)' -f $yushangWslConfig)
}
Write-Host '  WARP app    : winget uninstall --id Cloudflare.Warp'
Write-Host '  hosts file  : not modified by uninstall'

Write-Host ''
if ($Apply) {
    Write-Host '=== done. verify with: windows\warp.ps1 check ===' -ForegroundColor Green
} else {
    Write-Host 'dry-run complete. re-run with -Apply to execute.' -ForegroundColor Yellow
}
