# yushang-egress

把「Windows 宿主 + WSL + Docker 走统一出口」这套已经跑通的配置，收敛成可移植的项目。

Windows 专用。不含任何个人凭据、本机绝对路径、账号信息。换机器后跑一次初始化即可复现。

---

## 1. 它解决什么

三个进程各自为政时最难排查的是「谁走了代理、谁没走」。本项目统一为一层出口：

- **宿主**：Cloudflare WARP（全局虚拟网卡，零配置）
- **WSL**：镜像网络 + DNS 隧道，自动跟随宿主
- **Docker**：容器流量随宿主；需要单独代理时提供可选模块
- **守卫**：hosts 污染检测与清理（Steam++ / Watt Toolkit 这类工具会写入 127.0.0.1 劫持条目）
- **入口**：开始菜单三个傻瓜入口（开启 / 关闭 / 自检）

---

## 2. 两种出口模式

| 模式 | 出口 | 适用 | 依赖 |
| --- | --- | --- | --- |
| A. WARP 全局（默认） | Cloudflare WARP | 日常浏览、GitHub、拉镜像、YouTube | 仅 WARP 客户端 |
| B. 本地代理客户端 | Clash / mihomo 等 | 需要选节点、选地区、分流 | 自备节点或订阅 |

模式 A 零成本、零配置。模式 B 只有在你已经有节点时才用，本项目提供 WSL / Docker 的对接参数，但不提供节点。

两种模式**不要同时开**：两套虚拟网卡会抢路由。

---

## 3. 目录结构

```
yushang-egress/
├── README.md
├── LICENSE
├── CHANGELOG.md
├── .gitignore
├── .github/
│   └── workflows/
│       └── ci.yml                      # windows-latest 冒烟测试
├── config/
│   ├── wslconfig.template              # WSL 镜像网络配置模板
│   ├── wireguard-ios.conf.template     # iOS 端 WireGuard 配置（私钥自填）
│   └── wireguard-android.conf.template # Android 端 WireGuard 配置（私钥自填）
└── windows/
    ├── lib.ps1                         # 共享函数库（定位、探测、hosts 判定）
    ├── bootstrap.ps1                   # 一键初始化
    ├── warp.ps1                        # on / off / status / check
    ├── fix-hosts.ps1                   # hosts 清理（默认 dry-run）
    ├── make-shortcuts.ps1              # 生成开始菜单入口
    ├── uninstall.ps1                   # 卸载：清理开始菜单、包装器、Docker 代理
    └── tests/
        └── smoke.Tests.ps1             # Pester 冒烟测试
```

---

## 4. 依赖

- Windows 10/11（WSL 镜像网络要求 Win11 22H2+）
- PowerShell 5.1+（系统自带）
- curl.exe（Win10 1803+ 自带）
- 可选：winget（安装 WARP 用）、WSL2、Docker Desktop

无第三方 PowerShell 模块，无 pip / npm 依赖。全部脚本为 UTF-8 with BOM，PS 5.1 与 PS 7.x 双环境语法校验通过。

---

## 5. 初始化

以管理员身份打开 PowerShell，进入 `windows` 目录：

```powershell
cd windows
Set-ExecutionPolicy -Scope Process Bypass -Force
.\bootstrap.ps1
```

分步控制：

```powershell
.\bootstrap.ps1 -SkipWarp -SkipHosts             # 只处理 WSL 与入口
.\bootstrap.ps1 -SkipShortcuts                   # 不生成开始菜单入口
.\bootstrap.ps1 -EnableDockerProxy -ProxyPort 7897  # 额外配 Docker 代理
.\bootstrap.ps1 -Force                            # 覆盖已有 .wslconfig / config.json（先自动备份）
```

`bootstrap.ps1` 的全部开关：`-SkipWarp`、`-SkipWsl`、`-SkipHosts`、`-SkipShortcuts`、`-EnableDockerProxy`、`-ProxyPort`、`-Force`。

产生的备份位置：

| 对象 | 备份路径 |
| --- | --- |
| hosts | `%USERPROFILE%\yushang-egress-backup\hosts.<时间戳>.bak` |
| `.wslconfig` | `%USERPROFILE%\.wslconfig.bak.<时间戳>` |
| Docker `config.json` | `%USERPROFILE%\.docker\config.json.bak.<时间戳>` |
| 开始菜单入口 | `.lnk.bak.<时间戳>`（开始菜单目录）；`.cmd.bak.<时间戳>`（包装器目录） |

