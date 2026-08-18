# 语言服务器安装指南

Qeditor 的智能功能（补全、跳转定义、查找引用、重命名、诊断、类型提示……）来自
**LSP 语言服务器**。这些服务器是独立的第三方程序，Qeditor 不捆绑它们，需要你按语言
自行安装。

装了哪个语言的服务器，哪个语言就有智能功能；没装的语言仍然有语法高亮、大纲（正则
推断）、查找替换、多标签这些不依赖语言服务的能力。

## 一句话上手

按你常写的语言挑一行执行，重启 Qeditor 即可：

```bash
go install golang.org/x/tools/gopls@latest          # Go
rustup component add rust-analyzer                   # Rust
npm i -g pyright                                     # Python
npm i -g typescript typescript-language-server       # TypeScript / JavaScript
npm i -g bash-language-server                        # Bash / Shell
gem install ruby-lsp                                 # Ruby
brew install jdtls                                   # Java（另需 JDK 17+）
brew install kotlin-language-server                  # Kotlin
```

Swift 不用装——`sourcekit-lsp` 随 Xcode / Swift 工具链提供。

## 支持的语言

| 语言 | 服务器 | 安装命令 | 工作区标记 |
|---|---|---|---|
| Swift | `sourcekit-lsp` | 随 Xcode 或 Swift 工具链 | `Package.swift`、`.xcodeproj`、`.xcworkspace`、`compile_commands.json` |
| Go | `gopls` | `go install golang.org/x/tools/gopls@latest` | `go.work`、`go.mod` |
| Rust | `rust-analyzer` | `rustup component add rust-analyzer` | `Cargo.toml`、`Cargo.lock`、`rust-project.json` |
| TypeScript / JavaScript | `typescript-language-server` | `npm i -g typescript typescript-language-server` | `package.json`、`tsconfig.json`、`jsconfig.json` |
| Python | `pyright` | `npm i -g pyright` | `pyproject.toml`、`setup.py`、`setup.cfg`、`requirements.txt`、`Pipfile`、`.venv` |
| Ruby | `ruby-lsp` | `gem install ruby-lsp` | `Gemfile`、`.ruby-version`、`Rakefile` |
| Java | `jdtls` | `brew install jdtls` | `pom.xml`、`build.gradle`、`build.gradle.kts`、`settings.gradle`、`.project` |
| Kotlin | `kotlin-language-server` | `brew install kotlin-language-server` | `build.gradle.kts`、`build.gradle`、`settings.gradle.kts`、`pom.xml` |
| Bash / Shell | `bash-language-server` | `npm i -g bash-language-server` | `.git`、`.shellcheckrc` |

装好之后，这些语言都提供同一套能力：

补全 · 悬停文档 · 跳转定义 / 声明 / 类型定义 / 实现 · 查找引用 · 重命名 ·
诊断（错误与警告）· 文档符号与工作区符号 · 内联类型提示 · 代码折叠 ·
签名帮助 · 代码操作 · 格式化 · 文档高亮 · 选择范围 · 调用层级

## 工作区标记为什么重要

表格最后一列是「工作区标记」。打开一个文件时，Qeditor 会从文件所在目录**逐级向上**
查找这些标记，把**第一个命中的目录**作为工作区根交给语言服务器。

这直接决定智能功能的质量和速度：

- **在工程里打开**（能找到 `go.mod` / `Cargo.toml` / `package.json`……）——服务器能看到
  完整依赖和邻近文件，跨文件跳转、引用查找都准，速度也快。
- **打开孤立的单文件**（一路向上都没有标记）——只能拿文件所在目录当根。服务器缺少
  构建上下文，只能现场推断，**响应会明显变慢，部分能力（跨文件跳转、准确类型）也会
  退化**。

所以如果你觉得某个文件「智能提示反应特别慢」，先看它是不是躺在工程之外的孤立文件。
这不是编辑器卡，是语言服务器在没有上下文的情况下硬算。

## 验证是否生效

打开一个对应语言的文件，然后看这三处：

1. **状态栏**右侧显示识别出的语言（如 `Go`、`Swift`）。
2. **右侧检查器**（`⌥⌘I`）切到 `Structure`，应列出函数 / 类型；语言服务器没起来时
   这里显示「无结构」或只有正则推断的粗略结果。
3. 在变量或函数上**悬停**，应弹出类型和文档。

也可以直接看进程：

```bash
pgrep -fl gopls          # 换成你装的那个服务器名
```

打开对应语言的文件后应该能看到进程。语言服务是**按需启动**的——只有打开了该语言的
文件才会拉起，关掉一段时间后会回收。

