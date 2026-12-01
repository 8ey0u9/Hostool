# Hostool

原生简洁的 macOS `/etc/hosts` 可视化管理工具，基于 SwiftUI 构建（支持 macOS 14.0+）。

<p align="center">
  <img src="docs/screenshot.png" alt="Hostool 界面预览" width="560" />
</p>

## 主要特性

- **视图 / 文本双模式同步**：按备注分组的卡片视图与纯文本编辑实时双向同步，无损保留系统注释与空行。
- **便捷的分组与编辑**：支持分组拆分/合并、单条规则快速启停、剪切板批量粘贴导入与自动去重。
- **校验与安全备份**：实时校验 IPv4 / IPv6 地址与域名，保存前拦截空规则，关闭或退出时提示未保存更改；支持自动与手动备份（默认保留最近 7 份，位于 `~/Library/Application Support/Hostool/Backups/`），通过管理员授权写入 `/etc/hosts`。
- **原生体验与国际化**：默认跟随系统语言（支持简体中文 / 英文），内置快捷键（`⌘N` 新增、`⌘S` 保存、`⌘R` 重新加载）。

## 构建与运行

- **环境要求**：macOS 14.0+、Xcode 16+
- **方式一**：用 Xcode 打开 `Hostool.xcodeproj` 后直接编译运行。
- **方式二（命令行构建）**：

```bash
xcodebuild -project Hostool.xcodeproj -scheme Hostool -configuration Release -derivedDataPath ./DerivedData build
cp -R DerivedData/Build/Products/Release/Hostool.app /Applications/Hostool.app
```

## 项目结构

```text
Hostool/
├── App/         # 应用入口与关闭拦截
├── Models/      # 数据模型、校验、解析与备份管理
├── Views/       # 主界面、分组列表、文本编辑器与公共组件
└── Resources/   # 图标资源与中英文多语言词条
```

## 开源地址

https://github.com/8ey0u9/Hostool
