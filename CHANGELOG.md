# Changelog

## [2.0.0-rc1] - 2026-08-18

### Changed

- 代码层整体改由 Xedit（WillDeep 1.272.0-rc2）的编辑器移植而来，替换掉此前自研的
  轻量编辑器实现：语法高亮、LSP 语言服务、命令面板、快速打开、符号跳转、查找替换、
  分栏、Markdown 预览、内置终端与终端捷径、Git 状态、工作区壁纸与界面皮肤等能力
  一次到位。App 图标、bundle id（`im.some.qeditor`）与 Sparkle 更新通道沿用 Qeditor 自己的。

### Removed

- 完整移除 Agent 模式：独立 Agent 窗口、侧栏面板窗口、专家圆桌窗口、桌宠、
  手机网关、Computer Use、Chrome 扩展宿主、Skills/MCP/工具/密钥管理、
  工作流引擎、远程运行时、some.im 账号体系与首启引导流程。
- 菜单去掉「切换 Agent」（⌥⌘A），命令面板去掉「切换 Agent」，
  编辑器标签栏去掉「进入 Agent 模式」悬浮胶囊，右键菜单去掉
  「加入 Agent 对话」「在 Agent 面板中提问」。
- 设置窗口只保留「编辑器 / 终端 / 更新」三组，AI、Agent 工具、运行时、集成、
  账号与设备、桌宠、Agent 外观等分组不再出现。

### Fixed

- 启动即进入编辑器窗口：主场景改为编辑器 `WindowGroup`，并去掉会把普通启动
  误路由到 URL 场景的 `handlesExternalEvents(matching: ["*"])`。
- 菜单命令只在主场景注册一次，修掉「文件 / 显示」菜单项重复两遍的问题。
- 更新检查的 `app_id` 与 appcast 订阅统一为 `qeditor`。

## [1.1.0-rc5] - 2026-08-15

### Fixed

- 抑制 macOS 新版 `DocumentGroup` 的文件浏览启动页，直接创建空白未命名编辑器。
- Debug 体验包启动时不自动运行 Sparkle，避免临时签名导致更新器错误弹窗。

## [1.1.0-rc4] - 2026-08-15

### Fixed

- 冷启动时通过 SwiftUI `newDocument` 动作创建空白未命名文档，并避免打开已有文件时额外新建空白页。

## [1.1.0-rc3] - 2026-08-15

### Fixed

- 撤销会错误弹出文件选择器的 AppKit 文档创建逻辑。
- 明确新建文档使用纯文本类型，同时继续支持打开常见文本和源码格式。

## [1.1.0-rc2] - 2026-08-15

### Fixed

- 直接启动 Qeditor 时自动打开空白未命名编辑器。
- 应用仍在运行但没有可见窗口时，点击 Dock 图标会新建空白编辑器。

## [1.1.0-rc1] - 2026-08-15

### Added

- 为 Qeditor 增加独立的轻量科幻风 App Icon，并提供完整 macOS 图标尺寸。

## [1.0.0-rc1] - 2026-08-13

### Added

- 建立独立 Qeditor macOS 应用、Bundle ID、沙盒容器和设置存储。
- 支持本地文本文件的新建、打开、编辑、保存、自动保存与原生撤销。
- 支持行号、自动换行、字体字号、缩进、编码、换行符和保存清理设置。
- 配置 `app_id=qeditor` 的独立 Sparkle stable 更新通道。

### Removed

- 移除 Agent、AI、登录、同步、终端、语音、Computer Use、浏览器扩展和服务端组件。
