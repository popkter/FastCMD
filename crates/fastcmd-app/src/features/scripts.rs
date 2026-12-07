use crate::{AppError, AppResult};
use chrono::Utc;
use fastcmd_domain::{
    analyze_adb_usage, render_template_with_parameters, rewrite_parameter_defaults,
    synchronize_parameters, validate_parameter_value, AdbAnalysis, AndroidDeviceMode, AppPaths,
    ConfigRepository, ExecutorDefinition, ExecutorKind, ParameterDefinition, ParameterKind,
    ToolDefinition, ToolOrigin, ToolRepository, ToolSection, ToolSortMode,
};
use fastcmd_infra::storage::{
    config_repository::JsonConfigRepository,
    custom_tool_transfer::{decode_custom_tool, encode_custom_tool},
    json_tool_repository::JsonToolRepository,
    tool_registry::ToolRegistry,
};
use parking_lot::{Mutex, RwLock};
use pinyin::ToPinyin;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    cell::RefCell,
    cmp::Ordering,
    collections::{BTreeMap, HashMap, HashSet},
    fs,
    io::Read,
    path::{Path, PathBuf},
    sync::Arc,
    time::SystemTime,
};
use uuid::Uuid;

pub struct WorkspaceCatalog {
    pub(crate) registry: RwLock<ToolRegistry>,
    bundled: PathBuf,
    repo: JsonToolRepository,
}
impl WorkspaceCatalog {
    pub fn load(paths: &AppPaths, bundled: PathBuf) -> AppResult<Self> {
        let repo = JsonToolRepository::new(paths.clone());
        let _workspace = repo.lock_workspace()?;
        let registry = ToolRegistry::load(&bundled, &repo)?;
        Ok(Self {
            registry: RwLock::new(registry),
            bundled,
            repo,
        })
    }
    pub(crate) fn lock_workspace(&self) -> AppResult<fs::File> {
        Ok(self.repo.lock_workspace()?)
    }
    pub(crate) fn reload(&self) -> AppResult<ToolRegistry> {
        Ok(ToolRegistry::load(&self.bundled, &self.repo)?)
    }
    pub fn get(&self, id: &str) -> Option<ToolDefinition> {
        self.registry.read().get(id).cloned()
    }
    pub fn all(&self) -> Vec<ToolDefinition> {
        self.registry.read().all().into_iter().cloned().collect()
    }
}

struct AnalysisEntry {
    tool: ToolDefinition,
    external: Option<(PathBuf, Option<(SystemTime, u64)>)>,
    result: Arc<AdbAnalysis>,
}
pub struct ToolAnalysisService {
    paths: AppPaths,
    cache: Mutex<HashMap<String, AnalysisEntry>>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TemplatePreviewResult {
    pub parameters: Vec<ParameterDefinition>,
    pub result: String,
    pub error: Option<String>,
}
fn stamp(path: &Path) -> Option<(SystemTime, u64)> {
    let m = fs::metadata(path).ok()?;
    Some((m.modified().ok()?, m.len()))
}
pub(crate) fn script_path(paths: &AppPaths, name: impl AsRef<Path>) -> PathBuf {
    let relative = name.as_ref();
    if relative.starts_with("scripts") {
        paths.data_dir().join(relative)
    } else {
        paths.scripts_dir().join(relative)
    }
}
impl ToolAnalysisService {
    pub fn new(paths: AppPaths) -> Self {
        Self {
            paths,
            cache: Mutex::default(),
        }
    }
    pub fn inspect_python_script(&self, path: &Path) -> AppResult<Vec<String>> {
        let path = script_path(&self.paths, path);
        Ok(fastcmd_infra::runtime::python_doctor::PythonDoctor::inspect_file(&path)?)
    }

