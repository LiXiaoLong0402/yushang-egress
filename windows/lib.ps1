#Requires -Version 5.1
<#
.SYNOPSIS
    yushang-egress 共享函数库。
.DESCRIPTION
    由其他脚本 dot-source 使用，不直接执行。
    统一提供：管理员判定、warp-cli 定位、出口探测、hosts 劫持判定、有序字典转换。
    所有路径在运行时解析，不含硬编码盘符或用户名。
#>

$script:YushangHostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'

# hosts 白名单：这些映射即使未注释也属于正常条目，不得删除
$script:YushangHostsWhitelist = @(
    'localhost'
    'localhost.localdomain'
    'ip6-localhost'
    'ip6-loopback'
    'broadcasthost'
    'local'
    'localdomain'
)

# 视为劫持的目标 IP 前缀
$script:YushangHijackIps = @('127.0.0.1', '::1', '0.0.0.0')

function Test-YushangAdmin {
    $yushangIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $yushangPrincipal = New-Object Security.Principal.WindowsPrincipal($yushangIdentity)
    return $yushangPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-YushangCommand {
    param([Parameter(Mandatory)][string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

<#
.SYNOPSIS
    定位 warp-cli.exe。
.OUTPUTS
    成功返回绝对路径；未找到返回 $null（不抛异常，由调用方决定如何提示）。
#>
function Get-YushangWarpCli {
    $yushangCandidates = New-Object System.Collections.Generic.List[string]

    $yushangReg = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Cloudflare\Cloudflare WARP' -ErrorAction SilentlyContinue
    if ($yushangReg -and $yushangReg.InstallLocation) {
        $yushangCandidates.Add((Join-Path $yushangReg.InstallLocation 'warp-cli.exe'))
    }
    if ($env:ProgramFiles) {
        $yushangCandidates.Add((Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'))
    }
    if (${env:ProgramFiles(x86)}) {
        $yushangCandidates.Add((Join-Path ${env:ProgramFiles(x86)} 'Cloudflare\Cloudflare WARP\warp-cli.exe'))
    }
    if ($env:LOCALAPPDATA) {
        $yushangCandidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Cloudflare\Cloudflare WARP\warp-cli.exe'))
    }
    $yushangOnPath = Get-Command 'warp-cli.exe' -ErrorAction SilentlyContinue
    if ($yushangOnPath) { $yushangCandidates.Add($yushangOnPath.Source) }

    foreach ($yushangPath in $yushangCandidates) {
        if ($yushangPath -and (Test-Path -LiteralPath $yushangPath)) { return $yushangPath }
    }
    return $null
}

<#
.SYNOPSIS
    探测当前出口 IP 与归属地。
.OUTPUTS
    成功返回对象（ip / country / city / org）；失败返回 $null。
#>
function Get-YushangEgress {
    if (-not (Test-YushangCommand 'curl.exe')) { return $null }
    $yushangRaw = & curl.exe -s --max-time 12 'https://ipinfo.io/json' 2>$null
    if (-not $yushangRaw) { return $null }
    try { return ($yushangRaw | ConvertFrom-Json) } catch { return $null }
}

<#
.SYNOPSIS
    枚举 WSL 发行版，排除 docker-desktop。
#>
function Get-YushangWslDists {
    if (-not (Test-YushangCommand 'wsl.exe')) { return @() }
    $yushangRaw = & wsl.exe -l -q 2>$null
    if (-not $yushangRaw) { return @() }
    $yushangClean = $yushangRaw -replace "`0", ''
    return @($yushangClean | Where-Object { $_ -and $_.Trim() -and $_ -notmatch 'docker-desktop' } | ForEach-Object { $_.Trim() })
}

<#
.SYNOPSIS
    判断某一行 hosts 是否属于「应清理的劫持条目」。
    check 与 fix-hosts 共用此判定，保证两侧结论一致。
#>
function Test-YushangHostsHijackLine {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Line)

    $yushangTrim = $Line.Trim()
    if (-not $yushangTrim) { return $false }
    if ($yushangTrim.StartsWith('#')) { return $false }

    $yushangParts = $yushangTrim -split '\s+'
    if ($yushangParts.Count -lt 2) { return $false }
    if ($script:YushangHijackIps -notcontains $yushangParts[0]) { return $false }

    $yushangNames = @()
    for ($yushangI = 1; $yushangI -lt $yushangParts.Count; $yushangI++) {
        if ($yushangParts[$yushangI].StartsWith('#')) { break }
        $yushangNames += $yushangParts[$yushangI].ToLower()
    }
    if ($yushangNames.Count -eq 0) { return $false }

    foreach ($yushangName in $yushangNames) {
        if ($script:YushangHostsWhitelist -notcontains $yushangName) { return $true }
    }
    return $false
}

<#
.SYNOPSIS
    统计 hosts 中应清理的条目数。文件不存在返回 -1。
#>
function Get-YushangHostsHijackCount {
    if (-not (Test-Path -LiteralPath $script:YushangHostsPath)) { return -1 }
    $yushangLines = Get-Content -LiteralPath $script:YushangHostsPath -ErrorAction SilentlyContinue
    return @($yushangLines | Where-Object { Test-YushangHostsHijackLine -Line $_ }).Count
}

<#
.SYNOPSIS
    把 PSCustomObject 转为有序哈希表，用于 JSON 合并时保留原有键顺序。
#>
function ConvertTo-YushangOrderedDict {
    param([Parameter(Mandatory)]$InputObject)
    $yushangResult = [ordered]@{}
    foreach ($yushangProp in $InputObject.PSObject.Properties) {
        $yushangResult[$yushangProp.Name] = $yushangProp.Value
    }
    return $yushangResult
}

<#
.SYNOPSIS
    以无 BOM 的 UTF-8 原子写入文本文件。
.DESCRIPTION
    先写同目录临时文件再替换，避免中途失败留下半截文件。
    Docker 的 JSON 解析器不接受 BOM，故此处强制无 BOM。
#>
function Write-YushangTextAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content
    )
    $yushangTmp = $Path + '.tmp'
    $yushangUtf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($yushangTmp, $Content, $yushangUtf8)
    Move-Item -LiteralPath $yushangTmp -Destination $Path -Force
}
