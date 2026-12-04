use std::path::Path;
use std::sync::{Arc, Mutex};

use labelplus_sdk::model::{LabelData, ProjectData};

use crate::command::{Command, EngineState};
use crate::error::EngineError;
use crate::format::{
    LoadedProject, export_lp_text, export_meo_json, export_sdk_json, load_file, load_lp_text,
    load_meo_json, load_sdk_json, write_file_for_format,
};
use crate::model::{
    DocumentEvent, DocumentFormat, PageSnapshot, ProjectSnapshot, SessionEventListener,
    build_categories_snapshot, default_color_for_index, normalize_color_hex, page_to_snapshot,
};

struct ListenerEntry {
    token: u64,
    listener: Arc<dyn SessionEventListener>,
}

struct SessionInner {
    state: EngineState,
    source_format: DocumentFormat,
    undo_stack: Vec<Command>,
    redo_stack: Vec<Command>,
    saved_undo_depth: Option<usize>,
    revision: u64,
    next_listener_token: u64,
    listeners: Vec<ListenerEntry>,
}

impl SessionInner {
    fn from_loaded(loaded: LoadedProject) -> Self {
        Self {
            state: EngineState {
                project: loaded.project,
                category_colors: loaded.category_colors,
            },
            source_format: loaded.source_format,
            undo_stack: Vec::new(),
            redo_stack: Vec::new(),
            saved_undo_depth: Some(0),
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
                page_to_snapshot(idx as u32, &guard)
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
        let coalesced = if coalesce && !is_saved_checkpoint {
            if let Some(last) = self.undo_stack.last_mut() {
                last.try_coalesce(&cmd)
            } else {
                false
            }
        } else {
            false
        };

        if !coalesced {
            self.undo_stack.push(cmd);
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

#[derive(uniffi::Object)]
pub struct DocumentSession {
    inner: Mutex<SessionInner>,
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
            inner: Mutex::new(SessionInner::from_loaded(loaded)),
        })
    }

    #[uniffi::constructor]
    pub fn from_file(path: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_file(Path::new(&path))?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_loaded(loaded)),
        }))
    }

    #[uniffi::constructor]
    pub fn from_lp_text(text: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_lp_text(&text)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_loaded(loaded)),
        }))
    }

    #[uniffi::constructor]
    pub fn from_sdk_json(json: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_sdk_json(&json)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_loaded(loaded)),
        }))
    }

    #[uniffi::constructor]
    pub fn from_meo_json(json: String) -> Result<Arc<Self>, EngineError> {
        let loaded = load_meo_json(&json)?;
        Ok(Arc::new(Self {
            inner: Mutex::new(SessionInner::from_loaded(loaded)),
        }))
    }

    pub fn add_listener(&self, listener: Box<dyn SessionEventListener>) -> u64 {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let token = inner.next_listener_token;
        inner.next_listener_token += 1;
        inner.listeners.push(ListenerEntry {
            token,
            listener: Arc::from(listener),
        });
        token
    }

    pub fn remove_listener(&self, token: u64) {
        let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.listeners.retain(|e| e.token != token);
    }

    pub fn snapshot(&self) -> ProjectSnapshot {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.snapshot()
    }

    pub fn page_snapshot(&self, page_index: u32) -> Result<PageSnapshot, EngineError> {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let idx = inner.state.validate_page_index(page_index)?;
        let guard = inner.state.project.pages[idx]
            .read()
            .unwrap_or_else(|e| e.into_inner());
        Ok(page_to_snapshot(page_index, &guard))
    }

    pub fn is_dirty(&self) -> bool {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        inner.is_dirty()
    }

    pub fn can_undo(&self) -> bool {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        !inner.undo_stack.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        !inner.redo_stack.is_empty()
    }

    pub fn set_comment(&self, comment: String) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let normalized = ProjectData::normalize_category_name(&name);
        if normalized.is_empty() {
            return Err(EngineError::InvalidArgument {
                message: "category name cannot be empty".into(),
            });
        }
        let (new_index, event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
                    message: format!("invalid hex color '{raw}' (expected 6 hex digits)"),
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
        let normalized = ProjectData::normalize_category_name(&name);
        if normalized.is_empty() {
            return Err(EngineError::InvalidArgument {
                message: "category name cannot be empty".into(),
            });
        }
        let normalized_color =
            normalize_color_hex(&color_hex).ok_or_else(|| EngineError::InvalidArgument {
                message: format!("invalid hex color '{color_hex}' (expected 6 hex digits)"),
            })?;

        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let trimmed = name.trim().to_string();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidArgument {
                message: "page name cannot be empty".into(),
            });
        }
        let (new_idx, event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let trimmed = name.trim().to_string();
        if trimmed.is_empty() {
            return Err(EngineError::InvalidArgument {
                message: "page name cannot be empty".into(),
            });
        }
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
            let cmd = Command::RemovePage {
                index: idx,
                name,
                labels,
            };
            inner.commit_command(cmd, false)?
        };
        dispatch_event(event, listeners);
        Ok(())
    }

    pub fn move_page(&self, from_index: u32, to_index: u32) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        validate_coords(x, y)?;
        let (label_index, event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let p_idx = inner.state.validate_page_index(page_index)?;
            inner.state.validate_category_index(category_index)?;
            let insert_index = inner.state.project.pages[p_idx]
                .read()
                .unwrap_or_else(|e| e.into_inner())
                .labels
                .len();
            let cmd = Command::AddLabel {
                page_index,
                insert_index,
                label: LabelData::new(x, y, category_index, translation),
            };
            let (event, listeners) = inner.commit_command(cmd, false)?;
            (insert_index as u32, event, listeners)
        };
        dispatch_event(event, listeners);
        Ok(label_index)
    }

    pub fn remove_label(&self, page_index: u32, label_index: u32) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
            let cmd = Command::RemoveLabel {
                page_index,
                label_index: l_idx,
                label,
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
        validate_coords(x, y)?;
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let p_idx = inner.state.validate_page_index(page_index)?;
            let old_text = {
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
                    .translation
                    .clone()
            };
            if old_text == translation {
                return Ok(());
            }
            let cmd = Command::SetLabelTranslation {
                page_index,
                label_index,
                old_text,
                new_text: translation,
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
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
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

    pub fn undo(&self) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let cmd = inner.undo_stack.pop().ok_or(EngineError::NothingToUndo)?;
            let next_rev = inner.revision + 1;
            match cmd.revert(&mut inner.state, next_rev) {
                Ok(event) => {
                    inner.revision = next_rev;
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
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            let cmd = inner.redo_stack.pop().ok_or(EngineError::NothingToRedo)?;
            let next_rev = inner.revision + 1;
            match cmd.apply(&mut inner.state, next_rev) {
                Ok(event) => {
                    inner.revision = next_rev;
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
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            inner.saved_undo_depth = Some(inner.undo_stack.len());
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
    }

    pub fn export_lp_text(&self) -> String {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        export_lp_text(&inner.state.project)
    }

    pub fn export_sdk_json(&self) -> Result<String, EngineError> {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        export_sdk_json(&inner.state.project)
    }

    pub fn export_meo_json(&self) -> Result<String, EngineError> {
        let inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        export_meo_json(&inner.state.project, &inner.state.category_colors)
    }

    pub fn save_to_file(&self, path: String, format: DocumentFormat) -> Result<(), EngineError> {
        let (event, listeners) = {
            let mut inner = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            write_file_for_format(
                Path::new(&path),
                &inner.state.project,
                &inner.state.category_colors,
                format,
            )?;
            inner.source_format = format;
            inner.saved_undo_depth = Some(inner.undo_stack.len());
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
