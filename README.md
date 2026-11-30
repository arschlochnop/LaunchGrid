# LaunchGrid

一个为 macOS 26 打造的轻量级全屏应用启动器，找回经典分页图标网格体验：全屏毛玻璃背景、打字即搜索（支持中文、拼音全拼与首字母）、触控板/滚轮/键盘流畅翻页、全局快捷键随叫随到。

![LaunchGrid 主界面](docs/screenshots/phase1_grid.png)

## 功能特性

### 当前已实现（第一阶段）
- **自动扫描与热更新**：扫描 `/Applications`、`/System/Applications`、`~/Applications`（含一层子目录如 `Utilities`），基于 `FSEvents` 自动监听目录变化，安装或卸载应用后自动刷新。
- **全屏毛玻璃与流畅动画**：无边框全屏毛玻璃背景覆盖当前屏幕，打开与收起带有淡入缩放动画，窗口常驻复用以保证极速唤起。
- **自适应分页网格**：按屏幕尺寸自动计算行列数，支持触控板双指横滑、鼠标滚轮、方向键及底部页码圆点翻页。
- **打字即搜索（支持中文与拼音）**：唤起后自动聚焦搜索框，支持中文名、拼音全拼、拼音首字母、中英混合及英文原名检索；方向键移动选中项，回车直接启动。
- **快捷交互**：点击图标启动并收起，点击空白区域或按 `Esc` 收起。
- **免权限全局快捷键**：基于公开的 Carbon `RegisterEventHotKey` API，无需辅助功能权限；默认 `⌥Space`（Option + 空格），可在设置窗口修改并检测冲突。
- **常驻后台与开机自启**：保留 Dock 图标（点击即可唤起或收起），支持通过 `SMAppService` 开启开机自启。

### 截图

| 全屏图标网格 | 拼音首字母即时搜索（输入 `wx`） | 设置窗口 |
| :---: | :---: | :---: |
| ![主界面](docs/screenshots/phase1_grid.png) | ![拼音搜索](docs/screenshots/phase1_search.png) | ![设置窗口](docs/screenshots/phase1_settings.png) |

## 安装方法

1. 从源码构建出 `build/LaunchGrid.app`（见下方构建方法）。
2. 将 `build/LaunchGrid.app` 拖入 `/Applications` 目录。
3. 双击启动 `LaunchGrid`；之后可通过默认快捷键 `⌥Space` 或点击 Dock 图标随时唤起。
4. 按 `⌘,` 或点击主界面右上角齿轮按钮打开设置，可修改全局快捷键或开启「开机自动启动」。

## 构建方法

### 环境要求
- macOS 26 及以上（Apple Silicon / Intel 通用）
- Xcode 26+ 或 Swift 6.2+ 命令行工具

### 打包为通用 `.app`（arm64 + x86_64）
```bash
./scripts/bundle.sh --release --universal
```
产物位于 `build/LaunchGrid.app`（脚本会自动通过 CoreGraphics 生成原创 `AppIcon.icns` 并执行 ad-hoc 签名）。

如果仅需本机架构快速开发构建：
```bash
./scripts/bundle.sh --debug --native-only
```

### 运行单元测试
```bash
./scripts/test.sh
```
测试覆盖应用目录扫描（含一层子目录、符号链接与去重）、中文拼音转换与多模式搜索排序、250 个应用搜索性能、布局分页/增删合并/文件夹生命周期及 JSON 持久化。

## 数据存储

所有配置与布局均以纯文本 JSON 保存于本地：
- 布局文件：`~/Library/Application Support/LaunchGrid/layout.json`
- 设置文件：`~/Library/Application Support/LaunchGrid/settings.json`

## 已知限制

- 最低要求 **macOS 26**，不面向 App Store，未做沙盒适配。
- 使用 ad-hoc 签名构建，未经过 Apple 公证（Notarization）；如需从外部下载运行，可能需在系统设置中放行或本地源码自行构建。
- 第一阶段聚焦“能用”的基础闭环；拖拽排序、跨页拖动、文件夹创建与编辑、图标大小/行列数/隐藏应用设置及多显示器跟随将在第二阶段补全。
- 拼音转换基于系统内置 `CFStringTransform` 搭配常见应用多音字词表（如“音乐”“下载”“银行”），极少数冷僻多音字可能按默认读音处理。

## 许可证

MIT License，详见 [LICENSE](LICENSE)。
