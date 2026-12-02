# Changelog

## [2.7.0-rc4] - 2026-12-02

### Fixed

- `me` 和 `me -w` 打开不存在的文件时先创建空文件再交给系统打开；窗口已关闭或应用未运行时同样可用。

## [2.7.0-rc3] - 2026-12-02

### Fixed

- `me` 和 `me -w` 能打开不存在的文件为具名空白草稿，首次保存才创建文件；同名文件已由其他程序创建时不覆盖。

## [2.7.0-rc2] - 2026-12-02

### Fixed

- 稳定发布回归测试：按实际视口放置回删测试的光标，并让偏好清理与断言在同一 actor 上执行。保留 `me` 默认命令和旧入口兼容。

## [2.7.0-rc1] - 2026-12-02

### Added

- 命令行工具以 `me` 作为默认入口，继续支持打开文件、打开目录和 `--wait`。升级时沿用已有的 MuseEditor 自有命令 `muse-editor` 和 `qe`，遇到同名命令不覆盖。

## [2.6.0-rc2] - 2026-12-02

### Fixed

- 编辑区宽度跟随 AppKit 布局，避免窗口重新激活或回删换行时，正文在两种宽度之间重排。
- 同一份正文的语法高亮和语义标记直接更新属性，避免整篇替换导致光标、选区和滚动位置跳动。

## [2.6.0-rc1] - 2026-11-27

### Added

- 在「设置 → 更新」加入默认关闭的性能报告开关。开启后，编辑器主进程持续高 CPU 时可按限额分享 CPU 测量和脱敏调用栈。

## [2.5.0-rc1] - 2026-11-27

### Changed

- 将应用显示名、安装产物和可执行文件改为 MuseEditor，沿用原 Bundle ID、设置和 Sparkle 更新通道。
- 新安装的命令行工具使用 `muse-editor`，保留 `--wait` 行为以及已安装的 `qe` 兼容入口。

## [2.4.0-rc4] - 2026-11-24

### Fixed

- 查找匹配在正文赋值时失效缓存，重复读取不再计算全文哈希；空查询直接返回，保持 UTF-16 匹配范围及替换、标签切换行为。
- 行号索引改为固定块 `NSString.getCharacters` 扫描，保留只按 LF 分行、尾部 LF 不新增索引项及文本通知失效；直接遍历 `String.UTF16View` 的中间实现已测明变慢，不作为最终算法。
- 折叠入口按起始行索引，避免每个可见行遍历所有折叠区间，重复起始行仍使用首项。
- 本地折叠解析复用固定正则；大括号语言在整行均为 ASCII 时直接扫描字节，非 ASCII 行仍按 Swift Character 计算列号。折叠区间、列号、跨行注释和排序不变。
- 补充缓存失效、换行/Unicode、块边界、折叠入口优先级与大括号旧算法差分回归测试，并用既有 Release 基线比较组件耗时。

## [2.4.0-rc3] - 2026-11-24

### Fixed

- 高亮匹配直接查询已占用区间是否相交，避免为每次匹配构造临时集合和完整交集；全文与窗口高亮保持原有规则优先级及语义颜色覆盖。
- LSP 语义 token 解码复用本次文本的行位置，避免为每个 token 从头扫描；保持 UTF-16、换行、列位置钳制和 token 范围截断规则。
- 增加高亮优先级与语义 token 解码边界回归测试，并使用既有 Release 基线比较组件耗时。

## [2.4.0-rc2] - 2026-11-23

### Changed

- 建立独立 Release 性能基线方案，使用生成文档测量生产实现的文本处理、查找、布局、折叠和 LSP 数据转换开销；校验离屏滚动几何及标签视口恢复，断言失败立即停止采样。
- 新增 Ruby 基线运行器，保存原始样本、JSON/Markdown 报告与测试日志，支持与历史报告比较；默认单元测试跳过性能采样。
- 补充性能审查及基线方法文档，区分组件耗时与真实交互延迟，不将未采样路径标为已验证。
- Debug 与 Release 测试均使用每次运行独立的偏好域及终端捷径临时目录，覆盖编辑器、终端设置、最近项目与会话，正常退出时清理本次测试数据；现有测试清理同步使用隔离域。

