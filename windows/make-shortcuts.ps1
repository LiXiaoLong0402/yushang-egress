#Requires -Version 5.1
<#
.SYNOPSIS
    在当前用户开始菜单中生成 WARP 开启/关闭/自检三个入口。
.DESCRIPTION
    生成 .lnk 指向 %LOCALAPPDATA%\yushang-egress\bin 下的 .cmd 包装器。

    关键约束：IShellLink 的 TargetPath / Arguments / WorkingDirectory 走 ANSI 通道，
    在非中文代码页（如 CI runner 的 1252）下无法表示中文路径，会导致 Save 失败。
    因此：
      - .cmd 统一放在纯 ASCII 的 BinDir，文件名全 ASCII
      - .lnk 仍放在开始菜单，文件名可用中文（该参数走 Unicode）
      - 若当前代码页无法表示 FolderName，自动降级为 'Yushang Egress'

    已存在的同名入口会先备份为 .bak.<时间戳> 再覆盖。
.PARAMETER FolderName
    开始菜单中的文件夹名，默认 "WARP 出口"。
.PARAMETER BinDir
    .cmd 包装器目录，默认 %LOCALAPPDATA%\yushang-egress\bin。
.EXAMPLE
    .\make-shortcuts.ps1
.EXAMPLE
    .\make-shortcuts.ps1 -FolderName 'Yushang Egress' -BinDir 'C:\temp\bin'
#>
[CmdletBinding()]
param(
    [string]$FolderName = 'WARP 出口',
    [string]$BinDir
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$yushangScriptDir = $PSScriptRoot
$yushangWarpPs1 = Join-Path $yushangScriptDir 'warp.ps1'
if (-not (Test-Path -LiteralPath $yushangWarpPs1)) {
    throw "warp.ps1 not found next to this script: $yushangWarpPs1"
}

if (-not $BinDir) {
    $BinDir = Join-Path $env:LOCALAPPDATA 'yushang-egress\bin'
}

# 代码页可表示性检测：ANSI 通道承载不了中文时降级，避免 IShellLink 保存失败
$yushangAcp = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage
$yushangAnsi = [System.Text.Encoding]::GetEncoding($yushangAcp)
if ($yushangAnsi.GetString($yushangAnsi.GetBytes($FolderName)) -ne $FolderName) {
    Write-Host ("folder name '{0}' is not representable in ANSI code page {1}; falling back to 'Yushang Egress'" -f $FolderName, $yushangAcp) -ForegroundColor Yellow
    $FolderName = 'Yushang Egress'
}

$yushangTargetDir = Join-Path $env:APPDATA ("Microsoft\Windows\Start Menu\Programs\$FolderName")
New-Item -ItemType Directory -Path $yushangTargetDir -Force | Out-Null
New-Item -ItemType Directory -Path $BinDir -Force | Out-Null

$yushangStamp = Get-Date -Format 'yyyyMMdd-HHmmss'

$yushangItems = @(
    @{ Name = 'WARP 开启'; Action = 'on'    }
    @{ Name = 'WARP 关闭'; Action = 'off'   }
    @{ Name = 'WARP 自检'; Action = 'check' }
)

$yushangWsh = New-Object -ComObject WScript.Shell

foreach ($yushangItem in $yushangItems) {
    $yushangLnkPath = Join-Path $yushangTargetDir ($yushangItem.Name + '.lnk')
    # 包装器文件名保持 ASCII，保证 TargetPath 可被 ANSI 通道表示
    $yushangCmdPath = Join-Path $BinDir ('yushang-warp-' + $yushangItem.Action + '.cmd')

    foreach ($yushangExisting in @($yushangCmdPath, $yushangLnkPath)) {
        if (Test-Path -LiteralPath $yushangExisting) {
            Copy-Item -LiteralPath $yushangExisting -Destination ($yushangExisting + '.bak.' + $yushangStamp) -Force
        }
    }

    $yushangCmdBody = @"
@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "$yushangWarpPs1" $($yushangItem.Action)
echo.
pause
"@
    [System.IO.File]::WriteAllText($yushangCmdPath, $yushangCmdBody, $yushangAnsi)

    $yushangShortcut = $yushangWsh.CreateShortcut($yushangLnkPath)
    $yushangShortcut.TargetPath = $yushangCmdPath
    $yushangShortcut.WorkingDirectory = $BinDir
    $yushangShortcut.Description = 'yushang-egress ' + $yushangItem.Action
    $yushangShortcut.Save()

    Write-Host ('created: {0}  ->  {1}' -f $yushangLnkPath, $yushangCmdPath)
}

Write-Host ''
Write-Host ('start menu folder: {0}' -f $yushangTargetDir) -ForegroundColor Green
Write-Host ('wrapper scripts : {0}' -f $BinDir)
Write-Host 'Windows 11 blocks programmatic pinning; pin manually once:'
Write-Host '  Start > All apps > (folder) > right click each entry > Pin to Start'
