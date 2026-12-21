use crate::{
    runtime_env_vars, utf8::Utf8Stream, AppError, AppEvent, AppResult, EventSender,
    ResourceOccupationCoordinator,
};
use fastcmd_domain::{
    AppConfigSchema, ConfigRepository, PluginKind, ResourceGuard, ResourceKind, RuntimeSourceKind,
    TerminalGroupSpec, TerminalTabSpec,
};
use fastcmd_infra::{
    runtime::runtime_environment::{resolve_usable_shim_target, Executable, RuntimeEnvironment},
    storage::config_repository::JsonConfigRepository,
    terminal::{Osc7Parser, PortablePtySession},
};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    env,
    path::{Path, PathBuf},
    sync::{Arc, Weak},
};
use uuid::Uuid;

const DEFAULT_COLS: u16 = 100;
const DEFAULT_ROWS: u16 = 30;
const NO_SHELL_ERROR: &str = "未找到可用的系统终端（PowerShell / cmd），请在设置中安装 PowerShell 7 插件或指定有效的本地可执行文件。";

// Works identically in PowerShell 7 (pwsh.exe) and Windows PowerShell 5.1 (powershell.exe):
// configures UTF-8 I/O, marks PSReadLine history selections, and emits OSC 7
// working-directory updates from the prompt.
const POWERSHELL_BOOTSTRAP: &str = concat!(
    "try { ",
    "$OutputEncoding = New-Object System.Text.UTF8Encoding $false; ",
    "[Console]::InputEncoding = [System.Text.Encoding]::UTF8; ",
    "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; ",
    "if ($env:SystemRoot) { & \"$env:SystemRoot\\System32\\chcp.com\" 65001 > $null } ",
    "} catch {}; ",
    "try { ",
    "if (Get-Command Set-PSReadLineOption -ErrorAction SilentlyContinue) { ",
    "Set-PSReadLineOption -Colors @{ ListPredictionSelected = \"$([char]27)[48;2;48;68;95m\" } -ErrorAction Stop -WarningAction SilentlyContinue ",
    "} ",
    "} catch {}; ",
    "try { ",
    "if ($env:FASTCMD_PYTHON -and (Test-Path -LiteralPath $env:FASTCMD_PYTHON -PathType Leaf)) { ",
    "$__fc_dir = Split-Path -Parent $env:FASTCMD_PYTHON; ",
    r"if (!(Test-Path Function:\FastCmdResolveApplication)) { ",
    "function global:FastCmdResolveApplication($name) { ",
    r#"$dirs = @(if ($env:VIRTUAL_ENV) { "$env:VIRTUAL_ENV\Scripts" }; "#,
    r#"if ($env:CONDA_PREFIX) { if ($name -eq 'pip') { "$env:CONDA_PREFIX\Scripts" } else { $env:CONDA_PREFIX } }); "#,
    "foreach ($dir in $dirs) { ",
    r#"if ($name -eq 'python' -and (Test-Path -LiteralPath "$dir\python3.exe" -PathType Leaf)) { return "$dir\python3.exe" }; "#,
    r#"if (Test-Path -LiteralPath "$dir\$name.exe" -PathType Leaf) { return "$dir\$name.exe" } }; "#,
    "$app = Get-Command $name -CommandType Application -All -ErrorAction SilentlyContinue | ",
    r"Where-Object { !($_.Source -like '*\Microsoft\WindowsApps\*' -and (Get-Item -LiteralPath $_.Source -ErrorAction SilentlyContinue).Length -eq 0) } | ",
    "Select-Object -First 1 -ExpandProperty Source; ",
    "if ($app) { return $app }; if ($name -eq 'python') { return $env:FASTCMD_PYTHON } ",
    "} }; ",
    // A managed python3.exe on PATH must not bypass a subsequently activated venv.
    r"if (!(Test-Path Function:\python3)) { ",
    "function global:python3 { $__fc_py = FastCmdResolveApplication python; ",
    "if ($MyInvocation.ExpectingInput) { $input | & $__fc_py @args } else { & $__fc_py @args } } }; ",
    r#"if (!(Test-Path -LiteralPath "$__fc_dir\pip.exe" -PathType Leaf) -and !(Test-Path -LiteralPath "$__fc_dir\Scripts\pip.exe" -PathType Leaf)) { "#,
    r"if (!(Test-Path Function:\pip)) { function global:pip { ",
    "$__fc_py = FastCmdResolveApplication pip; ",
    "if (!$__fc_py) { $__fc_py = FastCmdResolveApplication python; $args = @('-m','pip') + $args }; ",
    "if ($MyInvocation.ExpectingInput) { $input | & $__fc_py @args } else { & $__fc_py @args } } }; ",
    r"if (!(Test-Path Function:\pip3)) { function global:pip3 { ",
    "if ($MyInvocation.ExpectingInput) { $input | pip @args } else { pip @args } } } ",
    "} } } catch {} finally { Remove-Variable __fc_dir -ErrorAction SilentlyContinue }; ",
    "try { ",
    r"if (!(Test-Path Function:\scrcpy) -and $env:FASTCMD_SCRCPY -and $env:FASTCMD_ADB -and ",
    "(Test-Path -LiteralPath $env:FASTCMD_SCRCPY -PathType Leaf) -and (Test-Path -LiteralPath $env:FASTCMD_ADB -PathType Leaf)) { ",
    "$__fc_adb_dir = Split-Path -Parent $env:FASTCMD_ADB; ",
    "if ($__fc_adb_dir -ne (Split-Path -Parent $env:FASTCMD_SCRCPY) -and ",
    r#"((Test-Path -LiteralPath "$__fc_adb_dir\scrcpy.exe" -PathType Leaf) -or (Test-Path -LiteralPath "$__fc_adb_dir\scrcpy" -PathType Leaf))) { "#,
    "function global:scrcpy { if ($MyInvocation.ExpectingInput) { $input | & $env:FASTCMD_SCRCPY @args } else { & $env:FASTCMD_SCRCPY @args } } ",
    "} } } catch {} finally { Remove-Variable __fc_adb_dir -ErrorAction SilentlyContinue }; ",
    "$global:FastCmdOrigPrompt = ${function:prompt}; ",
    "$global:FastCmdLastDir = $null; ",
    "function global:prompt { ",
    "try { ",
    "$d = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath; ",
    "if ($d -and $d -cne $global:FastCmdLastDir) { ",
    "$p = [Uri]::EscapeDataString($d.Replace('\\', '/')).Replace('%2F', '/').Replace('%3A', ':'); ",
    "$pre = if ($p.StartsWith('//')) { 'file:' } else { 'file:///' }; ",
    "[Console]::Write(\"$([char]27)]7;${pre}$p$([char]7)\"); ",
    "$global:FastCmdLastDir = $d ",
    "} ",
    "} catch {}; ",
    "if ($global:FastCmdOrigPrompt) { & $global:FastCmdOrigPrompt } ",
    "else { \"PS $($executionContext.SessionState.Path.CurrentLocation)> \" } ",
    "}"
);

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TerminalTabState {
    pub id: String,
    #[serde(flatten)]
    pub spec: TerminalTabSpec,
    pub running: bool,
    pub exit_code: Option<u32>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TerminalGroupState {
    pub id: String,
    pub title: String,
    pub color: String,
    pub collapsed: bool,
    pub persistent: bool,
    pub tabs: Vec<TerminalTabState>,
}

fn id() -> String {
    Uuid::new_v4().to_string()
}

impl TerminalGroupState {
    fn from_spec(spec: TerminalGroupSpec) -> Self {
        Self {
            id: id(),
            title: spec.title,
            color: spec.color,
            collapsed: spec.collapsed,
            persistent: spec.persistent,
            tabs: spec
                .tabs
                .into_iter()
                .map(|spec| TerminalTabState {
                    id: id(),
                    spec,
                    running: false,
                    exit_code: None,
                })
                .collect(),
        }
    }

    fn spec(&self) -> TerminalGroupSpec {
        TerminalGroupSpec {
            title: self.title.clone(),
            color: self.color.clone(),
            collapsed: self.collapsed,
            persistent: self.persistent,
            tabs: self.tabs.iter().map(|t| t.spec.clone()).collect(),
        }
    }
}

struct Live {
    generation: Uuid,
    session: Arc<PortablePtySession>,
    reader: tokio::task::JoinHandle<()>,
}

impl Drop for Live {
    fn drop(&mut self) {
        self.reader.abort();
        if let Err(error) = self.session.close() {
            tracing::warn!(%error, "could not close terminal session");
        }
    }
}

struct State {
    groups: Vec<TerminalGroupState>,
    live: HashMap<String, Live>,
    closed: bool,
    cols: u16,
    rows: u16,
}

impl Default for State {
    fn default() -> Self {
        Self {
            groups: Vec::new(),
            live: HashMap::new(),
            closed: false,
            cols: DEFAULT_COLS,
            rows: DEFAULT_ROWS,
        }
    }
}

pub struct TerminalSessionManager {
    state: Mutex<State>,
    config: Arc<JsonConfigRepository>,
    runtime: Arc<RuntimeEnvironment>,
    occupation: Weak<ResourceOccupationCoordinator>,
    events: EventSender,
}

fn group<'a>(
    groups: &'a mut [TerminalGroupState],
    id: &str,
) -> AppResult<&'a mut TerminalGroupState> {
    groups
        .iter_mut()
        .find(|g| g.id == id)
        .ok_or_else(|| AppError::NotFound(id.into()))
}

