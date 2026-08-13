# Qeditor

Qeditor 是一个轻量、原生、纯本地的 macOS 文本编辑器。

它只做文件编辑：没有 AI、Agent、登录、账号、云同步、终端、浏览器自动化或后台服务。除独立的 Sparkle 软件更新检查外，Qeditor 不需要网络能力。

## 功能

- macOS 原生文档窗口、自动保存、撤销与重做
- 打开、编辑、保存和另存文本/源码/JSON/XML/HTML/CSV 文件
- 行号、自动换行、原生查找面板
- 字体、字号、Tab/空格与缩进宽度
- UTF-8、UTF-16、ISO Latin 1 编码
- LF、CRLF、CR 换行符
- 保存时清理行尾空白、补末尾换行
- 独立 Sparkle 自动更新通道

## 开发

```bash
ruby scripts/run_tests.rb
```

也可以直接打开 `Qeditor.xcodeproj`，选择 `Qeditor` scheme 运行。

## 产品边界

Qeditor 使用独立 Bundle ID `im.some.qeditor`、独立 UserDefaults、独立沙盒容器和独立 Sparkle feed。它不会读取或迁移 WillDeep/Xedit 的设置和用户数据。

当前版本：`1.0.0-rc1`
