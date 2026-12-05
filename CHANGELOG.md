# 更新日志 · Changelog（V1 PopTools → V2 FastCmd 全面升级）

本文档对比 **V1（`1.2.4`，泡泡的工作台 / PopTools，Python 3.11 + PySide6）** 与 **V2（`2.0.0-alpha.1`，FastCmd，Pure Rust + Qt 6 C++20/QML）** 的品牌升级、架构重构、性能跃升、新增功能、行为对齐与范围调整。

---

## 概览：V1 与 V2 核心差异一览

| 维度 | V1（`1.2.4` · PopTools） | V2（`2.0.0-alpha.1` · **FastCmd**） |
| --- | --- | --- |
| **品牌与产品定位** | 泡泡的工作台 / Pop’s Workbench | **FastCmd**（去个人化，聚焦脚本与命令极速管理与运行） |
| **核心技术栈** | Python 3.11 + PySide6 6.11 + Pydantic + PyAV + PyInstaller | **Rust 5-Crate Workspace (`fastcmd-*`) + C-ABI `fastcmd_ffi` + Qt 6.10.3 C++20/QML + 原生 `libvterm`** |
| **主程序运行时** | 依赖打包的 Python 解释器与数十个 Python 依赖库 | **纯原生二进制（`FastCmd.exe` + `fastcmd_ffi.dll`）**，应用本体零 Python 运行时依赖 |
| **架构与并发安全** | 单仓 Python 模块 + 全局路径与回调 | 严格 5 层 DAG（由 Cargo 与架构适应度测试强制校验）、显式 `AppPaths`、统一 `ResourceOccupationCoordinator` 与 4 阶段 `LifecycleManager` |
| **视频预览引擎** | PyAV / 单次解码，逐帧步进平均约 `147 ms/帧` | 持久化 FFmpeg `rawvideo rgb24` 流式解码 + 14 帧环形缓冲 + **WinMM 单调硬件音频主时钟** + **128 MB 区间 `ScrubCache` & 预热器**，实测逐帧降至 **2.7–3.3 ms/帧（提速 ~45–50×）** |
| **视频时间轴体验** | 基础播放头拖动与简单缩放 | **剪映风格交互**：暂停逐帧自动平移跟随、边缘拖拽 16ms 自动卷动、播放头锚点对数缩放、毫秒+帧号点击直跳、长按连发与 `J`/`K`/`L` 剪辑快捷键 |
| **自定义脚本编辑器** | 基础 `TextArea`，存在右键层拦截导致鼠标 A→B 拖选失效 | **IDE-Lite 代码编辑器**：修复全应用拖选 + 原生 C++ `QSyntaxHighlighter`（4 语言 + 模板高亮与错误波浪线）+ 行号槽/当前行高亮/查找替换/快捷键/动态自动换行/全屏专注/未保存保护/外部编辑器自动同步 |
| **脚本模板与参数交互** | 编辑时无实时预览、仅部分控件可保存默认值 | **9 项 V1 行为全对齐 + 4 项交互升级**：300ms 实时参数解析与渲染结果预览、`+ 插入参数` 与选区提取、预览芯片点击跳转、必填就地红框聚焦、全控件（含开关/下拉/单选）保存默认值 |
| **控制台与存储可靠性** | 全量字符串拼接输出 | `ConsoleRingBuffer` 固定上限 $O(\Delta)$ 增量行流 + 跨 chunk ANSI 清洗与 `@secret` 实时脱敏 + 原子写盘与损坏自动备份隔离 |
| **数据目录与兼容** | `%LOCALAPPDATA%\PopTools` | 切换至 **`%LOCALAPPDATA%\FastCmd`**，首次启动**自动无损复制迁移**旧 `PopTools` 配置与脚本 |

---

## `2.0.0-alpha.1` — V2 全面重构与升级详情