fn tab<'a>(groups: &'a mut [TerminalGroupState], id: &str) -> AppResult<&'a mut TerminalTabState> {
    groups
        .iter_mut()
        .flat_map(|g| &mut g.tabs)
        .find(|t| t.id == id)
        .ok_or_else(|| AppError::NotFound(id.into()))
}

fn take_tab(groups: &mut [TerminalGroupState], id: &str) -> AppResult<TerminalTabState> {
    for g in groups {
        if let Some(i) = g.tabs.iter().position(|t| t.id == id) {
            return Ok(g.tabs.remove(i));
        }
    }
    Err(AppError::NotFound(id.into()))
}

fn find_on_path(name: &str) -> Option<PathBuf> {
    let path_var = env::var_os("PATH")?;
    env::split_paths(&path_var)
        .map(|dir| dir.join(name))
        .find_map(|candidate| resolve_usable_shim_target(&candidate))
}

#[cfg(windows)]
fn find_system_shell() -> Option<PathBuf> {
    let scoop = env::var_os("USERPROFILE").map(|profile| PathBuf::from(profile).join("scoop"));
    if let Some(pwsh) = scoop
        .as_ref()
        .and_then(|base| resolve_usable_shim_target(&base.join("apps/pwsh/current/pwsh.exe")))
    {
        return Some(pwsh);
    }
    if let Some(pwsh) = find_on_path("pwsh.exe") {
        return Some(pwsh);
    }
    let mut candidates = Vec::new();
    if let Some(programs) = env::var_os("ProgramFiles") {
        let base = PathBuf::from(programs).join("PowerShell");
        candidates.push(base.join("7").join("pwsh.exe"));
        candidates.push(base.join("7-preview").join("pwsh.exe"));
    }
    if let Some(local_app_data) = env::var_os("LocalAppData") {
        candidates.push(
            PathBuf::from(local_app_data)
                .join("Microsoft")
                .join("WindowsApps")
                .join("pwsh.exe"),
        );
    }
    if let Some(base) = scoop {
        candidates.push(base.join("shims").join("pwsh.exe"));
    }
    if let Some(found) = candidates
        .into_iter()
        .find_map(|p| resolve_usable_shim_target(&p))
    {
        return Some(found);
    }
    if let Some(powershell) = find_on_path("powershell.exe") {
        return Some(powershell);
    }
    let system_root = env::var_os("SystemRoot")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(r"C:\Windows"));
    let win_ps = system_root
        .join("System32")
        .join("WindowsPowerShell")
        .join("v1.0")
        .join("powershell.exe");
    if let Some(found) = resolve_usable_shim_target(&win_ps) {
        return Some(found);
    }
    if let Some(comspec) = env::var_os("COMSPEC")
        .map(PathBuf::from)
        .and_then(|path| resolve_usable_shim_target(&path))
    {
        return Some(comspec);
    }
    let cmd = system_root.join("System32").join("cmd.exe");
    resolve_usable_shim_target(&cmd)
}