## [2.4.0-rc1] - 2026-09-28

### Added

- `qe -w` / `qe --wait`：打开文件后阻塞，直到 Qeditor 里对应的标签或窗口关闭才以 0 退出，
  可作为 git、crontab、WillDeep CLI 等工具的 `$EDITOR`（例如 `export EDITOR="qe -w"`）。
  多个文件时等全部关闭；命令名以 `_wait` 结尾（如软链 `qe_wait`）时默认等待。
  不会自动保存，关闭前是否保存由用户决定。
- 等待机制为票据文件：qe 在 `~/Library/Application Support/Qeditor/qe-wait/` 写入
  `<uuid>.qewait`（realpath 规范化后的路径 + qe 的 PID），Qeditor 监视该目录并在确认、
  打开、关闭时更新或删除票据。同一文件可被多个 qe 同时等待；`/tmp`、`$TMPDIR` 等经
  符号链接的路径两端都按 realpath(3) 比较。
- Qeditor 正常退出时放行全部等待方；Qeditor 崩溃时 qe 发现编辑器进程消失以 1 退出，
  30 秒内无人确认（未运行新版 Qeditor）也以 1 退出；Ctrl-C 清理票据后以 130 退出。
- 已安装的 `qe` 会在新版 Qeditor 启动时自动刷新为支持 `-w` 的脚本；不带 `-w` 时行为不变。

## [2.3.0-rc18] - 2026-09-06

### Fixed

- 修复中文组词期间异步语法高亮整篇替换文本、导致候选框消失并遗留五笔原始编码的问题；
  高亮写回和延迟编辑任务在执行时检查组词状态，过期高亮不得覆盖较新的文本。
- 增加真实 NSTextView 输入回调下的五笔组词回归测试，覆盖高亮完成、前一按键的延迟任务
  与候选字替换，避免只手动模拟文本变化通知而遗漏输入法时序。

## [2.3.0-rc17] - 2026-09-03

### Fixed

- 将测试进程的编辑器设置迁移到独立 `UserDefaults` 域，并串行执行持久化测试，避免完整
  测试并发改写正式应用偏好；迁移版本提升到 2，确保已受 rc16 测试污染的安装也会重新
  默认开启行号与当前行高亮。

## [2.3.0-rc16] - 2026-09-02

### Fixed

- 将行号与当前行高亮的迁移完成版本写入编辑器设置 JSON；旧版进程若在发布测试后再次
  保存关闭状态，会同时丢掉新版字段，rc16 下次启动便会重新迁移，避免独立偏好标记被
  同 bundle ID 的测试宿主提前消耗。

## [2.3.0-rc15] - 2026-09-02

### Fixed

- 将行号与当前行高亮的升级迁移改用独立的正式发布标记，避免同 bundle ID 的开发构建
  提前消耗旧标记后，已安装旧版再次写回关闭状态，导致正式升级仍不显示这两项。

## [2.3.0-rc14] - 2026-09-02

### Fixed

- 行号与当前行高亮现在不仅对全新设置默认开启，还会在升级时执行一次迁移，修复旧版持久化
  设置导致安装新版本后仍隐藏行号或当前行高亮的问题；迁移后用户仍可自行关闭这两项。

## [2.3.0-rc13] - 2026-09-02

### Fixed

- 修复生产字体与编辑区内边距下，点击 gutter 折叠三角会被错误解析到行内第二个字符、
  因而没有触发方法、类或配置区块折叠的问题；命中测试现在按鼠标所在行片段的首字符
  解析逻辑行，并保持软换行续行不可误触。

## [2.3.0-rc12] - 2026-09-02

### Fixed

- 修复点击行号左侧折叠三角后只改变箭头方向、方法/类/配置区块正文仍保持展开的问题。
  编辑器现在显式使用现有折叠算法依赖的 TextKit 1 布局链，并由文本视图自身持有行片段
  布局职责；折叠会立即压缩隐藏行，展开会恢复原始行高。

## [2.3.0-rc11] - 2026-09-02

### Fixed

- 修正启用行高与当前行高亮后正文字符在行框内明显偏下的问题；普通文本行现在按字体的
  ascender / descender 将字形排版框垂直居中，文字、插入光标和当前行背景使用一致的
  垂直基准。

