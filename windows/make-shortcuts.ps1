#Requires -Version 5.1
<#
.SYNOPSIS
    在当前用户开始菜单中生成 WARP 开启/关闭/自检三个入口。
.DESCRIPTION
    生成 .cmd 包装器（调用同目录的 warp.ps1）与对应 .lnk。
    路径全部在运行时解析，换机器后重新运行即可。
    已存在的同名入口会先备份为 .bak.<时间戳> 再覆盖。
    Windows 11 22H2+ 已禁用程序化「固定到开始」，脚本会提示手动固定一次。
.PARAMETER FolderName
    开始菜单中的文件夹名，默认 "WARP 出口"。
.EXAMPLE
    .\make-shortcuts.ps1
#>
[CmdletBinding()]
param(
    [string]$FolderName = 'WARP 出口'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$yushangScriptDir = $PSScriptRoot
$yushangWarpPs1 = Join-Path $yushangScriptDir 'warp.ps1'
if (-not (Test-Path -LiteralPath $yushangWarpPs1)) {
    throw "warp.ps1 not found next to this script: $yushangWarpPs1"
}

$yushangTargetDir = Join-Path $env:APPDATA ("Microsoft\Windows\Start Menu\Programs\$FolderName")
New-Item -ItemType Directory -Path $yushangTargetDir -Force | Out-Null

$yushangAnsi = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
$yushangStamp = Get-Date -Format 'yyyyMMdd-HHmmss'

$yushangItems = @(
    @{ Name = 'WARP 开启'; Action = 'on'    },
    @{ Name = 'WARP 关闭'; Action = 'off'   },
    @{ Name = 'WARP 自检'; Action = 'check' }
)

$yushangWsh = New-Object -ComObject WScript.Shell

foreach ($yushangItem in $yushangItems) {
    $yushangBaseName = $yushangItem.Name
    $yushangCmdPath = Join-Path $yushangTargetDir ($yushangBaseName + '.cmd')
    $yushangLnkPath = Join-Path $yushangTargetDir ($yushangBaseName + '.lnk')

    foreach ($yushangExisting in @($yushangCmdPath, $yushangLnkPath)) {
        if (Test-Path -LiteralPath $yushangExisting) {
            Copy-Item -LiteralPath $yushangExisting -Destination ($yushangExisting + '.bak.' + $yushangStamp) -Force
        }
    }

    $yushangCmdBody = @"
@echo off
chcp 936 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "$yushangWarpPs1" $($yushangItem.Action)
echo.
pause
"@
    [System.IO.File]::WriteAllText($yushangCmdPath, $yushangCmdBody, $yushangAnsi)

    $yushangShortcut = $yushangWsh.CreateShortcut($yushangLnkPath)
    $yushangShortcut.TargetPath = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $yushangShortcut.Arguments = '/c ""{0}""' -f $yushangCmdPath
    $yushangShortcut.WorkingDirectory = $yushangTargetDir
    $yushangShortcut.Description = 'yushang-egress ' + $yushangItem.Action
    $yushangShortcut.Save()

    Write-Host ('created: {0}' -f $yushangLnkPath)
}

Write-Host ''
Write-Host ('start menu folder: {0}' -f $yushangTargetDir) -ForegroundColor Green
Write-Host 'Windows 11 blocks programmatic pinning; pin manually once:'
Write-Host '  Start > All apps > (folder) > right click each entry > Pin to Start'