#[cfg(not(windows))]
fn find_system_shell() -> Option<PathBuf> {
    if let Some(pwsh) = find_on_path("pwsh") {
        return Some(pwsh);
    }
    if let Some(shell) = env::var_os("SHELL")
        .map(PathBuf::from)
        .filter(|path| path.is_file())
    {
        return Some(shell);
    }
    ["/bin/zsh", "/bin/bash", "/bin/sh"]
        .into_iter()
        .map(PathBuf::from)
        .find(|p| p.is_file())
}

fn shell_launch_args(program: &Path) -> Vec<String> {
    let stem = program
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    match stem.as_str() {
        "pwsh" | "powershell" => vec![
            "-NoLogo".into(),
            "-NoExit".into(),
            "-Command".into(),
            POWERSHELL_BOOTSTRAP.into(),
        ],
        "cmd" => vec!["/K".into(), "chcp 65001 >nul".into()],
        "zsh" | "bash" | "sh" => vec!["-i".into()],
        _ => Vec::new(),
    }
}

fn resolve_working_directory(requested: &str) -> Option<PathBuf> {
    if !requested.is_empty() {
        let candidate = PathBuf::from(requested);
        if candidate.is_dir() {
            return Some(candidate);
        }
    }
    let home = if cfg!(windows) {
        env::var_os("USERPROFILE")
    } else {
        env::var_os("HOME")
    };
    if let Some(path) = home.map(PathBuf::from).filter(|p| p.is_dir()) {
        return Some(path);
    }
    env::current_dir().ok().filter(|p| p.is_dir())
}

