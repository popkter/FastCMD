# FastCmd

**当前版本：`2.0.2-alpha.1`** · **架构：Pure Rust + C-ABI FFI + Qt 6 (C++20 / QML) + 原生 `libvterm`** · **平台：仅支持 Windows 10/11 x64**

> [架构设计](docs/ARCHITECTURE.md) · [V1 → V2 更新日志](CHANGELOG.md) · [FFI RPC 契约](qt-shell/RPC_CONTRACT.md) · [C++ 控制器接口](qt-shell/CPP_INTERFACES.md) · [第三方许可](THIRD_PARTY_NOTICES.md)

[FastCmd 用户手册（中文 HTML）](docs/FastCmd-用户手册.html)包含带截图的分步教程、脚本示例、快捷键速查和常见问题排查。将 HTML 文件保存到本机，用浏览器打开即可离线阅读、搜索和按章打印。

[FastCMD 产品网站](docs/website/index.html)提供[用户手册索引](docs/website/index.html#manual)、[图文使用指南](docs/website/guide.html)和[参数表单练习](docs/website/parameters.html)。Windows 安装包可从 [GitHub Releases](https://github.com/popkter/FastCMD/releases) 下载。自托管步骤见[网站部署说明](docs/website/DEPLOY.md)。

---

## 一、应用定位

**FastCMD** 是 Windows 上的本地命令工作台。遇到经常重复的操作，可以先在终端试跑一条命令，选中后右键点击「添加到自定义脚本」，给它取名并点击「创建」。下次从脚本库或桌面悬浮启动器就能再次运行。常换的目录、文件和其他参数可以在运行时通过表单填写。

调试 Android 应用时，FastCMD 可以一边录屏一边保存 Logcat 日志。视频预览支持逐帧检查和截图，调色盘可以直接从屏幕取色。

---

## 二、核心功能总览

默认的联调工作台将 Android 投屏和终端放在同一窗口。按 `Ctrl+Shift+R` 可切换排列方向，也可以从左侧导航栏拆分为独立页面。

| 模块 | 核心能力 |
| --- | --- |
| **终端（Developer Console）** | 基于 `portable-pty`（Windows ConPTY）+ 原生 C `libvterm` 渲染；多标签、标签分组、水平/垂直标签栏切换、OSC 7 工作目录追踪、右键菜单（复制/粘贴/清屏/重启/停止）与「选中命令一键添加到自定义脚本」 |
| **自定义脚本（Custom Scripts）** | 管理 PowerShell、Bash、Batch、Python 四类脚本；自动解析参数占位符生成表单，支持实时语法高亮与模板预览、必填拦截、全控件保存默认值、剪贴板分享（自动剥离默认值）、关键词与拼音/标签搜索、Android 设备自动检测 |
| **预设工具（Presets）** | 内置四大即用工具：**记录日志与视频**（同步录制 Android 画面/系统音频/麦克风 + Logcat）、**Android 设备投屏**（内嵌 scrcpy 多屏切换）、**视频预览**（剪映风格帧级时间轴、毫秒/帧号跳转与裁剪截图）、**调色盘**（`#RRGGBB`/`#AARRGGBB` 与系统屏幕取色） |
| **设置与运行环境（Settings）** | 多套主题与外观切换、托管插件与本地运行环境管理（Python / PowerShell 7 / Android ADB & scrcpy / FFmpeg 视频组件）、Python Doctor 依赖体检、脚本整库备份与迁移、GitHub Release 自动检查更新 |
| **后台悬浮窗（Floating Launcher）** | 在主窗口按 `Ctrl+K` 搜索脚本。默认全局快捷键 `Ctrl+Alt+K` 可呼出面板悬浮窗或卡片抽屉。卡片模式下可为不同脚本打开独立运行卡片 |

---

## 三、亮点能力详解

### 1. 参数化自定义脚本与轻量 IDE 编辑器

把脚本中每次运行会变化的参数用占位符声明，工作台即可自动生成对应输入控件，无需反复改动源码：

```powershell
# 示例：带参数与变量复用的 PowerShell 脚本
Var vin = ${车辆 VIN:VIN123456}
$env = "${目标环境@radio:开发=dev|测试=qa|生产=prod}"
$token = "${访问密钥@secret}"
adb shell setprop persist.sys.vin "${vin}"
Write-Host "环境=${env} 已下发"
```

#### 支持的 10 种参数类型（严格兼容 V1 规范）

| 语法示例 | 控件类型 | 说明 |
| --- | --- | --- |
| `${名称}` / `${名称:默认值}` / `${名称@text:默认值}` | 单行文本 | 未提供默认值时视为必填 |
| `${内容@multiline:默认内容}` | 多行文本 | 支持换行输入 |
| `${数量@integer:1}` | 整数 | 自动校验整数格式 |
| `${比例@number:1.5}` | 浮点数 | 校验有限浮点数（拒绝 `NaN`/`Inf`） |
| `${启用@boolean:true}` | 开关 | `true` / `false` |
| `${模式@choice:选项A=a\|选项B=b}` | 下拉选择 | `标签=值` 对；保存默认值时自动重排首选项 |
| `${环境@radio:开发=dev\|生产=prod}` | 单选按钮组 | `标签=值` 对 |
| `${文件@file}` | 文件选择器 | 支持对话框选择与文件拖入 |
| `${目录@dir}` | 文件夹选择器 | 仅接受 `@dir` |
| `${密钥@secret}` | 密码框 | 遮罩显示；控制台输出中自动脱敏为 `***` |

- **变量复用**：支持 `Var item = ${显示名:默认值}`（兼容旧写法 `pVal`），后续通过 `${item}` 多处引用同一参数。
- **条件参数**：`exec.args` 支持 `?param:payload`，按参数真值动态决定是否拼接。
- **执行与安全细节**：
  - 运行前进行前端就地红框校验 + 后端强制拦截，未填必填项自动聚焦并提示。
  - PowerShell 自动附加 `-ExecutionPolicy Bypass` 及 UTF-8 输出头；Bash 使用 `-lc`；Batch 禁用 stdin 防阻塞；自动注入 `PYTHONUTF8=1`、`NO_COLOR=1`、`TERM=dumb`。
  - 流式输出经跨 chunk 状态机 `OutputCleaner` 自动剥离 ANSI 转义序列，并将 `@secret` 敏感值实时脱敏为 `***`；支持 GBK / GB18030 / UTF-8 / UTF-16 自动解码。
  - 全部 10 类控件及非自定义 `Override` 工具均支持「设为默认值」（脏值高亮提示 + Toast 反馈）。

#### 轻量 IDE 脚本编辑器（`ScriptCodeEditor` + C++ `QSyntaxHighlighter`）
- **原生语法高亮**：覆盖 PowerShell / Python / Bash / Batch 词法，叠加 FastCmd `Var`/`pVal` 与 `${...}` 占位符专属高亮；非法占位符或未知 `@类型` 实时标红波浪下划线，零侵入纯文本与撤销栈。
- **实时模板预览与快捷插入**：300ms 防抖展示识别出的参数芯片及可折叠的渲染命令预览；点击预览芯片一键跳转并选中对应占位符；点击「+ 插入参数」在光标处插入 11 种模板，若当前有选区则自动将选区包装为默认值（亦支持右键「提取选中内容为参数」）。
- **完整编辑体验**：行号槽（自动换行/横向滚动均精确对齐）、当前行高亮、底部状态栏（行/列/选区字数/总行数）、自动换行实时切换、字号缩放、查找替换条、全屏专注模式、未保存退出二次确认。
- **外部编辑器联动**：一键在 VS Code（或系统默认编辑器）中打开对应后缀临时文件（`.ps1`/`.py`/`.sh`/`.bat`），基于目录+文件双监听（兼容原子重命名保存）+ 150ms 防抖自动回填。

#### 脚本编辑器快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Tab` / `Shift+Tab` | 4 空格缩进 / 多行批量缩进与反缩进 |
| `Enter` | 自动继承缩进（`:` / `{` 后自动加 4 空格） |
| `Ctrl+S` | 直接保存脚本 |
| `Ctrl+/` | 切换行注释（PowerShell/Python/Bash 用 `# `，Batch 用 `REM `） |
| `Ctrl+D` | 复制选区或当前行 |
| `Ctrl+F` / `Ctrl+H` | 打开查找 / 查找替换条 |
| `Ctrl+滚轮` / `Ctrl+=` / `Ctrl+-` / `Ctrl+0` | 缩放与重置字号（10–24px） |
| `Esc` | 关闭查找条，或在未保存时触发防误关确认 |

---

### 2. 剪映级帧级视频预览（`VideoPreview`）

面向测试复现与逐帧排查场景深度优化的本地视频播放器：
- **托管视频组件**：集成插件版内置 FFmpeg/ffprobe、Python、PowerShell 和 Android 全部插件，首次启动即可使用。CLEAN 和便携版按需在插件管理中安装 FFmpeg 视频组件。应用验证组件摘要并管理独立运行目录，无需配置系统 PATH，卸载后会提示重新安装。
- **流式解码与硬件主时钟**：持久化 `ffmpeg rawvideo rgb24` 流式解码 + 14 帧环形缓冲 + Windows WinMM 单调硬件音频主时钟，音画同步稳定流畅。
- **毫秒级逐帧响应**：128 MB 线程安全区间 `ScrubCache` + 后台邻域预热器 + 并行胶片条生成（实测 1080p 视频逐帧步进平均 **~3 ms/帧**）。
- **剪映风格时间轴交互**：
  - 暂停逐帧步进自动平移跟随播放头；拖动定位至边缘时 16ms 自动卷动时间轴。
  - 播放头锚点对数缩放滑块 + `Ctrl+滚轮` 无漂移缩放；无闪烁胶片缩略图缓存。
  - 毫秒 + 帧号双显时间码，点击可直接输入跳转（支持 `12.5` 秒、`01:05.250`、`90f` 帧号）。
  - 画面支持滚轮缩放、拖拽平移、一键复位与可见区域精准截图到剪贴板。

#### 视频预览快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Space` | 播放 / 暂停 |
| `Left` / `Right` | 前后逐帧（支持长按连发） |
| `Shift+Left` / `Shift+Right` | 快速前后跳步（±10 帧） |
| `J` / `K` / `L` | 剪辑风格倒退 / 暂停 / 倍速播放 |
| `Home` / `End` | 跳至片头 / 片尾 |
| `Shift+Z` | 时间轴适应全览 |
| `Ctrl+滚轮` | 以播放头为锚点缩放时间轴 |
| `Ctrl+C` | 截取当前可见画面到剪贴板 |
| `Ctrl+O` | 打开本地视频 |

---

### 3. 外观与主题

- **主主题风格**：**Material**（默认主题，支持浅色 / 深色 / 跟随系统，并可开启无闪烁的 **Glass 液态玻璃** 效果）、**热烈**（仅浅色模式）、**经典**（仅浅色模式）。切换至「热烈」或「经典」时，主题模式与液态玻璃开关保留显示并置灰不可调节。
- **主题 Token 架构**：基于 Material 3 设计规范，由 `ThemeConfig` 原子快照管理主题配置，`Theme` 统一提供语义颜色与 Material 3 圆角规范 Token。
- **统一工具提示**：与导航栏一致的原位圆角胶囊展开样式（含 Glass 材质与动效），根据视口空间自动选择右、左、下、上四向展开，保持原控件内容位置不变，仅用于纯图标控件、实际被截断的文本或快捷键等额外信息，避免重复提示完整可见的标签。
- **自定义主题扩展**：支持通过 `%LOCALAPPDATA%\FastCmd\themes\` 扩展 JSON 主题配置，校验失败时安全回退至 `material3`。

---

## 四、技术架构与目录结构

V2 采用严格的依赖有向无环图（DAG），由 Cargo Workspace 与架构适应度测试（`architecture_rules.rs`）共同保障：

```text
FastCmd/
├── Cargo.toml                     # Rust Workspace 根配置 (Edition 2021, MSRV 1.80)
├── crates/
│   ├── fastcmd-domain/            # 纯领域层：模型、v1->v2 迁移、参数模板/ADB/并发策略、端口 Trait（零 OS/运行时依赖）
│   ├── fastcmd-platform/          # 平台抽象：Win32 窗口边框、毛玻璃、前台钩子、进程树终止、悬浮窗几何
│   ├── fastcmd-infra/             # 基础设施：原子 JSON 存储、旧数据自动迁移、安全解压/校验、插件与运行环境、PTY、ADB/scrcpy、FFmpeg、更新器
│   ├── fastcmd-app/               # 应用服务：ApplicationContainer、4 阶段生命周期、资源占用协调、O(Δ) 控制台缓冲、各业务服务
│   └── fastcmd-ffi/               # C-ABI 动态库 (fastcmd_ffi.dll)：托管 Tokio 运行时，暴露 93 个 JSON RPC 命令与异步事件流
├── qt-shell/
│   ├── CMakeLists.txt             # Qt 6 C++20 / Ninja 构建与 CTest 测试配置
│   ├── src/                       # main.cpp、RustBridge、12 个 C++ 控制器与 5 个平台适配器
│   ├── terminal/                  # 原生 Qt Quick TerminalItem + 内置 libvterm
│   ├── qml/                       # 103 个 QML 视图、组件与主题配置文件
│   └── tests/                     # C++ 单元测试 + Qt Quick (qmltestrunner) 组件交互测试
├── resources/                     # 图标、Material Icons 字体、内置工具/帮助 JSON、主题 JSON、可选离线插件种子
├── docs/ARCHITECTURE.md           # 详细系统架构与子系统契约
└── dist/FastCmd/                  # Windows 便携独立发布包（FastCmd.exe）
```

### 调用链路

```text
QML Views (qt-shell/qml)
   │  Q_PROPERTY / Q_INVOKABLE / Signals
   ▼
C++ Controllers & RustBridge (qt-shell/src)
   │  C ABI (fastcmd_ffi.h · JSON RPCs + Event Push + Frame Buffer)
   ▼
fastcmd-ffi ──► fastcmd-app ──► fastcmd-infra ──► fastcmd-platform ──► fastcmd-domain
```

---

## 五、本地构建与测试（Windows x64）

### 环境要求
- **Rust**：1.80+（MSVC 工具链）
- **C++ / 构建工具**：Visual Studio 2022 / 18 MSVC x64、CMake 3.21+、Ninja
- **Qt**：Qt 6.10.3 MSVC 2022 x64 SDK（含 `Core`、`Gui`、`Widgets`、`Qml`、`Quick`、`QuickControls2`）

### 更新应用版本

版本号统一取自根目录 [Cargo.toml](Cargo.toml) 的 `[workspace.package].version`。在仓库根目录使用 Python 3.11+ 和 Cargo 运行以下命令，版本号不带 `v` 前缀。

```powershell
python tools/version.py 2.0.0
```

命令会同步工作区版本、`Cargo.lock`、README、架构文档和官网静态版本标注。已手动修改 `Cargo.toml` 时，运行 `python tools/version.py` 即可补齐其余文件。只检查是否一致可运行 `python tools/version.py --check`。

桌面端、OTA 和安装包在构建时读取工作区版本。发布流程会先检查版本一致性，再按版本号识别预发行版。推送标签时需使用 `v` 加版本号。手动发布时可额外将正式版标记为预发行版。官网的下载卡片始终显示实际发布的版本。

手动运行 [Windows 构建](.github/workflows/release.yml) 时，默认只生成安装包和校验文件，可在运行页面的 **Artifacts** 中下载。要发布新版本，请先更新版本号，再取消勾选「仅构建并上传 Actions 产物」。勾选「预发行版」不会改变标签名。如果 `dev` 对应的版本标签已存在，工作流会提示并跳过发布，保留已有标签和 Release。

### 1. 构建 Rust FFI 与 Qt 桌面端

在 x64 Visual Studio 开发者命令行（或先执行 `vcvars64.bat`）中运行，并将 `$env:QTDIR` 指向 Qt SDK 路径（例如 `...\6.10.3\msvc2022_64`）：

```powershell
# 1. 编译 Rust C-ABI 动态库 (target/release/fastcmd_ffi.dll)
cargo build --release --locked -p fastcmd-ffi

# 2. 配置并编译 Qt 6 桌面壳层 (qt-shell/build/fastcmd.exe)
cmake -S qt-shell -B qt-shell/build -G Ninja -DCMAKE_BUILD_TYPE=Release "-DCMAKE_PREFIX_PATH=$env:QTDIR"
cmake --build qt-shell/build --target fastcmd
```

构建三个可分发版本时运行 `./packaging/build.ps1 -Edition All`。脚本部署 Qt 与 C++ 运行库，在 `dist/` 生成两个安装包和便携 ZIP。集成插件版将 FFmpeg、Python、PowerShell 和 Android 四种完整运行环境作为受管插件种子安装，首次启动自动激活；CLEAN 和便携版不携带插件运行文件或离线种子，按需下载安装。FFmpeg 固定清单用于校验官方压缩包、可执行文件和许可证。产物测试在隔离 PATH 和全新用户目录中验证集成版种子激活，以及 CLEAN/便携版缺失提示、真实安装、视频播放与卸载。安装版升级只清理旧应用目录中的内置视频组件及待替换种子，保留已激活的用户插件运行目录。

仅开发测试时，可先执行 `./packaging/prepare-media-runtime.ps1`，再将仓库的 `build/media-runtime` 加入测试进程 PATH。正式发行版始终使用已激活的受管 FFmpeg 插件。

### 2. 运行质量门禁与自动化测试

```powershell
# 在临时目录中验证版本同步与失败回滚
python -m unittest tools.test_version

# Rust 格式、静态检查与全量单测
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace -- --test-threads=1

# Qt C++ 单元测试 + QML 交互回归测试
ctest --test-dir qt-shell/build --output-on-failure
```

核心测试套件包括：
- **Rust Workspace**：领域策略、原子存储与迁移、PTY/OSC 7、执行器与脱敏、架构分层规则（`architecture_rules`）、FFI 冒烟测试。
- **Qt C++**：`script_editor_test`（4 语言语法高亮/模板错误检测/外部编辑器监听）、`scrcpy_window_host_test`、`controller_parity_test`（终端/脚本/设置与插件/视频/预设/悬浮窗/更新端到端联调）。
- **Qt Quick (`qmltestrunner`)**：`tst_terminal_tab_close`、`tst_parity_components`（涵盖鼠标拖选、脚本编辑器快捷键、查找替换、自动换行、参数默认值、必填校验、视频时间轴与缩放、设备选择器等交互用例）、`tst_theme_tokens`（主题 Token、预设配置一致性与 Glass 原子切换）。

---

## 六、数据目录与 V1 自动迁移

FastCmd 使用独立的本机数据目录，并在首次启动时自动无损拷贝迁移旧 V1（`PopTools`）数据：

```text
Windows: %LOCALAPPDATA%\FastCmd
```

- **首次启动自动迁移**：当 `FastCmd` 目录尚未初始化且同级存在旧 `PopTools` 目录时，自动将 `config.json`、`video-preview.json`、`tools/`、`scripts/`、`themes/`、`backups/` 无损复制到 `FastCmd` 并写入 `.migrated_from_poptools` 标记，同时自动完成 `config.json` v1→v2 迁移；原 `PopTools` 目录保持不动，可与 V1 安全共存。
- **脚本环境变量与分享双兼容**：脚本运行时同时注入 `FASTCMD_*` 与旧 `POPTOOLS_*` 环境变量；剪贴板导入同时支持新格式 `fastcmd.custom-script` 与旧格式 `poptools.custom-script`。
- **目录覆盖与容错**：可通过环境变量 `FASTCMD_DATA_DIR`（兼容 `POPTOOLS_DATA_DIR`）指定隔离数据目录；损坏的配置或单条非法脚本文件会自动隔离备份。
- 关闭主窗口默认最小化至系统托盘，完全退出请通过托盘菜单选择「退出」。

---

## 七、开源许可证

FastCmd 的项目代码采用 [MIT 许可证](LICENSE)。随项目分发的第三方组件适用各自的许可证，详见 [第三方许可声明](THIRD_PARTY_NOTICES.md)。
