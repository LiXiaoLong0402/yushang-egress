#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
<#
.SYNOPSIS
    yushang-egress 冒烟测试（Pester 5+）。
.DESCRIPTION
    覆盖四类回归，任一失败即视为不可发布：
      1. 全部脚本语法可解析（当前宿主 + Windows PowerShell 5.1 子进程）
      2. hosts 劫持判定与白名单一致
      3. 配置文件原子写入不带 BOM
      4. 开始菜单入口可正常生成
    本地运行:
      Invoke-Pester ./windows/tests -Output Detailed
#>

BeforeAll {
    $script:YushangWindowsDir = Split-Path -Parent $PSScriptRoot
    $script:YushangRepoRoot = Split-Path -Parent $script:YushangWindowsDir
    . (Join-Path $script:YushangWindowsDir 'lib.ps1')

    # CI runner 默认 en-US（代码页 1252），无法编码中文，需据此决定是否跑 ANSI 用例
    $script:YushangAnsiSupportsCjk = $false
    try {
        $yushangAnsi = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
        $script:YushangAnsiSupportsCjk = ($yushangAnsi.GetString($yushangAnsi.GetBytes('本机配置')) -eq '本机配置')
    } catch {
        $script:YushangAnsiSupportsCjk = $false
    }
}

Describe 'script syntax' {
    It '<Name> parses in current host' -ForEach @(
        @{ Name = 'bootstrap.ps1' }
        @{ Name = 'warp.ps1' }
        @{ Name = 'fix-hosts.ps1' }
        @{ Name = 'make-shortcuts.ps1' }
        @{ Name = 'uninstall.ps1' }
        @{ Name = 'lib.ps1' }
    ) {
        $yushangErrors = $null
        $yushangTokens = $null
        $yushangPath = Join-Path $script:YushangWindowsDir $Name
        [void][System.Management.Automation.Language.Parser]::ParseFile($yushangPath, [ref]$yushangTokens, [ref]$yushangErrors)
        $yushangErrors.Count | Should -Be 0
    }

    It 'all scripts parse under Windows PowerShell 5.1' {
        $yushangPs51 = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $yushangPs51)) {
            Set-ItResult -Skipped -Because 'Windows PowerShell 5.1 not available on this host'
            return
        }

        $yushangProbe = @'
