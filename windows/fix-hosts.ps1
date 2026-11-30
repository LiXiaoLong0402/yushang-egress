#Requires -Version 5.1
<#
.SYNOPSIS
    清理 hosts 中的本地劫持条目（Steam++ / Watt Toolkit / 广告屏蔽工具等）。
.DESCRIPTION
    默认只做预览（dry-run）。加 -Apply 才实际修改，修改前自动备份。
    判定逻辑与 warp.ps1 check 共用 lib.ps1 中的 Test-YushangHostsHijackLine，
    两侧结论保证一致：127.0.0.1 / ::1 / 0.0.0.0 三种写法均覆盖，localhost 白名单不删。
    支持 PowerShell 通用 -WhatIf / -Confirm。
.PARAMETER Apply
    实际写入。不加则只打印将要删除的行。
.EXAMPLE
    .\fix-hosts.ps1
.EXAMPLE
    .\fix-hosts.ps1 -Apply
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$yushangBackupDir = Join-Path $env:USERPROFILE 'yushang-egress-backup'

if (-not (Test-Path -LiteralPath $script:YushangHostsPath)) {
    throw "hosts not found: $($script:YushangHostsPath)"
}

$yushangSource = Get-YushangHostsContent
$yushangLines = $yushangSource.Lines
$yushangEncoding = $yushangSource.Encoding
$yushangKeep = New-Object System.Collections.Generic.List[string]
$yushangDrop = New-Object System.Collections.Generic.List[string]

foreach ($yushangLine in $yushangLines) {
    if (Test-YushangHostsHijackLine -Line $yushangLine) {
        $yushangDrop.Add($yushangLine)
    } else {
        $yushangKeep.Add($yushangLine)
    }
}

Write-Host ('hosts: {0}' -f $script:YushangHostsPath)
Write-Host ('total lines: {0}   to remove: {1}' -f $yushangLines.Count, $yushangDrop.Count)

if ($yushangDrop.Count -eq 0) {
    Write-Host 'clean, nothing to do' -ForegroundColor Green
    return
}

Write-Host "`n--- entries that will be removed ---"
foreach ($yushangD in $yushangDrop) { Write-Host ('  ' + $yushangD.Trim()) }

if (-not $Apply) {
    Write-Host "`ndry-run only. re-run with -Apply to write changes." -ForegroundColor Yellow
    return
}

if (-not (Test-YushangAdmin)) {
    throw 'administrator privileges required. run this script from an elevated PowerShell.'
}

if (-not $PSCmdlet.ShouldProcess($script:YushangHostsPath, 'rewrite hosts')) {
    Write-Host 'cancelled'
    return
}

New-Item -ItemType Directory -Path $yushangBackupDir -Force | Out-Null
$yushangStamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$yushangBackup = Join-Path $yushangBackupDir ("hosts.$yushangStamp.bak")
Copy-Item -LiteralPath $script:YushangHostsPath -Destination $yushangBackup -Force

# 全部行都可删时，保留最小骨架，避免写出只有一个空行的 hosts
if ($yushangKeep.Count -eq 0) {
    $yushangKeep.Add('# hosts rewritten by yushang-egress')
    $yushangKeep.Add('127.0.0.1 localhost')
}

$yushangContent = ($yushangKeep -join [Environment]::NewLine) + [Environment]::NewLine
Write-YushangTextAtomic -Path $script:YushangHostsPath -Content $yushangContent -Encoding $yushangEncoding

Clear-DnsClientCache
Write-Host ''
Write-Host ('removed {0} line(s), backup: {1}' -f $yushangDrop.Count, $yushangBackup) -ForegroundColor Green
