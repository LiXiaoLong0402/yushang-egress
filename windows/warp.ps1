#Requires -Version 5.1
<#
.SYNOPSIS
    WARP 出口开关与链路自检。
.DESCRIPTION
    跨机器可移植：动态定位 warp-cli，动态探测 WSL 发行版与 Docker，
    不写死任何本机绝对路径，不包含个人凭据。
    check 子命令在 warp-cli 未安装时仍会输出其余四项诊断。
.PARAMETER Action
    on | off | status | check
.EXAMPLE
    .\warp.ps1 on
.EXAMPLE
    .\warp.ps1 check
#>
[CmdletBinding()]
param(
    [ValidateSet('on', 'off', 'status', 'check')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

function Get-YushangRequiredCli {
    $yushangCli = Get-YushangWarpCli
    if (-not $yushangCli) {
        Write-Host 'warp-cli.exe not found. run windows/bootstrap.ps1 first.' -ForegroundColor Yellow
    }
    return $yushangCli
}

switch ($Action) {
    'on' {
        $yushangCli = Get-YushangRequiredCli
        if (-not $yushangCli) { exit 1 }
        Write-Host '[yushang-egress] connecting WARP ...' -ForegroundColor Cyan
        & $yushangCli connect | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Host ('connect failed, exit={0}' -f $LASTEXITCODE) -ForegroundColor Red }
        Start-Sleep -Seconds 4
        & $yushangCli status
        $yushangGeo = Get-YushangEgress
        if ($yushangGeo) {
            Write-Host ('egress: {0}  {1}, {2}  ({3})' -f $yushangGeo.ip, $yushangGeo.city, $yushangGeo.country, $yushangGeo.org)
        } else {
            Write-Host 'egress: unreachable (or curl.exe missing)' -ForegroundColor Yellow
        }
    }
    'off' {
        $yushangCli = Get-YushangRequiredCli
        if (-not $yushangCli) { exit 1 }
        Write-Host '[yushang-egress] disconnecting WARP ...' -ForegroundColor Cyan
        & $yushangCli disconnect | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Host ('disconnect failed, exit={0}' -f $LASTEXITCODE) -ForegroundColor Red }
        Start-Sleep -Seconds 2
        & $yushangCli status
    }
    'status' {
        $yushangCli = Get-YushangRequiredCli
        if (-not $yushangCli) { exit 1 }
        & $yushangCli status
        $yushangGeo = Get-YushangEgress
        if ($yushangGeo) {
            Write-Host ('egress: {0}  {1}, {2}' -f $yushangGeo.ip, $yushangGeo.city, $yushangGeo.country)
        }
    }
    'check' {
        # 1/5：warp-cli 缺失不影响后续四段
        Write-Host '=== 1/5 WARP status ===' -ForegroundColor Cyan
        $yushangCli = Get-YushangWarpCli
        if ($yushangCli) {
            & $yushangCli status
        } else {
            Write-Host 'warp-cli.exe not found - run windows/bootstrap.ps1' -ForegroundColor Yellow
        }

        Write-Host "`n=== 2/5 host egress ===" -ForegroundColor Cyan
        if (-not (Test-YushangCommand 'curl.exe')) {
            Write-Host 'curl.exe not installed - cannot probe egress' -ForegroundColor Yellow
        } else {
            $yushangGeo = Get-YushangEgress
            if ($yushangGeo) {
                Write-Host ('ip={0} country={1} org={2}' -f $yushangGeo.ip, $yushangGeo.country, $yushangGeo.org)
            } else {
                Write-Host 'network unreachable' -ForegroundColor Yellow
            }
        }

        Write-Host "`n=== 3/5 WSL egress ===" -ForegroundColor Cyan
        if (-not (Test-YushangCommand 'wsl.exe')) {
            Write-Host 'wsl.exe not installed, skipped'
        } else {
            $yushangDists = Get-YushangWslDists
            if ($yushangDists.Count -eq 0) {
                Write-Host 'no WSL distribution, skipped'
            } else {
                foreach ($yushangDist in $yushangDists) {
                    $yushangIp = & wsl.exe -d $yushangDist -- curl -s --max-time 15 https://api.ipify.org 2>$null
                    if ($LASTEXITCODE -eq 0 -and $yushangIp) {
                        Write-Host ('{0}: {1}' -f $yushangDist, $yushangIp)
                    } else {
                        Write-Host ('{0}: unreachable' -f $yushangDist)
                    }
                }
            }
        }

        Write-Host "`n=== 4/5 docker egress ===" -ForegroundColor Cyan
        if (-not (Test-YushangCommand 'docker')) {
            Write-Host 'docker not installed, skipped'
        } else {
            & docker info *> $null
            if ($LASTEXITCODE -ne 0) {
                Write-Host 'docker daemon not running, skipped'
            } else {
                $yushangDIp = & docker run --rm alpine:latest wget -qO- --timeout=15 https://api.ipify.org 2>$null
                if ($yushangDIp) {
                    Write-Host ('container: {0}' -f $yushangDIp)
                } else {
                    Write-Host 'container: unreachable'
                }
            }
        }

        Write-Host "`n=== 5/5 hosts pollution ===" -ForegroundColor Cyan
        $yushangCount = Get-YushangHostsHijackCount
        if ($yushangCount -lt 0) {
            Write-Host 'hosts file not found'
        } elseif ($yushangCount -eq 0) {
            Write-Host 'clean'
        } else {
            Write-Host ('{0} hijack entries detected (127.0.0.1 / ::1 / 0.0.0.0), run windows/fix-hosts.ps1 -Apply' -f $yushangCount) -ForegroundColor Yellow
        }
    }
}
