# Product Overview

> 最后更新：2026-12-02 | 当前版本：v2.7.0-rc3

## 项目简介

MuseEditor（原 Qeditor）是一个原生、纯本地的 macOS 代码/文本编辑器，面向需要一个趁手、开箱即用、
不联网不打扰的本地编辑器的开发者与写作者。

2.0 起，编辑器代码层整体移植自 Xedit（WillDeep）的编辑器部分，Agent 模式被完整移除。

## 核心功能

- 多标签、多窗口编辑，标签与会话恢复
- 中文输入法组词期间暂停异步高亮写回与延迟编辑刷新，保护五笔等输入法的候选会话，
  选字上屏后恢复处理；高亮结果同时校验文本版本，原地更新同一份正文的语法属性，保留选区与滚动位置
- 语法高亮 + LSP 语言服务（补全、悬停、定义/声明/实现跳转、引用、重命名、
  诊断、文档与工作区符号、内联提示、折叠）
  - 已接入：Swift（sourcekit-lsp）、Go（gopls）、TypeScript/JavaScript
    （typescript-language-server）、Rust（rust-analyzer）、Python（pyright）、
    Ruby（ruby-lsp）、Java（jdtls）、Kotlin（kotlin-language-server）、
    Bash（bash-language-server）
  - 服务器由用户自行安装，未安装的语言只保留本地正则高亮；
    安装与排查见 [docs/LANGUAGE_SERVERS.md](docs/LANGUAGE_SERVERS.md)
  - 查找语言服务器时会先问一次登录 shell 要 PATH 并缓存：GUI 启动的 app 只有
    `/usr/bin:/bin:/usr/sbin:/sbin`，而 gopls / rust-analyzer / npm 全局包都装在
    用户目录下，不这样做从 Dock 启动就找不到它们
  - 注册表在 `EditorLanguageServiceRegistry.all`；注意 `arguments` 是整条配置
    共享的，同一语言不要塞多个启动参数不同的候选 server
- 命令面板、快速打开、跳转行、符号跳转；“转到符号”打开后输入框自动获得焦点，
  当前文件符号即时模糊筛选，工作区 LSP 结果异步补充并自动去重
- 查找替换、分栏对照、专注模式、检查器（缩略图 / 大纲）
- 行号 gutter 支持方法、类和配置区块的点击折叠/展开；命中测试按可见行片段定位，
  不受正文字号和编辑区内边距影响，折叠箭头与正文布局同步更新
- 行号与当前行高亮默认开启；升级迁移版本随编辑器设置 JSON 一起持久化，旧版进程若
  再次保存关闭状态会丢掉版本字段，新版下次启动便会自动重试；迁移完成后仍尊重用户
  在新版中的手动选择；自动化测试使用独立偏好域，不会改写正式应用设置
- Markdown 实时预览
- 内置终端与终端捷径（录制、参数化、凭据走 Keychain）
- 文件树、Git 状态标记与分支显示
- 命令行 `me`：`me file` / `me .` 打开文件或目录。`me -w file`（`--wait`）阻塞到对应标签或窗口关闭，
  可作为 git / crontab 的 `$EDITOR`。目标文件不存在且上级文件夹存在时，打开具名空白草稿；保存时才创建文件，不覆盖后来出现的同名文件。
  新安装只创建 `~/.local/bin/me`；升级会保留应用此前安装的
  `muse-editor` 和 `qe`，并在检测不到同名命令时补上 `me`。应用不会改动 shell 别名、函数或配置。
  等待通过既有的 `~/Library/Application Support/Qeditor/qe-wait/*.qewait` 票据文件协调（见
  `QeWaitCoordinator.swift`）。应用正常退出时放行等待方，崩溃时命令行工具自行检测并退出。
- Finder 文档类型关联：除系统通用文本、源码与 JSON 类型外，明确注册 Markdown、YAML、
  TOML、环境/配置文件、扩展 JSON、GraphQL、Protocol Buffers、Terraform/HCL、Vue、
  Svelte、Astro、Diff/Patch 等文本格式；保持 `Alternate` 排位，不主动覆盖默认应用
