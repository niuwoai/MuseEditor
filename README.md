# Qeditor

Qeditor 是一个原生、纯本地的 macOS 代码/文本编辑器。

它只做编辑：没有 AI、没有 Agent、没有登录账号、没有云同步、没有浏览器自动化，也没有常驻后台服务。除独立的 Sparkle 软件更新检查外，Qeditor 不主动联网。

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
- 命令行工具 `qe`：`qe file.txt` 打开文件、`qe .` 打开目录（设置 → 终端 → 命令行工具）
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

也可以直接打开 `Qeditor.xcodeproj`，选择 `Qeditor` scheme 运行。

## 产品边界

Qeditor 的编辑器代码层移植自 Xedit（WillDeep），但 Agent 模式已被完整移除：
Agent 窗口、侧栏面板、专家圆桌、桌宠、手机网关、Computer Use、Skills/MCP/工具、
工作流引擎、远程运行时与 some.im 账号体系都不在本仓库里。

Qeditor 使用独立 Bundle ID `im.some.qeditor`、独立 UserDefaults、独立沙盒容器和独立
Sparkle feed（`app_id=qeditor`）。它不会读取或迁移 WillDeep/Xedit 的设置和用户数据。

当前版本：`2.3.0-rc3`