## 排查：终端里明明装好了，编辑器却说没有

这是最常见的一类问题，根源在 macOS：

**从 Dock 或访达启动的应用，不会读 `.zshrc` / `.zprofile`。** 它拿到的 PATH 通常只有
`/usr/bin:/bin:/usr/sbin:/sbin`。而语言服务器几乎都装在用户目录下：

- `gopls` → `~/go/bin`
- `rust-analyzer` → `~/.cargo/bin`
- npm 全局包 → nvm 的 node 版本目录，如 `~/.nvm/versions/node/v22.12.0/bin`
- gem 二进制 → `~/.gem/ruby/*/bin`

这些目录一个都不在默认 PATH 里。于是终端里 `gopls` 好好的，双击图标启动的编辑器却
找不到它。

**Qeditor 已经处理了这件事**，而且是两处：

1. **查找服务器**时先问一次登录 shell（`$SHELL -lc 'printf %s "$PATH"'`）拿到真实
   PATH，结果缓存复用。
2. **启动服务器**时把这份完整 PATH 传给子进程。这一步同样不能少：`gopls`、
   `rust-analyzer`、`sourcekit-lsp` 是原生二进制，不在乎环境；但 npm / gem 系的
   服务器（typescript-language-server、pyright、bash-language-server、ruby-lsp）
   是脚本，shebang 写着 `#!/usr/bin/env node`（或 ruby）。只把它找到、却让它继承
   应用那份受限 PATH，`env node` 一行就找不到解释器，服务器起不来还静悄悄的。

所以正常情况下装完就能用，不需要你做任何配置。

如果仍然找不到，按顺序检查：

1. **确认命令真的在 PATH 里**（在**新开**的终端窗口里执行，避免当前会话的临时改动）：

   ```bash
   which gopls
   ```

2. **确认它写在登录配置里**，而不是只在当前会话生效。Qeditor 读的是登录 shell 的
   PATH，所以安装路径必须写进 `~/.zshrc` 或 `~/.zprofile`：

   ```bash
   /bin/zsh -lc 'printf %s "$PATH"' | tr ':' '\n' | grep -E 'go/bin|cargo/bin'
   ```

   这条命令的输出就是 Qeditor 实际能看到的 PATH。它没有的目录，Qeditor 也没有。

3. **重启 Qeditor**。PATH 是进程启动后缓存的，改完 shell 配置需要重启应用才生效。

4. **nvm 用户注意**：nvm 是 shell 函数，某些配置下只在交互式 shell 里生效，登录 shell
   可能取不到 node 的 bin 目录。可以在 `~/.zprofile` 里显式追加当前 node 版本的路径：

   ```bash
   export PATH="$HOME/.nvm/versions/node/$(cat ~/.nvm/alias/default)/bin:$PATH"
   ```

   或者干脆用 Homebrew 装 node（`brew install node`），它落在 `/opt/homebrew/bin`，
   这个目录在兜底列表里，永远能被找到。

## 关于服务器的选择

每种语言 Qeditor 只登记**一个**候选可执行文件，原因是启动参数各不相同：

- `pyright-langserver` 必须带 `--stdio`，而 `pylsp` 传这个参数会直接报错
- `solargraph` 需要 `stdio` 子命令，`ruby-lsp` 则不需要任何参数

配置里的 `arguments` 是整条配置共享的，混列多个候选必然让其中一方起不来。因此
Python 选了 pyright（最主流、类型推断最强），Ruby 选了 ruby-lsp（Shopify 维护，社区
现在的主力）。

如果你想换成别的服务器，改 `Qeditor/EditorLanguageService.swift` 里的
`EditorLanguageServiceRegistry`，把对应语言的 `executableCandidates` 和 `arguments`
一起改掉——这两者必须匹配。

## 想加新语言

在 `EditorLanguageServiceRegistry` 里加一条配置，再把它放进 `all` 数组即可：

```swift
static let elixir = EditorLanguageServerConfiguration(
    id: "elixir-ls",
    displayName: "ElixirLS",
    languages: [.elixir],
    executableCandidates: ["elixir-ls"],
    arguments: [],
    workspaceMarkers: ["mix.exs"],
    capabilities: firstStageCapabilities,
    installHint: "Install ElixirLS and put `elixir-ls` on PATH."
)
```

注意两点：

- `languages` 里的语言不能与已有配置重复。`configuration(for:)` 取的是第一个匹配项，
  重复注册会让后者永远不生效——`LanguageServiceRegistryTests` 会检查这一点。
- `arguments` 必须与 `executableCandidates` 里那个可执行文件的启动方式匹配。
