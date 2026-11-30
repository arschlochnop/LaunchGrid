# LaunchGrid

一个为 macOS 26 打造的轻量级全屏应用启动器，找回经典分页图标网格体验：全屏毛玻璃背景、打字即搜索（支持中文、拼音全拼与首字母）、拖拽排序与跨页拖动、文件夹管理、多显示器跟随及全局快捷键唤起。

![LaunchGrid 主界面（含文件夹）](docs/screenshots/phase2_grid_folder.png)

## 功能特性

- **自动扫描与热更新**：扫描 `/Applications`、`/System/Applications`、`~/Applications`（含一层子目录如 `Utilities`），基于 `FSEvents` 监听目录变化；新安装应用自动追加到最后一页，已卸载应用自动移除。
- **全屏毛玻璃与多显示器跟随**：无边框全屏毛玻璃背景，唤起时自动显示在鼠标光标所在的屏幕上，窗口常驻复用并带有淡入缩放动画（唤起耗时 < 30ms）。
- **自适应分页网格**：按当前屏幕尺寸自动计算行列数，也可在设置中自定义行列数与图标大小；支持触控板双指横滑、鼠标滚轮、方向键及底部页码圆点翻页。
- **打字即搜索（支持中文与拼音）**：唤起后自动聚焦搜索框，支持中文名、拼音全拼、拼音首字母、音节前缀及英文原名检索；方向键移动选中项，回车直接启动，完整兼容中文输入法（`hasMarkedText`）。
- **拖拽排序与跨页拖动**：拖动图标可同页重排，拖到屏幕左右边缘自动翻页（拖到最后一页右侧可新建页面），布局自动持久化到本地 JSON，重启后保持。
- **文件夹管理**：把一个应用拖到另一个应用中心即可合并生成文件夹，拖到已有文件夹上可加入；点击文件夹展开玻璃浮层，支持点击标题内联改名、文件夹内拖拽排序、拖出框外移回网格，文件夹清空后自动解散。
- **右键菜单**：在主网格、搜索结果或文件夹内右键点击应用图标，可选择「在访达中显示」或「移到废纸篓」（带二次确认并自动保护 `/System/` 下的系统应用，移入后自动刷新网格）。
- **免权限全局快捷键**：基于公开 Carbon `RegisterEventHotKey` API，无需辅助功能权限；默认 `⌥Space`（Option + 空格），可在设置中重新录制并检测冲突。
- **设置窗口与常驻后台**：支持快捷键配置、开机自动启动（`SMAppService`）、图标大小、自定义行列数、按应用隐藏/恢复显示、以及一键重置布局；保留 Dock 图标点击唤起。

## 截图

| 主界面（带文件夹预览） | 文件夹展开（支持改名与拖出） |
| :---: | :---: |
| ![主界面](docs/screenshots/phase2_grid_folder.png) | ![文件夹展开](docs/screenshots/phase2_folder_open.png) |

| 拼音首字母即时搜索（`wx`） | 设置：外观与网格 | 设置：隐藏应用 |
| :---: | :---: | :---: |
| ![拼音搜索](docs/screenshots/phase1_search.png) | ![外观设置](docs/screenshots/phase2_settings_appearance.png) | ![隐藏应用](docs/screenshots/phase2_settings_hidden.png) |

## 安装方法

1. 从源码构建出 `build/LaunchGrid.app`（见下方构建方法）。
2. 将 `build/LaunchGrid.app` 拖入 `/Applications` 目录。
3. 双击启动 `LaunchGrid`；之后可通过默认快捷键 `⌥Space` 或点击 Dock 图标随时唤起。
4. 按 `⌘,` 或点击主界面右上角齿轮按钮打开设置窗口。

## 构建方法

### 环境要求
- macOS 26 及以上（Apple Silicon / Intel 通用）
- Xcode 26+ 或 Swift 6.2+ 命令行工具

### 打包为通用 `.app`（arm64 + x86_64）
```bash
./scripts/bundle.sh --release --universal
```
产物位于 `build/LaunchGrid.app`（脚本会自动通过 CoreGraphics 生成原创 `AppIcon.icns` 并执行 ad-hoc 签名）。

快速本机调试构建：
```bash
./scripts/bundle.sh --debug --native-only
```

### 运行单元测试
```bash
./scripts/test.sh
```
覆盖目录扫描（含一层子目录、符号链接与去重）、`FSEvents` 目录监听、中文拼音转换与多模式搜索排序、250 应用搜索性能、布局分页/拖拽重排/跨页新页/文件夹增删解散及 JSON 持久化。

## 数据存储

所有配置与布局均以纯文本 JSON 保存于本地：
- 布局文件：`~/Library/Application Support/LaunchGrid/layout.json`
- 设置文件：`~/Library/Application Support/LaunchGrid/settings.json`

## 已知限制

- 最低要求 **macOS 26**，不面向 App Store，未做沙盒适配。
- 使用 ad-hoc 签名构建，未经过 Apple 公证（Notarization）；本地源码构建可直接使用。
- 拼音转换基于系统内置 `CFStringTransform` 搭配常见应用多音字词表（如“音乐”“下载”“银行”），极少数冷僻多音字可能按默认读音处理。
- 仅使用公开系统 API，未引入依赖私有框架的四指捏合手势或触发角唤起模块。

## 许可证

MIT License，详见 [LICENSE](LICENSE)。