WSL 配置生效需要重启子系统：

```powershell
wsl --shutdown
```

WSL 内部无需安装任何东西，宿主配好后自动跟随。验证：

```powershell
wsl -d <发行版> -- curl -s https://api.ipify.org
```

---

## 6. 日常使用

```powershell
.\windows\warp.ps1 on
.\windows\warp.ps1 off
.\windows\warp.ps1 status
.\windows\warp.ps1 check
```

或直接点开始菜单里的三个入口（由 `make-shortcuts.ps1` 生成）。

产物分布：

| 位置 | 内容 |
| --- | --- |
| `%APPDATA%\Microsoft\Windows\Start Menu\Programs\WARP 出口\` | 三个 `.lnk` 快捷方式 |
| `%LOCALAPPDATA%\yushang-egress\bin\` | 三个 `.cmd` 包装器（文件名 `yushang-warp-on/off/check.cmd`） |

分开的原因是 IShellLink 的路径与参数字段走 ANSI 通道，非中文代码页（如 en-US 的 1252）无法表示中文路径。把 `.cmd` 放在纯 ASCII 目录后，无论系统语言如何都能正常生成。若当前代码页连开始菜单文件夹名本身都无法表示，脚本会自动降级为 `Yushang Egress` 并打印提示，也可显式指定：

```powershell
.\make-shortcuts.ps1 -FolderName 'Yushang Egress' -BinDir 'D:\tools\yushang-bin'
```

开关原则：**目标是境外服务就开，是国内服务就关**。网银、政务、公司 VPN、国内视频、网游时关闭。

---

## 6.1 卸载

`uninstall.ps1` 默认 dry-run，只列出将要删除的内容。确认无误后加 `-Apply` 执行。

```powershell
.\windows\uninstall.ps1                    # 预览
.\windows\uninstall.ps1 -Apply             # 执行
.\windows\uninstall.ps1 -Apply -PurgeBackups  # 连同 hosts 备份一起清
```

清理范围：

| 目标 | 行为 |
| --- | --- |
| `%APPDATA%\...\Programs\WARP 出口\` | 整个目录删除（含 `.lnk` 与 `.lnk.bak`） |
| `%LOCALAPPDATA%\yushang-egress\` | 整个目录删除（`.cmd` 包装器） |
| `~/.docker/config.json` 的 `proxies.default` | 仅移除该项，保留其他配置，删除前自动备份 |
| `%USERPROFILE%\yushang-egress-backup\` | **默认保留**，加 `-PurgeBackups` 才删 |

**刻意不动**的项：Cloudflare WARP 应用本身、`.wslconfig`、hosts 文件。前两个可能被其他用途依赖，脚本只在末尾打印手动处理命令。

---

## 7. 验证

一条命令看全链路：

```powershell
.\windows\warp.ps1 check
```

五项输出与判定：

| 项 | 正常表现 |
| --- | --- |
| WARP status | `Connected` + `Network: healthy` |
| host egress | 返回 IP，`country` 与预期一致 |
| WSL egress | 与 host 相同或同地区 |
| docker egress | 与 host 相同 |
| hosts pollution | `clean` |

手工三条对照：

```powershell
curl.exe -s https://api.ipify.org
wsl -d <发行版> -- curl -s https://api.ipify.org
docker run --rm alpine:latest wget -qO- https://api.ipify.org
```

三条一致即闭环。

---

## 7.1 测试

冒烟测试覆盖七组回归：脚本语法（当前宿主 + PS 5.1 子进程各一组）、hosts 劫持判定、无 BOM 原子写入、开始菜单与包装器生成、hosts 编码保持（UTF-8 / ANSI 各一组）、bootstrap 编排与子进程参数静态检查。

```powershell
# 首次需要安装 Pester 5
Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -Force -SkipPublisherCheck