impl TerminalSessionManager {
    pub fn new(
        config: Arc<JsonConfigRepository>,
        runtime: Arc<RuntimeEnvironment>,
        occupation: Weak<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> AppResult<Self> {
        let raw_groups = config.load()?.terminal.open_groups;
        let restored_specs: Vec<TerminalGroupSpec> = raw_groups
            .iter()
            .filter(|spec| spec.persistent && !spec.tabs.is_empty())
            .cloned()
            .collect();
        if restored_specs.len() != raw_groups.len() {
            let _ = config.update(|c| c.terminal.open_groups = restored_specs.clone());
        }
        let groups = restored_specs
            .into_iter()
            .map(TerminalGroupState::from_spec)
            .collect();
        Ok(Self {
            state: Mutex::new(State {
                groups,
                ..Default::default()
            }),
            config,
            runtime,
            occupation,
            events,
        })
    }

    pub fn groups(&self) -> Vec<TerminalGroupState> {
        self.state.lock().groups.clone()
    }

    fn changed(&self) {
        let _ = self.events.send(AppEvent::TerminalTabsChanged);
    }

    fn edit<T>(
        &self,
        s: &mut State,
        f: impl FnOnce(&mut Vec<TerminalGroupState>) -> AppResult<T>,
    ) -> AppResult<T> {
        if s.closed {
            return Err(AppError::Closed);
        }
        let old_specs = s
            .groups
            .iter()
            .filter(|g| g.persistent)
            .map(TerminalGroupState::spec)
            .collect::<Vec<_>>();
        let mut groups = s.groups.clone();
        let result = f(&mut groups)?;
        for g in &groups {
            g.spec().validate()?;
        }
        let new_specs = groups
            .iter()
            .filter(|g| g.persistent)
            .map(TerminalGroupState::spec)
            .collect::<Vec<_>>();
        if new_specs != old_specs {
            self.config.update(|c| c.terminal.open_groups = new_specs)?;
        }
        s.groups = groups;
        self.changed();
        Ok(result)
    }

    fn resolve_shell(&self, config: &AppConfigSchema) -> AppResult<PathBuf> {
        match self.runtime.resolve(Executable::Powershell, config) {
            Ok(path) => Ok(path),
            Err(error) if config.powershell.provider == RuntimeSourceKind::Custom => {
                let message = format!("自定义 PowerShell 路径不可用：{error}");
                Err(AppError::Invalid(message))
            }
            Err(error) => {
                if let Some(fallback) = find_system_shell() {
                    tracing::info!(
                        %error,
                        shell = %fallback.display(),
                        "managed PowerShell unavailable; falling back to system shell"
                    );
                    Ok(fallback)
                } else {
                    Err(AppError::Invalid(NO_SHELL_ERROR.into()))
                }
            }
        }
    }

    fn terminal_env(&self, config: &AppConfigSchema) -> AppResult<Vec<(String, String)>> {
        let mut env_vars = vec![
            ("TERM".into(), "xterm-256color".into()),
            ("COLORTERM".into(), "truecolor".into()),
            ("PYTHONUTF8".into(), "1".into()),
            ("PYTHONIOENCODING".into(), "utf-8".into()),
            ("PYTHONUNBUFFERED".into(), "1".into()),
        ];
        let adb = self.runtime.resolve(Executable::Adb, config).ok();
        env_vars.extend(runtime_env_vars::runtime_env(
            &self.runtime,
            config,
            adb.as_deref(),
            None,
        )?);
        env_vars.extend(runtime_env_vars::aliases(
            "OUTPUT_DIR",
            &self.runtime.outputs_dir().to_string_lossy(),
        ));
        for name in [
            "PS_COLOR_DEFAULT",
            "PS_COLOR_COMMAND",
            "PS_COLOR_WARNING",
            "PS_COLOR_STRING",
            "PS_COLOR_SEMANTIC",
            "PS_COLOR_OPERATOR",
            "PS_COLOR_ERROR",
            "PS_COLOR_MUTED",
            "PS_HISTORY_LIST_VIEW",
        ] {
            if let Some(value) = [format!("FASTCMD_{name}"), format!("POPTOOLS_{name}")]
                .iter()
                .find_map(|key| env::var(key).ok().filter(|value| !value.is_empty()))
            {
                env_vars.extend(runtime_env_vars::aliases(name, &value));
            }
        }
        Ok(env_vars)
    }

    pub fn create_group(&self, title: String, color: String) -> AppResult<String> {
        self.create_group_with_persistence(title, color, true)
    }

    pub fn create_group_with_persistence(
        &self,
        title: String,
        color: String,
        persistent: bool,
    ) -> AppResult<String> {
        self.edit(&mut self.state.lock(), |groups| {
            let g = TerminalGroupState::from_spec(TerminalGroupSpec {
                title,
                color,
                persistent,
                ..Default::default()
            });
            let id = g.id.clone();
            groups.push(g);
            Ok(id)
        })
    }

    pub fn update_group(
        &self,
        id: &str,
        title: String,
        color: String,
        collapsed: bool,
    ) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |groups| {
            let g = group(groups, id)?;
            g.title = title;
            g.color = color;
            g.collapsed = collapsed;
            Ok(())
        })
    }

    pub fn reorder_group(&self, id: &str, index: usize) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            let i = gs
                .iter()
                .position(|g| g.id == id)
                .ok_or_else(|| AppError::NotFound(id.into()))?;
            let g = gs.remove(i);
            gs.insert(index.min(gs.len()), g);
            Ok(())
        })
    }

    pub fn close_group(&self, id: &str) -> AppResult<()> {
        let live = {
            let mut s = self.state.lock();
            let tabs = self.edit(&mut s, |gs| {
                let i = gs
                    .iter()
                    .position(|g| g.id == id)
                    .ok_or_else(|| AppError::NotFound(id.into()))?;
                Ok(gs.remove(i).tabs)
            })?;
            tabs.iter()
                .filter_map(|t| s.live.remove(&t.id))
                .collect::<Vec<_>>()
        };
        drop(live);
        Ok(())
    }

    pub fn create_tab(&self, group_id: &str, spec: TerminalTabSpec) -> AppResult<String> {
        self.edit(&mut self.state.lock(), |gs| {
            let id = id();
            group(gs, group_id)?.tabs.push(TerminalTabState {
                id: id.clone(),
                spec,
                running: false,
                exit_code: None,
            });
            Ok(id)
        })
    }

    pub fn open_tab(self: &Arc<Self>, group_id: &str, spec: TerminalTabSpec) -> AppResult<String> {
        let id = self.create_tab(group_id, spec)?;
        if let Err(error) = self.restart_tab(&id) {
            let _ = self.close_tab(&id);
            return Err(error);
        }
        Ok(id)
    }

    pub fn rename_tab(&self, id: &str, title: String) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            tab(gs, id)?.spec.title = title;
            Ok(())
        })
    }

    pub fn activate_tab(&self, id: &str) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            tab(gs, id)?;
            for t in gs.iter_mut().flat_map(|g| &mut g.tabs) {
                t.spec.active = t.id == id;
            }
            Ok(())
        })
    }

    pub fn move_tab(&self, id: &str, group_id: &str, index: usize) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            let t = take_tab(gs, id)?;
            let tabs = &mut group(gs, group_id)?.tabs;
            tabs.insert(index.min(tabs.len()), t);
            Ok(())
        })
    }

    pub fn close_tab(&self, id: &str) -> AppResult<()> {
        let live = {
            let mut s = self.state.lock();
            self.edit(&mut s, |gs| take_tab(gs, id))?;
            s.live.remove(id)
        };
        drop(live);
        Ok(())
    }

    /// Start a saved tab if it has not been started yet. Already running or
    /// intentionally exited tabs are left untouched.
    pub fn ensure_tab_started(self: &Arc<Self>, tab_id: &str) -> AppResult<()> {
        let should_start = {
            let mut s = self.state.lock();
            if s.closed {
                return Err(AppError::Closed);
            }
            let t = tab(&mut s.groups, tab_id)?;
            !t.running && t.exit_code.is_none()
        };
        if should_start {
            self.restart_tab(tab_id)?;
        }
        Ok(())
    }

    /// Resume saved tab specifications on terminal activation. Keep failed tabs
    /// in the layout so the user can correct a missing runtime or directory.
    pub fn resume_tabs(self: &Arc<Self>) -> Vec<(String, AppError)> {
        let groups = self.groups();
        let mut failures = Vec::new();
        for tab in groups
            .into_iter()
            .flat_map(|g| g.tabs)
            .filter(|t| !t.running && t.exit_code.is_none())
        {
            if let Err(error) = self.restart_tab(&tab.id) {
                failures.push((tab.id, error));
            }
        }
        failures
    }

    pub fn restart_tab(self: &Arc<Self>, tab_id: &str) -> AppResult<()> {
        let handle =
            tokio::runtime::Handle::try_current().map_err(|e| AppError::Invalid(e.to_string()))?;
        self.occupation.upgrade().ok_or(AppError::Closed)?.admit(
            &[
                PluginKind::Powershell,
                PluginKind::Python,
                PluginKind::Android,
            ],
            || {
                let (spec, cols, rows) = {
                    let mut s = self.state.lock();
                    if s.closed {
                        return Err(AppError::Closed);
                    }
                    let spec = tab(&mut s.groups, tab_id)?.spec.clone();
                    (spec, s.cols, s.rows)
                };
                let config = self.config.load()?;
                let program = self.resolve_shell(&config)?;
                let args = shell_launch_args(&program);
                let env_vars = self.terminal_env(&config)?;
                let cwd = resolve_working_directory(&spec.directory);
                let (session, mut output, mut exit) = PortablePtySession::spawn(
                    &program.to_string_lossy(),
                    &args,
                    cwd.as_deref(),
                    &env_vars,
                    cols,
                    rows,
                )?;
                let session = Arc::new(session);
                let id = tab_id.to_owned();
                let weak = Arc::downgrade(self);
                let generation = Uuid::new_v4();
                let reader = handle.spawn(async move {
                    let mut parser = Osc7Parser::new();
                    let mut decoder = Utf8Stream::default();
                    while let Some(bytes) = output.recv().await {
                        let Some(manager) = weak.upgrade() else {
                            return;
                        };
                        let mut state = manager.state.lock();
                        if !state
                            .live
                            .get(&id)
                            .is_some_and(|l| l.generation == generation)
                        {
                            return;
                        }
                        let text = decoder.push(&bytes);
                        if !text.is_empty() {
                            let _ = manager.events.send(AppEvent::TerminalData {
                                tab_id: id.clone(),
                                data_base64_or_utf8: text,
                            });
                        }
                        if let Some(dir) = parser.feed(&bytes) {
                            let next_dir = dir.to_string_lossy().into_owned();
                            let unchanged = tab(&mut state.groups, &id)
                                .is_ok_and(|t| t.spec.directory == next_dir);
                            let update = (!unchanged).then(|| {
                                manager.edit(&mut state, |gs| {
                                    tab(gs, &id)?.spec.directory = next_dir;
                                    Ok(())
                                })
                            });
                            if let Some(Err(error)) = update {
                                tracing::warn!(%error, "could not persist terminal directory");
                            }
                        }
                    }
                    let code = exit.wait_for(Option::is_some).await.ok().and_then(|r| *r);
                    if let Some(manager) = weak.upgrade() {
                        let mut s = manager.state.lock();
                        if s.live.get(&id).is_some_and(|l| l.generation == generation) {
                            let tail = decoder.finish();
                            if !tail.is_empty() {
                                let _ = manager.events.send(AppEvent::TerminalData {
                                    tab_id: id.clone(),
                                    data_base64_or_utf8: tail,
                                });
                            }
                            if let Ok(t) = tab(&mut s.groups, &id) {
                                t.running = false;
                                t.exit_code = code;
                            }
                            s.live.remove(&id);
                            manager.changed();
                        }
                    }
                });
                let new_live = Live {
                    generation,
                    session,
                    reader,
                };
                let old_live = {
                    let mut s = self.state.lock();
                    if s.closed {
                        drop(s);
                        drop(new_live);
                        return Err(AppError::Closed);
                    }
                    let Ok(t) = tab(&mut s.groups, tab_id) else {
                        drop(s);
                        drop(new_live);
                        return Err(AppError::NotFound(tab_id.into()));
                    };
                    t.running = true;
                    t.exit_code = None;
                    let replaced = s.live.insert(tab_id.into(), new_live);
                    self.changed();
                    replaced
                };
                drop(old_live);
                Ok(())
            },
        )
    }

    fn session(&self, id: &str) -> AppResult<Arc<PortablePtySession>> {
        self.state
            .lock()
            .live
            .get(id)
            .map(|s| s.session.clone())
            .ok_or_else(|| AppError::NotFound(id.into()))
    }

    pub fn write(&self, id: &str, bytes: &[u8]) -> AppResult<()> {
        Ok(self.session(id)?.write(bytes)?)
    }

    pub fn resize(&self, id: &str, cols: u16, rows: u16) -> AppResult<()> {
        let session = {
            let mut s = self.state.lock();
            s.cols = cols.max(2);
            s.rows = rows.max(1);
            s.live
                .get(id)
                .map(|l| l.session.clone())
                .ok_or_else(|| AppError::NotFound(id.into()))?
        };
        Ok(session.resize(cols, rows)?)
    }

    pub fn shutdown(&self) {
        let drained = {
            let mut s = self.state.lock();
            s.closed = true;
            let drained = s.live.drain().map(|(_, live)| live).collect::<Vec<_>>();
            for t in s.groups.iter_mut().flat_map(|g| &mut g.tabs) {
                t.running = false;
            }
            self.changed();
            drained
        };
        drop(drained);
    }
}

