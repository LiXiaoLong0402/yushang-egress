# Changelog

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 结构，
版本号按 [语义化版本](https://semver.org/lang/zh-CN/) 管理。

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