$dir = $args[0]
$bad = 0
Get-ChildItem (Join-Path $dir '*.ps1') | ForEach-Object {
    $e = $null; $t = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$t, [ref]$e)
    if ($e.Count -gt 0) { $bad++ }
}
exit $bad
'@
        $yushangTmp = Join-Path $env:TEMP ('yushang-parse-' + [guid]::NewGuid().ToString('N') + '.ps1')
        Set-Content -LiteralPath $yushangTmp -Value $yushangProbe -Encoding UTF8
        try {
            & $yushangPs51 -NoProfile -ExecutionPolicy Bypass -File $yushangTmp $script:YushangWindowsDir | Out-Null
            $LASTEXITCODE | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $yushangTmp -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'hosts hijack detection' {
    It 'classifies: <Line>' -ForEach @(
        @{ Line = '127.0.0.1 localhost';              Expect = $false }
        @{ Line = '127.0.0.1 steamcommunity.com';     Expect = $true  }
        @{ Line = '0.0.0.0 ads.example.com';          Expect = $true  }
        @{ Line = '::1 localhost';                    Expect = $false }
        @{ Line = '# 127.0.0.1 example.com';          Expect = $false }
        @{ Line = '127.0.0.1 localhost,myapp.local';  Expect = $true  }
        @{ Line = '  0.0.0.0 pivot.example.com';      Expect = $true  }
        @{ Line = '';                                 Expect = $false }
    ) {
        Test-YushangHostsHijackLine -Line $Line | Should -Be $Expect
    }
}

Describe 'atomic write' {
    It 'writes UTF-8 without BOM' {
        $yushangPath = Join-Path $env:TEMP ('yushang-atomic-' + [guid]::NewGuid().ToString('N') + '.json')
        try {
            Write-YushangTextAtomic -Path $yushangPath -Content '{"a":1}'
            $yushangBytes = [System.IO.File]::ReadAllBytes($yushangPath)
            $yushangBytes.Length | Should -BeGreaterThan 0
            $yushangIsBom = ($yushangBytes.Length -ge 3 -and $yushangBytes[0] -eq 0xEF -and $yushangBytes[1] -eq 0xBB -and $yushangBytes[2] -eq 0xBF)
            $yushangIsBom | Should -BeFalse
        } finally {
            Remove-Item -LiteralPath $yushangPath -Force -ErrorAction SilentlyContinue
        }
    }
}

# 快捷方式生成依赖桌面 Shell（IShellLink + 开始菜单目录）。
# GitHub Actions 的 Windows runner 运行在 Session 0，无桌面 Shell，
# 该能力在 CI 上既不可用也不可测，故整体跳过；本地桌面环境照常执行。
# 用 GITHUB_ACTIONS 而非 CI：后者可能被本机开发工具设为 true，会误跳过。
Describe 'shortcut generation' -Skip:($env:GITHUB_ACTIONS -eq 'true') {
    BeforeAll {
        $script:YushangTempAppData = Join-Path $env:TEMP ('yushang-appdata-' + [guid]::NewGuid().ToString('N'))
        $script:YushangTempBin = Join-Path $env:TEMP ('yushang-bin-' + [guid]::NewGuid().ToString('N'))
        $script:YushangLnkDir = Join-Path $script:YushangTempAppData 'Microsoft\Windows\Start Menu\Programs\YushangEgressTest'
        $yushangOldAppData = $env:APPDATA
        $env:APPDATA = $script:YushangTempAppData
        try {
            # 用纯 ASCII 目录名与 BinDir，避免受宿主 ANSI 代码页影响
            $script:YushangScriptOut = & (Join-Path $script:YushangWindowsDir 'make-shortcuts.ps1') -FolderName 'YushangEgressTest' -BinDir $script:YushangTempBin *>&1 | Out-String
        } finally {
            $env:APPDATA = $yushangOldAppData
        }

        # 实测当前会话能否保存 .lnk；无头 CI 会失败，此时跳过 lnk 断言
        $script:YushangShellOk = $false
        $yushangProbe = Join-Path $env:TEMP ('yushang-probe-' + [guid]::NewGuid().ToString('N') + '.lnk')
        try {
            $yushangWsh = New-Object -ComObject WScript.Shell
            $yushangLink = $yushangWsh.CreateShortcut($yushangProbe)
            $yushangLink.TargetPath = Join-Path $env:SystemRoot 'System32\notepad.exe'
            $yushangLink.Save()
            $script:YushangShellOk = Test-Path -LiteralPath $yushangProbe
        } catch {
            $script:YushangShellOk = $false
        } finally {
            Remove-Item -LiteralPath $yushangProbe -Force -ErrorAction SilentlyContinue
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $script:YushangTempAppData -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:YushangTempBin -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'creates three cmd wrappers' {
        @(Get-ChildItem -LiteralPath $script:YushangTempBin -Filter *.cmd -ErrorAction SilentlyContinue).Count | Should -Be 3 -Because ('script said: ' + $script:YushangScriptOut)
    }

    It 'creates three lnk shortcuts' {
        if (-not $script:YushangShellOk) {
            Set-ItResult -Skipped -Because 'IShellLink cannot save shortcuts in this headless session'
            return
        }
        @(Get-ChildItem -LiteralPath $script:YushangLnkDir -Filter *.lnk -ErrorAction SilentlyContinue).Count | Should -Be 3
    }
}

Describe 'hosts rewrite encoding' {
    It 'preserves non-ASCII content with a UTF-8 source' {
        $yushangPath = Join-Path $TestDrive 'hosts-utf8'
        $yushangUtf8 = New-Object System.Text.UTF8Encoding($false)
        $yushangSeed = "# 本机配置`r`n127.0.0.1 hijack.example.com`r`n127.0.0.1 localhost`r`n"
        [System.IO.File]::WriteAllText($yushangPath, $yushangSeed, $yushangUtf8)

        $yushangSource = Get-YushangHostsContent -Path $yushangPath
        $yushangKeep = @($yushangSource.Lines | Where-Object { -not (Test-YushangHostsHijackLine -Line $_) })
        Write-YushangTextAtomic -Path $yushangPath -Content (($yushangKeep -join "`r`n") + "`r`n") -Encoding $yushangSource.Encoding

        $yushangResult = [System.IO.File]::ReadAllText($yushangPath, $yushangUtf8)
        $yushangResult | Should -Match '本机配置'
        $yushangResult | Should -Not -Match 'hijack\.example\.com'
        $yushangResult | Should -Match 'localhost'
    }

    It 'preserves non-ASCII content with a system ANSI source' {
        # 运行期判断：Pester 的 -Skip 在发现阶段求值，拿不到 BeforeAll 中的结果
        if (-not $script:YushangAnsiSupportsCjk) {
            Set-ItResult -Skipped -Because 'current ANSI code page cannot encode CJK characters'
            return
        }
        $yushangPath = Join-Path $TestDrive 'hosts-ansi'
        $yushangAnsi = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage)
        $yushangSeed = "# 本机配置`r`n127.0.0.1 hijack.example.com`r`n127.0.0.1 localhost`r`n"
        [System.IO.File]::WriteAllText($yushangPath, $yushangSeed, $yushangAnsi)

        $yushangSource = Get-YushangHostsContent -Path $yushangPath
        $yushangKeep = @($yushangSource.Lines | Where-Object { -not (Test-YushangHostsHijackLine -Line $_) })
        Write-YushangTextAtomic -Path $yushangPath -Content (($yushangKeep -join "`r`n") + "`r`n") -Encoding $yushangSource.Encoding

        $yushangResult = [System.IO.File]::ReadAllText($yushangPath, $yushangAnsi)
        $yushangResult | Should -Match '本机配置'
        $yushangResult | Should -Not -Match 'hijack\.example\.com'
        $yushangResult | Should -Match 'localhost'
    }
}

Describe 'bootstrap orchestration' {
    It 'runs end-to-end when every step is skipped' {
        $yushangOut = & (Join-Path $script:YushangWindowsDir 'bootstrap.ps1') -SkipWarp -SkipWsl -SkipHosts -SkipShortcuts *>&1 | Out-String
        $yushangOut | Should -Match '=== done'
    }

    It 'never passes switch strings to child scripts' {
        $yushangSource = Get-Content -LiteralPath (Join-Path $script:YushangWindowsDir 'bootstrap.ps1') -Raw
        $yushangSource | Should -Not -Match '-Confirm:\$false'
    }
}

Describe 'native command capture' {
    It 'returns the exit code without throwing under Stop preference' {
        $yushangOld = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        try {
            $yushangR = Invoke-YushangNative 'cmd.exe /c exit 7'
        } finally {
            $ErrorActionPreference = $yushangOld
        }
        $yushangR.ExitCode | Should -Be 7
    }

    It 'merges stderr into output instead of raising NativeCommandError' {
        $yushangOld = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        try {
            $yushangR = Invoke-YushangNative 'cmd.exe /c "echo boom 1>&2"'
        } finally {
            $ErrorActionPreference = $yushangOld
        }
        $yushangR.Output | Should -Match 'boom'
        $yushangR.ExitCode | Should -Be 0
    }

    It 'survives a missing executable' {
        $yushangOld = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        try {
            $yushangR = Invoke-YushangNative 'yushang_no_such_binary_12345'
        } finally {
            $ErrorActionPreference = $yushangOld
        }
        $yushangR.ExitCode | Should -Not -Be 0
    }
}

Describe 'uninstall dry-run' {
    BeforeAll {
        $script:YushangUnAppData = Join-Path $env:TEMP ('yushang-ua-' + [guid]::NewGuid().ToString('N'))
        $script:YushangUnLocal = Join-Path $env:TEMP ('yushang-ul-' + [guid]::NewGuid().ToString('N'))
        $script:YushangUnStart = Join-Path $script:YushangUnAppData 'Microsoft\Windows\Start Menu\Programs\YushangUninstallTest'
        $script:YushangUnBin = Join-Path $script:YushangUnLocal 'yushang-egress\bin'
        New-Item -ItemType Directory -Path $script:YushangUnStart -Force | Out-Null
        New-Item -ItemType Directory -Path $script:YushangUnBin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:YushangUnStart 'dummy.lnk') -Value 'x'
        Set-Content -LiteralPath (Join-Path $script:YushangUnBin 'dummy.cmd') -Value 'x'
    }

    AfterAll {
        Remove-Item -LiteralPath $script:YushangUnAppData -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:YushangUnLocal -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'reports targets without deleting anything' {
        $yushangOldAppData = $env:APPDATA
        $yushangOldLocal = $env:LOCALAPPDATA
        $env:APPDATA = $script:YushangUnAppData
        $env:LOCALAPPDATA = $script:YushangUnLocal
        try {
            $yushangOut = & (Join-Path $script:YushangWindowsDir 'uninstall.ps1') -FolderName 'YushangUninstallTest' *>&1 | Out-String
        } finally {
            $env:APPDATA = $yushangOldAppData
            $env:LOCALAPPDATA = $yushangOldLocal
        }

        $yushangOut | Should -Match 'dry-run'
        $yushangOut | Should -Match 'YushangUninstallTest'
        Test-Path -LiteralPath (Join-Path $script:YushangUnStart 'dummy.lnk') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:YushangUnBin 'dummy.cmd') | Should -BeTrue
    }
}
