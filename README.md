# MuseEditor

MuseEditor（原 Qeditor）是一个原生、纯本地的 macOS 代码/文本编辑器。

它只做编辑：没有 AI、没有 Agent、没有登录账号、没有云同步、没有浏览器自动化，也没有常驻后台服务。网络功能包括 Sparkle 软件更新检查，以及默认关闭的[性能报告](docs/PERFORMANCE_REPORTS.md)。

## 功能

- 多标签、多窗口编辑，标签会话恢复
- 语法高亮，以及基于 LSP 的语言服务：补全、悬停、跳转定义/声明/实现、
  查找引用、重命名、诊断、文档符号与工作区符号、内联提示、代码折叠。
  已接入 Swift / Go / TypeScript / JavaScript / Rust / Python / Ruby /
  Java / Kotlin / Bash，语言服务器需自行安装（见下表）
- 命令面板（⇧⌘P）、快速打开（⌘P）、跳转行（⌘L）、符号跳转（⇧⌘O）
- 查找与替换、分栏对照、专注模式、检查器（缩略图 / 大纲）
- Markdown 实时预览
- 内置终端（⌘J）与终端捷径（可录制、可参数化、密码走 Keychain）
- 文件树、Git 状态标记与分支显示
- 界面皮肤、工作区壁纸、字体与缩进等编辑器偏好
- 命令行工具 `me`（设置 → 终端 → 命令行工具）：`me file.txt` 打开文件，`me .` 打开目录，`me -w file.txt` 等待文件关闭。目标不存在且上级目录存在时会打开空白草稿，保存后才创建文件。升级时会保留此前由应用安装的 `muse-editor` 和 `qe`；检测到已有同名命令时不覆盖，也不修改 shell 配置。可用 `command -v me` 确认当前终端解析到的命令。
- 独立 Sparkle 自动更新通道

## 语言服务器

智能功能（补全、跳转、重命名、诊断、类型提示）由 LSP 语言服务器提供，需按语言自行
安装；未安装的语言仍有语法高亮等基础能力。支持 Swift、Go、Rust、TypeScript、
JavaScript、Python、Ruby、Java、Kotlin、Bash 共 10 种。

```bash
go install golang.org/x/tools/gopls@latest   # Go
rustup component add rust-analyzer            # Rust
npm i -g pyright                              # Python
```

完整安装命令、验证方法与排查步骤见 [docs/LANGUAGE_SERVERS.md](docs/LANGUAGE_SERVERS.md)。

## 开发

```bash
xcodebuild -project Qeditor.xcodeproj -scheme QeditorUnitTests -destination 'platform=macOS' test
```

也可以直接打开 `Qeditor.xcodeproj`，选择 `Qeditor` scheme 运行。该 scheme 构建 `MuseEditor.app`。

## 产品边界

MuseEditor 的编辑器代码层移植自 Xedit（WillDeep），但 Agent 模式已被完整移除：
Agent 窗口、侧栏面板、专家圆桌、桌宠、手机网关、Computer Use、Skills/MCP/工具、
工作流引擎、远程运行时与 some.im 账号体系都不在本仓库里。

MuseEditor 沿用原 Bundle ID `im.some.qeditor`、应用偏好域和 Sparkle 更新通道（`app_id=qeditor`）。
它不读取或迁移 Xedit 的设置和用户数据。

当前版本：`2.7.0-rc3`
