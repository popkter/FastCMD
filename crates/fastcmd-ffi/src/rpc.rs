use crate::FastCmdHandle;
use base64::{engine::general_purpose::STANDARD, Engine};
use fastcmd_app::{AppError, AppResult, ApplicationContainer};
use fastcmd_domain::{
    normalize_global_hotkey, synchronize_parameters, AdbAnalysis, ConfigRepository,
    CustomToolMetadataConfig, ParameterDefinition, PluginKind, ThemeCatalogPort, ToolDefinition,
    ToolSection, ToolSortMode,
};
use fastcmd_infra::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::{strip_verbatim_prefix, Executable},
    },
    storage::custom_tool_transfer::decode_custom_tool,
};
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::{
    path::PathBuf,
    sync::{atomic::AtomicBool, Arc},
    time::Duration,
};

struct Args(Map<String, Value>);

impl Args {
    fn new(value: Value) -> AppResult<Self> {
        match value {
            Value::Object(map) => Ok(Self(map)),
            _ => Err(AppError::Invalid("arguments must be a JSON object".into())),
        }
    }

    fn take<T: DeserializeOwned>(&mut self, name: &str) -> AppResult<T> {
        let value = self
            .0
            .remove(name)
            .ok_or_else(|| AppError::Invalid(format!("missing argument: {name}")))?;
        serde_json::from_value(value).map_err(|error| AppError::Invalid(format!("{name}: {error}")))
    }

    fn optional<T: DeserializeOwned>(&mut self, name: &str) -> AppResult<Option<T>> {
        serde_json::from_value(self.0.remove(name).unwrap_or(Value::Null))
            .map_err(|error| AppError::Invalid(format!("{name}: {error}")))
    }
}

#[derive(Serialize)]
struct OkEnvelope<T> {
    ok: T,
}

#[derive(Serialize)]
struct ErrorEnvelope<'a> {
    error: ErrorBody<'a>,
}

#[derive(Serialize)]
struct ErrorBody<'a> {
    code: &'a str,
    message: &'a str,
}

pub(super) enum RpcPayload {
    Json(String),
    Value(Value),
}

fn value<T: Serialize>(result: T) -> AppResult<RpcPayload> {
    Ok(RpcPayload::Json(serde_json::to_string(&OkEnvelope {
        ok: result,
    })?))
}

fn raw(value: Value) -> AppResult<RpcPayload> {
    Ok(RpcPayload::Value(value))
}

fn error_code(error: &AppError) -> &'static str {
    match error {
        AppError::Domain(_) => "domain",
        AppError::Platform(_) => "platform",
        AppError::Infra(_) => "infra",
        AppError::Io(_) => "io",
        AppError::Json(_) => "json",
        AppError::Busy(_) => "busy",
        AppError::NotFound(_) => "not_found",
        AppError::Invalid(_) => "invalid",
        AppError::Conflict(_) => "conflict",
        AppError::Closed => "closed",
    }
}