### 1. 架构与底层内核重构（Pure Rust + Qt 6 C++20）
- **品牌与全仓深度重命名**：正式更名为 **FastCmd**（涵盖 5 个 Rust crate `fastcmd-*`、C-ABI `fastcmd_ffi`、Qt 构建目标 `fastcmd`、QML 终端模块 `FastCmd.Terminal`、应用标识与发布包 `dist/FastCmd/FastCmd.exe`）。
- **5-Crate 严格分层后端**：
  - `fastcmd-domain`：零 OS / 零异步运行时的纯领域模型、v1→v2 迁移与策略（参数模板、ADB 静态检测、并发淘汰策略）。
  - `fastcmd-platform`：Windows / macOS 窗口边框、桌面毛玻璃、前台窗口钩子（`SetWinEventHook`）、进程树终止与悬浮窗几何计算。
  - `fastcmd-infra`：原子 JSON 写盘与损坏备份、旧 `PopTools` 数据首次自动迁移、带 SHA-256/512 与 Zip-Slip 防护的插件安装器、`rustls-tls` 安全 HTTP 更新器、跨进程插件锁、`portable-pty`、ADB/scrcpy、FFmpeg 引擎与主题目录。
  - `fastcmd-app`：统一组合根 `ApplicationContainer`、4 阶段确定性关闭（`Ui → Workloads → Workers → Infrastructure`）、统一资源占用协调器 `ResourceOccupationCoordinator` 与有界 $O(\Delta)$ `ConsoleRingBuffer`。
  - `fastcmd-ffi`：C-ABI 动态库，内置 Tokio 运行时，向 Qt C++ 壳层暴露 **93 个 JSON RPC 命令**、异步事件推送与视频帧字节通道。
- **原生 Qt 6 C++20 / QML 壳层**：
  - 完整迁移并重构 103 个 QML 视图/组件、12 个 C++ 控制器、5 个平台适配器与内置 C 语言 `libvterm` 终端渲染项。
  - 在 `qt-shell/CMakeLists.txt` 中显式声明项目头文件 `OBJECT_DEPENDS`，彻底规避中文 Windows 环境下 MSVC `/showIncludes`（CP936）与 Ninja（UTF-8）编码不一致导致的陈旧 `.obj` ABI 崩溃问题。

### 2. 视频预览引擎与剪映级时间轴交互（重大升级）
- **高性能解码与同步架构**：
  - 采用持久化 `ffmpeg rawvideo rgb24` 流式解码器配合 14 帧环形缓冲区和 8ms 调度节拍。
  - Windows 端引入 **WinMM 单调硬件音频主时钟** 驱动播放同步，消除播放卡顿与漂移。
  - 新增 **128 MB 线程安全区间 `ScrubCache`**、后台邻域预热器 `ScrubCacheWarmer` 与并行胶片缩略图生成；在实测本地视频上，连续逐帧步进由 V1/初版约 `147 ms/帧` 优化至 **`2.7–3.3 ms/帧`**（60/60 缓存命中）。
- **剪映风格时间轴交互（P0 全面落地）**：
  - 暂停状态逐帧步进时，播放头移出当前视口会自动平移跟随，不再丢失锚点视野。
  - 拖动播放头靠近时间轴左右边缘时，触发 16ms 连续自动卷动。
  - 新增**以播放头为锚点的对数缩放滑块**（同步 `Ctrl+滚轮`），缩放过程中播放头视觉位置保持稳定。
  - 胶片缩略图在缩放与滚动期间复用缓存占位，消除闪烁。
  - 时间码同时展示**毫秒与帧号**，点击可直接输入秒数（`12.5`）、时间码（`01:05.250`）或帧号（`90f`）精准跳转。
  - 逐帧按钮支持长按连发，并新增 `J` / `K` / `L`、`Shift+Left` / `Shift+Right`、`Home` / `End`、`Shift+Z`、`Ctrl+C` 等专业剪辑快捷键。

