# 泡泡的工作台（PopToolProject）功能分析与架构优化方案

> **分析基线**：版本 `1.2.4`（[pyproject.toml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/pyproject.toml)） · Python 3.11 + PySide6 6.11.1 (Qt Quick/QML) + C++ Native (`libvterm`) + PyAV + Pydantic v2  
> **代码规模**：72 个 Python 文件（19,523 行） · 103 个 QML 文件（19,037 行） · C++ 原生终端（~1,400 行，不含第三方 `libvterm`） · 72 个测试文件

---

## 一、当前项目功能全景

泡泡的工作台（Pop’s Workbench）是一款面向开发、测试与日常效率场景的跨平台（Windows / macOS）本地桌面工作台。其核心工作流为：**终端即时验证命令 → 转为参数化自定义脚本 → 表单/悬浮窗快捷复现 → 辅以设备与多媒体预设工具**。

| 业务域 | 核心功能与能力边界 | 关键实现模块 |
| :--- | :--- | :--- |
| **1. 自定义脚本工作台** | 支持 PowerShell / Bash / Batch / Python 参数化脚本（`${名称@类型:默认值}`、`Var` 别名、文件/目录/密码/枚举/布尔/数值/Android 设备探测）；支持拼音/关键词搜索、4 种排序与拖拽重排；单脚本剪贴板 JSON 分享导入与批量目录备份迁移；并发配额（1–5）与抢占式替换；多独立运行窗口共享状态与控制台输出。 | [app_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/app_controller.py), [execution_coordinator.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/runners/execution_coordinator.py), [execution_manager.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/runners/execution_manager.py), [parameter_templates.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/domain/parameter_templates.py), [tool_session_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/tool_session_controller.py) |
| **2. 内置多标签原生终端** | 基于 C++ `TerminalItem` + `libvterm` 与 Windows ConPTY / macOS PTY 渲染；支持多标签、彩色折叠分组、拖拽排序与建组、水平/垂直侧栏切换、OSC 7 工作目录追踪、PowerShell 7 预测历史列表切换、选中文本一键转脚本、命令行 `--terminal --cwd` 唤起。 | [developer_console_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/developer_console_controller.py), [terminalitem.cpp](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/native/terminalitem.cpp), [conpty.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/conpty.py), [TerminalTabBar.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/TerminalTabBar.qml) |
| **3. 视频预览预设工具** | 基于 PyAV 的多线程异步解码播放、渐进式 Scrub Proxy 缓存生成、时间轴连续缩略图（Filmstrip）、悬停实时预览、逐帧/倍速/音视频同步、画面缩放平移与当前视口截图、拖放导入及播放列表进度持久化。 | [video_preview_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/video_preview_controller.py), [video_media.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/video_media.py), [video_proxy.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/video_proxy.py), [video_scrub.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/video_scrub.py) |
| **4. Android 投屏与联合录制** | 异步 ADB 设备发现与多屏幕 `displayId` 枚举；scrcpy 原生窗口嵌入主界面几何同步与独立并发配额；联合录制设备画面、系统音/麦克风与 `logcat` 并自动归档导出。 | [android_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/android_controller.py), [scrcpy_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/scrcpy_controller.py), [scrcpy_display_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/scrcpy_display_controller.py), [preset_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/preset_controller.py) |
| **5. 调色盘与 Jira 飞书推送** | `#RRGGBB` / `#AARRGGBB` 交互式调色盘 + 全屏像素取色浮层；内置（默认禁用 `enabled: false`）的 Jira 看板/JQL 汇总与飞书机器人定时推送系统。 | [screen_color_picker.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/screen_color_picker.py), [jira_feishu_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/jira_feishu_controller.py), [jira_feishu_core.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/jira_feishu_core.py) |
| **6. 悬浮窗与动态主题/材质** | 切出主窗口后显示全局悬浮入口，支持 **Default 边缘抽屉 / Decade 机械卡包 / ZIO 底部黑金腰带 Dock** 三种形态及卡片飞行/归位动效；JSON 驱动动态主题（`material3` / `winxp` / `mario` / `glass` + 用户主题）与 Windows LiquidGlass Shader 液态玻璃材质。 | [floating_launcher_controller.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/floating_launcher_controller.py), [FloatingLauncher.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/FloatingLauncher.qml), [theme_catalog.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/theme_catalog.py), [desktop_backdrop.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/desktop_backdrop.py) |
| **7. 运行环境、插件与桌面壳** | Windows 下 Python / Android / PowerShell 插件的在线发现、哈希校验安装、跨进程文件锁、占用仲裁与本地环境切换；Python Doctor 静态依赖分析与异步安装；单实例激活、系统托盘、GitHub Release OTA 更新与延后安装。 | [plugin_service.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/plugin_service.py), [runtime_environment.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/runtime_environment.py), [python_doctor.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/python_doctor.py), [app_updater.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/app_updater.py), [system_tray.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/system_tray.py) |

---

## 二、当前架构诊断：可优化的 8 大核心问题

项目最初具备良好的分层意识（`domain` / `application` / `viewmodels` / `runners` / `infrastructure` / `ui`），在 1.1.5 性能重构中也完成了部分拆分（如抽离 `PythonDependencyController`、`ToolConsoleStore`、`ToolAnalysisService`、`PluginService`）。但随着 1.1 → 1.2.4 期间快速叠加了**视频预览、多形态悬浮窗、终端分组、LiquidGlass、插件管理**等重型功能，当前架构已出现明显的复杂度聚集与边界侵蚀。

