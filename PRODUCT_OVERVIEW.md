# Product Overview

> 最后更新：2026-08-13 | 当前版本：v1.0.0-rc1

## 项目简介

Qeditor 是一个轻量、原生、纯本地的 macOS 文本编辑器，面向希望快速打开和修改文本或源码文件的用户。

## 核心功能

- 原生文档窗口与 macOS 文件打开/保存流程
- 纯文本和常见源码文件编辑
- 行号、查找、撤销/重做、自动换行
- 字体、字号、缩进和保存行为设置
- 常见编码与换行符处理
- 独立 Sparkle 自动更新

## 明确不做

- AI 或 Agent
- 登录、账号或订阅
- 云同步与旧设置迁移
- 终端、远程执行或浏览器自动化
- 遥测和后台服务

## 技术栈

- Swift 5 + SwiftUI + AppKit
- `DocumentGroup` / `FileDocument`
- Sparkle 2
- macOS 13.7+

## 数据与网络

- Bundle ID：`im.some.qeditor`
- 设置：Qeditor 自己的 UserDefaults/沙盒容器
- 文件权限：仅用户主动选择的文件
- 网络：只用于访问 Qeditor 独立 Sparkle feed

## 已知待办

- [ ] 为 Qeditor 设计独立 App Icon
- [ ] 接入 Qeditor 独立发布元数据与签名流水线