    pub fn invalidate(&self, id: &str) {
        self.cache.lock().remove(id);
    }
    pub fn analyze_command_adb(
        &self,
        kind: ExecutorKind,
        command: &str,
        args: &[String],
        android_device_mode: AndroidDeviceMode,
    ) -> AdbAnalysis {
        let templates: Vec<_> = std::iter::once(command)
            .chain(args.iter().map(String::as_str))
            .collect();
        let draft = ToolDefinition {
            schema_version: 1,
            id: "preview".into(),
            revision: 1,
            origin: ToolOrigin::Custom,
            section: ToolSection::Custom,
            title: "preview".into(),
            description: String::new(),
            tags: Vec::new(),
            editable: true,
            enabled: true,
            executor: ExecutorDefinition {
                kind,
                command: command.into(),
                args: args.to_vec(),
                cwd: None,
                timeout_seconds: None,
                encoding: "utf-8".into(),
                env: HashMap::new(),
                requirements: Vec::new(),
                android_device_mode,
            },
            parameters: synchronize_parameters(&templates, &[]).unwrap_or_default(),
            presentation: Default::default(),
        };
        (*self.analyze(&draft)).clone()
    }

    pub fn render_parameter_template(
        &self,
        command: &str,
        args: &[String],
        values: &BTreeMap<String, String>,
    ) -> TemplatePreviewResult {
        let templates: Vec<_> = std::iter::once(command)
            .chain(args.iter().map(String::as_str))
            .collect();
        let parameters = match synchronize_parameters(&templates, &[]) {
            Ok(parameters) => parameters,
            Err(error) => {
                return TemplatePreviewResult {
                    parameters: Vec::new(),
                    result: String::new(),
                    error: Some(error.to_string()),
                }
            }
        };
        let preview = || -> AppResult<_> {
            let resolved = parameters
                .iter()
                .map(|p| {
                    let value = values
                        .get(&p.id)
                        .map(|v| Value::from(v.as_str()))
                        .unwrap_or_else(|| p.default.clone());
                    Ok((p.id.clone(), validate_parameter_value(p, &value)?))
                })
                .collect::<AppResult<HashMap<_, _>>>()?;
            let rendered = templates
                .iter()
                .map(|template| render_template_with_parameters(template, &resolved, &parameters))
                .collect::<Result<Vec<_>, _>>()?;
            Ok(rendered.join(" "))
        };
        match preview() {
            Ok(result) => TemplatePreviewResult {
                parameters,
                result,
                error: None,
            },
            Err(error) => TemplatePreviewResult {
                parameters,
                result: String::new(),
                error: Some(error.to_string()),
            },
        }
    }
    pub fn analyze(&self, tool: &ToolDefinition) -> Arc<AdbAnalysis> {
        let mut cache = self.cache.lock();
        if let Some(hit) = cache.get(&tool.id) {
            if hit.tool == *tool
                && hit
                    .external
                    .as_ref()
                    .map_or(true, |(p, old)| stamp(p) == *old)
            {
                return hit.result.clone();
            }
        }
        let external = RefCell::new(None);
        let result = Arc::new(analyze_adb_usage(tool, &|name| {
            let path = script_path(&self.paths, name);
            *external.borrow_mut() = Some((path.clone(), stamp(&path)));
            let mut content = String::new();
            fs::File::open(path)
                .ok()?
                .take(1024 * 1024 + 1)
                .read_to_string(&mut content)
                .ok()?;
            Some(content)
        }));
        cache.insert(
            tool.id.clone(),
            AnalysisEntry {
                tool: tool.clone(),
                external: external.into_inner(),
                result: result.clone(),
            },
        );
        result
    }
}

pub struct ScriptCatalogService {
    catalog: Arc<WorkspaceCatalog>,
    config: Arc<JsonConfigRepository>,
    pub analysis: Arc<ToolAnalysisService>,
    parameter_state: Arc<crate::ParameterStateService>,
}
impl ScriptCatalogService {
    pub fn new(
        catalog: Arc<WorkspaceCatalog>,
        config: Arc<JsonConfigRepository>,
        analysis: Arc<ToolAnalysisService>,
        parameter_state: Arc<crate::ParameterStateService>,
    ) -> Self {
        Self {
            catalog,
            config,
            analysis,
            parameter_state,
        }
    }
    pub fn create(&self, mut tool: ToolDefinition) -> AppResult<ToolDefinition> {
        tool.id = format!("custom.{}", Uuid::new_v4());
        tool.revision = 1;
        if tool.title.trim().is_empty() {
            tool.title = "未命名命令".into();
        }
        self.save(tool, false)
    }
    pub fn resolve(&self, id: &str) -> AppResult<ToolDefinition> {
        self.catalog
            .get(id)
            .ok_or_else(|| AppError::NotFound(id.into()))
    }
    pub fn get(&self, id: &str) -> AppResult<ToolDefinition> {
        self.catalog
            .get(id)
            .filter(|t| t.section == ToolSection::Custom)
            .ok_or_else(|| AppError::NotFound(id.into()))
    }
    pub fn update(&self, tool: ToolDefinition) -> AppResult<ToolDefinition> {
        self.save(tool, true)
    }
    pub fn save_parameter_defaults(
        &self,
        tool_id: &str,
        values: &BTreeMap<String, String>,
    ) -> AppResult<ToolDefinition> {
        let mut registry = self.catalog.registry.write();
        let _workspace = self.catalog.lock_workspace()?;
        *registry = self.catalog.reload()?;
        let mut tool = registry
            .get(tool_id)
            .cloned()
            .ok_or_else(|| AppError::NotFound(tool_id.into()))?;
        if values.is_empty() {
            return Ok(tool);
        }
        for (id, value) in values {
            let parameter = tool
                .parameters
                .iter_mut()
                .find(|p| p.id == *id)
                .ok_or_else(|| AppError::Invalid(format!("unknown parameter {id}")))?;
            if parameter.kind == ParameterKind::AndroidDevice {
                return Err(AppError::Invalid(format!(
                    "parameter {id} is not a user control"
                )));
            }
            if (parameter.kind == ParameterKind::Boolean && value.is_empty())
                || (matches!(parameter.kind, ParameterKind::Choice | ParameterKind::Radio)
                    && !parameter
                        .options
                        .iter()
                        .any(|option| option.value() == value))
            {
                return Err(AppError::Invalid(format!(
                    "invalid default for parameter {id}"
                )));
            }
            // V1 stores the user's literal default; validation normalizes
            // booleans when resolving inputs for execution.
            let default = Value::from(value.as_str());
            validate_parameter_value(parameter, &default)?;
            parameter.default = default;
        }
        if tool.editable {
            let exec = &mut tool.executor;
            let mut env: Vec<_> = exec.env.iter_mut().collect();
            env.sort_by_key(|(k, _)| *k);
            let mut templates: Vec<_> = std::iter::once(&mut exec.command)
                .chain(&mut exec.args)
                .chain(exec.cwd.iter_mut())
                .chain(env.into_iter().map(|(_, v)| v))
                .collect();
            for (id, value) in values {
                let parts: Vec<_> = templates.iter().map(|s| s.as_str()).collect();
                // Metadata can represent literals that placeholder syntax cannot.
                if let Ok(rewritten) = rewrite_parameter_defaults(
                    &parts,
                    &BTreeMap::from([(id.clone(), value.clone())]),
                ) {
                    for (template, replacement) in templates.iter_mut().zip(rewritten) {
                        **template = replacement;
                    }
                }
            }
            // Keep option ordering synchronized with rewritten definitions, but
            // retain metadata defaults (including values not representable in syntax).
            let parts: Vec<_> = templates.iter().map(|s| s.as_str()).collect();
            if let Ok(parsed) = synchronize_parameters(&parts, &tool.parameters) {
                for parameter in &mut tool.parameters {
                    if values.contains_key(&parameter.id) {
                        if let Some(definition) = parsed.iter().find(|p| {
                            p.id == parameter.id
                                && p.kind == parameter.kind
                                && !p.options.is_empty()
                        }) {
                            parameter.options.clone_from(&definition.options);
                        }
                    }
                }
            }
        }
        tool.revision = tool
            .revision
            .checked_add(1)
            .ok_or_else(|| AppError::Invalid("revision overflow".into()))?;
        if tool.origin != ToolOrigin::Custom {
            tool.origin = ToolOrigin::Override;
        }
        self.catalog.repo.save_tool(&tool)?;
        *registry = self.catalog.reload()?;
        self.parameter_state
            .clear_saved_defaults(tool_id, values.keys().map(String::as_str))?;
        self.analysis.invalidate(tool_id);
        Ok(tool)
    }
    fn save(&self, mut tool: ToolDefinition, update: bool) -> AppResult<ToolDefinition> {
        let mut registry = self.catalog.registry.write();
        let _workspace = self.catalog.lock_workspace()?;
        *registry = self.catalog.reload()?;
        let old_params = registry.get(&tool.id).map(|t| t.parameters.clone());
        match (registry.get(&tool.id), update) {
            (Some(old), true)
                if old.origin == ToolOrigin::Custom
                    && old.editable
                    && old.revision == tool.revision =>
            {
                tool.revision = old
                    .revision
                    .checked_add(1)
                    .ok_or_else(|| AppError::Invalid("revision overflow".into()))?;
            }
            (None, false) if !self.catalog.repo.contains_custom_file(&tool.id)? => {}
            (None, true) => return Err(AppError::NotFound(tool.id)),
            _ => return Err(AppError::Conflict(tool.id)),
        }
        if tool.executor.kind == ExecutorKind::Internal
            || tool.title.trim().is_empty()
            || tool.executor.command.trim().is_empty()
        {
            return Err(AppError::Invalid(
                "custom scripts require a title and an external command".into(),
            ));
        }
        tool.section = ToolSection::Custom;
        tool.origin = ToolOrigin::Custom;
        tool.editable = true;
        let exec = &tool.executor;
        let mut env: Vec<_> = exec.env.iter().collect();
        env.sort_by_key(|(k, _)| *k);
        let templates = std::iter::once(&exec.command)
            .chain(&exec.args)
            .chain(exec.cwd.iter())
            .chain(env.into_iter().map(|(_, v)| v))
            .map(String::as_str)
            .collect::<Vec<_>>();
        tool.parameters = synchronize_parameters(&templates, &tool.parameters)?;
        self.catalog.repo.save_tool(&tool)?;
        *registry = self.catalog.reload()?;
        if !update {
            if let Err(error) = self.config.update(|c| {
                c.custom_tools
                    .added_at
                    .insert(tool.id.clone(), Utc::now().timestamp_micros() as f64 / 1e6);
                if !c.custom_tools.order.contains(&tool.id) {
                    c.custom_tools.order.push(tool.id.clone());
                }
            }) {
                self.catalog.repo.delete_tool(&tool.id)?;
                *registry = self.catalog.reload()?;
                return Err(error.into());
            }
        }
        if let Some(old) = old_params {
            self.parameter_state
                .reconcile_tool_update(&tool.id, &old, &tool.parameters)?;
        }
        self.analysis.invalidate(&tool.id);
        Ok(tool)
    }
    pub fn delete(&self, id: &str) -> AppResult<()> {
        let mut registry = self.catalog.registry.write();
        let _workspace = self.catalog.lock_workspace()?;
        *registry = self.catalog.reload()?;
        let old = registry
            .get(id)
            .filter(|t| t.origin == ToolOrigin::Custom)
            .cloned()
            .ok_or_else(|| AppError::NotFound(id.into()))?;
        self.catalog.repo.delete_tool(id)?;
        if let Err(error) = self.config.update(|c| {
            let m = &mut c.custom_tools;
            m.order.retain(|x| x != id);
            m.recent_tools.retain(|x| x != id);
            m.added_at.remove(id);
            m.usage_count.remove(id);
        }) {
            self.catalog.repo.save_tool(&old)?;
            return Err(error.into());
        }
        *registry = self.catalog.reload()?;
        self.parameter_state.remove_tool(id)?;
        self.analysis.invalidate(id);
        Ok(())
    }
    pub fn share(&self, id: &str) -> AppResult<String> {
        Ok(encode_custom_tool(&self.get(id)?)?)
    }
    pub fn import(&self, text: &str) -> AppResult<ToolDefinition> {
        self.save(decode_custom_tool(text)?, false)
    }
    pub fn record_tool_use(&self, id: &str) -> AppResult<()> {
        let registry = self.catalog.registry.read();
        if registry.get(id).is_none() {
            return Err(AppError::NotFound(id.into()));
        }
        self.config.update(|c| {
            let m = &mut c.custom_tools;
            let count = m.usage_count.entry(id.into()).or_default();
            *count = count.saturating_add(1);
            m.recent_tools.retain(|x| x != id);
            m.recent_tools.insert(0, id.into());
            m.recent_tools.truncate(10);
        })?;
        Ok(())
    }
    pub fn reorder(&self, ids: Vec<String>) -> AppResult<()> {
        let registry = self.catalog.registry.read();
        let expected: HashSet<_> = registry
            .all()
            .into_iter()
            .filter(|t| t.section == ToolSection::Custom)
            .map(|t| t.id.as_str())
            .collect();
        if ids.len() != expected.len()
            || ids.iter().map(String::as_str).collect::<HashSet<_>>() != expected
        {
            return Err(AppError::Invalid(
                "order must include each custom script once".into(),
            ));
        }
        self.config.update(|c| {
            c.custom_tools.order = ids;
            c.custom_tools.sort_mode = ToolSortMode::Custom;
        })?;
        Ok(())
    }
    pub fn set_sort_mode(&self, mode: ToolSortMode) -> AppResult<()> {
        Ok(self.config.update(|c| c.custom_tools.sort_mode = mode)?)
    }
    pub fn search(
        &self,
        query: &str,
        mode: Option<ToolSortMode>,
    ) -> AppResult<Vec<ToolDefinition>> {
        self.search_sections(query, mode, false)
    }