## [2.3.0-rc10] - 2026-09-02

### Added

- 为 Markdown、YAML、TOML、环境与配置文件、扩展 JSON、GraphQL、Protocol Buffers、
  Terraform/HCL、Vue、Svelte、Astro 及补丁文件增加明确的 macOS 文档类型关联；这些格式
  现在会稳定出现在 Finder 的“打开方式”候选中，同时继续使用 `Alternate` 排位，不抢占
  用户已有的默认应用。

## [2.3.0-rc9] - 2026-08-25

### Changed

- App Icon 更新为暖白底、黑色编辑括号与橙红焦点节点的新方案；强化小尺寸下的轮廓辨识度，
  并用“结构包围创作焦点”表达 Qeditor 的编辑器定位。

## [2.3.0-rc8] - 2026-08-24

### Changed

- 新安装或没有已保存编辑器设置时，默认启用“显示行号”和“高亮当前行”，并使用
  “烽火石墨”界面皮肤及其推荐的 Ember 编辑器主题；已有用户偏好保持不变。

## [2.3.0-rc7] - 2026-08-21

### Fixed

- **“转到符号”弹窗打开后键入字符仍落到编辑器正文**。输入框此前在弹窗挂载的同一轮
  事件中同步抢焦点，AppKit 随后可能把正文编辑器恢复为第一响应者。现在延后一轮主队列，
  等输入框真正加入窗口后再获取焦点，打开弹窗即可直接键入查询。
- **符号筛选被工作区 LSP 查询的 160ms 防抖挡住**。现在当前文件符号会随键入立即做
  大小写不敏感的模糊匹配；工作区结果完成后再追加，并去除当前文件中的重复项，不再用
  加载中的空结果覆盖本地匹配。

## [2.3.0-rc6] - 2026-08-20

### Fixed

- **选中文本后，内联类型提示消失**。提示此前在 `NSTextView.drawBackground` 阶段
  绘制，而 AppKit 随后才绘制选区底色；提示数据其实还在，只是整块被选区盖住了。
  现在提示改由文本视图顶部的透明 overlay 绘制，overlay 不参与文本布局、鼠标事件
  直接穿透，因此拖选、点按和编辑行为不变，类型提示在选区内仍保持可见。
- **不同主题的选区对比度继续收紧**。Paper、Graphite、Harbor、Ember 不再共用
  「深底 22% / 浅底 14%」两档推导值，而是分别使用经过正文与六类语法色对比检查的
  专属底色；最低语法色对比度由约 2.76 提升到 3.6 以上，正文对比度保持 7.0 以上。
  内联提示也从 gutter 灰改为主题的类型语义色，在各主题选区上保持清晰。

### Changed

- 更新产品概览中的发布状态，记录已接入的签名、公证、OSS 与 Sparkle appcast 流水线。

## [2.3.0-rc5] - 2026-08-18

### Fixed

- **深色主题下选中文字，整段被刷成白底、字看不清**。选区底色一直取系统的
  `NSColor.selectedTextBackgroundColor`，而这个颜色跟的是**窗口外观**，不是编辑器
  主题：系统在浅色外观、编辑器用 Graphite / Ember 这类深色主题时，黑底上糊一层近乎
  白的填充，只好再把前景强行改成 `selectedTextColor` 才勉强能读——代价是选中范围内
  的语法高亮全被抹平。
  现在选区底色改为从主题背景推导：深底往白里推 22%、浅底往黑里压 14%，只挪一档，
  看得出选区边界就够（Graphite `#1F2227` → 约 `#505357`，Paper `#FBFAF7` → 约
  `#D8D7D4`）。同时不再覆盖前景色——底色既然还是这套主题的底色，为它挑好的关键字、
  字符串、注释配色在选区里照样读得清，选中和没选中只差一层浅浅的底。
- **括号匹配与「同名符号出现处」高亮同病同治**。两处也是拿系统选中色调透明度
  （0.55 / 0.32），深色主题下同样白花花两块，括号字符发虚。现在一并改为主题推导，
  并按「面积越小越跳」分三档：选区 22%/14% < 符号高亮 30%/20% < 括号匹配 38%/26%
  （Graphite 括号约 `#747679`、符号约 `#626468`；Paper 对应约 `#BAB9B7` / `#C9C8C6`）。
  语言服务里「读 / 写」两类符号高亮仍用橙色与强调色的低透明度语义色，不受影响。