- 界面皮肤、工作区壁纸、字体与缩进偏好；新安装默认使用“烽火石墨”皮肤，显示行号并
  高亮当前行
  - 正文字形排版框、插入光标与当前行背景共用居中的垂直基准；调整行高后，字符不会再
    偏在高亮行的下半部
  - 编辑器主题自带背景/前景/语法配色；选区使用各主题显式指定、经过语法色对比检查的
    专属底色，同名符号高亮与括号匹配仍由主题背景按面积分档推导。不要退回
    `NSColor.selectedTextBackgroundColor`——它跟的是窗口外观而不是主题，深色主题配浅色
    系统外观时就是一块白底，会把正文糊掉
  - LSP 内联提示由文本视图顶部的透明、鼠标穿透 overlay 绘制，因此拖选一段代码时
    选区底色不会再盖掉类型提示；提示文字使用当前编辑器主题的类型语义色
- 独立 Sparkle 自动更新
- 独立的轻量科幻风应用图标：暖白底上的黑色编辑括号包围橙红创作焦点，
  在 Dock 小尺寸下仍保持清晰轮廓

## 明确不做

- AI 或 Agent（Agent 窗口、圆桌、桌宠、Computer Use、Skills/MCP/工具、
  工作流引擎、远程运行时均已移除）
- 登录、账号或订阅（some.im 账号体系已移除）
- 云同步与旧设置迁移
- 手机网关、浏览器自动化
- 通用使用行为遥测和常驻后台服务

## 技术栈

- Swift 5 + SwiftUI + AppKit
- SwiftTerm（内置终端）
- Sparkle 2（自动更新）
- macOS 13.7+

## 性能验证

- 提供独立的 Release 性能基线方案，使用生成文本测量生产函数与组件，不读取真实用户文档或启动外部语言服务器。
- `ruby scripts/run_performance_baseline.rb` 保存原始样本、JSON/Markdown 报告和测试日志，可通过 `--compare` 比较历史结果；普通单元测试默认跳过采样。
- `2.4.0-rc4` 优化查找缓存命中、行号索引构建、本地折叠解析与折叠入口查询。完整测试通过 39 个套件、389 项。同机 Release 与 rc3 比较通过：20001 行行号索引重建中位数由 2.793 降为 0.302 毫秒，本地折叠解析由 43.948 降为 0.873 毫秒，折叠缓存重建由 186.785 降为 2.051 毫秒，空查询缓存由 0.247 降为 0.0003 毫秒。这是本机两轮观测，不是稳定提速承诺；行号和折叠仍在缓存失效后全文重建，输入法、折叠布局与标签滚动恢复保留。
- `2.4.0-rc3` 针对全文/窗口高亮的区间冲突检查和 LSP 语义 token 的行位置复用减少重复工作，保留规则优先级、语义覆盖和 UTF-16 范围行为；新增 14 项回归测试，完整重跑通过 36 个套件、363 项测试。同机 Release 的 48 个案例、432 个样本及历史比较通过；20001 行全文高亮中位数由 77650.857 降为 161.479 毫秒，语义解码由 20546.765 降为 3.395 毫秒。原始比值受两轮运行状态影响，不作为稳定提速承诺，详见性能基线文档。
- 首次有效基线已在 Apple M2 的 arm64 Release 构建完成：48 个案例、432 个测量样本全部通过；配套完整项目重跑通过 34 个套件、349 项测试。
- 首轮实测结果、验证记录及测量限制见 [性能基线](docs/performance-baseline.md)；组件耗时不等于真实输入延迟，尚未采样的场景不作为已验证结论。

## 场景结构

- 主场景：`WindowGroup(id: "editor-window")` —— 普通启动直接落到编辑器窗口
- URL 场景：`WindowGroup(for: URL.self)` —— 「打开文件夹…」与 CLI 传入路径开新窗口
- 终端捷径编辑器：`WindowGroup(for: TerminalShortcutEditorRequest.self)`
- 设置：`Settings`，只有「编辑器 / 终端 / 更新」三组

> 主场景之外的场景**不要**声明 `.handlesExternalEvents(matching: ["*"])`：
> 那会把普通启动路由到 value-based 场景，没有 payload 就一个窗口都不开。
> 菜单命令也只在主场景挂一次，否则菜单项会重复。

## 数据与网络

- Bundle ID：`im.some.qeditor`
- 设置：沿用原 Qeditor 的 UserDefaults 和应用支持目录
- 凭据：终端捷径密码存 Keychain（`EditorCredentialStore`）
- 文件权限：仅用户主动选择的文件与文件夹
- Sparkle 更新继续使用原 `app_id=qeditor` 通道
- 「设置 → 更新」可开启默认关闭的[性能报告](docs/PERFORMANCE_REPORTS.md)，接收端标识为 `museeditor`。
- 发布：通过本机 new83d 统一发布引擎完成 Developer ID 签名、公证、DMG、OSS 上传与
  some.im Sparkle appcast 更新
