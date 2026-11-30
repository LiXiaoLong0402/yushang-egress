# Changelog

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 结构，
版本号按 [语义化版本](https://semver.org/lang/zh-CN/) 管理。

## [0.3.1] - 2026-11-30

### Fixed
- `warp.ps1 check` 在 Docker 守护进程未运行时整段中断，第 5 段 hosts 检查从未输出。
  根因：`$ErrorActionPreference = 'Stop'` 下，native command 写入 stderr 会被转成终止性的
  `NativeCommandError`，`*>` 与 `2>$null` 均无法拦截。
- 新增 `lib.ps1` 的 `Invoke-YushangNative`：统一经 `cmd.exe /c` 执行并把 stderr 合流到
  stdout，返回 `Output` 与 `ExitCode`，不抛异常。
- 改造覆盖 `warp.ps1` 的 warp-cli / WSL / Docker 全部外部调用，以及 `lib.ps1` 的
  `Get-YushangEgress`、`Get-YushangWslDists`。

### Changed
- 测试新增 `native command capture` 三例（非零退出码、stderr 合流、可执行文件缺失）。
- 测试总数 26：本地 26 passed / 0 skipped；模拟 GitHub Actions 24 passed / 2 skipped。

## [0.3.0] - 2026-11-30

### Added
- `windows/uninstall.ps1`：卸载脚本，默认 dry-run，`-Apply` 执行。
  清理开始菜单入口、`.cmd` 包装器、Docker `proxies.default`；`-PurgeBackups` 可一并删除
  hosts 备份。WARP 应用、`.wslconfig`、hosts 文件刻意不动，仅打印手动处理命令。
- 冒烟测试新增 `uninstall dry-run`（验证预览模式不删除任何文件）与 `uninstall.ps1` 语法检查。

### Changed
- 测试总数 23：本地 23 passed / 0 skipped；模拟 GitHub Actions 21 passed / 2 skipped。

## [0.2.4] - 2026-11-30

### Fixed
- `shortcut generation` 整组在 CI 上整体跳过（判据用 `$env:GITHUB_ACTIONS`，
  不用 `$env:CI`——后者可能被本机开发工具设为 true，会导致本地误跳过）。
  原因：该功能依赖桌面 Shell（`IShellLink` + 开始菜单目录），GitHub Actions 的
  Windows runner 运行于 Session 0，既无桌面 Shell 也无法模拟，属于环境能力缺失而非
  代码缺陷。生产环境的 `make-shortcuts.ps1` 保留运行时能力探测，无头环境下自动只生成
  `.cmd` 并给出警告。

### Changed
- README 测试章节补充 CI 跳过项的说明。
- 本地 5.1 结果：21 passed / 0 skipped（桌面环境两个条件用例均执行）。

## [0.2.3] - 2026-11-30

CI 两个 job 仍在 `shortcut generation` 上失败，根因为无头会话与 Pester 求值时机。

### Fixed
- **无头 CI 下 IShellLink 无法保存**：`New-Object WScript.Shell` 会成功，但 `Save()` 在
  Session 0（无桌面 Shell）失败。`make-shortcuts.ps1` 改为**实测探测**（创建并保存一个
  临时 .lnk），不可用时只生成 `.cmd` 包装器并打印警告，不再整体中断。
- **Pester `-Skip:` 在发现阶段求值**：`BeforeAll` 中计算的 `$script:YushangAnsiSupportsCjk`
  与 `$script:YushangShellOk` 在发现阶段尚不存在，导致两个条件用例在本应执行时也被跳过。
  改为在 `It` 内部调用 `Set-ItResult -Skipped` 运行期判断。

### Changed
- 快捷方式测试拆为两组：`creates three cmd wrappers`（任何环境都跑）与
  `creates three lnk shortcuts`（仅在可保存快捷方式时跑）。
- 本机 5.1 结果：21 passed / 0 skipped（两个条件用例均满足）。

## [0.2.2] - 2026-11-30

CI 两侧（pwsh 7 与 5.1）在 GitHub runner 上同现 `shortcut generation` 失败，
根因为 ANSI 代码页限制，已修复。

### Fixed
- **开始菜单生成在非中文代码页下失败**：`IShellLink` 的 `TargetPath` /
  `Arguments` / `WorkingDirectory` 走 ANSI 通道，CI runner（en-US，代码页 1252）
  无法表示中文路径，`Save()` 抛异常。
  - `.cmd` 包装器改放到 `%LOCALAPPDATA%\yushang-egress\bin`（纯 ASCII 路径、ASCII 文件名）。
  - `.lnk` 的 `TargetPath` 直接指向 `.cmd`，`WorkingDirectory` 指向 bin 目录，不再传含中文的 `Arguments`。
  - 新增 `-BinDir` 参数。
- **文件夹名不可表示时自动降级**：检测当前 ANSI 代码页能否编码 `-FolderName`，
  不能则改用 `Yushang Egress` 并打印提示。

### Changed
- 开始菜单目录现在只放 3 个 `.lnk`；`.cmd` 移至 `%LOCALAPPDATA%\yushang-egress\bin`。
- 快捷方式测试改用 ASCII 目录名与临时 `-BinDir`，断言 `.lnk` = 3、`.cmd` = 3，
  不再受宿主代码页影响。

## [0.2.1] - 2026-11-30

针对架构分析报告 v2 的修复版本。两个 P0 均已在 PS 5.1 上复现并修复。

### Fixed
- **P0-1** `bootstrap.ps1` 不再把 `-Confirm:$false` 作为字符串经 `-File` 传给子进程
  （原先必触发 `CannotConvertArgument`，导致提权后 hosts 步骤中断、第 5 步不执行）。
- **P0-1** hosts 步骤失败改为捕获并继续，不再阻断开始菜单生成。
- **P0-2** `fix-hosts.ps1` 改为编码探测（严格 UTF-8 → 回退 ANSI），并按原编码写回，
  修复「ANSI 读、UTF-8 写」导致中文注释永久乱码的问题。
- **P0-2** 全部行被清理时写入最小骨架，不再产出仅含空行的 hosts。
- **P1-1** `.gitignore` 修正模板保护规则：`config/*.conf` 不匹配 `.template`，
  新增 `config/*.local.*` 约定。
- **P1-2** `.gitignore` 修正失效的 `hosts.backup.*` 为 `hosts.*.bak`。
- **P1-4** `bootstrap.ps1` 检查 `registration new` 退出码，避免被后续命令覆盖。
- **P1-5** `-ProxyPort` 增加 `ValidateRange(1, 65535)`。
- **P1-6** `make-shortcuts.ps1` 移除 `chcp 936`，包装器内容全 ASCII，不再依赖代码页。
- **P2** `warp.ps1` 将函数内 `exit` 移至分支作用域；WSL 探测增加退出码校验。

### Added
- `lib.ps1` 的 hosts 路径支持 `YUSHANG_HOSTS_PATH` 注入，便于测试与多实例。
- 新增三个测试组：hosts 编码保持、bootstrap 全跳过编排、子进程参数静态回归。
- 测试总数 16 → 19，全部通过。
- CI 增加 Windows PowerShell 5.1 宿主任务（历史上三个缺陷均只在 5.1 暴露）。

## [0.2.0] - 2026-11-30

针对架构分析报告（R1–R13）的修复版本。

### Added
- `windows/lib.ps1`：共享函数库，统一管理员判定、warp-cli 定位、出口探测、
  hosts 劫持判定、无 BOM 原子写入。
- `windows/tests/smoke.Tests.ps1`：Pester 5 冒烟测试，覆盖语法解析、hosts 判定、
  原子写、开始菜单生成。
- `.github/workflows/ci.yml`：windows-latest 上的 CI，自动跑冒烟测试。
- `LICENSE`、`CHANGELOG.md`。

### Fixed
- **R1** 全部脚本改为 UTF-8 with BOM，修复 `make-shortcuts.ps1` 在 PowerShell 5.1
  下的 7 处解析错误（中文字符串吞引号导致哈希字面量不闭合）。
- **R2** Docker `config.json` 改用无 BOM 原子写入，修复 Docker 拒读
  `invalid character 'ï'` 导致原有 auths 失效。
- **R3** 既有 `config.json` 解析失败时直接中止，不再用空对象覆盖用户凭据。
- **R4** `warp.ps1 check` 第 1 段改为按需获取 warp-cli，未安装时仍输出其余四段。
- **R5 / R12** `check` 与 `fix-hosts` 共用 `Test-YushangHostsHijackLine`，
  覆盖 127.0.0.1 / ::1 / 0.0.0.0 三种写法并共用 localhost 白名单。
- **R6** `.gitignore` 增加 `config/*.conf` 与 `!config/*.conf.template`。
- **R7** Docker 代理段遵守 `-Force`，与 `.wslconfig` 行为对齐。
- **R8** 子脚本调用统一经 `Invoke-YushangChildScript`，非零退出码即抛出。
- **R9** `Get-YushangWarpCli` 合并为单份实现，契约统一为返回 `$null`。
- **R10** `fix-hosts.ps1` 支持 `-WhatIf` / `-Confirm`。
- **R11** README 补齐全部开关、备份路径与版本说明。
- **R13** 开始菜单入口覆盖前自动备份为 `.bak.<时间戳>`。
- **R16** 外部工具缺失与网络不通分开提示。

## [0.1.0] - 2026-11-30

### Added
- 初始版本：WARP 全局出口 + WSL 镜像网络 + 可选 Docker 代理 + hosts 清理 +
  开始菜单入口。
- `config/wslconfig.template`、`config/wireguard-ios.conf.template`、
  `config/wireguard-android.conf.template`。
- 可移植性：全部路径运行时解析，无硬编码盘符、用户名或凭据。