### 1. ViewModel 层严重膨胀为“上帝控制器（God ViewModel）”

多个 ViewModel 同时承担 **UI 状态暴露、核心业务编排、多线程/定时器调度、外部进程管理、文件对话框/剪贴板交互**，单类动辄 800–1,500 行、60–96 个方法：

| 模块 | 代码行数 | 方法 / Signal / Property / Slot | 混杂的非 UI 职责 |
| :--- | :---: | :---: | :--- |
| [VideoPreviewController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/video_preview_controller.py) | **1,460** | 96 / 11 / 25 / 27 | 同时直接编排 6 个 `LatestWorker` 后台线程、7 个 `QTimer`、Scrub Proxy 生成状态机、时间轴缩略图调度、悬停预览、音频时钟同步、播放列表 JSON 持久化、`QFileDialog` 与剪贴板截图。 |
| [DeveloperConsoleController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/developer_console_controller.py) | **1,052** | 88 / 15 / 19 / 41 | 混杂标签 CRUD、分组持久化、ConPTY/PTY 进程生命周期、OSC 7 协议正则流式解析、PowerShell 插件状态二次代理、语法配色、路径转义。 |
| [AppController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/app_controller.py) | **919** | 83 / 20 / 15 / 35 | 混杂导航路由、工具列表筛选排序、工具增删改与剪贴板导入导出、执行调度代理、2s ADB 轮询、`QFileDialog`、托盘菜单数据供给、scrcpy 几何代理、Python Doctor 信号透传。 |
| [FloatingLauncherController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/floating_launcher_controller.py) | **742** | 59 / 7 / 12 / 33 | 混杂 3 种主题几何算法（edge / drawer / dock）、250ms 全局前台窗口轮询与 `QApplication` 事件过滤、多屏幕追踪、双 `ToolListModel` 投影、卡片打开/归位状态机。 |
| [PresetController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/preset_controller.py) | **478** | 30 / 7 / 3 / 5 | 强行合并了两个毫无关联的业务域：**Android 联合录制**（直接操作 `QProcess` 与 `scrcpy_controller` 私有函数 `_close_window`/`_find_process_window`）和**屏幕取色**。 |

### 2. 组合根碎片化、隐式全局单例与 Monkey-Patch 式横切耦合