impl ResourceGuard for TerminalSessionManager {
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        (*resource == ResourceKind::Plugin(PluginKind::Powershell)
            && !self.state.lock().live.is_empty())
        .then(|| "PowerShell terminal sessions are open".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_domain::AppPaths;
    use fastcmd_platform::create_platform_integration;
    use std::{error::Error, fs, time::Duration};
    use tempfile::tempdir;

    struct TestHarness {
        manager: Arc<TerminalSessionManager>,
        rx: tokio::sync::broadcast::Receiver<AppEvent>,
        _occupation: Arc<ResourceOccupationCoordinator>,
    }

    fn test_manager(dir: &Path) -> Result<TestHarness, Box<dyn Error>> {
        let paths = AppPaths::new(dir);
        paths.ensure()?;
        let (events, rx) = tokio::sync::broadcast::channel(256);
        let config = Arc::new(JsonConfigRepository::new(paths.clone()));
        let terminator = create_platform_integration().process_terminator();
        let runtime = Arc::new(RuntimeEnvironment::new(paths, terminator));
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let manager = Arc::new(TerminalSessionManager::new(
            config,
            runtime,
            Arc::downgrade(&occupation),
            events,
        )?);
        Ok(TestHarness {
            manager,
            rx,
            _occupation: occupation,
        })
    }

    #[cfg(windows)]
    async fn powershell_probe(
        vars: &[(String, String)],
        script: &str,
        expected: &[&str],
    ) -> Result<(), Box<dyn Error>> {
        assert!(!POWERSHELL_BOOTSTRAP.contains('\n'));
        let script = format!(
            "$ErrorActionPreference = 'Stop'; {POWERSHELL_BOOTSTRAP}; {script}; 'PROBE_DONE'"
        );
        let args = ["-NoProfile".into(), "-Command".into(), script];
        let (session, mut output, _) =
            PortablePtySession::spawn("powershell.exe", &args, None, vars, 160, 30)?;
        let mut text = String::new();
        tokio::time::timeout(Duration::from_secs(15), async {
            while let Some(chunk) = output.recv().await {
                text.push_str(&String::from_utf8_lossy(&chunk));
                if text.contains("PROBE_DONE") {
                    break;
                }
            }
        })
        .await?;
        session.close()?;
        for token in expected {
            assert!(text.contains(token), "missing {token} in {text:?}");
        }
        Ok(())
    }

    #[cfg(windows)]
    #[tokio::test]
    async fn terminal_env_reaches_powershell_and_legacy_python_fallbacks(
    ) -> Result<(), Box<dyn Error>> {
        let temp = tempdir()?;
        let root = temp.path();
        let manager = test_manager(root)?.manager;
        let mut config = runtime_env_vars::tests::fixture(root)?;
        let python = root.join("legacy runtime/python.cmd");
        fs::create_dir_all(root.join("legacy runtime"))?;
        fs::write(
            &python,
            "@echo off\r\nif \"%1\"==\"pipe\" set /p data=\r\nif defined data echo READ:%data%\r\necho LEGACY:%*\r\n",
        )?;
        fs::write(root.join("mirror/python.cmd"), "@echo SWITCHED:%*\r\n")?;
        fs::write(root.join("legacy runtime/python3.cmd"), "@echo STALE\r\n")?;
        let cmd = PathBuf::from(env::var("SystemRoot")?).join("System32/cmd.exe");
        for dir in [".venv/Scripts", "conda"] {
            fs::create_dir_all(root.join(dir))?;
            fs::copy(&cmd, root.join(dir).join("python.exe"))?;
        }
        fs::write(root.join("adb/fcprobe.cmd"), "@echo DIRECT_OK\r\n")?;
        config.python.custom_executable = Some(python.to_string_lossy().into_owned());
        let mut vars = manager.terminal_env(&config)?;
        vars.push(("VIRTUAL_ENV".into(), String::new()));
        vars.push(("CONDA_PREFIX".into(), String::new()));
        let get = |name: &str| {
            vars.iter()
                .find(|(k, _)| k.eq_ignore_ascii_case(name))
                .map(|(_, v)| v.as_str())
                .unwrap_or_default()
        };
        assert_eq!(Path::new(get("ADB")), root.join("adb/adb.exe"));
        assert_eq!(Path::new(get("FASTCMD_PYTHON")), python);
        assert_eq!(env::split_paths(get("PATH")).next(), Some(root.join("adb")));
        let script = format!(
            r#"if (($env:Path -split ';')[0] -eq (Split-Path $env:ADB)) {{ fcprobe }};
            $legacy = Split-Path $env:FASTCMD_PYTHON;
            $other = Split-Path $env:FASTCMD_SCRCPY;
            $root = Split-Path $legacy;
            $env:Path = "$legacy;$env:SystemRoot\System32";
            python3 hello; 'PIPE_DATA' | python3 pipe; pip one; pip3 two;
            $env:VIRTUAL_ENV = "$root\.venv";
            $env:Path = "$env:VIRTUAL_ENV\Scripts;$env:Path";
            if ((python3 /d /c echo active) -eq 'active') {{ 'VENV_OK' }};
            $env:VIRTUAL_ENV = $null;
            $env:Path = "$legacy;$env:SystemRoot\System32";
            $env:CONDA_PREFIX = "$root\conda";
            if ((python3 /d /c echo active) -eq 'active') {{ 'CONDA_OK' }};
            $env:CONDA_PREFIX = $null;
            $env:Path = "$other;$env:Path"; python3 changed;
            function global:python3 {{ 'PROFILE_PYTHON3' }};
            function global:pip {{ 'PROFILE_OK' }};
            {POWERSHELL_BOOTSTRAP};
            python3;
            if ((Get-Command prompt).Definition.Contains('FastCmdLastDir')) {{ pip }}"#
        );
        powershell_probe(
            &vars,
            &script,
            &[
                "DIRECT_OK",
                "LEGACY:hello",
                "READ:PIPE_DATA",
                "VENV_OK",
                "CONDA_OK",
                "SWITCHED:changed",
                "PROFILE_PYTHON3",
                "PROFILE_OK",
                "LEGACY:-m pip one",
                "LEGACY:-m pip two",
            ],
        )
        .await
    }

    #[cfg(windows)]
    #[tokio::test]
    async fn terminal_routes_overlapping_android_tools() -> Result<(), Box<dyn Error>> {
        let temp = tempdir()?;
        let root = temp.path();
        let manager = test_manager(root)?.manager;
        let config = runtime_env_vars::tests::fixture(root)?;
        let system = PathBuf::from(env::var("SystemRoot")?).join("System32");
        fs::copy(system.join("cmd.exe"), root.join("adb/adb.exe"))?;
        fs::copy(system.join("cmd.exe"), root.join("mirror/scrcpy.exe"))?;
        fs::write(root.join("adb/scrcpy.exe"), "wrong scrcpy")?;
        fs::write(root.join("mirror/adb.exe"), "wrong adb")?;
        let vars = manager.terminal_env(&config)?;
        let script = format!(
            r#"adb /d /c echo ADB_OK;
            scrcpy /d /c echo SCRCPY_OK;
            'SCRCPY_STDIN_OK' | scrcpy /d /v:on /c 'set /p value= & echo !value!';
            function global:scrcpy {{ 'PROFILE_SCRCPY' }};
            {POWERSHELL_BOOTSTRAP};
            scrcpy"#
        );
        powershell_probe(
            &vars,
            &script,
            &["ADB_OK", "SCRCPY_OK", "SCRCPY_STDIN_OK", "PROFILE_SCRCPY"],
        )
        .await
    }

    #[test]
    fn launch_args_match_shell_family() {
        assert_eq!(
            shell_launch_args(Path::new(r"C:\Program Files\PowerShell\7\pwsh.exe"))[..3],
            ["-NoLogo", "-NoExit", "-Command"]
        );
        assert_eq!(
            shell_launch_args(Path::new(
                r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
            ))[..3],
            ["-NoLogo", "-NoExit", "-Command"]
        );
        assert_eq!(
            shell_launch_args(Path::new(r"C:\Windows\System32\cmd.exe")),
            vec!["/K", "chcp 65001 >nul"]
        );
        assert_eq!(shell_launch_args(Path::new("/bin/zsh")), vec!["-i"]);
        assert!(shell_launch_args(Path::new("/tmp/custom-runner")).is_empty());
    }

    #[test]
    fn working_directory_falls_back_when_missing() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        assert_eq!(
            resolve_working_directory(&dir.path().to_string_lossy()),
            Some(dir.path().to_path_buf())
        );
        let missing = dir.path().join("does-not-exist");
        let resolved = resolve_working_directory(&missing.to_string_lossy());
        assert!(resolved.as_deref().is_some_and(Path::is_dir));
        Ok(())
    }

