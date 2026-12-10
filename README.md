<div align="center">
  <img src="docs/assets/icon.png" alt="LaunchGrid Icon" width="112" height="112" />

  <h1>LaunchGrid</h1>

  <p>
    <strong>为 macOS 26 找回经典全屏启动台（Launchpad）体验的原生开源应用启动器</strong><br />
    全屏毛玻璃 · 毫秒级唤起 · 中文拼音即时搜索 · 拖拽排序与文件夹 · 全程键盘操作 · 零第三方依赖
  </p>

  <p>
    <strong>简体中文</strong> · <a href="README_EN.md">English</a> · <a href="https://github.com/arschlochnop/LaunchGrid/releases/latest">下载最新版</a> · <a href="CHANGELOG.md">更新日志</a>
  </p>

  <p>
    <a href="https://github.com/arschlochnop/LaunchGrid/releases/latest"><img src="https://img.shields.io/github/v/release/arschlochnop/LaunchGrid?style=flat-square&color=2EA44F" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-1F6FEB?style=flat-square" alt="Universal Binary" />
    <img src="https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI%20%2B%20AppKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
    <img src="https://img.shields.io/badge/Dependencies-Zero-2EA44F?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
  </p>
</div>

---

![LaunchGrid 主界面（带文件夹预览）](docs/screenshots/phase2_grid_folder.png)

## 为什么做 LaunchGrid？

macOS 26（Tahoe）移除了旧版经典全屏 Launchpad（启动台）。如果你习惯了**全屏毛玻璃图标网格 + 打字即搜 + 拖拽分页整理文件夹**的手感，**LaunchGrid** 是一个纯粹、轻快、完全开源的原生替代方案：

- **纯粹聚焦启动**：不做应用商店、不做小组件、不做文件搜索，只把“打开应用”这一件事做到流畅顺手。
- **纯原生实现，零第三方依赖**：使用 Swift 6 + SwiftUI + AppKit 与系统公开 API 构建，不依赖 Electron 或臃肿框架。
- **足够快**：后台常驻复用窗口 + 图标位图预热缓存，冷启动后唤起耗时约 **12–20 ms**，200+ 应用下翻页与搜索依旧丝滑。

---

## 核心功能

### 界面与交互手感
- **全屏毛玻璃浮层（兼容原生全屏 App）**：采用无边框 `.nonactivatingPanel` 全屏毛玻璃窗口，即使在**原生全屏应用空间**中按快捷键也能直接浮层唤起，不会强制切回桌面空间；支持淡入缩放动画。
- **多显示器智能跟随**：多屏环境下自动在鼠标光标所在的屏幕上展开，并按该屏尺寸自适应计算行列数。
- **触控板、鼠标侧滚轮与键盘全兼容**：
  - 触控板双指横滑跟手翻页（忽略惯性防连翻）；
  - 专为 **罗技 MX Master 3 拇指侧滚轮**、Logi Options+、Mos 等无相位平滑滚轮优化的翻页状态机，也兼容传统步进鼠标滚轮与系统滑动手势；
  - 全程键盘操作：方向键选图标/翻页、回车启动、`Esc` 收起、`⌘,` 打开设置。

### 打字即搜索与使用频次（中文与拼音深度支持）
- 唤起即自动聚焦搜索框，支持**中文名**、**拼音全拼**（`weixin`）、**拼音首字母**（`wx` / `xtsz`）、**音节前缀**（`weix` / `qqyy`）、**英文原名**（`WeChat` / `Terminal` / `vsc`）以及**按分类名/分类拼音**（如 `浏览器` / `llq` / `kaifa`）即时搜索。
- 内置常见应用多音字词表（如“音乐”“下载”“银行”“重启”），并完整兼容中文输入法组字状态（`hasMarkedText` 保护，选词按回车不会误启动）。
- **全系统使用频次排序 & `⌘1`～`⌘9` 秒开**：零权限监听全系统应用启动（含 Dock / Spotlight 等来源），基于次数与时间衰减温和加权排序；搜索结果前 9 项带序号角标，按 `⌘1`～`⌘9` 一键直达。

### 自动分类、过滤视图与一键智能归组
- **11 大统一分类（全本地零联网）**：自动将应用归入 `AI 工具 / 开发 / 办公与文档 / 通讯协作 / 浏览器 / 网络与远程 / 影音与创作 / 系统工具 / 效率工具 / 游戏与娱乐 / 其他`，支持外置 JSON 规则字典及用户目录自定义覆盖文件。
- **无痛分类过滤视图**：搜索栏下方提供半透明分类标签栏（含「全部」「常用」及当前有应用的分类），支持 `Tab` / `Shift+Tab` 切换、`Esc` 逐层返回，完全不修改已有布局。
- **一键智能归组（先预览、可反悔）**：支持一键按分类生成文件夹（`<3` 保持平铺、`>16` 自动拆分，手动文件夹及修改过的自动文件夹永不动），执行前可勾选调整并自动保存最近 5 份布局快照随时还原；可选开启「新装应用自动放入对应分类文件夹」。