- **换主题后旧高亮底色残留**。括号匹配与符号高亮是写进 layout manager 的
  temporary attribute，改吃主题色之后不再随外观自动重绘，切主题得等下次光标移动
  才自愈。现在 `applyAppearance` 收尾时按新主题重画一次，切换即时生效。

## [2.3.0-rc4] - 2026-08-18

### Fixed

- **npm / gem 系的语言服务器全都起不来**（TypeScript、JavaScript、Python、Bash、Ruby）。
  rc3 修好了「找得到服务器」，但启动子进程时仍让它继承应用自己的受限 PATH。
  原生二进制（gopls、rust-analyzer、sourcekit-lsp）不在乎环境，所以 Go 一切正常；
  而这几家的服务器是脚本，shebang 是 `#!/usr/bin/env node`（或 ruby），在
  `/usr/bin:/bin:/usr/sbin:/sbin` 下根本找不到解释器，进程起来即失败、且没有任何提示。
  现在启动语言服务器时注入完整 PATH（登录 shell 的 PATH + 兜底目录，去重后合并）。
  实测：访达启动、应用 PATH 全程 `/usr/bin:/bin:/usr/sbin:/sbin`，打开 .ts 文件后
  typescript-language-server 起了 7 个进程，Structure 面板正确列出 interface 与函数符号。

## [2.3.0-rc3] - 2026-08-18

### Fixed

- **从 Dock / 访达启动时，Go 与 Rust 的语言服务根本起不来**。macOS 下 GUI 启动的
  应用不读 `.zshrc`，拿到的 PATH 只有 `/usr/bin:/bin:/usr/sbin:/sbin`，而 `gopls`
  装在 `~/go/bin`、`rust-analyzer` 在 `~/.cargo/bin`、npm 全局包在 nvm 的 node 版本
  目录 —— 一个都不在里面。表现就是终端里命令好好的，双击图标启动的编辑器却说没装。
  现在查找语言服务器时会先问一次登录 shell（`$SHELL -lc 'printf %s "$PATH"'`）拿到
  真实 PATH 并缓存（`static let` 惰性求值，每进程一次）；兜底路径也补上了
  `~/go/bin`、`~/.cargo/bin`、`~/.local/bin`。
  实测对照（均由访达启动、PATH 全程 `/usr/bin:/bin:/usr/sbin:/sbin`）：
  修复前打开 Go 文件 gopls 进程数 0，修复后 14。

### Added

- `docs/LANGUAGE_SERVERS.md`：十种语言的安装命令、工作区标记为何影响速度、
  三种验证方式，以及「终端里装好了但编辑器找不到」的完整排查步骤。
- `LanguageServerExecutableResolverTests`：覆盖已安装服务器的解析、未安装时返回
  nil（而不是退化成裸命令名）、绝对路径候选的可执行性校验。

## [2.3.0-rc2] - 2026-08-18

### Fixed

- **切换标签后正文丢失**（2.1.0-rc5 引入的回归，数据丢失级别）。rc5 为了识别
  SwiftUI 的滞后回声，记录了最近若干次推给 SwiftUI 的文本哈希，但没有在换文档时
  清空这份历史。切回标签 A 时，A 的正文因为此前被发布过而命中哈希、被判成回声，
  于是 `sourceText` 取了 `textView.string` —— 那是标签 B 的内容，B 覆盖了 A，
  随后 `textDidChange` 又把它写回 A 的 tab 模型，A 的代码就真没了。
  现在换标签时清空发布历史，且换标签一律以传入的正文为准，不做任何回声推断；
  回声窗口也从 8 收到 4，缩小「内容碰巧相同」的误判面。
- 新增 `TabSwitchContentIntegrityTests`：覆盖来回切换、以及两个标签内容完全相同
  （哈希误判的温床）的情况。

## [2.3.0-rc1] - 2026-08-18

### Added

