use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, RwLock};

use labelplus_sdk::model::{LabelData, PageData, ProjectData};

use crate::command::{
    BatchTranslationEntry, Command, EngineState, SavedPageRecord, snapshot_saved_pages,
};
use crate::error::EngineError;
use crate::format::{
    LoadedProject, LoadedProofreadProject, export_lp_text, export_meo_json,
    export_translation_baseline_lp, has_extension_ignore_ascii_case, load_file, load_lp_text,
    load_meo_json, load_proofread_file, load_proofread_file_with_lp_path, load_proofread_json,
    proofread_project_path, write_file_for_format,
};
use crate::diff::{
    PageDiffSnapshot, ProjectDiffSnapshot, diff_v2_proofread_page_in_snapshot,
    diff_v2_proofread_project_in_snapshot,
};
use crate::format_checker::{
    FormatIssue, build_format_fix_updates_in_snapshot, scan_format_issues_in_snapshot,
};
use crate::search_replace::{
    ReplaceAllResult, SearchMatchesResult, build_replace_all_updates_in_snapshot,
    find_all_search_matches_in_snapshot,
};
use crate::proofread_com::{self, ProjectHandle};
use crate::proofread_meta::{
    ProofreadCompanionStatus, normalize_lp_for_digest, paths_refer_to_same_file, sha256_hex,
};
use crate::proofread_state::{ProofreadState, validate_project};
use crate::reconcile::{ReconcileChangeItem, ReconcileReport, ReconcileStatus, analyze_external_lp};
use crate::model::{
    CategoryPreset, DocumentEvent, DocumentFormat, ListenerEntry, PageRenameEntry, PageSnapshot,
    ProjectSnapshot, ProofreadConfirmedTarget, RestoreLabelInput, SessionEventListener,
    SessionKind, TranslationUpdate, build_categories_snapshot, default_color_for_index,
    normalize_and_validate_category_name, normalize_and_validate_page_name, normalize_color_hex,
    page_to_snapshot, validate_comment_for_lp,
};

struct StandardState {
    state: EngineState,
    source_format: DocumentFormat,
    undo_stack: Vec<Command>,
    redo_stack: Vec<Command>,
    saved_undo_depth: Option<usize>,
    coalesce_open: bool,
    revision: u64,
    next_listener_token: u64,
    listeners: Vec<ListenerEntry>,
}

impl StandardState {
    fn from_loaded(loaded: LoadedProject) -> Self {
        Self {
            state: EngineState::new(loaded.project, loaded.category_colors),
            source_format: loaded.source_format,
            undo_stack: Vec::new(),
            redo_stack: Vec::new(),
            saved_undo_depth: Some(0),
            coalesce_open: false,
            revision: 1,
            next_listener_token: 1,
            listeners: Vec::new(),
        }
    }

    fn is_dirty(&self) -> bool {
        self.saved_undo_depth != Some(self.undo_stack.len())
    }

    fn snapshot(&self) -> ProjectSnapshot {
        let pages = self
            .state
            .project
            .pages
            .iter()
            .enumerate()
            .map(|(idx, lock)| {
                let guard = lock.read().unwrap_or_else(|e| e.into_inner());
                let label_ids = self
                    .state
                    .page_label_ids
                    .get(idx)
                    .map(Vec::as_slice)
                    .unwrap_or(&[]);
                page_to_snapshot(idx as u32, &guard, label_ids)
            })
            .collect();

        ProjectSnapshot {
            lp_version_major: self.state.project.lp_version.0,
            lp_version_minor: self.state.project.lp_version.1,
            comment: self.state.project.comment.clone(),
            categories: build_categories_snapshot(
                &self.state.project,
                &self.state.category_colors,
            ),
            pages,
            source_format: self.source_format,
            is_dirty: self.is_dirty(),
            can_undo: !self.undo_stack.is_empty(),
            can_redo: !self.redo_stack.is_empty(),
            undo_description: self.undo_stack.last().map(Command::description),
            redo_description: self.redo_stack.last().map(Command::description),
            revision: self.revision,
        }
    }

    fn commit_command(
        &mut self,
        cmd: Command,
        coalesce: bool,
    ) -> Result<(DocumentEvent, Vec<Arc<dyn SessionEventListener>>), EngineError> {
        let next_rev = self.revision + 1;
        let event = cmd.apply(&mut self.state, next_rev)?;
        self.revision = next_rev;

        // Branching from an earlier point invalidates any saved state in the redo stack.
        if let Some(saved_depth) = self.saved_undo_depth
            && saved_depth > self.undo_stack.len()
        {
            self.saved_undo_depth = None;
        }

        self.redo_stack.clear();

        let is_saved_checkpoint = self.saved_undo_depth == Some(self.undo_stack.len());
        let coalesced = if coalesce && self.coalesce_open && !is_saved_checkpoint {
            if let Some(last) = self.undo_stack.last_mut() {
                last.try_coalesce(&cmd)
            } else {
                false
            }
        } else {
            false
        };

        if coalesced {
            if self.undo_stack.last().is_some_and(Command::is_noop) {
                self.undo_stack.pop();
                self.coalesce_open = false;
            }
        } else {
            self.undo_stack.push(cmd);
            self.coalesce_open = true;
        }

        let listeners = self.listeners.iter().map(|e| Arc::clone(&e.listener)).collect();
        Ok((event, listeners))
    }
}

fn dispatch_event(event: DocumentEvent, listeners: Vec<Arc<dyn SessionEventListener>>) {
    for listener in listeners {
        listener.on_event(event.clone());
    }
}

fn validate_coords(x: f64, y: f64) -> Result<(), EngineError> {
    if !x.is_finite() || !y.is_finite() {
        return Err(EngineError::InvalidArgument {
            message: "coordinates must be finite numbers".into(),
        });
    }
    if !(0.0..=1.0).contains(&x) || !(0.0..=1.0).contains(&y) {
        return Err(EngineError::InvalidArgument {
            message: format!("coordinates ({x}, {y}) must be normalized in [0.0, 1.0]"),
        });
    }
    Ok(())
}

enum Backend {
    Standard(StandardState),
    Proofread(ProofreadState),
}

/// Session storage. Task 1 keeps a single backend so behavior stays identical;
/// the proofread backend is added on top of this dispatch.
struct SessionInner {
    backend: Backend,
}

impl SessionInner {
    fn from_standard(state: StandardState) -> Self {
        Self {
            backend: Backend::Standard(state),
        }
    }

    fn from_proofread(state: ProofreadState) -> Self {
        Self {
            backend: Backend::Proofread(state),
        }
    }

    fn standard_mut(&mut self) -> Result<&mut StandardState, EngineError> {
        match &mut self.backend {
            Backend::Standard(state) => Ok(state),
            Backend::Proofread(_) => Err(EngineError::InvalidArgument {
                message: "not available in proofread mode".into(),
            }),
        }
    }

    fn standard(&self) -> Result<&StandardState, EngineError> {
        match &self.backend {
            Backend::Standard(state) => Ok(state),
            Backend::Proofread(_) => Err(EngineError::InvalidArgument {
                message: "not available in proofread mode".into(),
            }),
        }
    }
}

#[derive(uniffi::Object)]
pub struct DocumentSession {
    inner: Mutex<SessionInner>,
}

impl DocumentSession {
    fn is_proofread_session(&self) -> bool {
        matches!(
            &self.inner.lock().unwrap_or_else(|e| e.into_inner()).backend,
            Backend::Proofread(_)
        )
    }

    fn with_proofread<R>(
        &self,
        edit: impl FnOnce(&mut ProofreadState) -> Result<(R, Option<DocumentEvent>), EngineError>,
    ) -> Result<R, EngineError> {
        let (result, event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut session_guard.backend {
                Backend::Proofread(state) => {
                    let (result, event) = edit(state)?;
                    let listeners = state
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect::<Vec<_>>();
                    (result, event, listeners)
                }
                Backend::Standard(_) => {
                    return Err(EngineError::InvalidArgument {
                        message: "not a proofread session".into(),
                    });
                }
            }
        };
        if let Some(event) = event {
            dispatch_event(event, listeners);
        }
        Ok(result)
    }

