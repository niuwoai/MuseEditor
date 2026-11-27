# CLAUDE.md（MuseEditor 项目规则）

## 产品边界

- MuseEditor 必须保持纯本地编辑器定位。
- 禁止加入 AI、Agent、登录、账号、云同步、通用遥测、远程执行与浏览器自动化能力。
  2.0 从 Xedit 移植代码时已把 Agent 模式整体删除，不要再把它接回来。
- 内置终端是编辑器自带的**本地** shell 能力（含终端捷径），允许保留和维护；
  但不得由此引入远程运行时、委派执行或任何由模型驱动的命令下发路径。
- 网络例外仅限 Sparkle 更新检查和用户主动开启的性能报告。性能报告仅采集本应用主进程的 CPU 及脱敏调用栈，默认关闭，不携带账号凭据。
- 不读取、不迁移、不复用 WillDeep/Xedit 的用户设置或数据目录。

## 工程约束

- 所有可见文案必须使用 `String(localized:defaultValue:)`。
- 每次代码变更同步更新版本、`CHANGELOG.md` 和 `PRODUCT_OVERVIEW.md`。
- Bugfix 只递增预发布 `rc` 号；新增功能按语义化版本升级。
- 开发完成后运行 `ruby scripts/run_tests.rb` 和 `ruby scripts/version_consistency.rb`。
- Sparkle feed 必须使用 `app_id=qeditor`，不得回退到 WillDeep feed。

## 场景与菜单（易踩的坑）

- 主场景是 `WindowGroup(id: EditorWindowID.value)`，普通启动靠它开窗。
- 其它 value-based 场景**不要**声明 `.handlesExternalEvents(matching: ["*"])`：
  会把普通启动路由过去，没有 payload 就一个窗口都不开。
- `.commands { QeditorCommands() }` 只挂在主场景一处，多挂一次菜单项就重复一遍。