- **动态猴子补丁注入依赖**：[bootstrap.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/application/bootstrap.py#L100-L120) 通过运行时向实例动态赋值 `lambda` 来串联插件变更互斥与占用检查（如 `execution_coordinator.plugin_mutation_active = lambda ...`、`android_controller.plugin_discovery_allowed = lambda ...`、`app_controller.plugin_mutation_active = lambda ...`、`manager.busy_check = lambda ...`）。这种做法绕过了静态类型检查（`mypy --strict`），调用方不得不使用 `getattr(self, "plugin_mutation_active", lambda: False)()` 防御，契约极其脆弱。
- **组合根不完整与退出清理分散**：[FloatingLauncherController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/main.py#L211)、[SystemTrayController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/main.py#L172)、[SystemBackdropController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/main.py#L217)、[WindowChromeController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/main.py#L241) 未纳入 `ApplicationComponents`，而是在 `main.py` 中直接拼装；`aboutToQuit` 清理回调散落在 `main.py`、`bootstrap.py`、`AppController.__init__`、`FloatingLauncherController.__init__` 四个位置，缺乏有序的关停阶段控制。
- **`paths.py` 全局可变状态与反向导入**：[paths.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/paths.py#L21-L122) 持有进程级可变全局 `_managed_paths`，并在 `bundled_adb_path()` 等函数中反向延迟导入 `poptools.infrastructure.runtime_environment`；同时文件自身（320 行）混杂了路径解析、插件记录缓存、ZIP/TAR 解压与 SHA-256 校验，破坏单测隔离与分层边界。

### 3. 分层边界侵蚀与 ViewModel 网状互依

通过静态 AST 导入分析，当前依赖矩阵暴露以下结构性缺陷：

- **显式逆向跨层依赖**：[infrastructure/system_tray.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/system_tray.py#L16-L17) 直接依赖 `viewmodels/app_controller.py`，破坏 `viewmodels -> infrastructure` 的单向分层。
- **ViewModel 网状互依（13 条 VM→VM 跨文件耦合）**：`AppController` 耦合 5 个子 VM，`FloatingLauncherController` 同时持有 `AppController` + `SettingsController`，`ToolSessionController` 与 `AppController` 形成**双向循环引用**（依赖运行时局部 `import` 破环），`DeveloperConsoleController` 与 `SettingsController` 耦合 `PluginController`。
- **缺失 Application 用例层 & Infrastructure 过重绑定 Qt**：除 `bootstrap.py` 外，`application/` 目录为空，业务用例被迫下沉至 ViewModel；同时有 **22 个 `infrastructure` 模块直接依赖 `PySide6`**（甚至包含 `QWidgets` / `QWindow`），导致大量基础设施服务无法脱离 Qt 事件循环独立测试或复用。

### 4. 配置存储单点臃肿与非类型化契约

- [ConfigStore](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/config_store.py) 高达 **777 行 / 69 个方法**，把应用外观、终端布局、悬浮窗坐标、OTA 状态、执行配额、Android 设备、运行环境路径、自定义脚本排序/使用次数/最近记录、目录批量备份迁移全部塞进同一个类。
- 内部基于无类型 `dict[str, Any]` 与手写 `isinstance` 校验，每次 `load_config()` 都会执行 `deepcopy(self._snapshot)`，既冗余又缺少集中式 Schema 演进与版本迁移机制。
- [SettingsController](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/viewmodels/settings_controller.py#L185-L209) 还承担了用户手册 JSON 加载、参数模板预览与文件选择等非设置职责，并在构造器中按平台私自实例化 `PluginService` / `RuntimeEnvironment` / `PluginController`。

### 5. 遗留模块封装不足与平台分支散落

- **遗留脚本直贴问题**：[jira_feishu_core.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/infrastructure/jira_feishu_core.py)（1,066 行）保留了独立 CLI 脚本形态：
  - **导入即触发全局副作用**：修改 `sys.stdout`/`sys.stderr` 编码并全局禁用 `urllib3` 不安全请求警告（L35–42）；
  - **模块级可变全局状态**：`_LOG`、`CONFIG_PATH`、`MAPPING_PATH`、`CACHE_PATH`（L51–85），无法支持并发多任务或干净的单测隔离；
  - **库内直接调用 `sys.exit(1)`**（L93）；
  - **安全隐患**：`LegacySSLAdapter` 默认关闭主机名校验和证书校验（`CERT_NONE` + `check_hostname = False`，L66–67）。
- **平台条件散落**：`sys.platform == "win32"` 分支遍布 `main.py`、`bootstrap.py`、`paths.py`、`settings_controller.py`、`developer_console_controller.py`、`execution_manager.py` 等核心路径，缺少统一的平台适配器抽象。

### 6. QML 前端“巨无霸组件”与非类型化上下文

- **超长单体 QML 文件**：
  - [Main.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/Main.qml)（**1,097 行**）：混杂主窗口框架、主题/玻璃绑定、快捷键、8 个弹窗 Loader 及预热定时器、以及长达 250 行的多窗口生命周期池（`recentToolWindows` / `pendingToolWindows` / `queuedToolWindows` / `retiredToolWindows`、异步孵化与 32ms 回收轮询）。
  - [TerminalTabBar.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/TerminalTabBar.qml)（**1,042 行**）：单个文件堆叠了水平/垂直两种布局、分组编辑/确认弹窗、拖拽排序与跨组拖拽合并、多选状态机、溢出滚动计算。
  - [JiraFeishuWorkspace.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/JiraFeishuWorkspace.qml)（**874 行**）与 [FloatingLauncher.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/FloatingLauncher.qml)（**672 行**）：后者在多处硬编码 `LauncherStyle.zio` / `LauncherStyle.decade` 条件分支与 16ms 轮询定时器（`returnPreparation`）。
- **预设页非按需加载**：[PresetWorkspace.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/PresetWorkspace.qml#L26-L64) 使用 `StackLayout` 在启动时一次性实例化调色盘、录屏、Jira 飞书（即便默认禁用）、视频预览 4 个重型工作区，增加冷启动开销和常驻内存；且新增预设需同时修改 JSON、`PresetWorkspace.qml`、`Main.qml`（如 L78–92、L971 对 `video_preview` 的硬编码特判）、`bootstrap.py` 和 `main.py`，违反开闭原则。
- **动态 ContextProperty 缺乏静态检查**：`main.py` 将 11 个控制器以 `rootContext().setContextProperty(...)` 注入全局上下文，导致 `qmllint` 无法完整做类型推导，且增加了组件对隐式全局名称的耦合。

### 7. 已知性能瓶颈与后台轮询碎片化

- **高吞吐控制台全量重排瓶颈**：[ConsolePanel.qml](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/src/poptools/ui/qml/components/ConsolePanel.qml#L202-L216) 直接将 `TextArea.text` 绑定到 `controller.consoleText`（上限 200,000 字符），每次 50ms flush 都替换整块文本并重置光标。这直接导致 [Software-Design.md](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/docs/Software-Design.md#L391-L395) 中记录的压力测试瓶颈（5 进程高输出时事件循环间隔 P95 = `137.41 ms`，峰值 `483.55 ms`）。
- **多处定时器轮询**：
  - `AppController._analysis_timer` 每 2 秒轮询当前脚本静态 ADB 分析（实际仅在脚本变更或外部文件修改时才需更新）；
  - `FloatingLauncherController._foreground_timer` 每 250ms 轮询系统前台窗口（空载后台持续唤醒 CPU）；
  - `Main.qml` `cardCleanup`（32ms）、`FloatingLauncher.qml` `returnPreparation`（16ms）等高频轮询补偿动画状态。

### 8. 文档与架构基线漂移

- `pyproject.toml` 已至 `1.2.4`，`README.md` 标注 `1.1.8`，而 `Software-Design.md` 主体基线仍停留在 `1.0.9`（缺失视频预览、多形态悬浮窗、终端分组、插件中心、LiquidGlass 材质等核心设计记录），降低了后续协作者与自动化工具的认知准确性。

---

## 三、优化后的目标架构方案（v2.0 Blueprint）

### 3.1 架构设计原则与总体分层

采用 **“清晰分层 + 垂直特性切片（Vertical Feature Slices）+ 端口与适配器（Ports & Adapters）”** 的模块化单体架构，在保留 PySide6/QML 轻量开发效率的前提下，彻底消除 God ViewModel、隐式全局状态与循环依赖。

```mermaid
flowchart TB
    subgraph Presentation["Presentation Layer (Qt Quick / QML + Typed Singletons)"]
        MainShell["MainWindow / DialogHost / Shortcuts"]
        FeatureViews["Feature Views (Lazy Loaded)"]
        LauncherViews["Floating Launcher Views (Strategy)"]
        ThemeEngine["Theme & Glass System"]
    end

    subgraph ViewModels["ViewModel Layer (Thin Qt Adapters <= 300 LOC)"]
        NavVM["Navigation & Shell VMs"]
        FeatureVMs["Feature ViewModels (Scripts / Terminal / Video / Presets / Settings)"]
        Models["Qt ListModels (ToolList / TerminalTab / ConsoleLine)"]
    end

    subgraph Application["Application Layer (Use Cases, Coordinators & Ports)"]
        UseCases["Use Cases & Workflows (Recording / Import / Scrub / Session)"]
        Coord["Cross-Cutting Coordinators (ResourceOccupation / PresetRegistry / Lifecycle)"]
        Ports["Domain & UI Ports (Protocols: DialogPort / TrayPort / PlatformPort)"]
    end

    subgraph Domain["Domain Layer (Pure Python, Zero Qt Dependencies)"]
        Entities["Models & Schemas (ToolDefinition / AppSettings / TerminalTab)"]
        Policies["Pure Policies (ParameterTemplate / AdbDetection / ConcurrencyPolicy)"]
        RepoPorts["Repository Protocols"]
    end

    subgraph Infra["Infrastructure & Platform Layer"]
        Storage["Atomic Storage & Repositories (JSON / Typed Config)"]
        Engines["Engines (ProcessRunner / VideoDecoder / ConPTY / PluginService / Updater)"]
        Platform["Platform Adapters (Windows / macOS: Chrome, Backdrop, ForegroundHook)"]
        Native["C++ Native Extension (libvterm TerminalItem)"]
    end

    Bootstrap["Composition Root (ApplicationContainer)"]

    Presentation --> ViewModels
    ViewModels --> Application
    ViewModels --> Domain
    Application --> Domain
    Infra --> Domain
    Infra --> Ports
    Bootstrap --> Presentation
    Bootstrap --> ViewModels
    Bootstrap --> Application
    Bootstrap --> Infra
```

**强制依赖铁律（可由 CI 自动校验）**：
1. `domain/` **零外部 UI/框架依赖**（仅标准库 + `pydantic`），不依赖 `PySide6`。
2. `application/` **不依赖 `PySide6.QtWidgets` / `QWindow` / 具体基础设施实现**，仅依赖 `domain/` 与 `Protocol` 端口。
3. `infrastructure/` 与 `platform/` **严禁反向导入 `viewmodels/` 或 `application/` 具体实现**（仅可实现 `ports` 协议）。
4. `viewmodels/` **禁止横向网状互依**；跨特性协作统一经由 `application/` 协调器或领域事件总线完成。

---

### 3.2 核心子系统重构设计

#### 1. 统一组合根与有序生命周期管理（消除猴子补丁与分散清理）

将当前分散在 `main.py` 与 `bootstrap.py` 的对象拼装与退出逻辑收口到 `ApplicationContainer` + `LifecycleManager` + `ResourceOccupationCoordinator`：

```mermaid
sequenceDiagram
    participant Main as main.py
    participant Container as ApplicationContainer
    participant Guard as ResourceOccupationCoordinator
    participant Life as LifecycleManager
    participant Engine as QQmlApplicationEngine

    Main->>Container: build(paths, startup_args)
    Container->>Guard: register_guard(terminal, execution, recording, python_deps)
    Container->>Life: register(phase=UI/WORKLOAD/WORKER/INFRA, service)
    Main->>Engine: register_typed_singletons(container.viewmodels)
    Main->>Engine: load(MainWindow.qml)
    Note over Main,Life: On Exit (aboutToQuit)
    Main->>Life: shutdown_all()
    Life->>Life: Phase 1 Close UI Windows & Hide Tray
    Life->>Life: Phase 2 Stop User Workloads (Scripts / Recording / Scrcpy / Scheduler)
    Life->>Life: Phase 3 Join Background Workers (Video / Terminal PTY / Updater)
    Life->>Life: Phase 4 Release Locks, Plugins & Logging
```

- **显式 `ResourceOccupationCoordinator`**：定义协议 `ResourceGuard(Protocol)`（包含 `occupation_reason(resource: ResourceKind) -> str`），终端、脚本执行协调器、录屏服务、Python 依赖安装器向协调器注册自己；同时提供 `mutation_lock(resource)` 与状态信号。彻底删除 `bootstrap.py` L100–120 的全部 `lambda` 猴子补丁。
- **全量托管组件**：将 `FloatingLauncherController`、`SystemTrayAdapter`、`WindowChrome`、`SystemBackdrop` 全部纳入 `ApplicationContainer` 统一构建与依赖注入，`main.py` 缩减至纯 CLI 分发（worker / migrate / prepare）与 Qt 启动壳（≤ 120 行）。

---

#### 2. 五大 God ViewModel 垂直拆解方案

##### (A) 视频预览子系统（1,460 行 → 5 个高内聚模块）

```mermaid
flowchart LR
    QML["VideoPreviewWorkspace.qml"] --> VM["VideoPreviewViewModel (~220 LOC)"]
    VM --> Play["PlaybackEngine (Clock / AudioSync / FramePump)"]
    VM --> Scrub["ScrubCoordinator (Fast/Exact Scrub / Proxy / Hover)"]
    VM --> Strip["FilmstripService (Timeline Thumbs / Defer Queue)"]
    VM --> List["PlaylistStore (Playlist & Position Persistence)"]
    VM --> Dialog["DialogPort (Open Files / Clipboard)"]
    Play --> Media["video_media / video_audio"]
    Scrub --> Proxy["video_proxy / video_scrub"]
    Strip --> Media
```

- **`PlaybackEngine`**：专注解码循环、8ms 节拍时钟、倍速播放、音视频同步、逐帧步进与播放暂停态管理。
- **`ScrubCoordinator`**：封装拖拽 Scrub 状态机、Stationary Refine、Proxy 渐进式预热调度与悬停预览（独立管理 `cache_worker` / `proxy_worker` / `preview_worker`）。
- **`FilmstripService`**：负责缩略图计算、视口活跃态延迟队列与 `thumb_worker` / `metadata_worker` 调度。
- **`PlaylistStore`**：独立负责播放列表 CRUD、观看进度防抖保存与恢复（`video-preview.json`）。
- **`VideoPreviewViewModel`**：仅作 Qt Property / Signal / Slot 薄胶水层，通过 `DialogPort` 打开文件选择器。

##### (B) 自定义脚本与主工作台子系统（拆解 `AppController` 919 行）

将 `AppController` 拆为 4 个职责单一的对象：
1. **`NavigationViewModel`**：管理当前主页面（`terminal` / `custom` / `preset` / `settings`）与当前选中的 `tool_id`（统一取代分散在 `Main.qml` 中的 `developerSelected` + `settingsSelected` + `appController.section` 三个布尔/字符串拼接态）。
2. **`ScriptCatalogService` + `ScriptListViewModel`**：负责自定义脚本的 CRUD、搜索（含拼音索引缓存）、排序、拖拽重排、剪贴板导入导出、最近使用记录；提供给主界面、悬浮窗与托盘共用，消除 `FloatingLauncherController` 重复拉取并二次排序。
3. **`ScriptExecutionViewModel` + `ToolSessionViewModel`**：负责运行/停止、参数校验与默认值写回、并发容量替换交互、多窗口共享状态；`ToolSessionViewModel` 不再反向持有 `AppController`，而是仅依赖 `ScriptCatalogService` + `ExecutionCoordinator` + `ToolConsoleStore` + `WindowPlacementService`。
4. **事件驱动 ADB 分析**：移除 `AppController` 的 2 秒全局轮询定时器，改为在脚本编辑保存或通过 `QFileSystemWatcher` 监测到当前选中外部脚本文件变化时按需重算 `ToolAnalysisService`。

##### (C) 原生终端子系统（拆解 `DeveloperConsoleController` 1,052 行）

1. **`TerminalSessionManager`（`application/terminal/`）**：管理 ConPTY/PTY 会话生命周期、工作目录环境变量构造、增量 UTF-8 解码与 OSC 7 目录协议解析、PowerShell 快捷键控制序列发送。
2. **`TerminalTabModel`（`QAbstractListModel`）**：替代当前每次变更都整体重建并传给 QML 的 `list[dict]`（`terminalTabs` / `terminalTabGroups`），支持增量角色更新（如某标签运行态或标题变化仅触发 `dataChanged`），并将分组持久化独立为 `TerminalSessionStore`。
3. **`DeveloperConsoleViewModel`**：薄适配器（≤ 250 行），直接把插件安装状态交由 QML 绑定统一的 `PluginViewModel`，不再在终端控制器里重复透传 6 个 `pluginInstall*` 属性与槽函数。

##### (D) 预设工具插件化注册（拆散 `PresetController` & 解耦 `PresetWorkspace`）

- 拆分 `PresetController` 为：
  - `AndroidRecordingService`（纯编排层：管理 scrcpy 录制进程、logcat 进程、停止超时、拉取与归档）+ `RecordingViewModel`；
  - `ColorPickerViewModel`（仅衔接 `ScreenColorPickerOverlay` 与色值转换）。
- 引入 **`PresetRegistry`**（声明式预设注册表）：
  ```python
  @dataclass(frozen=True)
  class PresetDescriptor:
      tool_id: str
      command: str
      qml_component: str          # 例如 "qrc/or/relative/VideoPreviewWorkspace.qml"
      viewmodel_key: str          # 关联的 ViewModel 单例或上下文对象
      keep_alive: bool = False    # 如录屏/视频切页时是否保留实例状态
      tray_accessible: bool = True
      supports_video_drop: bool = False
  ```
- `PresetWorkspace.qml` 改为基于 `PresetRegistry` 的**按需懒加载 `Loader` 池**（仅在首次访问某预设时实例化，且 `enabled: false` 的 Jira 飞书零内存占用）；同时消除 `Main.qml` 中针对 `preset.video_preview` 和 `scrcpy` 的散落硬编码判断。

##### (E) 悬浮窗策略模式重构（拆解 `FloatingLauncherController` 742 行 + `FloatingLauncher.qml` 672 行）

- **引入 `LauncherStrategy` 策略抽象**：
  - `EdgeDrawerStrategy`（Default 边缘贴靠与抽屉展开几何）
  - `DecadePackStrategy`（左侧卡包几何、卡片抽取/归位）
  - `ZioDockStrategy`（底部腰带 Dock、多卡并存坐标与层级同步）
- **QML 按形态懒加载**：将 `FloatingLauncher.qml` 拆为轻量宿主 `FloatingLauncherHost.qml`，按当前 `LauncherStyle` 动态加载 `EdgeLauncherView.qml`、`DecadeLauncherView.qml` 或 `ZioDockView.qml`，彻底消除三套形态相互缠绕的条件分支。
- **事件驱动前台窗口监控**：在 `platform/windows/foreground_monitor.py` 使用 Win32 `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)` 推送前台窗口切换事件（配合 1–2s 低频兜底），取代当前 250ms 高频轮询定时器，降低后台空载唤醒。

---

#### 3. 基础设施层净化与安全修复

1. **强类型分域配置体系（重构 777 行 `ConfigStore`）**：
   - 使用 Pydantic 定义根模型 `AppConfigSchema`（含 `schema_version` 与显式迁移管道 `migrations/`），内含清晰子模型：`AppearanceConfig`、`TerminalConfig`、`FloatingLauncherConfig`、`ExecutionConfig`、`RuntimeSourcesConfig`、`UpdateConfig`、`CustomToolMetadataConfig`。
   - `JsonConfigRepository` 仅负责带文件签名缓存的原子读写、损坏备份与版本迁移（≤ 150 行）。
   - 各业务域通过**只读快照 + 细粒度写方法**操作各自的配置切片，减少不必要的全量 `deepcopy`，并在变更时发送细粒度领域事件（而非由各 Controller 各自维护副本导致不同步）。
   - 将配置目录批量导出/导入迁移抽离为独立的 `WorkspaceBackupService`（`application/backup_service.py`）。

2. **彻底清除 `paths.py` 全局可变状态与反向依赖**：
   - `AppPaths` 回归纯不可变 `@dataclass(frozen=True)`，仅负责目录与文件路径计算。
   - 删除全局 `_managed_paths` 与 `configure_plugin_paths()`；将 `bundled_adb_path()` / `bundled_scrcpy_path()` 收口为显式注入的 `RuntimeLocator` / `RuntimeEnvironment` 服务方法。
   - 将 `prepare_bundled_android_tools()` 中的安全解压、清单校验与 SHA-256 验证抽离到 `infrastructure/archive_installer.py`，与 `plugin_service.py` 共享同一套安全下载与校验管线。

3. **修复 `SystemTray` 逆向依赖与 `DialogService` 收口**：
   - 定义 `application/ports.py` 中的 `TrayCommandPort`（`show_main_window`, `list_presets`, `list_recent_tools`, `open_preset`, `open_recent`, `quit_app`），`SystemTrayAdapter` 仅依赖该 Protocol，不再导入 `AppController`。
   - 新增 `ui/dialog_service.py` 实现 `DialogPort`（文件选择、目录选择、剪贴板读写、外部 URL/目录打开），从 5 个 ViewModel 中彻底移除 `QFileDialog` / `QGuiApplication.clipboard()` 直接调用。

4. **重构 `jira_feishu_core.py`（消除全局副作用与安全隐患）**：
   - 拆分为 `jira_client.py`、`feishu_client.py`、`jira_feishu_formatter.py`、`jira_feishu_sync_service.py`。
   - 移除模块导入时的 `sys.stdout.reconfigure` 与全局 `urllib3.disable_warnings`；移除库内 `sys.exit(1)`（改为抛出业务异常）；移除模块级 `_LOG` / `CONFIG_PATH` / `CACHE_PATH` 全局变量（改为实例构造注入）。
   - TLS 校验默认启用标准系统证书验证；仅在用户于具体方案中**显式勾选“兼容旧版内网 TLS / 跳过证书校验”**时，才在该 `Session` 实例上挂载 `LegacySSLAdapter`。

5. **建立显式平台抽象层（`src/poptools/platform/`）**：
   - 定义统一接口 `PlatformIntegration`：`WindowChromeAdapter`、`DesktopBackdropAdapter`、`ForegroundMonitor`、`ProcessTerminator`、`RuntimeProvisioner`。
   - 按 `platform/windows/` 与 `platform/macos/` 各自实现，由工厂函数按 `sys.platform` 一次性装配，消除分散在 10 余个业务模块里的 `if sys.platform == "win32"` 分支。

---

#### 4. QML 前端架构升级与高吞吐控制台性能优化

1. **解决压测已暴露的最大性能瓶颈：控制台增量渲染**
   - **现状根因**：`ToolConsoleStore` 拼接最大 200KB 完整字符串 → `ConsolePanel.qml` `TextArea.text` 每次 50ms flush 全量重设 → Qt Quick `TextArea` 全量重新排版，导致事件循环 P95 达 `137.41 ms`、峰值 `483.55 ms`。
   - **优化方案（推荐双轨选一，优先方案 A）**：
     - **方案 A（推荐，纯 QML/Qt 虚拟化模型）**：将 `ToolConsoleStore` 升级为按行存储的环形缓冲 `ConsoleLineModel(QAbstractListModel)`（如上限 5,000–10,000 行，超过则 `beginRemoveRows` 批量淘汰头部，新输出仅 `beginInsertRows` 追加尾部），配合 `ListView` + `TextEdit`（只读行/块渲染，支持跨行复制或“全选/复制全部”按钮）。单次追加渲染复杂度从 $O(N)$ 降至 $O(\Delta)$。
     - **方案 B（保留自由跨行框选体验）**：在 C++ 或 PySide6 `QQuickTextDocument` 上实现增量 `QTextCursor.insertText()` 追加与头部超限截断，避免 QML `text` 属性全量赋值导致的整文档重建。

2. **巨型 QML 文件拆解**：
   - `Main.qml`（1,097 行）→ 拆为：
     - `MainWindow.qml`（主窗口壳与导航布局，≤ 300 行）
     - `DialogHost.qml`（所有弹窗懒加载 Loader 与空闲预热逻辑）
     - `ToolWindowManager.qml`（独立运行窗口池、孵化、卡片归位与回收状态机）
     - `MainShortcuts.qml`（全局快捷键表）
   - `TerminalTabBar.qml`（1,042 行）→ 拆为：`TerminalTabStrip.qml`、`TerminalTabDelegate.qml`、`TerminalGroupPill.qml`、`TerminalGroupDialogs.qml`、`TerminalTabDragController.qml`。
   - `JiraFeishuWorkspace.qml`（874 行）→ 按表单分区拆为方案列表、Jira 配置、飞书配置、调度与日志面板 4 个子组件。

3. **QML 强类型模块注册替代散落 ContextProperty**：
   - 使用 `qmlRegisterSingletonInstance("PopTools.Backend", 1, 0, ...)` 注册受控的顶层 ViewModel 单例（如 `NavState`、`ScriptCatalog`、`TerminalVM`、`SettingsVM`、`PluginVM`、`UpdaterVM`），并配合 `pragma ComponentBehavior: Bound` 与 `pyside6-qmllint`，在开发期直接捕获未定义属性、信号签名不匹配与隐式上下文查找。

---

### 3.3 优化后的目标目录结构

```text
src/poptools/
├── main.py                              # 极简入口：CLI 模式分发 + Qt 启动（<=120行）
├── paths.py                             # 纯不可变 AppPaths 与资源路径计算（零全局状态）
│
├── domain/                              # 纯业务域层（零 Qt 依赖，可独立单测）
│   ├── models/
│   │   ├── tool.py                      # ToolDefinition, ExecutorDefinition, ParameterDefinition
│   │   ├── config.py                    # Pydantic 强类型 AppConfigSchema 及分域模型
│   │   ├── terminal.py                  # TerminalTab, TerminalGroup 值对象
│   │   └── plugin.py                    # PluginPackage, RuntimeSource 模型
│   ├── policies/
│   │   ├── parameter_templates.py       # 占位符解析、校验与渲染
│   │   ├── adb_detection.py             # 静态 ADB 分析规则
│   │   └── concurrency.py               # 并发配额与抢占策略
│   └── repositories.py                  # 仓储与配置端口 Protocol
│
├── application/                         # 应用层（用例编排、跨模块协调与端口定义）
│   ├── bootstrap.py                     # 唯一完整组合根 ApplicationContainer
│   ├── lifecycle.py                     # 分阶段有序 LifecycleManager
│   ├── ports.py                         # DialogPort, TrayCommandPort, ResourceGuard 等 Protocol
│   ├── occupation_coordinator.py        # 统一资源占用与插件变更互斥协调器
│   ├── preset_registry.py               # 声明式预设工具注册表
│   ├── backup_service.py                # 批量脚本导出/备份/合并导入用例
│   └── features/                        # 垂直业务应用服务
│       ├── scripts/                     # ScriptCatalogService, ScriptTransferService, ToolAnalysisService
│       ├── terminal/                    # TerminalSessionManager, Osc7Parser
│       ├── video_preview/               # PlaybackEngine, ScrubCoordinator, FilmstripService, PlaylistStore
│       ├── android/                     # AndroidRecordingService, ScrcpySessionService
│       ├── jira_feishu/                 # JiraFeishuSyncService, ScheduleService
│       └── floating_launcher/           # LauncherStrategy (Edge / Decade / Zio), CardLifecycleCoordinator
│
├── runners/                             # 外部进程执行引擎
│   ├── execution_manager.py
│   └── execution_coordinator.py
│
├── infrastructure/                      # 纯技术基础设施适配器
│   ├── storage/                         # atomic_json.py, config_repository.py, json_tool_repository.py
│   ├── media/                           # video_media.py, video_proxy.py, video_scrub.py, video_audio.py
│   ├── runtime/                         # plugin_service.py, runtime_environment.py, archive_installer.py, python_doctor.py
│   ├── android/                         # android_device_service.py, scrcpy_controller.py
│   ├── terminal/                        # conpty.py, native_conpty.py, managed_powershell.py
│   ├── integrations/                    # jira_client.py, feishu_client.py, jira_feishu_formatter.py
│   ├── desktop/                         # system_tray.py, single_instance.py, screen_color_picker.py, theme_catalog.py
│   └── updating/                        # app_updater.py, app_logging.py
│
├── platform/                            # 显式 OS 平台抽象层（消除业务层 sys.platform 分支）
│   ├── base.py                          # PlatformIntegration Protocol
│   ├── windows/                         # chrome.py, backdrop.py, foreground_hook.py, pcm.py, integration.py
│   └── macos/                           # chrome.py, backdrop.py, foreground_monitor.py
│
├── viewmodels/                          # 薄 Qt/QML 适配层（每个 <=300 行，无重业务逻辑）
│   ├── navigation_vm.py
│   ├── script_list_vm.py
│   ├── script_execution_vm.py
│   ├── tool_session_vm.py
│   ├── console_line_model.py            # 增量行缓冲控制台模型
│   ├── terminal_tab_model.py            # QAbstractListModel 终端标签模型
│   ├── developer_console_vm.py
│   ├── video_preview_vm.py
│   ├── recording_vm.py
│   ├── color_picker_vm.py
│   ├── android_vm.py
│   ├── scrcpy_display_vm.py
│   ├── jira_feishu_vm.py
│   ├── floating_launcher_vm.py
│   ├── settings_vm.py
│   ├── plugin_vm.py
│   ├── python_dependency_vm.py
│   └── update_vm.py
│
└── ui/
    ├── dialog_service.py                # 统一 QFileDialog / Clipboard / DesktopServices 适配
    └── qml/
        ├── MainWindow.qml               # 精简主窗口壳
        ├── shell/                       # DialogHost.qml, ToolWindowManager.qml, MainShortcuts.qml, WindowTitleBar.qml
        ├── features/                    # 按业务域分组的 QML 组件（scripts/ terminal/ video/ presets/ settings/ launcher/）
        ├── shared/                      # 通用控件库（AppButton, AppDialog, ParameterForm, GlassSurface 等）
        └── theme/                       # Theme.qml, ThemeConfig.qml, configs/*.json
```

---

### 3.4 架构守卫与工程质量机制

为防止重构后架构再次退化，建议配套引入以下自动化护栏：

1. **CI 分层依赖测试（`tests/test_architecture_rules.py`）**：
   - 使用 Python `ast`（或 `import-linter`）在 `pytest` 中自动断言：
     - `domain` 禁止导入 `PySide6`、`infrastructure`、`viewmodels`、`runners`、`application`；
     - `infrastructure` 禁止导入 `viewmodels`、`application`；
     - `viewmodels` 禁止直接导入 `QFileDialog`；
     - `paths.py` 禁止导入 `infrastructure`。
2. **文件复杂度软阈值监控**：在 PR 检查脚本中提示单文件超过 450 行或单类超过 35 个方法的模块，防止新的 God Class 滋生。
3. **性能回归基线扩展**：在现有 [performance_probe.py](file:///c:/Users/Guangyou.Yu/Documents/Code/PopToolProject/tests/performance_probe.py) 中增加：
   - 控制台增量渲染 5 进程高输出事件循环 P95 / Max 断言（目标 P95 < 33ms）；
   - 冷启动阶段耗时拆解（含 `PresetWorkspace` 懒加载前后对比）；
   - 后台空载 60 秒唤醒次数与 CPU 占用指标（验证 `SetWinEventHook` 收益）。
4. **文档与版本单一真相源**：`README.md` 与文档版本号统一脚本校验对齐 `pyproject.toml`，以轻量 ADR（`docs/adr/`）记录重大架构决策，避免 `Software-Design.md` 大文档滞后。

---

### 3.5 分阶段渐进式演进路线图

考虑到项目已具备 **460+ 项自动化测试**（含 QML、视频管线、性能压测与打包测试），强烈建议采用**绞杀者模式（Strangler Fig）分 4 阶段平滑演进**，每个阶段保持全量回归通过且可随时发布版本：

| 阶段 | 核心目标 | 关键交付项 | 预期收益与风险控制 |
| :--- | :--- | :--- | :--- |
| **Phase 1：地基止血与边界收口**（1–2 周） | 消除全局状态、逆向依赖与猴子补丁 | 1. 落地 `ResourceOccupationCoordinator` 与 `LifecycleManager`，清理 `bootstrap.py` 猴子补丁与分散 `aboutToQuit`；<br>2. 清理 `paths.py` 全局 `_managed_paths` 与解压职责；<br>3. `SystemTray` 改用 `TrayCommandPort`；<br>4. 修复 `jira_feishu_core.py` 全局副作用、`sys.exit` 与默认 TLS 校验；<br>5. 上线 `test_architecture_rules.py`。 | **风险极低**，几乎不改 QML 契约，立刻消除最危险的隐式耦合与安全隐患。 |
| **Phase 2：高收益性能与核心解耦**（2–3 周） | 攻克最大性能瓶颈，拆分主控制器与配置 | 1. 实现增量控制台渲染（`ConsoleLineModel` 或 `QQuickTextDocument` 增量追加）；<br>2. 引入 Pydantic `AppConfigSchema` 分域重构 `ConfigStore`，抽离 `WorkspaceBackupService`；<br>3. 拆分 `AppController` 与 `PresetController`，落地 `PresetRegistry`（预设页 `Loader` 懒加载）与 `DialogService`；<br>4. 将 2s ADB 轮询改为事件驱动。 | **用户体验收益最直接**：高吞吐控制台不再卡顿、冷启动降内存、主链路可测性大幅提升。 |
| **Phase 3：重型子系统瘦身**（2–4 周） | 拆解两大千行 ViewModel 与三大千行 QML | 1. 将 `VideoPreviewController`（1460 行）拆为 4 个引擎/服务 + 薄 VM；<br>2. 将 `DeveloperConsoleController`（1052 行）拆为 `TerminalSessionManager` + `TerminalTabModel` + 薄 VM；<br>3. 拆分 `Main.qml`、`TerminalTabBar.qml`、`JiraFeishuWorkspace.qml`。 | **开发效率收益最大**：核心重型模块逻辑清晰，新增视频/终端特性不再牵一发动全身。 |
| **Phase 4：策略抽象与现代 Qt 治理**（2 周） | 收口多形态悬浮窗、跨平台与 QML 强类型 | 1. 悬浮窗按 `LauncherStrategy` 拆分 Python 几何与 QML 视图；<br>2. Windows 前台窗口监听迁移至 `SetWinEventHook`；<br>3. 收口 `platform/windows` 与 `platform/macos` 适配层；<br>4. 逐步将 `setContextProperty` 迁移为强类型 QML Singleton 并接入 `qmllint` 严检。 | **长期扩展性保障**：新增悬浮形态、新预设、macOS 特性均满足开闭原则，前端静态检查完备。 |