### 布局整理与文件夹
- **拖拽重排与跨页拖动**：拖动图标可精确插入任意位置；支持空白区域鼠标左键左右拖拽翻页，拖至屏幕左右边缘自动翻页，拖至最后一页右侧可新建页面。
- **完整文件夹管理**：将一个图标拖到另一个图标中心即可生成文件夹（同分类自动以分类名命名）；点击展开居中毛玻璃浮层，支持点击标题内联改名、文件夹内拖拽排序、拖出框外移回网格，文件夹清空后自动解散。
- **自动扫描、重装不跑位与热更新**：扫描 `/Applications`、`/System/Applications`、`~/Applications`（含一层子目录如 `Utilities`），基于 `FSEvents` 监听变化——应用更新/重装保持原位与原文件夹不变，新装应用自动追加，已卸载应用自动移除。

### 系统集成、触发角与右键菜单
- **免权限全局快捷键 & 屏幕触发角**：全局快捷键基于公开 Carbon `RegisterEventHotKey` API（默认 `⌥Space`）；可选开启**屏幕触发角**（四角任选、约 0.3s 停留防误触、空闲零唤醒），均**不需要辅助功能权限**。
- **右键菜单**：在主网格、搜索结果及文件夹内右键应用图标，支持「**在访达中显示**」「**在启动器中隐藏**」（底部弹出可一键撤销提示）与「**移到废纸篓**」（在启动器内弹出二次确认浮层，回车不会误删，需点击按钮或按 `⌘⌫` 确认；自动保护 `/System/` 系统卷应用）。
- **自定义设置与在线更新**：支持图标大小（56–120 pt）、自动/自定义网格行列数、按应用隐藏与恢复、智能整理与快照还原、清除使用记录、配置 JSON 备份/导入、一键检查 GitHub Releases 更新、开机自动启动（`SMAppService`），程序后台常驻并隐藏 Dock 图标。

---

## 截图预览

| 主界面（带文件夹 3×3 缩略图） | 文件夹展开（改名 / 排序 / 拖出） |
| :---: | :---: |
| ![主界面](docs/screenshots/phase2_grid_folder.png) | ![文件夹展开](docs/screenshots/phase2_folder_open.png) |

| 拼音首字母即时搜索（输入 `wx`） | 设置：外观与网格 | 设置：隐藏应用 |
| :---: | :---: | :---: |
| ![拼音搜索](docs/screenshots/phase1_search.png) | ![外观与网格](docs/screenshots/phase2_settings_appearance.png) | ![隐藏应用](docs/screenshots/phase2_settings_hidden.png) |

---

## 快捷键与操作一览

| 操作 | 效果 |
| --- | --- |
| `⌥Space`（可在设置修改） / 屏幕触发角 / 再次打开 LaunchGrid | 唤起或收起 LaunchGrid |
| 直接打字 | 实时搜索过滤（支持中文 / 全拼 / 首字母 / 英文名 / 分类名与拼音） |
| `⌘1`～`⌘9` | 搜索结果中直接启动前 9 项对应应用 |
| `Tab` / `Shift+Tab` | 切换分类标签过滤视图（不改布局） |
| `←` `→` `↑` `↓` | 移动选中图标 / 翻页 |
| `⌘←` `⌘→` / `PageUp` `PageDown` | 直接翻到上一页 / 下一页 |
| 触控板双指横滑 / 鼠标滚轮 / 空白处左键左右拖拽 | 翻页 |
| `Return` | 启动当前选中项（或打开选中的文件夹） |
| `Esc` / 点击空白区域 | 关闭浮层 → 回到「全部」分类 → 收起启动器 |
| `⌘,` | 打开设置窗口 |
| 拖拽图标到另一图标中心 | 创建文件夹（同分类自动命名）或加入已有文件夹 |
| 右键应用图标 | 在访达中显示 / 在启动器中隐藏（支持撤销） / 移到废纸篓 |

---

## 安装与构建

