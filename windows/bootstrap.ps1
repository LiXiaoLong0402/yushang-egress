#Requires -Version 5.1
<#
.SYNOPSIS
    Windows 端一键初始化：WARP + WSL + 可选 Docker 代理 + hosts 清理 + 开始菜单入口。
.DESCRIPTION
    所有路径在运行时解析，不写死用户名、盘符或代理凭据。
    每一步都可单独跳过；.wslconfig 与 Docker config.json 默认不覆盖，
    加 -Force 才覆盖且会先备份。hosts 与快捷方式为可重复执行的幂等操作。
.PARAMETER SkipWarp
    跳过 WARP 安装/注册/连接。
.PARAMETER SkipWsl
    跳过 .wslconfig 写入。
.PARAMETER SkipHosts
    跳过 hosts 清理。
.PARAMETER SkipShortcuts
    跳过开始菜单入口生成。
.PARAMETER EnableDockerProxy
    为 Docker 写入代理（仅在已运行本地代理客户端、需要容器走该代理时使用）。
.PARAMETER ProxyPort
    本地代理端口，默认 7890。
.PARAMETER Force
    允许覆盖已存在的 .wslconfig / Docker config.json（覆盖前自动备份）。
.EXAMPLE
    .\bootstrap.ps1
.EXAMPLE
    .\bootstrap.ps1 -EnableDockerProxy -ProxyPort 7897
#>
[CmdletBinding()]
param(
    [switch]$SkipWarp,
    [switch]$SkipWsl,
    [switch]$SkipHosts,
    [switch]$SkipShortcuts,
    [switch]$EnableDockerProxy,
    [ValidateRange(1, 65535)][int]$ProxyPort = 7890,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

function Invoke-YushangChildScript {
    param(
        [Parameter(Mandatory)][string]$ScriptPath,
        [string[]]$Arguments = @()
    )
    if (-not (Test-Path -LiteralPath $ScriptPath)) { throw "child script missing: $ScriptPath" }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ScriptPath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw ("child script failed: {0} (exit {1})" -f (Split-Path -Leaf $ScriptPath), $LASTEXITCODE)
    }
}

Write-Host '=== yushang-egress bootstrap (windows) ===' -ForegroundColor Cyan
Write-Host ('admin: {0}' -f (Test-YushangAdmin))

# ---------- 1. WARP ----------
if (-not $SkipWarp) {
    Write-Host "`n[1/5] Cloudflare WARP" -ForegroundColor Cyan
    $yushangCli = Get-YushangWarpCli
    if ($yushangCli) {
        Write-Host ('already installed: {0}' -f $yushangCli)
    } elseif (-not (Test-YushangCommand 'winget')) {
        Write-Host 'winget not found, install WARP manually from https://1.1.1.1/' -ForegroundColor Yellow
    } else {
        Write-Host 'installing via winget ...'
        & winget install --id Cloudflare.Warp --accept-package-agreements --accept-source-agreements --silent
        if ($LASTEXITCODE -ne 0) {
            Write-Host ('winget exit={0}, verify manually whether WARP is installed' -f $LASTEXITCODE) -ForegroundColor Yellow
        }
        $yushangCli = Get-YushangWarpCli
    }

    if ($yushangCli) {
        & $yushangCli registration new 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Host ('registration new exit={0}, device may already be registered' -f $LASTEXITCODE) -ForegroundColor Yellow
        }
        & $yushangCli connect | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Host ('connect exit={0}' -f $LASTEXITCODE) -ForegroundColor Yellow }
        Start-Sleep -Seconds 5
        & $yushangCli status
    }
}

# ---------- 2. WSL ----------
if (-not $SkipWsl) {
    Write-Host "`n[2/5] .wslconfig" -ForegroundColor Cyan
    $yushangTemplate = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\wslconfig.template'
    $yushangTarget = Join-Path $env:USERPROFILE '.wslconfig'

    if (-not (Test-Path -LiteralPath $yushangTemplate)) {
        Write-Host ('template missing: {0}' -f $yushangTemplate) -ForegroundColor Yellow
    } elseif ((Test-Path -LiteralPath $yushangTarget) -and -not $Force) {
        Write-Host ('exists, kept unchanged: {0}' -f $yushangTarget) -ForegroundColor Yellow
        Write-Host 'add -Force to overwrite (a timestamped backup will be created)'
    } else {
        if (Test-Path -LiteralPath $yushangTarget) {
            $yushangBackup = $yushangTarget + '.bak.' + (Get-Date -Format 'yyyyMMdd-HHmmss')
            Copy-Item -LiteralPath $yushangTarget -Destination $yushangBackup -Force
            Write-Host ('backup: {0}' -f $yushangBackup)
        }
        Copy-Item -LiteralPath $yushangTemplate -Destination $yushangTarget -Force
        Write-Host ('written: {0}' -f $yushangTarget)
        Write-Host 'run "wsl --shutdown" to apply'
    }
}