- 语言服务新增六种语言：Rust（rust-analyzer）、Python（pyright）、Ruby（ruby-lsp）、
  Java（jdtls）、Kotlin（kotlin-language-server）、Bash（bash-language-server）。
  连同原有的 Swift / Go / TypeScript / JavaScript，共 10 种语言可用完整的
  21 项能力（补全、悬停、跳转、引用、重命名、诊断、符号、内联提示、折叠……）。
  服务器由用户自行安装，未安装的语言仍保留本地正则语法高亮。
- `LanguageServiceRegistryTests`：锁住注册表的语言覆盖、一种语言只由一个 server
  接管、以及各 server 的启动命令行。

### Notes

- 每种语言只登记一个候选可执行文件：`arguments` 是整条配置共享的，而各家
  server 的启动方式并不一致（`pyright-langserver` 要 `--stdio`、`pylsp` 传了会
  报错；`solargraph` 要 `stdio` 子命令、`ruby-lsp` 不要）。混在一个候选数组里
  必然有一方起不来，因此 Python 选 pyright、Ruby 选 ruby-lsp。

## [2.2.0-rc4] - 2026-08-18

### Removed

- 清理 `Localizable.xcstrings` 中随 Agent 模式一起作废的死键：3453 → 1827 条
  （删除 1626 条），文件从 2.8MB 降到 1.6MB。判定方式是拿源码里所有
  `String(localized:)` 的 key 加上全部字符串字面量做并集，只删完全没有引用的，
  避免误伤 SwiftUI 以文本字面量为 key 的条目。
- 删除两处只有定义、没有任何使用方的本地化死代码：`L10n.ExecutionAgent`
  （选择「本轮由谁执行」，属 Agent 委派功能）与 some.im 浏览器登录密钥缺失提示。

### Changed

- 至此 `Qeditor/` 与测试目录下的 WillDeep 残留全部归零，包括 `xcstrings` 的
  key 名与 comment。

## [2.2.0-rc3] - 2026-08-18

### Fixed

- 命令行工具的三条文案：上一版的机械替换把命令名写成了 `qeditor`（实际是 `qe`），
  且新增的说明文案没有译文、在中文界面下显示英文。现已按 `qe file.txt` 的实际
  用法重写，并补齐 en / zh-Hans / ja / es / fr 五种语言。

## [2.2.0-rc2] - 2026-08-18

### Fixed

- 界面上仍在自称 WillDeep。命令行工具安装完成后的中文提示写着「试试 willdeep」，
  是因为上一版只改了源码里的英文 defaultValue，没动 `Localizable.xcstrings` 里
  已有的各语言译文。

### Changed

- 全仓清除 WillDeep 品牌残留（`Qeditor/` 与测试目录下已归零）：
  - `Localizable.xcstrings` 中 469 处译文；只改值不改 key，避免丢掉既有翻译
  - 源码 `defaultValue` 文案、`NSLog` 前缀 `[WillDeep]` → `[Qeditor]`
  - 打开面板提示语、终端捷径落盘目录名、ZMODEM 提示文案
  - 类型名 `WillDeepTextView` → `QeditorTextView`、
    `WillDeepKeychainStore` → `QeditorKeychainStore`（文件同步改名）
  - 主窗口 frame autosave 名 `WillDeepMainWindow` → `QeditorMainWindow`；
    代价是窗口位置会重记一次

## [2.2.0-rc1] - 2026-08-18

### Added

- 命令行工具 `qe`：`qe file.txt` 在 Qeditor 里打开文件，`qe .` 打开当前目录，
  不带参数则只激活应用。安装入口在「设置 → 终端 → 命令行工具」，
  装到 `~/.local/bin/qe`，不需要管理员权限。
  （机制沿用 Xedit 的 `CommandLineToolInstaller`，原先装的是 `willdeep` 并指向
  `/Applications/WillDeep.app`；现已改名并指向 `/Applications/Qeditor.app`。
  原来承载安装按钮的「工具」页属于 Agent 设置组、已随 Agent 模式移除，
  所以入口重新挂到了终端页 —— `qe` 本来就是终端里用的。）

## [2.1.0-rc6] - 2026-08-18

### Fixed