Import-Module Pester -MinimumVersion 5.0
Invoke-Pester ./windows/tests -Output Detailed
```

**跨区域设置行为**：`hosts rewrite encoding` 组有两组用例。

- UTF-8 用例在任何区域设置下都执行。
- ANSI 用例仅在当前 ANSI 代码页能编码中文时执行（如中文 Windows 的 936）。CI runner 默认 en-US（代码页 1252），该用例会自动标记为 **Skipped**，这是预期行为，不是失败。

本地若显示 `Skipped: 1`，说明你的系统代码页不支持中文，属正常。

**CI 上的跳过项**：`shortcut generation` 整组在 CI 中跳过。该功能依赖桌面 Shell
（`IShellLink` 与开始菜单目录），GitHub Actions 的 Windows runner 运行于 Session 0，
不具备该能力。生产环境不受影响——`make-shortcuts.ps1` 会在运行时探测能力，无头环境下
自动只生成 `.cmd` 包装器并打印警告。

CI 在 `.github/workflows/ci.yml`，拆为两个独立 job：

| Job | 宿主 | 说明 |
| --- | --- | --- |
| `smoke-pwsh7` | PowerShell 7 | 主流程 |
| `smoke-ps51` | Windows PowerShell 5.1 | 最低支持版本，历史上编码/参数类缺陷只在此暴露 |

两个 job 互不阻断，任一失败不影响另一个继续执行。

---

## 8. 配置项

| 文件 | 说明 |
| --- | --- |
| `config/wslconfig.template` | 复制到 `%USERPROFILE%\.wslconfig`。`memory` / `processors` 按机器调整 |
| `config/wireguard-ios.conf.template` | iPhone / iPad 用。私钥用 `wgcf generate` 自行生成，**不要提交** |
| `config/wireguard-android.conf.template` | Android 用。含 `PersistentKeepalive`，适合移动网络切换 |

Docker Desktop 的代理不走 `daemon.json`，用 GUI（Settings → Resources → Proxies）或 `bootstrap.ps1 -EnableDockerProxy`。

### 8.1 手机端

两台设备的首选都是 **Cloudflare WARP 官方客户端**，装完点一下即可，不需要任何配置文件：

| 平台 | 安装来源 | 备注 |
| --- | --- | --- |
| iOS | App Store 搜 `1.1.1.1` / `WARP` | 国区可下 |
| Android | Google Play 搜 `1.1.1.1`；无 Play 时从 https://1.1.1.1/ 侧载 APK | 需允许未知来源安装 |

只在以下情况才用 `config/` 里的 WireGuard 模板：需要固定配置、多设备统一、WARP 客户端装不上、或要配合自动化工具。

两份模板的差异：

| 项 | iOS | Android |
| --- | --- | --- |
| 导入入口 | WireGuard → `+` → 从文件导入 | WireGuard → 右下角 `+` → 从文件导入 |
| `PersistentKeepalive` | 无 | `25`，降低移动网/Wi-Fi 切换后的重连延迟 |
| 额外注意 | 首次需允许添加 VPN 配置 | 需关闭该 App 的电池优化，否则后台会被杀 |

私钥每台设备单独生成一份，不要共用同一份配置在两台设备同时在线。

---

## 9. 故障排查

| 现象 | 定位 | 处理 |
| --- | --- | --- |
| 全部网站打不开 | WARP 掉线 | `warp.ps1 on`；仍不行则断开重连 |
| 只有 Google 打不开 | hosts 被改 | `fix-hosts.ps1 -Apply`（需管理员） |
| Docker pull 报 registry 错误 | 引擎未启动或代理没生效 | 启动 Docker Desktop；`docker info \| Select-String Proxy` |
| WSL 里 curl 全超时 | 非镜像网络且未设代理 | 检查 `.wslconfig`；或把 `networkingMode` 改回默认后手动设 `HTTP_PROXY` |
| 容器连不上 host 代理 | 端口未监听 / 防火墙 | `netstat -ano \| findstr :7890`；放行专用网络 |
| WARP 一直 Connecting | 端点被强制覆盖 | `warp-cli tunnel endpoint reset` 后重连 |
| 某个境外站点提示地区不可用 | 出口地区不符 | 换模式 B 的对应地区节点；WARP 无法选国家 |

---

## 10. 已知限制

- **WARP 不能选择出口国家**。国内接入的出口常被 GeoIP 判为中国大陆，对地区校验严格的平台（如 TikTok）无效，这类需求必须用模式 B 的地区节点。
- **Windows 11 禁止程序化固定开始菜单**。`make-shortcuts.ps1` 只生成入口，固定需手动右键一次。
- **镜像网络要求 Win11 22H2+ / WSL 2.0+**。旧环境请删掉 `networkingMode=mirrored` 改用默认 NAT。

---

## 11. 安全说明

- 仓库内无密钥、无账号、无订阅链接、无本机绝对路径。
- 所有路径在运行时解析（注册表、环境变量、`command -v`）。
- 所有覆盖操作先备份，hosts 修改默认 dry-run。
- 私钥类文件已被 `.gitignore` 排除。