    #[test]
    fn ephemeral_group_edits_validate_without_writing_config() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        let harness = test_manager(dir.path())?;
        let manager = &harness.manager;
        let config_file = AppPaths::new(dir.path()).config_file();
        let mut original = fs::read(&config_file)?;
        // A redundant config update would normalize this whitespace, even if
        // the serialized settings were otherwise identical.
        original.extend_from_slice(b"\n\n");
        fs::write(&config_file, &original)?;

        let group_id =
            manager.create_group_with_persistence(String::new(), "slate".into(), false)?;
        let first = manager.create_tab(&group_id, TerminalTabSpec::default())?;
        let second = manager.create_tab(&group_id, TerminalTabSpec::default())?;
        manager.rename_tab(&first, "Temporary shell".into())?;
        manager.activate_tab(&first)?;
        manager.move_tab(&second, &group_id, 0)?;
        manager.update_group(&group_id, "Temporary group".into(), "blue".into(), true)?;
        let directory = dir.path().to_string_lossy().into_owned();
        manager.edit(&mut manager.state.lock(), |groups| {
            tab(groups, &first)?.spec.directory = directory.clone();
            Ok(())
        })?;

        assert!(manager
            .create_tab(
                &group_id,
                TerminalTabSpec {
                    directory: "invalid\0directory".into(),
                    ..Default::default()
                },
            )
            .is_err());
        assert!(manager.rename_tab(&first, "x".repeat(61)).is_err());
        assert!(manager
            .update_group(&group_id, String::new(), "invalid-color".into(), false)
            .is_err());
        let groups = manager.groups();
        assert_eq!(groups.len(), 1);
        assert!(!groups[0].persistent);
        assert_eq!(groups[0].title, "Temporary group");
        assert_eq!(groups[0].color, "blue");
        assert_eq!(groups[0].tabs.len(), 2);
        assert_eq!(groups[0].tabs[1].spec.title, "Temporary shell");
        assert_eq!(groups[0].tabs[1].spec.directory, directory);
        assert!(groups[0].tabs[1].spec.active);
        assert!(manager.config.load()?.terminal.open_groups.is_empty());
        assert_eq!(fs::read(&config_file)?, original);