# ---------- 3. Docker proxy (optional) ----------
Write-Host "`n[3/5] docker proxy" -ForegroundColor Cyan
if (-not $EnableDockerProxy) {
    Write-Host 'skipped (add -EnableDockerProxy when using a local proxy client)'
} else {
    $yushangDockerDir = Join-Path $env:USERPROFILE '.docker'
    New-Item -ItemType Directory -Path $yushangDockerDir -Force | Out-Null
    $yushangDockerConfig = Join-Path $yushangDockerDir 'config.json'
    $yushangProxyUrl = 'http://host.docker.internal:{0}' -f $ProxyPort

    if ((Test-Path -LiteralPath $yushangDockerConfig) -and -not $Force) {
        Write-Host ('exists, kept unchanged: {0}' -f $yushangDockerConfig) -ForegroundColor Yellow
        Write-Host 'add -Force to overwrite (a timestamped backup will be created)'
    } else {
        $yushangObj = [ordered]@{}
        if (Test-Path -LiteralPath $yushangDockerConfig) {
            $yushangRaw = Get-Content -LiteralPath $yushangDockerConfig -Raw
            if ($yushangRaw -and $yushangRaw.Trim()) {
                try {
                    $yushangObj = ConvertTo-YushangOrderedDict -InputObject ($yushangRaw | ConvertFrom-Json)
                } catch {
                    # 原文无法解析时中止，避免用空对象覆盖用户既有凭据
                    throw ("existing config.json is not valid JSON, abort: {0}" -f $yushangDockerConfig)
                }
            }
            $yushangBackup = $yushangDockerConfig + '.bak.' + (Get-Date -Format 'yyyyMMdd-HHmmss')
            Copy-Item -LiteralPath $yushangDockerConfig -Destination $yushangBackup -Force
            Write-Host ('backup: {0}' -f $yushangBackup)
        }

        $yushangObj['proxies'] = [ordered]@{
            default = [ordered]@{
                httpProxy  = $yushangProxyUrl
                httpsProxy = $yushangProxyUrl
                noProxy    = 'localhost,127.0.0.1,*.local,172.17.0.0/16,10.0.0.0/8,192.168.0.0/16'
            }
        }
        $yushangJson = $yushangObj | ConvertTo-Json -Depth 8
        Write-YushangTextAtomic -Path $yushangDockerConfig -Content $yushangJson
        Write-Host ('written (utf-8, no bom): {0}' -f $yushangDockerConfig)
        Write-Host 'restart Docker Desktop, then verify: docker info | Select-String Proxy'
        Write-Host 'GUI fallback: Settings > Resources > Proxies > Manual'
    }
}

# ---------- 4. hosts ----------
Write-Host "`n[4/5] hosts" -ForegroundColor Cyan
if ($SkipHosts) {
    Write-Host 'skipped'
} else {
    $yushangFix = Join-Path $PSScriptRoot 'fix-hosts.ps1'
    if (-not (Test-YushangAdmin)) {
        Write-Host 'not elevated, preview only:' -ForegroundColor Yellow
        Invoke-YushangChildScript -ScriptPath $yushangFix
        Write-Host 'run as administrator with -Apply to actually clean'
    } else {
        try {
            Invoke-YushangChildScript -ScriptPath $yushangFix -Arguments @('-Apply')
            Write-Host ('hosts backup dir: {0}' -f (Join-Path $env:USERPROFILE 'yushang-egress-backup'))
        } catch {
            # hosts 是可选步骤，失败不应阻断后续的开始菜单生成
            Write-Host ('hosts step failed: {0}' -f $_.Exception.Message) -ForegroundColor Red
            Write-Host 'hosts not modified; continuing with remaining steps'
        }
    }
}

# ---------- 5. shortcuts ----------
Write-Host "`n[5/5] start menu entries" -ForegroundColor Cyan
if ($SkipShortcuts) {
    Write-Host 'skipped'
} else {
    $yushangMake = Join-Path $PSScriptRoot 'make-shortcuts.ps1'
    Invoke-YushangChildScript -ScriptPath $yushangMake
}

Write-Host "`n=== done. verify with: windows\warp.ps1 check ===" -ForegroundColor Green