- 编辑之后内联类型提示消失、而且再也不回来。此前的策略是「一编辑就把提示藏起来，
  等语言服务回新数据再重建」，有两个后果：敲一个字提示就消失、要等 sourcekit-lsp
  往返才重现（主观上就是「没解析了」「解析好慢」）；更糟的是敲完又删回原样时，
  LSP 回的数组与旧值完全相同，`didSet` 的值比较直接 return，提示永久不再出现。

### Changed

- 内联提示改为**跟随编辑位移**：通过 `NSTextStorageDelegate` 拿到 `editedRange` 与
  `changeInLength`，把提示位置挪一格即可 —— 撑开用的 `.kern` 是字符属性，
  NSTextStorage 自动让它跟着字符走，无需重排。落在编辑范围内的提示才丢弃，
  等语言服务回权威数据。编辑时提示不再消失，也不必等 LSP 往返。
  该回调只读地调整自己的数组，绝不回写 textStorage（那正是先前把插入点顶到
  文件末尾的那类操作）。

## [2.1.0-rc5] - 2026-08-18

### Fixed

- 打字时光标跳到文件末尾（第二处根因，同样是 Xedit 移植过来的既有缺陷）。
  两条独立路径都会拿**旧文本**整篇替换 textStorage，抹掉刚敲的字并让 AppKit 把
  插入点重置到末尾：
  - 全量语法高亮的异步 completion 只校验 `highlightGeneration`，不校验内容。
    高亮是后台算的，期间用户完全可能又敲了几个字。旁边 viewport 版的
    `applySpans` 一直有 `textView.string == source` 这道校验，全量版漏了 —— 补上。
  - SwiftUI 的 View 是值类型快照，连续快速输入时 `updateNSView` 拿到的 `text`
    会滞后于 textView 的真实内容，而原判断 `textView.string != text` 把这种滞后
    当成「外部改了文本」。现在记录最近 8 次推给 SwiftUI 的文本哈希来识别回声：
    是回声就不当外部改动；因语义 token / 高亮 revision 变化而重刷时，改用
    textView 的真实内容作为源。

## [2.1.0-rc4] - 2026-08-18

### Fixed

- **打字时光标跳到文件末尾**（真正的根因，从 Xedit 移植过来的既有缺陷）。
  `updateNSView` 触发 `applyText` 的条件里除了 `textView.string != text`，还包括
  `highlightRevisionChanged` / `semanticTokensChanged` 等 —— 也就是说用户正在打字、
  文本早已同步的情况下，只要语言服务的语义 token 回包，也会整篇替换一次 textStorage。
  而 `applyText` 写死 `preserveViewport: false`（注释假设自己只在换文件时被调用），
  于是选区不被恢复，`setAttributedString` 把插入点重置到文档末尾。间歇性只是因为
  它取决于 LSP 回包落在哪两次击键之间。现在按「内容是否真的变了」决定：内容与当前
  一致时视为原地重刷，保住插入点与滚动位置。
- 收紧选区跳变取证的过滤条件（跳距须大于 1），避免把回车这类正常前进记成跳变。

## [2.1.0-rc3] - 2026-08-18

### Fixed

- 继续追打字时光标跳到文件末尾。rc2 的「存一份 `selectedRanges` 再放回去」不但没治好，
  反而添了新伤：保存的 range 在文本长度变化后可能越界，被 AppKit clamp 到末尾，等于
  亲手把光标送到结尾。现在改为让整条输入路径对 textStorage **零写入**：
  - `invalidateInlayHintSpacing()` 只停止绘制，不再清 kern、不再碰选区；
  - `applyInlayHintSpacing()` 在「等新数据」期间直接返回，打字时的高亮替换不再重排；
  - `replaceTextStorage` 里的重建挪到选区恢复**之后**执行。

### Added

- 选区跳变取证开关（默认关闭）。用 `QEDITOR_LOG_SELECTION_JUMPS=1` 启动后，插入点被
  从文档中间甩到末尾时会把调用栈写进 Console，用于定位这类间歇性问题。

### Changed

- 清空从 Xedit 带来的三项 entitlement：`disable-library-validation`（为 WillDeep 捆绑的
  ONNX Runtime 放宽库验证）、`keychain-access-groups` 的 `com.willdeep.app` 与
  `com.someim.shared`。Qeditor 都用不到，其中 keychain 组还会强制要求 provisioning
  profile、挡住 Developer ID 直签。终端捷径密码走既有的 legacy Keychain 降级路径。