### 方式一：直接下载预构建通用版（推荐）
1. 前往 [GitHub Releases](https://github.com/arschlochnop/LaunchGrid/releases/latest) 下载最新版 `LaunchGrid-*-macOS-universal.zip`（支持 Apple Silicon & Intel，约 2.2 MB）。
2. 解压后将 `LaunchGrid.app` 拖入 `/Applications`。
3. 由于使用本地 ad-hoc 签名（未经 Apple 公证），首次运行如遇系统隔离提示，在终端执行一次：
   ```bash
   xattr -cr /Applications/LaunchGrid.app
   ```

### 方式二：从源码自行构建
- **macOS 26** 及以上（Apple Silicon 与 Intel 通用）
- Xcode 26+ 或 Swift 6.2+ 命令行工具

### 从源码构建并打包为 `.app`（Universal Binary）
```bash
git clone https://github.com/arschlochnop/LaunchGrid.git
cd LaunchGrid

# 构建 arm64 + x86_64 通用 Release 版并自动生成图标与 ad-hoc 签名
./scripts/bundle.sh --release --universal
```
构建完成后产物位于 `build/LaunchGrid.app`，将其拖入 `/Applications` 目录即可双击启动使用。

仅需本机架构快速调试构建：
```bash
./scripts/bundle.sh --debug --native-only
```

### 运行单元测试
```bash
./scripts/test.sh
```
当前包含 10 个测试套件共 **61 项单元测试**，覆盖目录扫描（含一层子目录、符号链接与 Safari 扫描修复、同 Bundle ID 共存与图标版本缓存键）、重装不跑位墓碑恢复、分类引擎与本机 128 应用分类回归集、分类过滤视图、一键智能归组与布局快照往返还原、全系统使用频次衰减与搜索跨档约束、屏幕触发角几何与防误触策略、中文拼音转换与搜索性能、多屏布局投影隔离、文件夹生命周期、系统应用删除保护与废纸篓确认浮层策略，以及多设备滚轮/触控板翻页状态机。

---

## 项目架构与本地数据

采用 SwiftPM 组织工程，纯逻辑核心库与 UI 完全解耦：
- `Sources/LaunchGridCore`：模型、应用扫描、目录监听、分类引擎（含外置 `category-rules.json`）、智能归组、使用频次统计、拼音与搜索引擎、布局引擎、滚轮翻页与触发角状态机、图标位图缓存（无 SwiftUI 依赖，全部可单测）。
- `Sources/LaunchGrid`：AppKit `NSPanel` 全屏毛玻璃窗口、角落感应小窗、Carbon 全局快捷键、`SMAppService` 开机自启与 SwiftUI 界面。
- `scripts/`：CoreGraphics 原创图标生成脚本与通用二进制 `.app` / `.zip` 打包脚本。

本地纯文本 JSON 存储路径（便于备份与迁移）：
- 布局数据：`~/Library/Application Support/LaunchGrid/layout.json`
- 应用设置：`~/Library/Application Support/LaunchGrid/settings.json`
- 使用频次：`~/Library/Application Support/LaunchGrid/usage-stats.json`
- 布局快照：`~/Library/Application Support/LaunchGrid/snapshots/`
- 自定义分类规则覆盖（可选）：`~/Library/Application Support/LaunchGrid/category-rules.json`

---

## 常见问题（FAQ）

<details>
<summary><strong>需要授予「辅助功能」或「屏幕录制」权限吗？</strong></summary>
不需要。全局快捷键基于公开 Carbon API，图标读取与窗口渲染均走系统公开接口，无需任何敏感隐私权限即可开箱即用。
</details>

<details>
<summary><strong>在浏览器/IDE 等原生全屏应用里可以唤起吗？</strong></summary>
可以。启动器面板配置了 <code>.nonactivatingPanel</code> 与 <code>[.canJoinAllSpaces, .fullScreenAuxiliary]</code>，按快捷键可直接浮层显示在全屏空间上方，不会切走当前工作空间。
</details>

<details>
<summary><strong>支持罗技 MX Master 3 侧滚轮或 Mos 平滑滚动吗？</strong></summary>
支持。内置独立滚动翻页状态机，已针对无相位平滑滚轮专门优化触发阈值、尾波冷却和微动回弹。
</details>

---

## 已知限制

- 最低要求 **macOS 26**，不面向 App Store，未做沙盒适配。
- 本地打包采用 ad-hoc 签名，未经过 Apple 公证（Notarization）；建议通过源码脚本本地构建。
- 仅使用公开系统 API，未引入依赖私有框架的四指捏合手势模块。
- 拼音转换基于系统内置 `CFStringTransform` 搭配常见应用多音字词表，极少数冷僻多音字可能按默认读音处理。

## 许可证

基于 [MIT License](LICENSE) 开源。如果 LaunchGrid 帮你找回了顺手的启动台体验，欢迎点个 **Star** 支持！
