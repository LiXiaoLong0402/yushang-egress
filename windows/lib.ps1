#Requires -Version 5.1
<#
.SYNOPSIS
    yushang-egress 共享函数库。
.DESCRIPTION
    由其他脚本 dot-source 使用，不直接执行。
    统一提供：管理员判定、warp-cli 定位、出口探测、hosts 劫持判定、有序字典转换。
    所有路径在运行时解析，不含硬编码盘符或用户名。
#>

# 允许通过环境变量注入，便于测试与多实例部署
$script:YushangHostsPath = if ($env:YUSHANG_HOSTS_PATH) {
    $env:YUSHANG_HOSTS_PATH
} else {
    Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
}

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
    执行外部命令并捕获 stdout/stderr 与退出码，绝不因 stderr 抛终止错误。
.DESCRIPTION
    PowerShell 在 $ErrorActionPreference='Stop' 下会把 native command 写入 stderr 的内容
    转成 NativeCommandError 并终止脚本，`*>` 与 `2>$null` 都挡不住。统一走 cmd.exe /c
    并把 stderr 合流到 stdout，PS 只看到普通字符串。docker 守护进程未启动、wsl 发行版
    不存在这类常见情况因此不再中断 check。
.OUTPUTS
    PSCustomObject：Output（字符串，已合并 stderr）与 ExitCode（整数）。
#>
function Invoke-YushangNative {
    param([Parameter(Mandatory)][string]$CommandLine)

    $yushangShell = $env:ComSpec
    if (-not $yushangShell) { $yushangShell = 'cmd.exe' }

    $yushangRaw = & $yushangShell /c ('{0} 2>&1' -f $CommandLine)
    $yushangCode = $LASTEXITCODE

    return [pscustomobject]@{
        Output   = (@($yushangRaw) -join "`n").Trim()
        ExitCode = [int]$yushangCode
    }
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
    $yushangProbe = Invoke-YushangNative 'curl.exe -s --max-time 12 https://ipinfo.io/json'
    if ($yushangProbe.ExitCode -ne 0 -or -not $yushangProbe.Output) { return $null }
    try { return ($yushangProbe.Output | ConvertFrom-Json) } catch { return $null }
}

<#
.SYNOPSIS
    枚举 WSL 发行版，排除 docker-desktop。
#>
function Get-YushangWslDists {
    if (-not (Test-YushangCommand 'wsl.exe')) { return @() }
    $yushangProbe = Invoke-YushangNative 'wsl.exe -l -q'
    if ($yushangProbe.ExitCode -ne 0 -or -not $yushangProbe.Output) { return @() }
    $yushangClean = $yushangProbe.Output -replace "`0", ''
    $yushangLines = $yushangClean -split "`r?`n"
    return @($yushangLines | Where-Object { $_ -and $_.Trim() -and $_ -notmatch 'docker-desktop' } | ForEach-Object { $_.Trim() })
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
    读取 hosts，自动探测编码并记录，供写回时沿用。
.DESCRIPTION
    优先按严格 UTF-8 解码（遇非法字节抛异常），失败则回退系统 ANSI 代码页。
    这样既兼容 UTF-8 文件，又兼容 Windows 上历史的 ANSI/GBK hosts，
    避免「ANSI 读、UTF-8 写」导致中文注释变成乱码。
.OUTPUTS
    对象：Lines（字符串数组）、Encoding（写回时沿用）。
#>
function Get-YushangHostsContent {
    param([string]$Path = $script:YushangHostsPath)

    $yushangStrictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    try {
        $yushangLines = [System.IO.File]::ReadAllLines($Path, $yushangStrictUtf8)
        $yushangEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch {
        $yushangEncoding = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
        $yushangLines = [System.IO.File]::ReadAllLines($Path, $yushangEncoding)
    }

    return [pscustomobject]@{
        Lines    = @($yushangLines)
        Encoding = $yushangEncoding
    }
}

<#
.SYNOPSIS
    统计 hosts 中应清理的条目数。文件不存在返回 -1。
#>
function Get-YushangHostsHijackCount {
    if (-not (Test-Path -LiteralPath $script:YushangHostsPath)) { return -1 }
    $yushangContent = Get-YushangHostsContent
    return @($yushangContent.Lines | Where-Object { Test-YushangHostsHijackLine -Line $_ }).Count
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
    以原子方式写入文本文件。
.DESCRIPTION
    先写同目录临时文件再替换，避免中途失败留下半截文件。
    默认 UTF-8 无 BOM（Docker 的 JSON 解析器不接受 BOM）；
    通过 -Encoding 可沿用源文件编码（hosts 回写时使用）。
#>
function Write-YushangTextAtomic {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content,
        [System.Text.Encoding]$Encoding
    )
    if (-not $Encoding) { $Encoding = New-Object System.Text.UTF8Encoding($false) }
    $yushangTmp = $Path + '.tmp'
    [System.IO.File]::WriteAllText($yushangTmp, $Content, $Encoding)
    Move-Item -LiteralPath $yushangTmp -Destination $Path -Force
}