    pub fn list_tools(
        &self,
        query: &str,
        mode: Option<ToolSortMode>,
    ) -> AppResult<Vec<ToolDefinition>> {
        self.search_sections(query, mode, true)
    }

    fn search_sections(
        &self,
        query: &str,
        mode: Option<ToolSortMode>,
        include_presets: bool,
    ) -> AppResult<Vec<ToolDefinition>> {
        let registry = self.catalog.registry.read();
        let m = self.config.load()?.custom_tools;
        let mode = mode.unwrap_or(m.sort_mode);
        let order: HashMap<_, _> = m.order.iter().enumerate().map(|(i, id)| (id, i)).collect();
        let query = query.trim().to_lowercase();
        let (mut tools, presets): (Vec<_>, Vec<_>) = registry
            .all()
            .into_iter()
            .filter(|tool| {
                (include_presets || tool.section == ToolSection::Custom)
                    && matches_search(tool, &query)
            })
            .cloned()
            .partition(|tool| tool.section == ToolSection::Custom);
        tools.sort_by(|a, b| {
            let rank = match mode {
                ToolSortMode::AddedTime => m
                    .added_at
                    .get(&b.id)
                    .copied()
                    .unwrap_or_default()
                    .total_cmp(&m.added_at.get(&a.id).copied().unwrap_or_default()),
                ToolSortMode::Usage => m.usage_count.get(&b.id).cmp(&m.usage_count.get(&a.id)),
                ToolSortMode::Custom => order
                    .get(&a.id)
                    .unwrap_or(&usize::MAX)
                    .cmp(order.get(&b.id).unwrap_or(&usize::MAX)),
                ToolSortMode::Name => Ordering::Equal,
            };
            rank.then_with(|| a.title.to_lowercase().cmp(&b.title.to_lowercase()))
                .then_with(|| a.id.cmp(&b.id))
        });
        tools.extend(presets);
        Ok(tools)
    }
}
fn matches_search(tool: &ToolDefinition, query: &str) -> bool {
    if query.is_empty() {
        return true;
    }
    let text = format!(
        "{} {} {:?} {}",
        tool.title,
        tool.description,
        tool.executor.kind,
        tool.tags.join(" ")
    )
    .to_lowercase();
    if text.contains(query) {
        return true;
    }
    let mut spelling = String::new();
    let mut initials = String::new();
    for c in text.chars() {
        if let Some(p) = c.to_pinyin() {
            spelling.push_str(p.plain());
            initials.push_str(p.first_letter());
        } else {
            spelling.push(c);
            initials.push(c);
        }
    }
    spelling.contains(query) || initials.contains(query)
}