### 3. 自定义脚本模板：9 项 V1 行为对齐 + 4 项交互升级
- **9 项 V1 行为对齐（Rust 核心与执行器）**：
  1. **运行前必填校验**：缺失必填参数时直接拦截执行，返回 `缺少必填参数：...` 并记录控制台日志。
  2. **PowerShell 执行环境对齐**：内联执行自动注入 `-ExecutionPolicy Bypass` 及 UTF-8 输出头（`$OutputEncoding` / `[Console]::OutputEncoding`），彻底解决中文输出乱码。
  3. **条件参数支持**：`exec.args` 完整支持 `?param:payload` 条件拼接语义。
  4. **跨段模板渲染**：`command` / `args` / `cwd` / `env` 统一共享完整参数定义渲染。
  5. **输出清洗与敏感脱敏**：新增跨 chunk 状态机 `OutputCleaner`，自动剥离 ANSI 转义序列并将 `@secret` 参数值实时脱敏为 `***`；注入 `PYTHONUTF8=1`、`NO_COLOR=1`、`TERM=dumb`；Batch 执行关闭 stdin 防止挂起；完整支持 GBK/GB18030/UTF-8/UTF-16 解码。
  6. **全控件与 Override 工具保存默认值**：打通全部 10 类控件（含 `boolean`、`choice`、`radio`，选项型自动重排首选项）及非自定义 `Override` 工具持久化。
  7. **严格 V1 类型校验**：仅接受 `@dir`，拒绝非 V1 别名；`@number` 增加有限浮点数 `f64::is_finite` 校验。
  8. **Bash / 搜索 / 默认标题对齐**：Bash 使用 `-lc` 登录 Shell；搜索同时匹配 `tags`（子串与拼音）；空标题新建自动落为 `未命名命令`。
  9. **无损模板预览**：`render_parameter_template` 遇到瞬时输入校验失败时仍保留已解析的 `parameters` 列表。
- **4 项参数表单与模板交互升级（Qt 6 / QML）**：
  1. **实时解析与渲染预览**：编辑命令时 300ms 防抖展示识别出的参数芯片（类型、默认值/密码遮罩、选项数）、语法错误提示及可折叠的替换结果预览。
  2. **`+ 插入参数` 快捷模板弹窗**：内置 11 种常用模板（含 `Var` 复用变量），在光标处插入并自动选中参数名；有选区时直接把选区作为默认值。
  3. **必填参数就地引导**：点击运行时未填项边框与标签标红、下方提示「请填写此必填项」、自动滚动聚焦首个缺失项并弹出错误 Toast，编辑后立即清除红框。
  4. **全控件「设为默认值」**：所有 9 类渲染控件（含开关、下拉、单选）均提供一键保存默认值按钮，值偏离默认值时高亮提示，保存同步刷新期间不提前销毁委托，确保成功/失败 Toast 稳定送达。

### 4. 脚本编辑器 IDE-Lite 全面重构（含全应用拖选修复）
- **根治全应用鼠标 A→B 拖选失效**：移除 `AppTextEditMenu.qml` 中抢占左键独占指针的 `TapHandler(WithinBounds)`，全应用 8 处文本输入框全面恢复原生拖选、双击选词、三击选行、Shift+点击扩选与右键保留选区。
- **修复文件拖入与动态自动换行**：
  - `FilePathDropArea.qml` 拖入文件路径改为在光标处 `insert()`（保留 `Ctrl+Z` 撤销栈），不再覆盖整段文本。
  - `ScriptCodeEditor.qml` 由外层 `Flickable` 显式接管 `contentWidth` / `contentHeight` 与 `TextArea` 尺寸，切换「自动换行: 开 / 关」立即按可视区宽度折行并归零横向滚动，同步修正行号槽对齐。
- **新增原生 C++ `QSyntaxHighlighter`（`ScriptEditorController`）**：
  - 支持 PowerShell / Python / Bash / Batch 词法高亮与明暗双主题切换。
  - 最高优先级高亮 PopTools `Var`/`pVal` 与 `${...}` 占位符，对未闭合占位符或非法 `@类型` 标红波浪下划线；纯视觉渲染，零修改文档与撤销栈。