pub(super) fn response_string(result: AppResult<RpcPayload>) -> String {
    match result {
        Ok(RpcPayload::Json(json)) => json,
        Ok(RpcPayload::Value(value)) => serde_json::to_string(&OkEnvelope { ok: value })
            .unwrap_or_else(|_| {
                r#"{"error":{"code":"json","message":"failed to serialize response"}}"#.into()
            }),
        Err(error) => {
            let message = error.to_string();
            serde_json::to_string(&ErrorEnvelope {
                error: ErrorBody {
                    code: error_code(&error),
                    message: &message,
                },
            })
            .unwrap_or_else(|_| {
                r#"{"error":{"code":"json","message":"failed to serialize error"}}"#.into()
            })
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum PlaybackSetting {
    Playing(bool),
    Rate(f64),
    Volume(f64),
    Resolution(Option<u32>),
}

#[derive(Serialize)]
struct ToolCatalogEntry<'a> {
    #[serde(flatten)]
    tool: &'a ToolDefinition,
    adb_analysis: &'a AdbAnalysis,
}

#[derive(Serialize)]
struct ToolCatalogResponse<'a> {
    custom_tools: &'a CustomToolMetadataConfig,
    running_tools: &'a [String],
    tools: Vec<ToolCatalogEntry<'a>>,
    parameter_values: Map<String, Value>,
}

pub(super) async fn dispatch(
    handle: &FastCmdHandle,
    method: &str,
    args: Value,
    cancel: Option<Arc<AtomicBool>>,
) -> AppResult<RpcPayload> {
    let mut a = Args::new(args)?;
    let c = &handle.container;
    match method {
        // Tools, scripts, execution and console.
        "list_tools" => {
            let query: Option<String> = a.optional("query")?;
            let mode = a.optional("mode")?;
            let section: Option<ToolSection> = a.optional("section")?;
            let mut tools = c
                .scripts
                .list_tools(query.as_deref().unwrap_or_default(), mode)?;
            if let Some(section) = section {
                tools.retain(|tool| tool.section == section);
            }
            value(tools)
        }
        "get_tool" => value(c.scripts.resolve(&a.take::<String>("tool_id")?)?),
        // Batched catalog query: one round trip returns the tool list (each entry
        // carrying its `adb_analysis`), the custom_tools metadata, the running set
        // and optionally the effective parameter values for cached tools.
        "get_tool_catalog" => {
            let mode: Option<ToolSortMode> = a.optional("mode")?;
            let section: Option<ToolSection> = a.optional("section")?;
            let parameter_tool_ids: Option<Vec<String>> = a.optional("parameter_tool_ids")?;
            let config = c.config_repo.load()?;
            let effective_mode = mode.unwrap_or(config.custom_tools.sort_mode);
            let mut tools = c.scripts.list_tools("", Some(effective_mode))?;
            if let Some(section) = section {
                tools.retain(|tool| tool.section == section);
            }
            let analyses: Vec<_> = tools
                .iter()
                .map(|tool| c.scripts.analysis.analyze(tool))
                .collect();
            let tool_entries = tools
                .iter()
                .zip(analyses.iter())
                .map(|(tool, analysis)| ToolCatalogEntry {
                    tool,
                    adb_analysis: analysis.as_ref(),
                })
                .collect();
            let running = c.execution.running();
            let mut parameter_values = Map::new();
            if let Some(ids) = parameter_tool_ids {
                for id in ids {
                    // Unknown IDs are skipped instead of failing the batch.
                    if let Ok(values) = c.parameter_state.effective_values(&id) {
                        parameter_values.insert(id, serde_json::to_value(values)?);
                    }
                }
            }
            value(ToolCatalogResponse {
                custom_tools: &config.custom_tools,
                running_tools: &running,
                tools: tool_entries,
                parameter_values,
            })
        }
        "create_custom_tool" => value(c.scripts.create(a.take("tool")?)?),
        "update_custom_tool" => value(c.scripts.update(a.take("tool")?)?),
        "delete_custom_tool" => value(c.scripts.delete(&a.take::<String>("tool_id")?)?),
        "reorder_custom_tools" => value(c.scripts.reorder(a.take("ids")?)?),
        "set_tool_sort_mode" => value(c.scripts.set_sort_mode(a.take("mode")?)?),
        "analyze_tool_adb" => {
            let tool = c.scripts.resolve(&a.take::<String>("tool_id")?)?;
            value(&*c.scripts.analysis.analyze(&tool))
        }
        "export_script_clipboard" => value(c.scripts.share(&a.take::<String>("tool_id")?)?),
        "import_script_clipboard" => {
            let text: String = a.take("text")?;
            let replace_id: Option<String> = a.optional("replace_id")?;
            match replace_id {
                Some(id) => {
                    let existing = c.scripts.get(&id)?;
                    let mut tool = decode_custom_tool(&text)?;
                    tool.id = existing.id;
                    tool.revision = existing.revision;
                    value(c.scripts.update(tool)?)
                }
                None => value(c.scripts.import(&text)?),
            }
        }
        "inspect_clipboard_import" => {
            let tool = decode_custom_tool(&a.take::<String>("text")?)?;
            let existing = c.tool_registry.get(&tool.id);
            raw(json!({
                "tool": tool,
                "duplicate": existing.is_some(),
                "existing_title": existing.map(|tool| tool.title),
            }))
        }
        "run_tool" => {
            let id: String = a.take("tool_id")?;
            let expected_revision = a.optional("expected_revision")?;
            value(
                c.execution
                    .start_tool_with_revision(&id, a.take("values")?, expected_revision)
                    .await?,
            )
        }
        "stop_tool" => value(c.execution.stop(&a.take::<String>("tool_id")?).await),
        "running_tools" => value(c.execution.running()),
        "project_scrcpy_display" => {
            let serial = a.take("serial")?;
            let display_id = a.take("display_id")?;
            c.execution
                .project_scrcpy_display(serial, display_id)
                .await?;
            raw(Value::Null)
        }
        "scrcpy_window_session" => value(c.execution.scrcpy_window_session()),
        "stop_scrcpy_window_session" => {
            let pid = a.take("pid")?;
            let title: String = a.take("title")?;
            value(c.execution.stop_scrcpy_window_session(pid, &title).await)
        }
        "confirm_replacement" => value(c.execution.confirm_replacement().await?),
        "cancel_replacement" => value(c.execution.cancel_replacement().await),
        "get_console_snapshot" => value(c.console.snapshot(&a.take::<String>("tool_id")?)),
        "clear_console" => value(c.console.clear(&a.take::<String>("tool_id")?)),
        "parse_parameter_templates" => {
            let command: String = a.take("command")?;
            let args: Vec<String> = a.optional("args")?.unwrap_or_default();
            let existing: Vec<ParameterDefinition> = a.optional("existing")?.unwrap_or_default();
            let templates: Vec<_> = std::iter::once(command.as_str())
                .chain(args.iter().map(String::as_str))
                .collect();
            value(synchronize_parameters(&templates, &existing)?)
        }

        "get_parameter_values" => value(
            c.parameter_state
                .effective_values(&a.take::<String>("tool_id")?)?,
        ),
        "set_parameter_values" => value(
            c.parameter_state
                .set_values(&a.take::<String>("tool_id")?, &a.take("values")?)?,
        ),
        "reset_parameter_values" => value(c.parameter_state.reset_values(
            &a.take::<String>("tool_id")?,
            a.optional::<String>("parameter_id")?.as_deref(),
        )?),
        "save_parameter_defaults" => value(
            c.scripts
                .save_parameter_defaults(&a.take::<String>("tool_id")?, &a.take("values")?)?,
        ),
        "analyze_command_adb" => value(c.scripts.analysis.analyze_command_adb(
            a.take("kind")?,
            &a.take::<String>("command")?,
            &a.optional::<Vec<String>>("args")?.unwrap_or_default(),
            a.optional("android_device_mode")?.unwrap_or_default(),
        )),
        "render_parameter_template" => value(c.scripts.analysis.render_parameter_template(
            &a.take::<String>("command")?,
            &a.optional::<Vec<String>>("args")?.unwrap_or_default(),
            &a.optional("values")?.unwrap_or_default(),
        )),

        // Settings, themes, plugins, Python Doctor, backup and updates.
        "get_config" => value(c.config_repo.load()?),
        "save_config" => value(c.config_repo.save(&a.take("config")?)?),
        "list_themes" => value(c.theme_catalog.list_themes()?),
        "get_theme_config" => value(
            c.theme_catalog
                .theme_config(&a.take::<String>("theme_id")?)?,
        ),
        "list_plugins" => list_plugins(c),
        "plugin_latest_package" => {
            let kind = a.take("kind")?;
            let service = c.plugin_service.clone();
            blocking(move || service.latest_package(kind)).await
        }
        "install_plugin" => {
            let kind = a.take("kind")?;
            let package = a.optional("package")?;
            let archive: Option<PathBuf> = a.optional("archive")?;
            let service = c.plugin_service.clone();
            blocking(move || {
                service.install_plugin_with_cancel(
                    kind,
                    package,
                    archive.as_deref(),
                    cancel.unwrap_or_default(),
                )
            })
            .await
        }
        "plugin_cancel_install" => value(c.plugin_service.cancel_install(a.take("kind")?)),
        "android_stop_services" => {
            let service = c.plugin_service.clone();
            blocking(move || service.stop_android_services()).await
        }
        "python_doctor_check" => {
            let path: Option<PathBuf> = a.optional("path")?;
            let source: Option<String> = a.optional("source")?;
            let service = c.plugin_service.clone();
            blocking(move || service.python_doctor_check(path.as_deref(), source.as_deref())).await
        }
        "python_install_dependencies" => {
            let packages: Vec<String> = a.take("packages")?;
            let service = c.plugin_service.clone();
            blocking(move || {
                service
                    .python_install_dependencies_with_cancel(&packages, cancel.unwrap_or_default())
            })
            .await
        }
        "python_cancel_install" => value(c.plugin_service.python_cancel_install()),
        "uninstall_plugin" => value(c.plugin_service.uninstall(a.take("kind")?)?),
        "get_media_runtime" => value(c.media_runtime.resolve()?),
        "video_acquire_runtime" => value(c.media_runtime.acquire_desktop()?),
        "video_release_runtime" => {
            c.media_runtime.release_desktop();
            raw(Value::Null)
        }
        "probe_runtime" => {
            let kind: String = a.take("kind")?;
            match kind.as_str() {
                "ffmpeg" | "ffprobe" => value(probe_media_binary(handle, &kind).await?),
                _ => {
                    let executable: Executable = serde_json::from_value(Value::String(kind))?;
                    value(
                        c.runtime_env
                            .probe(executable, &c.config_repo.load()?)
                            .await?,
                    )
                }
            }
        }
        "inspect_python_script" => value(
            c.scripts
                .analysis
                .inspect_python_script(&a.take::<PathBuf>("path")?)?,
        ),
        "export_workspace_backup" => value(c.backup.export(&a.take::<PathBuf>("target")?)?),
        "import_workspace_backup" => value(c.backup.import(&a.take::<PathBuf>("source")?)?),
        "check_for_updates" => {
            let prereleases = match a.optional("prereleases")? {
                Some(value) => value,
                None => c.config_repo.load()?.update.prerelease_updates_enabled,
            };
            value(
                c.updater
                    .check(env!("CARGO_PKG_VERSION"), prereleases)
                    .await?,
            )
        }
        "update_download" => {
            let release = a.take("release")?;
            let service = c.updater.clone();
            blocking(move || {
                service
                    .download_release_with_cancel(&release, cancel.unwrap_or_default())
                    .map(strip_verbatim_prefix)
            })
            .await
        }
        "update_cancel_download" => value(c.updater.cancel_download()),
        "update_get_pending" => {
            let service = c.updater.clone();
            blocking(move || {
                service
                    .pending_update(env!("CARGO_PKG_VERSION"))
                    .map(|pending| {
                        pending.map(|mut info| {
                            info.path = strip_verbatim_prefix(info.path);
                            info
                        })
                    })
            })
            .await
        }
        "update_clear_pending" => {
            c.updater.clear()?;
            raw(Value::Null)
        }
        "update_install_and_restart" => {
            let service = c.updater.clone();
            blocking(move || service.install_and_restart()).await
        }
        "get_app_info" => raw(json!({
            "product_name": "FastCmd",
            "version": env!("CARGO_PKG_VERSION"),
            "edition": c.updater.current_edition().map(|edition| edition.as_str()).unwrap_or("development"),
            "repo_url": fastcmd_infra::updating::app_updater::RELEASES_PAGE_URL.trim_end_matches("/releases"),
            "data_dir": c.paths.data_dir(),
            "resources_dir": handle.resources_dir,
            "scripts_dir": c.paths.scripts_dir(),
        })),
        "get_user_guide" => raw(c.user_guide()?),

        // Terminal groups and PTY sessions.
        "terminal_list_tabs" => value(c.terminal.groups()),
        "terminal_create_group" => value(c.terminal.create_group_with_persistence(
            a.take("title")?,
            a.take("color")?,
            a.optional("persistent")?.unwrap_or(true),
        )?),
        "terminal_update_group" => value(c.terminal.update_group(
            &a.take::<String>("group_id")?,
            a.take("title")?,
            a.take("color")?,
            a.take("collapsed")?,
        )?),
        "terminal_reorder_group" => value(
            c.terminal
                .reorder_group(&a.take::<String>("group_id")?, a.take("index")?)?,
        ),
        "terminal_close_group" => value(c.terminal.close_group(&a.take::<String>("group_id")?)?),
        "terminal_create_tab" => value(
            c.terminal
                .open_tab(&a.take::<String>("group_id")?, a.take("spec")?)?,
        ),
        "terminal_close_tab" => value(c.terminal.close_tab(&a.take::<String>("tab_id")?)?),
        "terminal_activate_tab" => {
            let id: String = a.take("tab_id")?;
            c.terminal.activate_tab(&id)?;
            value(c.terminal.ensure_tab_started(&id)?)
        }
        "terminal_rename_tab" => value(
            c.terminal
                .rename_tab(&a.take::<String>("tab_id")?, a.take("title")?)?,
        ),
        "terminal_move_tab" => value(c.terminal.move_tab(
            &a.take::<String>("tab_id")?,
            &a.take::<String>("group_id")?,
            a.take("index")?,
        )?),
        "terminal_write_input" => value(c.terminal.write(
            &a.take::<String>("tab_id")?,
            a.take::<String>("data")?.as_bytes(),
        )?),
        "terminal_resize" => value(c.terminal.resize(
            &a.take::<String>("tab_id")?,
            a.take("cols")?,
            a.take("rows")?,
        )?),
        "terminal_restart_tab" => value(c.terminal.restart_tab(&a.take::<String>("tab_id")?)?),
        "terminal_resume_tabs" => value(
            c.terminal
                .resume_tabs()
                .into_iter()
                .map(|(id, error)| format!("{id}: {error}"))
                .collect::<Vec<_>>(),
        ),

        // Preset tools and video.
        "list_presets" => value(c.preset_registry.all()),
        "android_list_devices" => value(c.android.list_devices(&c.config_repo.load()?).await?),
        "android_list_displays" => value(
            c.android
                .list_displays(&c.config_repo.load()?, &a.take::<String>("serial")?)
                .await?,
        ),
        "android_list_processes" => value(
            c.android
                .list_processes(&c.config_repo.load()?, &a.take::<String>("serial")?)
                .await?,
        ),
        "recording_start" => value(c.recording.start(&a.take::<String>("serial")?)?),
        "recording_stop" => value(c.recording.stop().await?),
        "recording_export" => value(c.recording.export(&a.take::<PathBuf>("parent")?)?),
        "recording_discard" => value(c.recording.discard()?),
        "recording_status" => value(c.recording.status()),
        "video_get_state" => value(c.video_preview.snapshot()),
        "video_add_files" => value(c.video_preview.add(&a.take::<Vec<PathBuf>>("files")?)?),
        "video_select" => value(c.video_preview.select(a.take("index")?)?),
        "video_remove" => value(c.video_preview.remove(a.take("index")?)?),
        "video_reorder" => value(c.video_preview.reorder(a.take("from")?, a.take("to")?)?),
        "video_clear" => value(c.video_preview.clear()?),
        "video_probe" => {
            let metadata = c.video_preview.probe().await?;
            raw(json!({
                "duration_secs": metadata.duration_secs,
                "fps": metadata.fps,
                "width": metadata.width,
                "height": metadata.height,
                "has_audio": metadata.has_audio,
                "codec_name": metadata.codec_name,
                "preview_color_filter": metadata.preview_color_filter,
            }))
        }
        "video_seek" => value(c.video_preview.seek(a.take("seconds")?)?),
        "video_scrub" => value(c.video_preview.scrub(a.take("position")?).await?),
        "video_step" => value(c.video_preview.step(a.take("frames")?)?),
        "video_set_playback" => {
            match a.take("setting")? {
                PlaybackSetting::Playing(playing) => c.video_preview.set_playing(playing),
                PlaybackSetting::Rate(rate) => c.video_preview.set_rate(rate),
                PlaybackSetting::Volume(volume) => c.video_preview.set_volume(volume),
                PlaybackSetting::Resolution(height) => c.video_preview.set_resolution(height),
            }?;
            raw(Value::Null)
        }
        "video_request_filmstrip" => {
            let frames = c
                .video_preview
                .filmstrip(&a.take::<Vec<f64>>("times")?, a.take("height")?)
                .await?;
            value(
                frames
                    .into_iter()
                    .map(|(time, png)| {
                        json!({
                            "time": time,
                            "png_base64": STANDARD.encode(png),
                        })
                    })
                    .collect::<Vec<_>>(),
            )
        }
        "video_prepare_proxy" => value(strip_verbatim_prefix(
            c.video_preview.build_proxy(a.take("height")?).await?,
        )),

        // Launcher state and geometry. The Qt shell owns actual windows.
        "launcher_get_state" => value(c.launcher.state()),
        "launcher_set_visible" => value(c.launcher.set_visible(a.take("visible")?)?),
        "launcher_set_expanded" => value(c.launcher.set_expanded(a.take("expanded")?)?),
        "launcher_set_pinned" => value(c.launcher.set_pinned(a.take("pinned")?)?),
        "launcher_set_style" => value(c.launcher.set_strategy(a.take("style")?)?),
        "launcher_open_card" => {
            let id: String = a.take("tool_id")?;
            c.scripts.resolve(&id)?;
            value(c.launcher.open_card(&id)?)
        }
        "launcher_close_card" => value(c.launcher.close_card(&a.take::<String>("tool_id")?)?),
        "launcher_compute_geometry" => value(c.launcher.geometry(
            a.take("area")?,
            a.take("closed")?,
            a.take("expanded")?,
            a.take("ratio")?,
        )),
        "validate_global_hotkey" => {
            let hotkey: String = a.take("hotkey")?;
            value(match normalize_global_hotkey(&hotkey) {
                Ok(normalized) => json!({
                    "valid": true,
                    "normalized": normalized,
                    "error": "",
                }),
                Err(error) => json!({
                    "valid": false,
                    "normalized": "",
                    "error": error.to_string(),
                }),
            })
        }
        _ => Err(AppError::NotFound(format!("RPC method: {method}"))),
    }
}

// Blocking process and HTTP adapters must not run on the async runtime,
// and cancellation RPCs must remain callable while an operation is active.
async fn blocking<T: Serialize + Send + 'static>(
    operation: impl FnOnce() -> AppResult<T> + Send + 'static,
) -> AppResult<RpcPayload> {
    let result = tokio::task::spawn_blocking(operation)
        .await
        .map_err(std::io::Error::other)??;
    value(result)
}