        manager.close_tab(&second)?;
        manager.close_group(&group_id)?;
        assert!(manager.groups().is_empty());
        assert_eq!(fs::read(&config_file)?, original);
        Ok(())
    }

    #[test]
    fn persists_grouped_tabs_and_moves_across_persistence_boundary() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        let harness = test_manager(dir.path())?;
        let manager = &harness.manager;
        let temporary =
            manager.create_group_with_persistence(String::new(), "slate".into(), false)?;
        let named = manager.create_group("Working".into(), "slate".into())?;
        let unnamed = manager.create_group_with_persistence(String::new(), "slate".into(), true)?;
        let named_spec = TerminalTabSpec {
            title: "Named shell".into(),
            directory: dir.path().join("named").to_string_lossy().into_owned(),
            active: false,
        };
        let unnamed_spec = TerminalTabSpec {
            title: "Unnamed group shell".into(),
            directory: dir.path().join("unnamed").to_string_lossy().into_owned(),
            active: false,
        };
        let temporary_spec = TerminalTabSpec {
            title: "Temporary shell".into(),
            directory: dir.path().join("temporary").to_string_lossy().into_owned(),
            active: false,
        };
        let named_tab = manager.create_tab(&named, named_spec.clone())?;
        manager.create_tab(&unnamed, unnamed_spec.clone())?;
        let temporary_tab = manager.create_tab(&temporary, temporary_spec.clone())?;
        let mut expected = vec![
            TerminalGroupSpec {
                title: "Working".into(),
                tabs: vec![named_spec],
                ..Default::default()
            },
            TerminalGroupSpec {
                tabs: vec![unnamed_spec],
                ..Default::default()
            },
        ];
        assert_eq!(manager.config.load()?.terminal.open_groups, expected);

        manager.move_tab(&temporary_tab, &named, 0)?;
        expected[0].tabs.insert(0, temporary_spec);
        assert_eq!(manager.config.load()?.terminal.open_groups, expected);
        manager.move_tab(&named_tab, &temporary, 0)?;
        expected[0].tabs.remove(1);
        assert_eq!(manager.config.load()?.terminal.open_groups, expected);
        manager.activate_tab(&named_tab)?;
        assert_eq!(manager.config.load()?.terminal.open_groups, expected);
        manager.shutdown();
        drop(harness);

        let restored = test_manager(dir.path())?;
        let groups = restored.manager.groups();
        assert_eq!(
            groups
                .iter()
                .map(TerminalGroupState::spec)
                .collect::<Vec<_>>(),
            expected
        );
        assert!(groups.iter().all(|g| g.persistent));
        assert!(groups.iter().flat_map(|g| &g.tabs).all(|t| !t.running));
        assert_eq!(
            restored.manager.config.load()?.terminal.open_groups,
            expected
        );
        Ok(())
    }

    #[test]
    fn reload_scrubs_legacy_ungrouped_and_empty_groups() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        let paths = AppPaths::new(dir.path());
        paths.ensure()?;
        let config_file = paths.config_file();
        let legacy = serde_json::json!({
            "schema_version": 2,
            "terminal": { "open_groups": [
                { "title": "", "color": "slate", "tabs": [{ "title": "Legacy ungrouped" }] },
                { "title": "Working", "color": "slate", "tabs": [{ "title": "Named" }] },
                { "title": "", "color": "blue", "tabs": [{ "title": "Colored" }] },
                { "title": "", "color": "slate", "persistent": true,
                  "tabs": [{ "title": "Unnamed persistent" }] },
                { "title": "Temporary", "color": "blue", "persistent": false,
                  "tabs": [{ "title": "Explicit ephemeral" }] },
                { "title": "Empty", "color": "blue", "persistent": true, "tabs": [] }
            ] }
        });
        fs::write(&config_file, serde_json::to_vec_pretty(&legacy)?)?;

        let harness = test_manager(dir.path())?;
        let groups = harness.manager.groups();
        assert_eq!(groups.len(), 3);
        assert!(groups.iter().all(|g| g.persistent && g.tabs.len() == 1));
        assert_eq!(groups[0].tabs[0].spec.title, "Named");
        assert_eq!(groups[1].tabs[0].spec.title, "Colored");
        assert_eq!(groups[2].tabs[0].spec.title, "Unnamed persistent");
        let saved: serde_json::Value = serde_json::from_slice(&fs::read(&config_file)?)?;
        let expected = groups
            .iter()
            .map(TerminalGroupState::spec)
            .collect::<Vec<_>>();
        assert_eq!(
            saved["terminal"]["open_groups"],
            serde_json::to_value(&expected)?
        );
        assert_eq!(
            harness.manager.config.load()?.terminal.open_groups,
            expected
        );
        Ok(())
    }

    #[tokio::test]
    async fn opens_writes_reads_resizes_via_fallback() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        let mut harness = test_manager(dir.path())?;
        let group_id = harness
            .manager
            .create_group("工作区".into(), "blue".into())?;
        let tab_id = harness.manager.open_tab(
            &group_id,
            TerminalTabSpec {
                title: "PowerShell".into(),
                directory: dir.path().join("does-not-exist").to_string_lossy().into(),
                active: true,
            },
        )?;

        harness.manager.resize(&tab_id, 110, 32)?;
        harness
            .manager
            .write(&tab_id, b"echo POPTOOLS_TERM_OK\r\n")?;

        let mut received = String::new();
        let deadline = tokio::time::Instant::now() + Duration::from_secs(12);
        while tokio::time::Instant::now() < deadline {
            match tokio::time::timeout(Duration::from_millis(500), harness.rx.recv()).await {
                Ok(Ok(AppEvent::TerminalData {
                    tab_id: event_tab,
                    data_base64_or_utf8,
                })) if event_tab == tab_id => {
                    received.push_str(&data_base64_or_utf8);
                    if received.contains("POPTOOLS_TERM_OK") {
                        break;
                    }
                }
                _ => {}
            }
        }
        assert!(
            received.contains("POPTOOLS_TERM_OK"),
            "expected echoed marker from live terminal, got: {received:?}"
        );
        harness.manager.shutdown();
        Ok(())
    }

    #[tokio::test]
    async fn resumes_restored_tab_without_plugin() -> Result<(), Box<dyn Error>> {
        let dir = tempdir()?;
        let paths = AppPaths::new(dir.path());
        paths.ensure()?;
        let config = Arc::new(JsonConfigRepository::new(paths));
        config.update(|c| {
            c.terminal.open_groups = vec![TerminalGroupSpec {
                title: "工作区".into(),
                color: "blue".into(),
                collapsed: false,
                persistent: true,
                tabs: vec![TerminalTabSpec {
                    title: "终端 1".into(),
                    directory: String::new(),
                    active: true,
                }],
            }];
        })?;

        let harness = test_manager(dir.path())?;
        let groups = harness.manager.groups();
        let tab_id = groups
            .first()
            .and_then(|g| g.tabs.first())
            .map(|t| t.id.clone())
            .ok_or("missing restored tab")?;
        assert!(!groups[0].tabs[0].running);

        harness.manager.ensure_tab_started(&tab_id)?;
        let updated = harness.manager.groups();
        assert!(updated[0].tabs[0].running);

        harness.manager.shutdown();
        Ok(())
    }
}