- **新增专业编辑器能力**：
  - 左侧动态行号槽（自动换行与横向滚动均精确对齐）+ 当前行底色高亮 + 底部状态栏（行/列/已选字数/总行数/字号重置/换行开关）。
  - 完整键盘体验：`Tab` / `Shift+Tab` 4 空格多行缩进与反缩进、`Enter` 自动续缩进（`:`/`{` 加缩进）、`Ctrl+S` 保存、`Ctrl+/` 按语言切换注释、`Ctrl+D` 复制选区或行、`Ctrl+F` / `Ctrl+H` 内联查找替换条、`Ctrl+滚轮` / `Ctrl+=`/`-`/`0` 字号缩放。
  - **模板双向联动**：右键或「+ 插入参数」可将选区一键提取为参数；点击下方预览芯片可自动跳转并选中编辑器内对应占位符。
  - **专注模式与安全保护**：一键切换「全屏编辑 / 退出全屏」（自动收起顶部元信息）；修改未保存时按 `Esc` / 关闭弹窗触发二次确认。
  - **外部编辑器自动同步**：点击「外部编辑」按脚本类型写出 UTF-8 临时文件并优先拉起 VS Code（否则系统默认编辑器/记事本），通过目录+文件双监听（兼容原子重命名保存）+ 150ms 防抖自动回填编辑区，关闭弹窗自动清理临时文件。

### 5. 终端、Android 工具、主题与质量工程
- **终端**：Windows ConPTY / macOS PTY + 原生 `libvterm`、多标签与分组、水平/垂直标签栏、OSC 7 工作目录追踪、文件管理器右键打开终端并前置唤醒单实例窗口。
- **Android 预设**：ADB 设备检测、内嵌 scrcpy 多屏投屏、视频+系统音+麦克风+Logcat 联合录制。
- **主题体系**：内置 Material 3（浅色/深色/系统 + Glass 液态玻璃）、Mario、Windows XP 主题与用户 JSON 主题扩展。
- **自动化验证体系**：
  - Rust 全量单测 + 架构适应度测试 + FFI 冒烟测试。
  - C++ 独立测试：`script_editor_test`、`scrcpy_window_host_test`、`controller_parity_test`。
  - Qt Quick 交互测试：`tst_terminal_tab_close`（8 项）、`tst_parity_components`（32 项，覆盖物理鼠标拖选、代码编辑器全功能、模板预览与参数默认值、视频时间轴）。

---

## 破坏性变更与范围收敛（Breaking Changes）

1. **移除 Jira / 飞书（Feishu）专用模块**：V2 聚焦通用本地开发工作台，不再包含 V1 中的 `JiraFeishuWorkspace` 及相关私有流程代码。
2. **主程序不再内置 Python 运行时**：应用本体完全由 Rust + Qt 6 C++ 原生驱动；仅在运行用户自己的 Python 脚本时，按需在「设置 → 运行环境」中选择托管 Python 插件或本机 Python，并通过 Python Doctor 检查依赖。
3. **参数类型严格按 V1 规范收口**：目录选择器仅支持 `@dir`，不再接受非标准 `@directory` 或 `@android_device` 占位符别名；`@number` 拒绝非有限数值。

---

## 从 V1 平滑升级说明

- **数据目录自动迁移**：V2 默认使用独立目录（Windows：`%LOCALAPPDATA%\FastCmd`，macOS：`~/Library/Application Support/FastCmd`）。首次启动检测到同级存在旧 `PopTools` 目录时，会自动无损复制 `config.json`、`video-preview.json`、`tools/`、`scripts/`、`themes/`、`backups/` 并写入 `.migrated_from_poptools` 标记，同时自动完成 `config.json` v1→v2 迁移；原 `PopTools` 目录原样保留，不破坏 V1 安装。
- **脚本与分享完全向后兼容**：运行时同时注入 `FASTCMD_*` 与旧 `POPTOOLS_*` 环境变量；剪贴板分享导入同时支持新格式 `fastcmd.custom-script` 与旧格式 `poptools.custom-script`；已使用 25 份真实 V1 生产脚本验证全量迁移与启动，0 报错、0 隔离文件。