    /// Resets transient construction undo/redo history on a freshly merged standard session
    /// while keeping `is_dirty == true` so the user is prompted to save and ⌘Z does not
    /// delete individual merged labels.
    pub(crate) fn finalize_merged_session(&self, target_format: DocumentFormat) {
        let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if let Backend::Standard(inner) = &mut session_guard.backend {
            inner.undo_stack.clear();
            inner.redo_stack.clear();
            inner.source_format = target_format;
            inner.saved_undo_depth = None;
            inner.coalesce_open = false;
            inner.revision = 1;
        }
    }
}

#[uniffi::export]
impl DocumentSession {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        let project = ProjectData::new();
        let colors = (0..project.categories.len())
            .map(default_color_for_index)
            .collect();
        let loaded = LoadedProject {
            project,
            category_colors: colors,
            source_format: DocumentFormat::LpText,
        };
        Arc::new(Self {
            inner: Mutex::new(SessionInner::from_standard(StandardState::from_loaded(loaded))),
        })
    }

    #[uniffi::constructor]
    pub fn with_presets(
        presets: Vec<CategoryPreset>,
        default_format: DocumentFormat,
    ) -> Result<Arc<Self>, EngineError> {
        Self::with_presets_and_pages(presets, Vec::new(), default_format)
    }

    #[uniffi::constructor]
    pub fn with_presets_and_pages(
        presets: Vec<CategoryPreset>,
        page_names: Vec<String>,
        default_format: DocumentFormat,
    ) -> Result<Arc<Self>, EngineError> {
        let mut project = ProjectData::new();
        let colors: Vec<String>;
        if presets.is_empty() {
            colors = (0..project.categories.len())
                .map(default_color_for_index)
                .collect();
        } else {
            let mut valid_names = Vec::with_capacity(presets.len());
            let mut valid_colors = Vec::with_capacity(presets.len());
            let mut seen = HashSet::with_capacity(presets.len());
            for (idx, preset) in presets.into_iter().enumerate() {
                let name = normalize_and_validate_category_name(&preset.name)
                    .map_err(|message| EngineError::InvalidArgument { message })?;
                if !seen.insert(name.clone()) {
                    return Err(EngineError::DuplicateCategory { name });
                }
                let color = normalize_color_hex(&preset.color_hex)
                    .unwrap_or_else(|| default_color_for_index(idx));
                valid_names.push(name);
                valid_colors.push(color);
            }
            project.categories = valid_names;
            colors = valid_colors;
        }

        let mut seen_pages = HashSet::with_capacity(page_names.len());
        for raw_name in page_names {
            let trimmed = normalize_and_validate_page_name(&raw_name)
                .map_err(|message| EngineError::InvalidArgument { message })?;
            if !seen_pages.insert(trimmed.clone()) {
                return Err(EngineError::DuplicatePage { name: trimmed });
            }
            project.pages.push(Arc::new(RwLock::new(PageData::new(trimmed))));
        }

        let loaded = LoadedProject {
            project,
            category_colors: colors,
            source_format: default_format,
        };
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_standard(StandardState::from_loaded(loaded))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_file(path: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_file(Path::new(&path))?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_standard(StandardState::from_loaded(loaded))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_lp_text(text: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_lp_text(&text)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_standard(StandardState::from_loaded(loaded))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_proofread_json(json: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_proofread_json(&json)?;
        validate_project(&loaded.project)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_proofread(ProofreadState::from_loaded(
                loaded,
            ))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_proofread_file(path: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_proofread_file(Path::new(&path))?;
        validate_project(&loaded.project)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_proofread(ProofreadState::from_loaded(
                loaded,
            ))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_proofread_file_with_lp_path(
        path: String,
        lp_path: Option<String>,
    ) -> Result<Arc<Self>, EngineError> {
        let custom_lp = lp_path.as_deref().map(Path::new);
        let loaded = load_proofread_file_with_lp_path(Path::new(&path), custom_lp)?;
        validate_project(&loaded.project)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_proofread(ProofreadState::from_loaded(
                loaded,
            ))),
        }))
    }

    #[uniffi::constructor]
    pub fn from_any_file(path: String) -> Result<Arc<Self>, EngineError> {
        let content = std::fs::read_to_string(&path)?;
        if crate::format::is_proofread_json(&content) {
            return Self::from_proofread_file(path);
        }
        Self::from_file(path)
    }

    #[uniffi::constructor]
    pub fn create_proofread_from_lp_text(
        lp: String,
        proofread_path: String,
        presets: Vec<CategoryPreset>,
        overwrite: bool,
    ) -> Result<Arc<Self>, EngineError> {
        let lp_path = PathBuf::from(&proofread_path);
        let project_path = proofread_project_path(&lp_path);
        Self::create_proofread_from_lp_text_with_paths(
            lp,
            project_path.to_string_lossy().into_owned(),
            proofread_path,
            None,
            presets,
            overwrite,
        )
    }

    #[uniffi::constructor]
    pub fn create_proofread_from_lp_text_with_paths(
        lp: String,
        project_path: String,
        proofread_path: String,
        reference_path: Option<String>,
        presets: Vec<CategoryPreset>,
        overwrite: bool,
    ) -> Result<Arc<Self>, EngineError> {
        let project_path = PathBuf::from(&project_path);
        let lp_path = PathBuf::from(&proofread_path);
        let reference_lp_path = reference_path.map(PathBuf::from);
        if !has_extension_ignore_ascii_case(&lp_path, "txt") {
            return Err(EngineError::InvalidArgument { message: "expected a .txt output path".into() });
        }
        if !has_extension_ignore_ascii_case(&project_path, "json") {
            return Err(EngineError::InvalidArgument {
                message: "expected a .proofread.json project path".into(),
            });
        }
        if let Some(ref ref_path) = reference_lp_path {
            if paths_refer_to_same_file(&lp_path, ref_path) {
                return Err(EngineError::InvalidArgument {
                    message: "companion proofread .txt path cannot be the same as the original reference translation".into(),
                });
            }
        }
        if !overwrite {
            for path in [&project_path, &lp_path] {
                if path.symlink_metadata().is_ok() {
                    return Err(EngineError::AlreadyExists { path: path.to_string_lossy().into_owned() });
                }
            }
        }

        let project = ProjectHandle::from_sdk(labelplus_sdk::proofread::import_lp_text(&lp)?);
        proofread_com::enable_proofread_mode(&project)?;

        let category_count = proofread_com::category_count(&project);
        let mut category_colors = Vec::with_capacity(category_count as usize);
        for index in 0..category_count {
            let name = proofread_com::category_name(&project, index).unwrap_or_default();
            let color = presets
                .iter()
                .find(|preset| preset.name.trim() == name)
                .and_then(|preset| normalize_color_hex(&preset.color_hex))
                .unwrap_or_else(|| default_color_for_index(index as usize));
            category_colors.push(color);
        }

        let page_count = proofread_com::page_count(&project);
        let mut origins = Vec::with_capacity(page_count as usize);
        for page in 0..page_count {
            let count = proofread_com::proofread_count(&project, page)?;
            origins.push((0..count).map(Some).collect());
        }

        let reference_lp_digest = export_translation_baseline_lp(&project)
            .ok()
            .map(|text| sha256_hex(normalize_lp_for_digest(&text).as_bytes()));

        let loaded = LoadedProofreadProject {
            project,
            category_colors,
            project_path: Some(project_path),
            companion_status: ProofreadCompanionStatus::Bound {
                lp_path: lp_path.to_string_lossy().into_owned(),
            },
            lp_path: Some(lp_path),
            reference_lp_path,
            reference_lp_digest,
            last_synced_lp_digest: None,
            lp_write_pending: false,
            origins,
        };
        let mut state = ProofreadState::from_loaded(loaded);
        state.save(overwrite)?;
        state.mark_saved();
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_proofread(state)),
        }))
    }

    /// Migrates a legacy dual-file proofread session (reference translation `.txt` +
    /// proofread `.txt` + completed label indices from `.review.json`) into a v2 `.proofread.json`
    /// project while preserving edits, soft-deleted derived records, added labels, and
    /// confirmation checkmarks.
    #[uniffi::constructor]
    pub fn migrate_dual_file_to_proofread_project(
        reference_lp: String,
        candidate_lp: String,
        confirmed_targets: Vec<ProofreadConfirmedTarget>,
        project_path: String,
        proofread_path: String,
        reference_path: Option<String>,
        presets: Vec<CategoryPreset>,
        overwrite: bool,
    ) -> Result<Arc<Self>, EngineError> {
        let project_path = PathBuf::from(&project_path);
        let lp_path = PathBuf::from(&proofread_path);
        let reference_lp_path = reference_path.map(PathBuf::from);
        if !has_extension_ignore_ascii_case(&lp_path, "txt") {
            return Err(EngineError::InvalidArgument {
                message: "expected a .txt companion output path".into(),
            });
        }
        if !has_extension_ignore_ascii_case(&project_path, "json") {
            return Err(EngineError::InvalidArgument {
                message: "expected a .proofread.json project path".into(),
            });
        }
        if let Some(ref ref_path) = reference_lp_path {
            if paths_refer_to_same_file(&lp_path, ref_path) {
                return Err(EngineError::InvalidArgument {
                    message: "companion proofread .txt path cannot be the same as the original reference translation".into(),
                });
            }
        }
        if !overwrite && project_path.symlink_metadata().is_ok() {
            return Err(EngineError::AlreadyExists {
                path: project_path.to_string_lossy().into_owned(),
            });
        }

        let project = ProjectHandle::from_sdk(labelplus_sdk::proofread::import_lp_text(&reference_lp)?);
        proofread_com::enable_proofread_mode(&project)?;

        let category_count = proofread_com::category_count(&project);
        let mut category_colors = Vec::with_capacity(category_count as usize);
        for index in 0..category_count {
            let name = proofread_com::category_name(&project, index).unwrap_or_default();
            let color = presets
                .iter()
                .find(|preset| preset.name.trim() == name)
                .and_then(|preset| normalize_color_hex(&preset.color_hex))
                .unwrap_or_else(|| default_color_for_index(index as usize));
            category_colors.push(color);
        }

        let page_count = proofread_com::page_count(&project);
        let mut origins = Vec::with_capacity(page_count as usize);
        for page in 0..page_count {
            let count = proofread_com::proofread_count(&project, page)?;
            origins.push((0..count).map(Some).collect());
        }

        let reference_lp_digest = export_translation_baseline_lp(&project)
            .ok()
            .map(|text| sha256_hex(normalize_lp_for_digest(&text).as_bytes()));

        let loaded = LoadedProofreadProject {
            project,
            category_colors,
            project_path: Some(project_path),
            companion_status: ProofreadCompanionStatus::Bound {
                lp_path: lp_path.to_string_lossy().into_owned(),
            },
            lp_path: Some(lp_path),
            reference_lp_path,
            reference_lp_digest,
            last_synced_lp_digest: None,
            lp_write_pending: false,
            origins,
        };
        let mut state = ProofreadState::from_loaded(loaded);

        let report = analyze_external_lp(&state, &candidate_lp, None, false)?;
        if report.status == ReconcileStatus::StructuralConflict {
            return Err(EngineError::InvalidFormat {
                message: if report.structural_reasons.is_empty() {
                    "原翻译稿与校对稿存在页面或分组结构差异，无法直接升级为校对工程。".into()
                } else {
                    report.structural_reasons.join("；")
                },
            });
        }
        if !report.changes.is_empty() {
            state.apply_reconcile(report.base_revision, report.changes)?;
        }

        if !confirmed_targets.is_empty() {
            let mut confirmed_by_page: HashMap<String, HashSet<u32>> = HashMap::new();
            for target in confirmed_targets {
                confirmed_by_page
                    .entry(target.page_name)
                    .or_default()
                    .insert(target.active_label_index);
            }
            let total_pages = proofread_com::page_count(&state.project);
            for p_idx in 0..total_pages {
                let page_name = proofread_com::page_name(&state.project, p_idx).unwrap_or_default();
                let Some(wanted_active_indices) = confirmed_by_page.get(&page_name) else {
                    continue;
                };
                let count = proofread_com::proofread_count(&state.project, p_idx)?;
                let mut active_seq = 0u32;
                for raw_idx in 0..count {
                    let view = proofread_com::proofread_label(&state.project, p_idx, raw_idx)?;
                    if view.deleted {
                        continue;
                    }
                    if wanted_active_indices.contains(&active_seq) {
                        proofread_com::set_confirmed(&state.project, p_idx, raw_idx, true)?;
                    }
                    active_seq += 1;
                }
            }
        }

        state.reset_history_after_migration();
        state.save(true)?;
        state.mark_saved();
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_proofread(state)),
        }))
    }

    #[uniffi::constructor]
    pub fn from_meo_json(json: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_meo_json(&json)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_standard(StandardState::from_loaded(loaded))),
        }))
    }

    pub fn add_listener(&self, listener: Box<dyn SessionEventListener>) -> u64 {
        let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &mut session_guard.backend {
            Backend::Standard(inner) => {
                let token = inner.next_listener_token;
                inner.next_listener_token += 1;
                inner.listeners.push(ListenerEntry {
                    token,
                    listener: Arc::from(listener),
                });
                token
            }
            Backend::Proofread(state) => state.add_listener(listener),
        }
    }

    pub fn remove_listener(&self, token: u64) {
        let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &mut session_guard.backend {
            Backend::Standard(inner) => inner.listeners.retain(|e| e.token != token),
            Backend::Proofread(state) => state.remove_listener(token),
        }
    }

    pub fn snapshot(&self) -> ProjectSnapshot {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(inner) => inner.snapshot(),
            Backend::Proofread(state) => state.snapshot(),
        }
    }

    pub fn find_all_search_matches(
        &self,
        query: String,
        ignore_case: bool,
        use_regex: bool,
    ) -> SearchMatchesResult {
        let snapshot = self.snapshot();
        find_all_search_matches_in_snapshot(&snapshot, &query, ignore_case, use_regex)
    }

    pub fn build_replace_all_updates(
        &self,
        query: String,
        replacement: String,
        ignore_case: bool,
        use_regex: bool,
    ) -> ReplaceAllResult {
        let snapshot = self.snapshot();
        build_replace_all_updates_in_snapshot(
            &snapshot,
            &query,
            &replacement,
            ignore_case,
            use_regex,
        )
    }

    pub fn scan_format_issues(&self, page_index: Option<u32>) -> Vec<FormatIssue> {
        let snapshot = self.snapshot();
        scan_format_issues_in_snapshot(&snapshot, page_index)
    }

    pub fn build_format_fix_updates(&self, page_index: Option<u32>) -> Vec<TranslationUpdate> {
        let snapshot = self.snapshot();
        build_format_fix_updates_in_snapshot(&snapshot, page_index)
    }

    pub fn proofread_project_diff(&self) -> ProjectDiffSnapshot {
        let snapshot = self.snapshot();
        diff_v2_proofread_project_in_snapshot(&snapshot)
    }

    pub fn proofread_page_diff(&self, page_index: u32) -> Result<PageDiffSnapshot, EngineError> {
        let (page, categories) = {
            let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &session_guard.backend {
                Backend::Proofread(state) => {
                    (state.build_page_snapshot(page_index)?, state.build_categories())
                }
                Backend::Standard(inner) => {
                    let idx = inner.state.validate_page_index(page_index)?;
                    let guard = inner.state.project.pages[idx]
                        .read()
                        .unwrap_or_else(|e| e.into_inner());
                    let label_ids = inner
                        .state
                        .page_label_ids
                        .get(idx)
                        .map(Vec::as_slice)
                        .unwrap_or(&[]);
                    let page = page_to_snapshot(page_index, &guard, label_ids);
                    let categories = inner
                        .state
                        .project
                        .categories
                        .iter()
                        .enumerate()
                        .map(|(i, name)| crate::model::CategorySnapshot {
                            index: i as u32,
                            name: name.clone(),
                            color_hex: inner
                                .state
                                .category_colors
                                .get(i)
                                .cloned()
                                .unwrap_or_else(|| crate::model::default_color_for_index(i)),
                        })
                        .collect();
                    (page, categories)
                }
            }
        };
        Ok(diff_v2_proofread_page_in_snapshot(&page, &categories))
    }

    pub fn page_snapshot(&self, page_index: u32) -> Result<PageSnapshot, EngineError> {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let inner = session_guard.standard()?;
        let idx = inner.state.validate_page_index(page_index)?;
        let guard = inner.state.project.pages[idx]
            .read()
            .unwrap_or_else(|e| e.into_inner());
        let label_ids = inner
            .state
            .page_label_ids
            .get(idx)
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        Ok(page_to_snapshot(page_index, &guard, label_ids))
    }

    pub fn is_dirty(&self) -> bool {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(inner) => inner.is_dirty(),
            Backend::Proofread(state) => state.is_dirty(),
        }
    }

    pub fn session_kind(&self) -> SessionKind {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(_) => SessionKind::Translation,
            Backend::Proofread(_) => SessionKind::Proofread,
        }
    }

    pub fn can_undo(&self) -> bool {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(inner) => !inner.undo_stack.is_empty(),
            Backend::Proofread(state) => state.can_undo(),
        }
    }

    pub fn can_redo(&self) -> bool {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(inner) => !inner.redo_stack.is_empty(),
            Backend::Proofread(state) => state.can_redo(),
        }
    }

    pub fn set_comment(&self, comment: String) -> Result<(), EngineError> {
        validate_comment_for_lp(&comment)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            if inner.state.project.comment == comment {
                return Ok(());
            }
            let cmd = Command::SetComment {
                old_comment: inner.state.project.comment.clone(),
                new_comment: comment,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn add_category(
        &self,
        name: String,
        color_hex: Option<String>,
    ) -> Result<u32, EngineError> {
        let normalized = normalize_and_validate_category_name(&name)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        let (new_index, event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            if inner
                .state
                .project
                .categories
                .iter()
                .any(|c| c == &normalized)
            {
                return Err(EngineError::DuplicateCategory { name: normalized });
            }
            let idx = inner.state.project.categories.len();
            let color = match color_hex {
                Some(raw) => normalize_color_hex(&raw).ok_or_else(|| EngineError::InvalidArgument {
                    message: format!("invalid hex color '{raw}' (expected 6 or 8 hex digits)"),
                })?,
                None => default_color_for_index(idx),
            };
            let cmd = Command::AddCategory {
                index: idx,
                name: normalized,
                color_hex: color,
            };
            let (event, listeners) = inner.commit_command(cmd, false)?;
            (idx as u32, event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(new_index)
    }

    pub fn update_category(
        &self,
        index: u32,
        name: String,
        color_hex: String,
    ) -> Result<(), EngineError> {
        let normalized = normalize_and_validate_category_name(&name)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        let normalized_color =
            normalize_color_hex(&color_hex).ok_or_else(|| EngineError::InvalidArgument {
                message: format!("invalid hex color '{color_hex}' (expected 6 or 8 hex digits)"),
            })?;

        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let idx = inner.state.validate_category_index(index)?;
            if inner
                .state
                .project
                .categories
                .iter()
                .enumerate()
                .any(|(i, c)| i != idx && c == &normalized)
            {
                return Err(EngineError::DuplicateCategory { name: normalized });
            }
            let old_name = inner.state.project.categories[idx].clone();
            let old_color = inner.state.category_colors[idx].clone();
            if old_name == normalized && old_color == normalized_color {
                return Ok(());
            }
            let cmd = Command::UpdateCategory {
                index: idx,
                old_name,
                new_name: normalized,
                old_color,
                new_color: normalized_color,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn remove_category(&self, index: u32) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let idx = inner.state.validate_category_index(index)?;
            if inner.state.project.categories.len() <= 1 {
                return Err(EngineError::InvalidArgument {
                    message: "cannot remove the last remaining category".into(),
                });
            }
            if inner.state.is_category_in_use(index) {
                return Err(EngineError::CategoryInUse {
                    name: inner.state.project.categories[idx].clone(),
                });
            }
            let cmd = Command::RemoveCategory {
                index: idx,
                name: inner.state.project.categories[idx].clone(),
                color_hex: inner.state.category_colors[idx].clone(),
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn add_page(&self, name: String) -> Result<u32, EngineError> {
        let trimmed = normalize_and_validate_page_name(&name)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        let (new_idx, event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let exists = inner.state.project.pages.iter().any(|p| {
                p.read()
                    .unwrap_or_else(|e| e.into_inner())
                    .name
                    == trimmed
            });
            if exists {
                return Err(EngineError::DuplicatePage { name: trimmed });
            }
            let idx = inner.state.project.pages.len();
            let cmd = Command::AddPage {
                index: idx,
                name: trimmed,
            };
            let (event, listeners) = inner.commit_command(cmd, false)?;
            (idx as u32, event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(new_idx)
    }

    pub fn rename_page(&self, page_index: u32, name: String) -> Result<(), EngineError> {
        let trimmed = normalize_and_validate_page_name(&name)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let idx = inner.state.validate_page_index(page_index)?;
            let old_name = inner.state.project.pages[idx]
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .name
                .clone();
            if old_name == trimmed {
                return Ok(());
            }
            let duplicate = inner
                .state
                .project
                .pages
                .iter()
                .enumerate()
                .any(|(i, p)| {
                    i != idx
                        && p.read()
                            .unwrap_or_else(|e| e.into_inner())
                            .name
                            == trimmed
                });
            if duplicate {
                return Err(EngineError::DuplicatePage { name: trimmed });
            }
            let cmd = Command::RenamePage {
                index: idx,
                old_name,
                new_name: trimmed,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn remove_page(&self, page_index: u32) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let idx = inner.state.validate_page_index(page_index)?;
            let (name, labels) = {
                let page = inner.state.project.pages[idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let labels = page
                    .labels
                    .iter()
                    .map(|l| l.read().unwrap_or_else(|e| e.into_inner()).clone())
                    .collect();
                (page.name.clone(), labels)
            };
            let label_ids = inner.state.page_label_ids[idx].clone();
            let cmd = Command::RemovePage {
                index: idx,
                name,
                labels,
                label_ids,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn move_page(&self, from_index: u32, to_index: u32) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let from = inner.state.validate_page_index(from_index)?;
            let to = inner.state.validate_page_index(to_index)?;
            if from == to {
                return Ok(());
            }
            let cmd = Command::MovePage {
                from_index: from,
                to_index: to,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn add_label(
        &self,
        page_index: u32,
        x: f64,
        y: f64,
        category_index: u32,
        translation: String,
    ) -> Result<u32, EngineError> {
        if self.is_proofread_session() {
            let text = translation.clone();
            return self.with_proofread(|state| {
                state.add_label(page_index, x, y, category_index, text)
            });
        }
        validate_coords(x, y)?;
        let (label_index, event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            inner.state.validate_category_index(category_index)?;
            let insert_index = inner.state.project.pages[p_idx]
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .labels
                .len();
            let label_id = inner.state.alloc_label_id();
            let cmd = Command::AddLabel {
                page_index,
                insert_index,
                label: LabelData::new(x, y, category_index, translation),
                label_id,
            };
            let (event, listeners) = inner.commit_command(cmd, false)?;
            (insert_index as u32, event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(label_index)
    }

    pub fn remove_label(&self, page_index: u32, label_index: u32) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .remove_label(page_index, label_index)
                    .map(|event| ((), event))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            let l_idx = label_index as usize;
            let label = {
                let page = inner.state.project.pages[p_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                if l_idx >= page.labels.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "label index {label_index} out of bounds (len {})",
                            page.labels.len()
                        ),
                    });
                }
                page.labels[l_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner())
                    .clone()
            };
            let label_id = inner.state.page_label_ids[p_idx][l_idx];
            let cmd = Command::RemoveLabel {
                page_index,
                label_index: l_idx,
                label,
                label_id,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn move_label_position(
        &self,
        page_index: u32,
        label_index: u32,
        x: f64,
        y: f64,
        coalesce: bool,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .set_position(page_index, label_index, x, y, coalesce)
                    .map(|event| ((), event))
            });
        }
        validate_coords(x, y)?;
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            let (old_x, old_y) = {
                let page = inner.state.project.pages[p_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let l_idx = label_index as usize;
                if l_idx >= page.labels.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "label index {label_index} out of bounds (len {})",
                            page.labels.len()
                        ),
                    });
                }
                let label = page.labels[l_idx].read().unwrap_or_else(|e| e.into_inner());
                (label.x, label.y)
            };
            if (old_x - x).abs() < f64::EPSILON && (old_y - y).abs() < f64::EPSILON {
                return Ok(());
            }
            let cmd = Command::MoveLabelPosition {
                page_index,
                label_index,
                old_x,
                old_y,
                new_x: x,
                new_y: y,
            };
            inner.commit_command(cmd, coalesce)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn set_label_translation(
        &self,
        page_index: u32,
        label_index: u32,
        translation: String,
        coalesce: bool,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            let text = translation.clone();
            return self.with_proofread(|state| {
                state
                    .set_text(page_index, label_index, text, coalesce)
                    .map(|event| ((), event))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            let (old_text, old_proofread_confirmed) = {
                let page = inner.state.project.pages[p_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let l_idx = label_index as usize;
                if l_idx >= page.labels.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "label index {label_index} out of bounds (len {})",
                            page.labels.len()
                        ),
                    });
                }
                let lbl = page.labels[l_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                (lbl.translation.clone(), lbl.proofread_confirmed)
            };
            if old_text == translation && !old_proofread_confirmed {
                return Ok(());
            }
            let cmd = Command::SetLabelTranslation {
                page_index,
                label_index,
                old_text,
                new_text: translation,
                old_proofread_confirmed,
            };
            inner.commit_command(cmd, coalesce)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn set_label_proofread(
        &self,
        page_index: u32,
        label_index: u32,
        proofread_text: String,
        confirmed: bool,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            let text = proofread_text.clone();
            return self.with_proofread(|state| {
                state
                    .set_text_confirmed(page_index, label_index, text, confirmed)
                    .map(|event| ((), event))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            let (old_text, old_confirmed) = {
                let page = inner.state.project.pages[p_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let l_idx = label_index as usize;
                if l_idx >= page.labels.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "label index {label_index} out of bounds (len {})",
                            page.labels.len()
                        ),
                    });
                }
                let label = page.labels[l_idx].read().unwrap_or_else(|e| e.into_inner());
                (label.proofread_text.clone(), label.proofread_confirmed)
            };
            if old_text == proofread_text && old_confirmed == confirmed {
                return Ok(());
            }
            let cmd = Command::SetLabelProofread {
                page_index,
                label_index,
                old_text,
                new_text: proofread_text,
                old_confirmed,
                new_confirmed: confirmed,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn set_label_category(
        &self,
        page_index: u32,
        label_index: u32,
        category_index: u32,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .set_category(page_index, label_index, category_index)
                    .map(|event| ((), event))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            inner.state.validate_category_index(category_index)?;
            let old_category = {
                let page = inner.state.project.pages[p_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let l_idx = label_index as usize;
                if l_idx >= page.labels.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "label index {label_index} out of bounds (len {})",
                            page.labels.len()
                        ),
                    });
                }
                page.labels[l_idx]
                    .read()
                    .unwrap_or_else(|e| e.into_inner())
                    .category_index
            };
            if old_category == category_index {
                return Ok(());
            }
            let cmd = Command::SetLabelCategory {
                page_index,
                label_index,
                old_category,
                new_category: category_index,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn reorder_label(
        &self,
        page_index: u32,
        from_index: u32,
        to_index: u32,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .reorder_label(page_index, from_index, to_index)
                    .map(|event| ((), event))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let p_idx = inner.state.validate_page_index(page_index)?;
            let len = inner.state.project.pages[p_idx]
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .labels
                .len();
            let from = from_index as usize;
            let to = to_index as usize;
            if from >= len || to >= len {
                return Err(EngineError::OutOfBounds {
                    message: format!("label reorder ({from_index} -> {to_index}) out of bounds (len {len})"),
                });
            }
            if from == to {
                return Ok(());
            }
            let cmd = Command::ReorderLabel {
                page_index,
                from_index: from,
                to_index: to,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn restore_label(&self, page_index: u32, label_index: u32) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .restore_label(page_index, label_index)
                    .map(|event| ((), event))
            });
        }
        Err(EngineError::InvalidArgument {
            message: "restore is only valid for proofread sessions".into(),
        })
    }

    pub fn set_proofread_confirmed(
        &self,
        page_index: u32,
        label_index: u32,
        confirmed: bool,
    ) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .set_confirmed(page_index, label_index, confirmed)
                    .map(|event| ((), event))
            });
        }
        Err(EngineError::InvalidArgument {
            message: "not a proofread session".into(),
        })
    }

    pub fn confirm_all(&self, page_index: u32) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .confirm_all(page_index)
                    .map(|event| ((), event))
            });
        }
        Err(EngineError::InvalidArgument {
            message: "not a proofread session".into(),
        })
    }

    pub fn confirm_all_pages(&self) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state
                    .confirm_all_pages()
                    .map(|event| ((), event))
            });
        }
        Err(EngineError::InvalidArgument {
            message: "not a proofread session".into(),
        })
    }

    pub fn undo(&self) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state.undo().map(|event| ((), Some(event)))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let cmd = inner.undo_stack.pop().ok_or(EngineError::NothingToUndo)?;
            let next_rev = inner.revision + 1;
            match cmd.revert(&mut inner.state, next_rev) {
                Ok(event) => {
                    inner.revision = next_rev;
                    inner.coalesce_open = false;
                    inner.redo_stack.push(cmd);
                    let listeners = inner
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect();
                    (event, listeners)
                }
                Err(err) => {
                    // Restore command back onto undo stack if revert fails.
                    inner.undo_stack.push(cmd);
                    return Err(err);
                }
            }
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn redo(&self) -> Result<(), EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| {
                state.redo().map(|event| ((), Some(event)))
            });
        }
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let cmd = inner.redo_stack.pop().ok_or(EngineError::NothingToRedo)?;
            let next_rev = inner.revision + 1;
            match cmd.apply(&mut inner.state, next_rev) {
                Ok(event) => {
                    inner.revision = next_rev;
                    inner.coalesce_open = false;
                    inner.undo_stack.push(cmd);
                    let listeners = inner
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect();
                    (event, listeners)
                }
                Err(err) => {
                    inner.redo_stack.push(cmd);
                    return Err(err);
                }
            }
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn mark_saved(&self) {
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut session_guard.backend {
                Backend::Standard(inner) => {
                    inner.saved_undo_depth = Some(inner.undo_stack.len());
                    inner.coalesce_open = false;
                    inner.revision += 1;
                    let event = DocumentEvent::SavedStateChanged {
                        is_dirty: false,
                        revision: inner.revision,
                    };
                    let listeners = inner
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect::<Vec<_>>();
                    (event, listeners)
                }
                Backend::Proofread(state) => {
                    state.mark_saved();
                    let event = DocumentEvent::SavedStateChanged {
                        is_dirty: false,
                        revision: state.revision,
                    };
                    let listeners = state
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect::<Vec<_>>();
                    (event, listeners)
                }
            }
        };
        dispatch_event(event, listeners);
    }

    pub fn save_proofread(&self) -> Result<(), EngineError> {
        let result = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut session_guard.backend {
                Backend::Proofread(state) => {
                    let prev_revision = state.revision;
                    match state.save(true) {
                        Ok(()) => {
                            state.mark_saved();
                            let event = DocumentEvent::SavedStateChanged {
                                is_dirty: false,
                                revision: state.revision,
                            };
                            let listeners = state
                                .listeners
                                .iter()
                                .map(|e| Arc::clone(&e.listener))
                                .collect::<Vec<_>>();
                            Ok((event, listeners))
                        }
                        Err(err) => {
                            let dirty_dispatch = if state.revision != prev_revision {
                                let event = DocumentEvent::SavedStateChanged {
                                    is_dirty: state.is_dirty(),
                                    revision: state.revision,
                                };
                                let listeners = state
                                    .listeners
                                    .iter()
                                    .map(|e| Arc::clone(&e.listener))
                                    .collect::<Vec<_>>();
                                Some((event, listeners))
                            } else {
                                None
                            };
                            Err((err, dirty_dispatch))
                        }
                    }
                }
                Backend::Standard(_) => {
                    return Err(EngineError::InvalidArgument {
                        message: "not a proofread session".into(),
                    });
                }
            }
        };
        match result {
            Ok((event, listeners)) => {
                dispatch_event(event, listeners);
                Ok(())
            }
            Err((err, maybe_dispatch)) => {
                if let Some((event, listeners)) = maybe_dispatch {
                    dispatch_event(event, listeners);
                }
                Err(err)
            }
        }
    }

    /// A flattened copy is not a save: never replace a source or advance the checkpoint.
    pub fn export_proofread_lp_copy(&self, path: String) -> Result<(), EngineError> {
        self.export_proofread_lp_copy_with_overwrite(path, false)
    }

    pub fn export_proofread_lp_copy_with_overwrite(
        &self,
        path: String,
        overwrite: bool,
    ) -> Result<(), EngineError> {
        let path = Path::new(&path);
        let bytes = {
            let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let Backend::Proofread(state) = &guard.backend else {
                return Err(EngineError::InvalidArgument { message: "not a proofread session".into() });
            };
            if !has_extension_ignore_ascii_case(path, "txt")
                || state.lp_path.as_deref().is_some_and(|p| paths_refer_to_same_file(p, path))
                || state
                    .reference_lp_path
                    .as_deref()
                    .is_some_and(|p| paths_refer_to_same_file(p, path))
            {
                return Err(EngineError::InvalidArgument { message: "choose a separate .txt output".into() });
            }
            state.lp_bytes()?
        };
        if overwrite {
            crate::format::write_atomic(path, &bytes)
        } else {
            crate::format::write_new_atomic(path, &bytes)
        }
    }

    pub fn proofread_companion_status(&self) -> ProofreadCompanionStatus {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &guard.backend {
            Backend::Proofread(state) => state.companion_status.clone(),
            Backend::Standard(_) => ProofreadCompanionStatus::Unbound,
        }
    }

    pub fn proofread_reference_lp_path(&self) -> Option<String> {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &guard.backend {
            Backend::Proofread(state) => state
                .reference_lp_path
                .as_ref()
                .map(|p| p.to_string_lossy().into_owned()),
            Backend::Standard(_) => None,
        }
    }

    pub fn proofread_companion_lp_path(&self) -> Option<String> {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &guard.backend {
            Backend::Proofread(state) => state
                .lp_path
                .as_ref()
                .map(|p| p.to_string_lossy().into_owned()),
            Backend::Standard(_) => None,
        }
    }

    pub fn set_proofread_companion_lp_path(&self, lp_path: String) -> Result<(), EngineError> {
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &mut guard.backend {
            Backend::Proofread(state) => state.set_lp_path(PathBuf::from(lp_path)),
            Backend::Standard(_) => Err(EngineError::InvalidArgument {
                message: "not a proofread session".into(),
            }),
        }
    }

    pub fn write_proofread_backup_pair(
        &self,
        json_path: String,
        lp_path: String,
    ) -> Result<(), EngineError> {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &guard.backend {
            Backend::Proofread(state) => {
                state.write_backup_pair(Path::new(&json_path), Path::new(&lp_path))
            }
            Backend::Standard(_) => Err(EngineError::InvalidArgument {
                message: "not a proofread session".into(),
            }),
        }
    }

    pub fn mark_proofread_recovered(
        &self,
        project_path: String,
        lp_path: String,
    ) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut guard.backend {
                Backend::Proofread(state) => {
                    let event = state.mark_recovered(
                        PathBuf::from(project_path),
                        PathBuf::from(lp_path),
                    );
                    let listeners = state
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect::<Vec<_>>();
                    (event, listeners)
                }
                Backend::Standard(_) => {
                    return Err(EngineError::InvalidArgument {
                        message: "not a proofread session".into(),
                    });
                }
            }
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn reconcile_external_lp(
        &self,
        external_lp: String,
        external_lp_path: Option<String>,
        allow_auto_apply: bool,
    ) -> Result<ReconcileReport, EngineError> {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &guard.backend {
            Backend::Proofread(state) => {
                analyze_external_lp(state, &external_lp, external_lp_path, allow_auto_apply)
            }
            Backend::Standard(_) => Err(EngineError::InvalidArgument {
                message: "not available in translation mode".into(),
            }),
        }
    }

    /// Performs 3-way reconciliation between the last synced LP digest (`H_base`),
    /// the current project JSON's flattened LP (`H_json`), and the disk companion LP (`H_disk`):
    /// - `H_json == H_disk` -> `NoDrift`
    /// - `lp_write_pending` OR (`H_json != H_base && H_disk == H_base`) -> `StaleCompanionLp`
    ///   (never silently rolls back newer JSON edits to an outdated LP!)
    /// - `H_json == H_base && H_disk != H_base` -> genuine external edit (`allow_auto_apply = true`)
    /// - `H_base` missing OR both diverged -> manual review only (`allow_auto_apply = false`)
    pub fn reconcile_companion_lp(&self) -> Result<ReconcileReport, EngineError> {
        let guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let Backend::Proofread(state) = &guard.backend else {
            return Err(EngineError::InvalidArgument {
                message: "not available in translation mode".into(),
            });
        };
        let base_revision = state.revision;
        let Some(lp_path) = state.lp_path.clone() else {
            return Ok(ReconcileReport {
                status: ReconcileStatus::NoDrift,
                base_revision,
                stale_reason: None,
                structural_reasons: Vec::new(),
                changes: Vec::new(),
                visible_label_count: 0,
                auto_accept_limit: 3,
                external_lp_path: None,
            });
        };
        let lp_path_str = lp_path.to_string_lossy().into_owned();
        if !lp_path.exists() {
            return Ok(ReconcileReport {
                status: ReconcileStatus::NoDrift,
                base_revision,
                stale_reason: None,
                structural_reasons: Vec::new(),
                changes: Vec::new(),
                visible_label_count: 0,
                auto_accept_limit: 3,
                external_lp_path: Some(lp_path_str),
            });
        }

        let external_lp = std::fs::read_to_string(&lp_path)?;
        let project_lp = state.export_lp_text()?;
        let h_json = sha256_hex(normalize_lp_for_digest(&project_lp).as_bytes());
        let h_disk = sha256_hex(normalize_lp_for_digest(&external_lp).as_bytes());
        if h_json == h_disk {
            return Ok(ReconcileReport {
                status: ReconcileStatus::NoDrift,
                base_revision,
                stale_reason: None,
                structural_reasons: Vec::new(),
                changes: Vec::new(),
                visible_label_count: 0,
                auto_accept_limit: 3,
                external_lp_path: Some(lp_path_str),
            });
        }

        // Three-way drift provenance check (R2)
        let h_base = state.last_synced_lp_digest.as_deref();
        let disk_matches_old_base = h_base.is_some_and(|b| b == h_disk);
        let json_matches_base = h_base.is_some_and(|b| b == h_json);

        if state.lp_write_pending || (disk_matches_old_base && !json_matches_base) {
            let reason = if state.lp_write_pending && disk_matches_old_base {
                "上次保存时工程 JSON 已写入成功，但配套校对稿 (.txt) 写入中断。当前磁盘上的 .txt 仍是旧版本，已阻止自动回流以免回滚最新校对内容。"
            } else if state.lp_write_pending {
                "上次双文件保存未完整落盘，无法确认磁盘配套 .txt 是否比工程更新，已阻止自动回流。"
            } else {
                "工程 JSON 含有比上次同步更新的校对内容，磁盘上的配套 .txt 仍停留在旧版本，已阻止自动回流。"
            };
            return Ok(ReconcileReport {
                status: ReconcileStatus::StaleCompanionLp,
                base_revision,
                stale_reason: Some(reason.to_string()),
                structural_reasons: Vec::new(),
                changes: Vec::new(),
                visible_label_count: 0,
                auto_accept_limit: 3,
                external_lp_path: Some(lp_path_str),
            });
        }

        // Auto-apply is ONLY allowed when JSON is unchanged since last successful sync and LP changed externally.
        let allow_auto_apply = json_matches_base && !disk_matches_old_base;
        analyze_external_lp(state, &external_lp, Some(lp_path_str), allow_auto_apply)
    }

    pub fn apply_reconcile(
        &self,
        expected_revision: u64,
        changes: Vec<ReconcileChangeItem>,
    ) -> Result<u32, EngineError> {
        let (applied, maybe_dispatch) = {
            let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let Backend::Proofread(state) = &mut guard.backend else {
                return Err(EngineError::InvalidArgument {
                    message: "not available in translation mode".into(),
                });
            };
            let (count, event) = state.apply_reconcile(expected_revision, changes)?;
            let listeners = state
                .listeners
                .iter()
                .map(|e| Arc::clone(&e.listener))
                .collect::<Vec<_>>();
            (count, event.map(|ev| (ev, listeners)))
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
        Ok(applied)
    }

    pub fn export_proofread_json(&self) -> Result<String, EngineError> {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Proofread(state) => state.export_json(),
            Backend::Standard(_) => Err(EngineError::InvalidArgument {
                message: "not a proofread session".into(),
            }),
        }
    }

    /// Marks a backup-recovered session as unsaved (`is_dirty == true`) and restores its target
    /// save format so closing/quitting prompts to save and ⌘S / Save As writes the original format.
    pub fn mark_recovered(&self, target_format: DocumentFormat) {
        let maybe_dispatch = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut session_guard.backend {
                Backend::Standard(inner) => {
                    inner.source_format = target_format;
                    inner.saved_undo_depth = None;
                    inner.coalesce_open = false;
                    inner.revision += 1;
                    let event = DocumentEvent::SavedStateChanged {
                        is_dirty: true,
                        revision: inner.revision,
                    };
                    let listeners = inner
                        .listeners
                        .iter()
                        .map(|e| Arc::clone(&e.listener))
                        .collect::<Vec<_>>();
                    Some((event, listeners))
                }
                Backend::Proofread(_) => None,
            }
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
    }

    pub fn export_lp_text(&self) -> String {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        match &session_guard.backend {
            Backend::Standard(inner) => export_lp_text(&inner.state.project),
            Backend::Proofread(state) => {
                proofread_com::export_lp_text(&state.project).unwrap_or_default()
            }
        }
    }

    pub fn apply_preset_colors(&self, presets: Vec<CategoryPreset>) {
        let maybe_dispatch = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            match &mut session_guard.backend {
                Backend::Standard(inner) => {
                    let mut changed = false;
                    let state = &mut inner.state;
                    for (idx, cat_name) in state.project.categories.iter().enumerate() {
                        if let Some(preset) = presets.iter().find(|p| p.name.trim() == cat_name)
                            && let Some(normalized) = normalize_color_hex(&preset.color_hex)
                            && state.category_colors.get(idx) != Some(&normalized)
                        {
                            if idx < state.category_colors.len() {
                                state.category_colors[idx] = normalized;
                            } else {
                                state.category_colors.push(normalized);
                            }
                            changed = true;
                        }
                    }
                    if changed {
                        inner.revision += 1;
                        let event = DocumentEvent::CategoriesChanged {
                            revision: inner.revision,
                        };
                        let listeners = inner
                            .listeners
                            .iter()
                            .map(|e| Arc::clone(&e.listener))
                            .collect::<Vec<_>>();
                        Some((event, listeners))
                    } else {
                        None
                    }
                }
                Backend::Proofread(_) => None,
            }
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
    }

    pub fn batch_set_translations(
        &self,
        updates: Vec<TranslationUpdate>,
        description: String,
    ) -> Result<u32, EngineError> {
        if self.is_proofread_session() {
            return self.with_proofread(|state| state.batch_set_translations(updates, description));
        }
        let mut seen = HashSet::with_capacity(updates.len());
        let (applied_count, maybe_dispatch) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let mut entries = Vec::with_capacity(updates.len());
            for upd in updates {
                if !seen.insert((upd.page_index, upd.label_index)) {
                    return Err(EngineError::InvalidArgument {
                        message: format!(
                            "duplicate target ({}, {}) in batch translation update",
                            upd.page_index, upd.label_index
                        ),
                    });
                }
                let p_idx = inner.state.validate_page_index(upd.page_index)?;
                let l_idx = upd.label_index as usize;
                let (old_text, old_proofread_confirmed) = {
                    let page = inner.state.project.pages[p_idx]
                        .read()
                        .unwrap_or_else(|e| e.into_inner());
                    if l_idx >= page.labels.len() {
                        return Err(EngineError::OutOfBounds {
                            message: format!(
                                "label index {} out of bounds (len {})",
                                upd.label_index,
                                page.labels.len()
                            ),
                        });
                    }
                    let lbl = page.labels[l_idx]
                        .read()
                        .unwrap_or_else(|e| e.into_inner());
                    (lbl.translation.clone(), lbl.proofread_confirmed)
                };
                if old_text != upd.translation || old_proofread_confirmed {
                    entries.push(BatchTranslationEntry {
                        page_index: upd.page_index,
                        label_index: upd.label_index,
                        old_text,
                        new_text: upd.translation,
                        old_proofread_confirmed,
                    });
                }
            }
            if entries.is_empty() {
                (0u32, None)
            } else {
                let count = entries.len() as u32;
                let desc = if description.trim().is_empty() {
                    "Batch Edit Translations".to_string()
                } else {
                    description
                };
                let cmd = Command::BatchSetTranslations {
                    description: desc,
                    entries,
                };
                let (event, listeners) = inner.commit_command(cmd, false)?;
                (count, Some((event, listeners)))
            }
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
        Ok(applied_count)
    }

    /// Atomically adds, removes, and reorders pages to match `desired_page_names` in ONE undoable step,
    /// preserving all labels and stable `runtime_id`s on retained pages.
    pub fn sync_pages(
        &self,
        desired_page_names: Vec<String>,
        description: String,
    ) -> Result<(), EngineError> {
        let mut normalized = Vec::with_capacity(desired_page_names.len());
        let mut seen = HashSet::with_capacity(desired_page_names.len());
        for raw in desired_page_names {
            let trimmed = normalize_and_validate_page_name(&raw)
                .map_err(|message| EngineError::InvalidArgument { message })?;
            if !seen.insert(trimmed.clone()) {
                return Err(EngineError::DuplicatePage { name: trimmed });
            }
            normalized.push(trimmed);
        }

        let maybe_dispatch = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let old_pages = snapshot_saved_pages(&inner.state);
            let old_names: Vec<&str> = old_pages.iter().map(|p| p.name.as_str()).collect();
            let new_names: Vec<&str> = normalized.iter().map(String::as_str).collect();
            if old_names == new_names {
                None
            } else {
                let mut by_name: std::collections::HashMap<String, SavedPageRecord> = old_pages
                    .iter()
                    .cloned()
                    .map(|p| (p.name.clone(), p))
                    .collect();
                let mut new_pages = Vec::with_capacity(normalized.len());
                for name in normalized {
                    if let Some(existing) = by_name.remove(&name) {
                        new_pages.push(existing);
                    } else {
                        new_pages.push(SavedPageRecord {
                            name,
                            labels: Vec::new(),
                            label_ids: Vec::new(),
                        });
                    }
                }
                let desc = if description.trim().is_empty() {
                    "Sync Pages".to_string()
                } else {
                    description
                };
                let cmd = Command::ReplacePagesState {
                    description: desc,
                    old_pages,
                    new_pages,
                };
                Some(inner.commit_command(cmd, false)?)
            }
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
        Ok(())
    }

    /// Atomically renames multiple pages (including direct swaps or cycles) in ONE undoable step
    /// without ever exposing temporary placeholder names on the undo stack.
    pub fn batch_rename_pages(
        &self,
        renames: Vec<PageRenameEntry>,
        description: String,
    ) -> Result<u32, EngineError> {
        let (changed_count, maybe_dispatch) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            let old_pages = snapshot_saved_pages(&inner.state);
            let mut new_pages = old_pages.clone();
            let mut changed = 0u32;

            for entry in renames {
                let idx = entry.page_index as usize;
                if idx >= new_pages.len() {
                    return Err(EngineError::OutOfBounds {
                        message: format!(
                            "page index {} out of bounds (len {})",
                            entry.page_index,
                            new_pages.len()
                        ),
                    });
                }
                let trimmed = normalize_and_validate_page_name(&entry.new_name)
                    .map_err(|message| EngineError::InvalidArgument { message })?;
                if new_pages[idx].name != trimmed {
                    new_pages[idx].name = trimmed;
                    changed += 1;
                }
            }

            let mut seen = HashSet::with_capacity(new_pages.len());
            for page in &new_pages {
                if !seen.insert(page.name.clone()) {
                    return Err(EngineError::DuplicatePage {
                        name: page.name.clone(),
                    });
                }
            }

            if changed == 0 {
                (0u32, None)
            } else {
                let desc = if description.trim().is_empty() {
                    "Batch Rename Pages".to_string()
                } else {
                    description
                };
                let cmd = Command::ReplacePagesState {
                    description: desc,
                    old_pages,
                    new_pages,
                };
                (changed, Some(inner.commit_command(cmd, false)?))
            }
        };
        if let Some((event, listeners)) = maybe_dispatch {
            dispatch_event(event, listeners);
        }
        Ok(changed_count)
    }

    /// Atomically appends a restored page along with all of its labels in ONE undoable step.
    pub fn restore_page_with_labels(
        &self,
        page_name: String,
        labels: Vec<RestoreLabelInput>,
        description: String,
    ) -> Result<u32, EngineError> {
        let trimmed = normalize_and_validate_page_name(&page_name)
            .map_err(|message| EngineError::InvalidArgument { message })?;
        for lbl in &labels {
            validate_coords(lbl.x, lbl.y)?;
        }

        let (new_page_idx, event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            for lbl in &labels {
                inner.state.validate_category_index(lbl.category_index)?;
            }
            let old_pages = snapshot_saved_pages(&inner.state);
            if old_pages.iter().any(|p| p.name == trimmed) {
                return Err(EngineError::DuplicatePage { name: trimmed });
            }

            let mut new_pages = old_pages.clone();
            let mut restored_labels = Vec::with_capacity(labels.len());
            let mut restored_ids = Vec::with_capacity(labels.len());
            for lbl in labels {
                restored_labels.push(LabelData::new(
                    lbl.x,
                    lbl.y,
                    lbl.category_index,
                    lbl.translation,
                ));
                restored_ids.push(inner.state.alloc_label_id());
            }
            let idx = new_pages.len() as u32;
            new_pages.push(SavedPageRecord {
                name: trimmed,
                labels: restored_labels,
                label_ids: restored_ids,
            });

            let desc = if description.trim().is_empty() {
                "Restore Page".to_string()
            } else {
                description
            };
            let cmd = Command::ReplacePagesState {
                description: desc,
                old_pages,
                new_pages,
            };
            let (event, listeners) = inner.commit_command(cmd, false)?;
            (idx, event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(new_page_idx)
    }

    pub fn write_backup_file(&self, path: String) -> Result<(), EngineError> {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let inner = session_guard.standard()?;
        write_file_for_format(
            Path::new(&path),
            &inner.state.project,
            &inner.state.category_colors,
            DocumentFormat::MeoJson,
        )
    }

    pub fn export_page_lp_text(&self, page_index: u32) -> Result<String, EngineError> {
        let (single_project, _) = self.build_single_page_project(page_index)?;
        Ok(export_lp_text(&single_project))
    }

    pub fn save_page_lp_text(&self, page_index: u32, path: String) -> Result<(), EngineError> {
        let (single_project, colors) = self.build_single_page_project(page_index)?;
        write_file_for_format(
            Path::new(&path),
            &single_project,
            &colors,
            DocumentFormat::LpText,
        )
    }

    pub fn export_meo_json(&self) -> Result<String, EngineError> {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let inner = session_guard.standard()?;
        export_meo_json(&inner.state.project, &inner.state.category_colors)
    }

    pub fn save_to_file(&self, path: String, format: DocumentFormat) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let inner = session_guard.standard_mut()?;
            write_file_for_format(
                Path::new(&path),
                &inner.state.project,
                &inner.state.category_colors,
                format,
            )?;
            inner.source_format = format;
            inner.saved_undo_depth = Some(inner.undo_stack.len());
            inner.coalesce_open = false;
            inner.revision += 1;
            let event = DocumentEvent::SavedStateChanged {
                is_dirty: false,
                revision: inner.revision,
            };
            let listeners = inner
                .listeners
                .iter()
                .map(|e| Arc::clone(&e.listener))
                .collect();
            (event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(())
    }
}

impl DocumentSession {
    fn build_single_page_project(
        &self,
        page_index: u32,
    ) -> Result<(ProjectData, Vec<String>), EngineError> {
        let session_guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let inner = session_guard.standard()?;
        let idx = inner.state.validate_page_index(page_index)?;
        let page_guard = inner.state.project.pages[idx]
            .read()
            .unwrap_or_else(|e| e.into_inner());
        let cloned_labels: Vec<Arc<RwLock<LabelData>>> = page_guard
            .labels
            .iter()
            .map(|l| {
                Arc::new(RwLock::new(
                    l.read()
                        .unwrap_or_else(|e| e.into_inner())
                        .clone(),
                ))
            })
            .collect();
        let cloned_page = PageData {
            name: page_guard.name.clone(),
            labels: cloned_labels,
        };
        let mut single = ProjectData::new();
        single.lp_version = inner.state.project.lp_version;
        single.categories = inner.state.project.categories.clone();
        single.comment = inner.state.project.comment.clone();
        single.pages = vec![Arc::new(RwLock::new(cloned_page))];
        Ok((single, inner.state.category_colors.clone()))
    }
}