fn list_plugins(c: &ApplicationContainer) -> AppResult<RpcPayload> {
    let config = c.config_repo.load()?;
    let mut plugins = Vec::new();
    for (kind, executable) in [
        (PluginKind::Python, Some(Executable::Python)),
        (PluginKind::Android, Some(Executable::Adb)),
        (PluginKind::Powershell, Some(Executable::Powershell)),
        (PluginKind::Ffmpeg, None),
    ] {
        let (record, resolved_path) = match c.plugin_service.record(kind) {
            Ok(record) => {
                let resolved_path = match executable {
                    Some(executable) => c.runtime_env.resolve(executable, &config).ok(),
                    None => c.media_runtime.resolve().ok().map(|runtime| runtime.ffmpeg),
                };
                (record, resolved_path)
            }
            Err(error) => {
                tracing::warn!(?kind, %error, "could not read plugin installation record");
                (None, None)
            }
        };
        plugins.push(json!({
            "kind": kind,
            "record": record,
            "available": resolved_path.is_some(),
            "resolved_path": resolved_path,
        }));
    }
    value(plugins)
}

/// Preserve version-banner responses while using the exact same executable pair
/// as VideoEngine and the desktop decoders.
async fn probe_media_binary(handle: &FastCmdHandle, kind: &str) -> AppResult<String> {
    let job = handle.container.media_runtime.begin_job()?;
    let runtime = job.runtime();
    let executable = if kind == "ffprobe" {
        &runtime.ffprobe
    } else {
        &runtime.ffmpeg
    };
    let mut command = tokio::process::Command::new(executable);
    command.arg("-version");
    let runner = BackgroundProcess::new(handle.container.platform.clone().process_terminator());
    let output = parking_lot::Mutex::new(Vec::new());
    let status = runner
        .run(&mut command, Duration::from_secs(15), |stream, chunk| {
            if stream == OutputStream::Stdout {
                let mut output = output.lock();
                let remaining = (16 * 1024usize).saturating_sub(output.len());
                output.extend_from_slice(&chunk[..chunk.len().min(remaining)]);
            }
        })
        .await?;
    let output = output.into_inner();
    let line = String::from_utf8_lossy(&output)
        .lines()
        .next()
        .unwrap_or_default()
        .to_owned();
    if !status.success() || !line.starts_with(&format!("{kind} version ")) {
        return Err(AppError::Invalid(format!(
            "{kind} version probe failed: {status}"
        )));
    }
    Ok(line)
}