## [2.1.0-rc2] - 2026-08-18

### Fixed

- 打字时光标会突然跳到文件末尾。inlay hints 的撑开逻辑挂在全量高亮替换路径上，
  每敲一个键都要跑一趟全文 `removeAttribute(.kern)` + `ensureLayout`，在输入过程中
  扰动了插入点。现在：没有提示要撑开、也没有历史 kern 要清时整段跳过；确实要改
  属性时前后自己存取一次 `selectedRanges`；`ensureLayout` 只在真的撑开了才调。
- 右侧「结构」面板不停闪动。`refreshEditorLanguageServiceOutline()` 每次调用都无条件
  把状态切成 `.loading` 再异步换回 `.available`，而它在打字、光标移动、诊断回包等
  多条路径上被反复调用，面板就在空态和列表之间来回跳。现在同一文件已有可用大纲时
  不再退回 loading，结果与旧值相同时也不再重复发布。

## [2.1.0-rc1] - 2026-08-18

### Changed

- 内联类型提示（inlay hints）改为**推开文本**：用 `.kern` 在提示位置前一个字符上
  撑出空白，提示落进空白里，不再和代码叠在一起（`let a : Int = 1`，`= 1` 完整可见）。
  选 kern 而不是往 textStorage 插占位字符，是因为 `string` 的字符索引必须与磁盘
  文件、语言服务位置、查找结果、保存内容严格一致——插字符会让这一切错位。
  已验证：保存后文件逐字节不变，md5 与编辑前一致。
- 撑开后强制 `ensureLayout`，否则胶囊坐标会读到重排前的旧字形位置。
- 整篇 `setAttributedString`（换文件/重载）后重建撑开，语法高亮走 `addAttributes`
  不会洗掉 kern。
- 文本一被编辑就撤掉撑开并停止绘制（旧 location 已失效），等语言服务回新数据再重建。

## [2.0.0-rc4] - 2026-08-18

### Fixed

- 内联类型提示（inlay hints）不再是一块实心深灰糊在代码上。`withAlphaComponent`
  是**覆盖** alpha 而不是相乘，`foldedPlaceholderBackgroundColor` 本身已是 gutter 色
  的 12%，之前再调 `.withAlphaComponent(0.78)` 等于把它抬成 78% 不透明。现在保留
  原本的淡色、加圆角胶囊，并先铺一层编辑器底色作遮罩。

### Known issues

- inlay hints 仍与紧邻的代码在视觉上重叠：它只能画在 `drawBackground(in:)`
  里，也就是文本**下层**。NSTextView 是 layer-backed，`override func draw(_:)`
  不会被调用（试过，结果是提示整个消失）。要让提示盖住代码需要额外加一层
  overlay subview，或改排版把文本推开。

## [2.0.0-rc3] - 2026-08-18

### Fixed

- 空白文档里「高亮当前行」时，行号栏那侧的高亮块比编辑区内的矮一截，
  左右接不上。两侧的空文档分支各自估算行高，gutter 误用了比正文小 2pt 的
  行号字体；现在统一以正文字体为准，起点也统一到 `textContainerOrigin.y`。

## [2.0.0-rc2] - 2026-08-18

### Fixed

- 菜单在展开状态下会自己变样：约 10 秒后「显示」菜单里 AppKit 自动注入的
  「显示标签页栏」「显示所有标签页」「进入全屏幕」整组消失，「编辑」菜单的
  剪切/拷贝/粘贴/全选启用状态也会跳变。根因是菜单命令通过 `@FocusedObject`
  订阅了 `AppState` 的全量 `objectWillChange`，任何一次 publish 都会让 SwiftUI
  重建整棵菜单树，重建时系统标准项被丢弃。两处修复：
  - `refreshExternalFileStatus()` 不再无条件给 `hasExternalFileChanges` 赋值，
    消除 10 秒轮询里「值没变也 publish」的噪音；
  - 菜单改为通过 `focusedSceneValue` 订阅 Equatable 的 `EditorMenuState` 值快照，
    只在真正影响菜单可用性的字段变化时重建；动作执行时再从
    `EditorAppStateRegistry` 取当前聚焦窗口的 `AppState`。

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
