use std::path::{Path, PathBuf};
use std::sync::Arc;

use labelplus_sdk::model::DEFAULT_LP_VERSION;

use crate::error::EngineError;
use crate::format::{
    LoadedProofreadProject, UTF8_BOM, has_extension_ignore_ascii_case, write_atomic,
    write_new_atomic,
};
use crate::model::{
    CategorySnapshot, DocumentEvent, DocumentFormat, LabelLayer, LabelSnapshot, ListenerEntry,
    PageSnapshot, ProjectSnapshot, SessionEventListener, default_color_for_index,
};
use crate::proofread_com::{self, ProjectHandle};
use crate::proofread_command::{ProofreadCommand, SavedLabel};
use crate::proofread_meta::{
    ProofreadCompanionStatus, ProofreadProjectMeta, encode_portable_path, normalize_lp_for_digest,
    paths_refer_to_same_file, remove_meta, save_meta, sha256_hex,
};
use crate::reconcile::{ReconcileChangeItem, ReconcileChangeKind};

pub(crate) struct ProofreadState {
    pub project: ProjectHandle,
    pub category_colors: Vec<String>,
    pub project_path: Option<PathBuf>,
    pub lp_path: Option<PathBuf>,
    pub reference_lp_path: Option<PathBuf>,
    pub reference_lp_digest: Option<String>,
    pub last_synced_lp_digest: Option<String>,
    pub lp_write_pending: bool,
    pub companion_status: ProofreadCompanionStatus,
    pub origins: Vec<Vec<Option<u32>>>,
    pub label_ids: Vec<Vec<u64>>,
    pub listeners: Vec<ListenerEntry>,
    pub next_listener_token: u64,
    pub undo_stack: Vec<ProofreadCommand>,
    pub redo_stack: Vec<ProofreadCommand>,
    coalesce_open: bool,
    pub saved_undo_depth: Option<usize>,
    pub next_label_id: u64,
    pub revision: u64,
}

impl ProofreadState {
    pub(crate) fn from_loaded(loaded: LoadedProofreadProject) -> Self {
        let page_count = proofread_com::page_count(&loaded.project);
        let mut label_ids = Vec::with_capacity(page_count as usize);
        let mut next_label_id = 1u64;
        for page_index in 0..page_count {
            let count = proofread_com::proofread_count(&loaded.project, page_index).unwrap_or(0);
            let mut ids = Vec::with_capacity(count as usize);
            for _ in 0..count {
                ids.push(next_label_id);
                next_label_id += 1;
            }
            label_ids.push(ids);
        }
        Self {
            project: loaded.project,
            category_colors: loaded.category_colors,
            project_path: loaded.project_path,
            lp_path: loaded.lp_path,
            reference_lp_path: loaded.reference_lp_path,
            reference_lp_digest: loaded.reference_lp_digest,
            last_synced_lp_digest: loaded.last_synced_lp_digest,
            lp_write_pending: loaded.lp_write_pending,
            companion_status: loaded.companion_status,
            origins: loaded.origins,
            label_ids,
            listeners: Vec::new(),
            next_listener_token: 1,
            undo_stack: Vec::new(),
            redo_stack: Vec::new(),
            saved_undo_depth: Some(0),
            coalesce_open: false,
            next_label_id,
            revision: 1,
        }
    }

    pub(crate) fn is_dirty(&self) -> bool {
        self.saved_undo_depth != Some(self.undo_stack.len())
    }

    pub(crate) fn can_undo(&self) -> bool {
        !self.undo_stack.is_empty()
    }

    pub(crate) fn can_redo(&self) -> bool {
        !self.redo_stack.is_empty()
    }

    pub(crate) fn mark_saved(&mut self) {
        self.coalesce_open = false;
        self.saved_undo_depth = Some(self.undo_stack.len());
        self.revision += 1;
    }

    pub(crate) fn export_json(&self) -> Result<String, EngineError> {
        proofread_com::export_json(&self.project)
    }

    pub(crate) fn export_lp_text(&self) -> Result<String, EngineError> {
        proofread_com::export_lp_text(&self.project)
    }

    pub(crate) fn lp_bytes(&self) -> Result<Vec<u8>, EngineError> {
        let lp = self.export_lp_text()?;
        let mut bytes = Vec::with_capacity(UTF8_BOM.len() + lp.len());
        bytes.extend_from_slice(UTF8_BOM);
        bytes.extend_from_slice(lp.as_bytes());
        Ok(bytes)
    }

    fn build_meta(&self, project_path: &Path) -> ProofreadProjectMeta {
        let base_dir = project_path.parent().unwrap_or_else(|| Path::new("."));
        let mut meta = ProofreadProjectMeta::new();
        meta.companion_lp_path = self
            .lp_path
            .as_deref()
            .map(|p| encode_portable_path(base_dir, p));
        meta.reference_lp_path = self
            .reference_lp_path
            .as_deref()
            .map(|p| encode_portable_path(base_dir, p));
        meta.reference_lp_digest = self.reference_lp_digest.clone();
        meta.last_synced_lp_digest = self.last_synced_lp_digest.clone();
        meta.lp_write_pending = self.lp_write_pending;
        meta
    }

    pub(crate) fn save(&mut self, overwrite: bool) -> Result<(), EngineError> {
        let project_path = self
            .project_path
            .clone()
            .ok_or_else(|| EngineError::InvalidArgument {
                message: "proofread project has no JSON path; save it through a file session"
                    .into(),
            })?;
        let lp_path = self
            .lp_path
            .clone()
            .ok_or_else(|| EngineError::InvalidArgument {
                message: "companion LP output path is not bound; confirm or choose a companion .txt path before saving".into(),
            })?;
        if let Some(ref ref_path) = self.reference_lp_path {
            if paths_refer_to_same_file(&lp_path, ref_path) {
                return Err(EngineError::InvalidArgument {
                    message: "refusing to overwrite the read-only original translation reference"
                        .into(),
                });
            }
        }
        // An inferred companion path must never redirect a save into another file.
        if lp_path.is_symlink() {
            return Err(EngineError::InvalidArgument {
                message: "refusing to save through a symlinked LP companion".into(),
            });
        }
        let json = self.export_json()?;
        let lp_text = self.export_lp_text()?;
        let lp_digest = sha256_hex(normalize_lp_for_digest(&lp_text).as_bytes());
        let mut bytes = Vec::with_capacity(UTF8_BOM.len() + lp_text.len());
        bytes.extend_from_slice(UTF8_BOM);
        bytes.extend_from_slice(lp_text.as_bytes());

        let write = if overwrite {
            write_atomic
        } else {
            write_new_atomic
        };
        write(&project_path, json.as_bytes())?;
        // Until the second write succeeds no history checkpoint represents both files.
        let was_clean = self.saved_undo_depth == Some(self.undo_stack.len());
        self.saved_undo_depth = None;
        self.coalesce_open = false;
        self.lp_write_pending = true;
        if overwrite {
            let pending_meta = self.build_meta(&project_path);
            let _ = save_meta(&project_path, &pending_meta);
        }

        if let Err(err) = write(&lp_path, &bytes) {
            if !overwrite {
                // Roll back the newly created project JSON & sidecar so a failed creation leaves zero orphans.
                let _ = std::fs::remove_file(&project_path);
                remove_meta(&project_path);
            } else if was_clean {
                self.revision += 1;
            }
            return Err(match err {
                EngineError::AlreadyExists { path } => EngineError::AlreadyExists { path },
                other => EngineError::Io {
                    message: format!(
                        "Project JSON saved, but LP output failed ({}): {other}",
                        lp_path.display()
                    ),
                },
            });
        }

        // Both files succeeded: record the synced LP digest & clear pending flag in portable sidecar meta.
        self.last_synced_lp_digest = Some(lp_digest);
        self.lp_write_pending = false;
        self.companion_status = ProofreadCompanionStatus::Bound {
            lp_path: lp_path.to_string_lossy().into_owned(),
        };
        let synced_meta = self.build_meta(&project_path);
        let _ = save_meta(&project_path, &synced_meta);
        Ok(())
    }

    pub(crate) fn write_backup_pair(
        &self,
        json_path: &Path,
        lp_path: &Path,
    ) -> Result<(), EngineError> {
        let json = self.export_json()?;
        let bytes = self.lp_bytes()?;
        write_atomic(json_path, json.as_bytes())?;
        write_atomic(lp_path, &bytes)?;
        Ok(())
    }

    pub(crate) fn mark_recovered(
        &mut self,
        project_path: PathBuf,
        lp_path: PathBuf,
    ) -> DocumentEvent {
        self.companion_status = ProofreadCompanionStatus::Bound {
            lp_path: lp_path.to_string_lossy().into_owned(),
        };
        self.project_path = Some(project_path);
        self.lp_path = Some(lp_path);
        self.saved_undo_depth = None;
        self.coalesce_open = false;
        self.revision += 1;
        DocumentEvent::SavedStateChanged {
            is_dirty: true,
            revision: self.revision,
        }
    }

    pub(crate) fn set_lp_path(&mut self, lp_path: PathBuf) -> Result<(), EngineError> {
        if !has_extension_ignore_ascii_case(&lp_path, "txt") {
            return Err(EngineError::InvalidArgument {
                message: "expected a .txt companion output path".into(),
            });
        }
        if lp_path.is_symlink() {
            return Err(EngineError::InvalidArgument {
                message: "refusing to bind a symlinked LP companion".into(),
            });
        }
        if let Some(ref ref_path) = self.reference_lp_path {
            if paths_refer_to_same_file(&lp_path, ref_path) {
                return Err(EngineError::InvalidArgument {
                    message: "refusing to bind the read-only original translation reference as companion LP".into(),
                });
            }
        }
        self.companion_status = ProofreadCompanionStatus::Bound {
            lp_path: lp_path.to_string_lossy().into_owned(),
        };
        self.lp_path = Some(lp_path);
        if let Some(ref project_path) = self.project_path {
            if project_path.exists() {
                let meta = self.build_meta(project_path);
                let _ = save_meta(project_path, &meta);
            }
        }
        Ok(())
    }

    pub(crate) fn add_listener(&mut self, listener: Box<dyn SessionEventListener>) -> u64 {
        let token = self.next_listener_token;
        self.next_listener_token += 1;
        self.listeners.push(ListenerEntry {
            token,
            listener: Arc::from(listener),
        });
        token
    }

    pub(crate) fn remove_listener(&mut self, token: u64) {
        self.listeners.retain(|entry| entry.token != token);
    }

    pub(crate) fn build_categories(&self) -> Vec<CategorySnapshot> {
        (0..proofread_com::category_count(&self.project))
            .map(|index| CategorySnapshot {
                index,
                name: proofread_com::category_name(&self.project, index).unwrap_or_default(),
                color_hex: self
                    .category_colors
                    .get(index as usize)
                    .cloned()
                    .unwrap_or_else(|| default_color_for_index(index as usize)),
            })
            .collect()
    }

    pub(crate) fn build_page_snapshot(&self, page_index: u32) -> Result<PageSnapshot, EngineError> {
        let page_count = proofread_com::page_count(&self.project);
        if page_index >= page_count {
            return Err(EngineError::OutOfBounds {
                message: format!("page index {page_index} out of bounds"),
            });
        }
        let name = proofread_com::page_name(&self.project, page_index).unwrap_or_default();
        let label_count = proofread_com::proofread_count(&self.project, page_index).unwrap_or(0);
        let mut labels = Vec::with_capacity(label_count as usize);
        for label_index in 0..label_count {
            let Ok(view) = proofread_com::proofread_label(&self.project, page_index, label_index)
            else {
                continue;
            };
            let origin_index = self
                .origins
                .get(page_index as usize)
                .and_then(|page| page.get(label_index as usize))
                .copied()
                .flatten();
            let origin = origin_index.and_then(|index| {
                proofread_com::translation_label(&self.project, page_index, index).ok()
            });
            labels.push(LabelSnapshot {
                index: label_index,
                runtime_id: self
                    .label_ids
                    .get(page_index as usize)
                    .and_then(|ids| ids.get(label_index as usize))
                    .copied()
                    .unwrap_or(label_index as u64 + 1),
                x: view.x,
                y: view.y,
                category_index: view.category_index,
                translation: view.text.clone(),
                proofread_text: String::new(),
                proofread_confirmed: view.confirmed,
                effective_text: view.text,
                layer: LabelLayer::Proofread,
                origin_index,
                origin_x: origin.as_ref().map(|item| item.x),
                origin_y: origin.as_ref().map(|item| item.y),
                origin_category_index: origin.as_ref().map(|item| item.category_index),
                origin_text: origin.map(|item| item.text),
                is_deleted: view.deleted,
            });
        }
        Ok(PageSnapshot {
            index: page_index,
            name,
            labels,
        })
    }

    pub(crate) fn snapshot(&self) -> ProjectSnapshot {
        let page_count = proofread_com::page_count(&self.project);
        let mut pages = Vec::with_capacity(page_count as usize);
        for page_index in 0..page_count {
            if let Ok(page) = self.build_page_snapshot(page_index) {
                pages.push(page);
            }
        }
        let categories = self.build_categories();

        ProjectSnapshot {
            lp_version_major: DEFAULT_LP_VERSION.0,
            lp_version_minor: DEFAULT_LP_VERSION.1,
            comment: proofread_com::comment(&self.project),
            categories,
            pages,
            source_format: DocumentFormat::LpText,
            is_dirty: self.is_dirty(),
            can_undo: self.can_undo(),
            can_redo: self.can_redo(),
            undo_description: self.undo_stack.last().and_then(|cmd| cmd.description()),
            redo_description: self.redo_stack.last().and_then(|cmd| cmd.description()),
            revision: self.revision,
        }
    }

    fn check_coords(x: f64, y: f64) -> Result<(), EngineError> {
        if !x.is_finite()
            || !y.is_finite()
            || !(0.0..=1.0).contains(&x)
            || !(0.0..=1.0).contains(&y)
        {
            return Err(EngineError::InvalidArgument {
                message: "label position must be finite and within [0.0, 1.0]".into(),
            });
        }
        Ok(())
    }

    fn check_category(&self, category: u32) -> Result<(), EngineError> {
        if category >= proofread_com::category_count(&self.project) {
            return Err(EngineError::OutOfBounds {
                message: format!("category index {category} out of bounds"),
            });
        }
        Ok(())
    }

    fn bump(&mut self, command: &ProofreadCommand) -> DocumentEvent {
        #[cfg(debug_assertions)]
        if command.is_structural() && !command.is_project_wide() {
            let page = command.page();
            let count = proofread_com::proofread_count(&self.project, page).unwrap() as usize;
            debug_assert_eq!(self.label_ids[page as usize].len(), count);
            let origins = &self.origins[page as usize];
            debug_assert_eq!(origins.len(), count);
            let translations = proofread_com::translation_count(&self.project, page).unwrap();
            debug_assert!(origins.iter().flatten().all(|&i| i < translations));
        }
        self.revision += 1;
        if command.is_project_wide() {
            return DocumentEvent::ProjectReloaded {
                revision: self.revision,
            };
        }
        match command.label() {
            Some(label) if !command.is_structural() => DocumentEvent::LabelUpdated {
                page_index: command.page(),
                label_index: label,
                revision: self.revision,
            },
            _ => DocumentEvent::PageLabelsChanged {
                page_index: command.page(),
                revision: self.revision,
            },
        }
    }

    fn commit(&mut self, command: ProofreadCommand) -> DocumentEvent {
        // A save point in the abandoned redo branch is no longer reachable.
        if self
            .saved_undo_depth
            .is_some_and(|depth| depth > self.undo_stack.len())
        {
            self.saved_undo_depth = None;
        }
        self.undo_stack.push(command.clone());
        self.redo_stack.clear();
        self.coalesce_open = true;
        self.bump(&command)
    }

    fn remove_arrays(&mut self, page: u32, index: u32) {
        if let Some(origins) = self.origins.get_mut(page as usize)
            && (index as usize) < origins.len()
        {
            origins.remove(index as usize);
        }
        if let Some(ids) = self.label_ids.get_mut(page as usize)
            && (index as usize) < ids.len()
        {
            ids.remove(index as usize);
        }
    }

    fn move_arrays(&mut self, page: u32, from: u32, to: u32) {
        if let Some(origins) = self.origins.get_mut(page as usize)
            && (from as usize) < origins.len()
            && (to as usize) < origins.len()
        {
            let item = origins.remove(from as usize);
            origins.insert(to as usize, item);
        }
        if let Some(ids) = self.label_ids.get_mut(page as usize)
            && (from as usize) < ids.len()
            && (to as usize) < ids.len()
        {
            let item = ids.remove(from as usize);
            ids.insert(to as usize, item);
        }
    }

    fn apply_command(&mut self, command: &ProofreadCommand) -> Result<(), EngineError> {
        match command {
            ProofreadCommand::SetText {
                page,
                label,
                new_text,
                ..
            } => {
                proofread_com::set_text(&self.project, *page, *label, new_text)?;
                proofread_com::set_confirmed(&self.project, *page, *label, false)?;
            }
            ProofreadCommand::SetTextConfirmed {
                page,
                label,
                new_text,
                new_confirmed,
                ..
            } => {
                proofread_com::set_text(&self.project, *page, *label, new_text)?;
                proofread_com::set_confirmed(&self.project, *page, *label, *new_confirmed)?;
            }
            ProofreadCommand::SetPosition {
                page,
                label,
                new_x,
                new_y,
                ..
            } => {
                proofread_com::set_position(&self.project, *page, *label, *new_x, *new_y)?;
            }
            ProofreadCommand::SetCategory {
                page,
                label,
                new_category,
                ..
            } => {
                proofread_com::set_category(&self.project, *page, *label, *new_category)?;
            }
            ProofreadCommand::AddLabel {
                page,
                index,
                label_id,
                x,
                y,
                category,
                text,
            } => {
                proofread_com::insert_proofread_label(
                    &self.project,
                    *page,
                    *index,
                    *x,
                    *y,
                    *category,
                    text,
                )?;
                if let Some(origins) = self.origins.get_mut(*page as usize) {
                    origins.insert(*index as usize, None);
                }
                if let Some(ids) = self.label_ids.get_mut(*page as usize) {
                    ids.insert(*index as usize, *label_id);
                }
            }
            ProofreadCommand::RemoveDerived { page, label } => {
                proofread_com::remove_proofread_label(&self.project, *page, *label)?;
            }
            ProofreadCommand::RemoveAdded { page, index, .. } => {
                proofread_com::remove_proofread_label(&self.project, *page, *index)?;
                self.remove_arrays(*page, *index);
            }
            ProofreadCommand::RestoreDerived { page, label } => {
                proofread_com::restore_proofread_label(&self.project, *page, *label)?;
            }
            ProofreadCommand::SetConfirmed {
                page, label, new, ..
            } => {
                proofread_com::set_confirmed(&self.project, *page, *label, *new)?;
            }
            ProofreadCommand::BatchConfirmed { page, indices } => {
                for label in indices {
                    proofread_com::set_confirmed(&self.project, *page, *label, true)?;
                }
            }
            ProofreadCommand::BatchConfirmedPages { entries } => {
                for (page, indices) in entries {
                    for label in indices {
                        proofread_com::set_confirmed(&self.project, *page, *label, true)?;
                    }
                }
            }
            ProofreadCommand::MoveLabel { page, from, to } => {
                proofread_com::move_proofread_label(&self.project, *page, *from, *to)?;
                self.move_arrays(*page, *from, *to);
            }
            ProofreadCommand::BatchReconcile { ops, .. } => {
                for op in ops {
                    self.apply_command(op)?;
                }
            }
        }
        Ok(())
    }

    fn invert_command(&mut self, command: &ProofreadCommand) -> Result<(), EngineError> {
        match command {
            ProofreadCommand::SetText {
                page,
                label,
                old_text,
                old_confirmed,
                ..
            } => {
                proofread_com::set_text(&self.project, *page, *label, old_text)?;
                proofread_com::set_confirmed(&self.project, *page, *label, *old_confirmed)?;
            }
            ProofreadCommand::SetTextConfirmed {
                page,
                label,
                old_text,
                old_confirmed,
                ..
            } => {
                proofread_com::set_text(&self.project, *page, *label, old_text)?;
                proofread_com::set_confirmed(&self.project, *page, *label, *old_confirmed)?;
            }
            ProofreadCommand::SetPosition {
                page,
                label,
                old_x,
                old_y,
                ..
            } => {
                proofread_com::set_position(&self.project, *page, *label, *old_x, *old_y)?;
            }
            ProofreadCommand::SetCategory {
                page,
                label,
                old_category,
                ..
            } => {
                proofread_com::set_category(&self.project, *page, *label, *old_category)?;
            }
            ProofreadCommand::AddLabel { page, index, .. } => {
                proofread_com::remove_proofread_label(&self.project, *page, *index)?;
                self.remove_arrays(*page, *index);
            }
            ProofreadCommand::RemoveDerived { page, label } => {
                proofread_com::restore_proofread_label(&self.project, *page, *label)?;
            }
            ProofreadCommand::RemoveAdded {
                page,
                index,
                label_id,
                saved,
            } => {
                proofread_com::insert_proofread_label(
                    &self.project,
                    *page,
                    *index,
                    saved.x,
                    saved.y,
                    saved.category_index,
                    &saved.text,
                )?;
                if saved.confirmed {
                    proofread_com::set_confirmed(&self.project, *page, *index, true)?;
                }
                if let Some(origins) = self.origins.get_mut(*page as usize) {
                    origins.insert(*index as usize, None);
                }
                if let Some(ids) = self.label_ids.get_mut(*page as usize) {
                    ids.insert(*index as usize, *label_id);
                }
            }
            ProofreadCommand::RestoreDerived { page, label } => {
                proofread_com::remove_proofread_label(&self.project, *page, *label)?;
            }
            ProofreadCommand::SetConfirmed {
                page, label, old, ..
            } => {
                proofread_com::set_confirmed(&self.project, *page, *label, *old)?;
            }
            ProofreadCommand::BatchConfirmed { page, indices } => {
                for label in indices {
                    proofread_com::set_confirmed(&self.project, *page, *label, false)?;
                }
            }
            ProofreadCommand::BatchConfirmedPages { entries } => {
                for (page, indices) in entries {
                    for label in indices {
                        proofread_com::set_confirmed(&self.project, *page, *label, false)?;
                    }
                }
            }
            ProofreadCommand::MoveLabel { page, from, to } => {
                proofread_com::move_proofread_label(&self.project, *page, *to, *from)?;
                self.move_arrays(*page, *to, *from);
            }
            ProofreadCommand::BatchReconcile { ops, .. } => {
                for op in ops.iter().rev() {
                    self.invert_command(op)?;
                }
            }
        }
        Ok(())
    }

    fn active_label(
        &self,
        page: u32,
        label: u32,
    ) -> Result<proofread_com::ProofreadLabelView, EngineError> {
        let view = proofread_com::proofread_label(&self.project, page, label)?;
        if view.deleted {
            return Err(EngineError::InvalidArgument {
                message: "restore deleted label before editing".into(),
            });
        }
        Ok(view)
    }

    pub(crate) fn set_text(
        &mut self,
        page: u32,
        label: u32,
        text: String,
        coalesce: bool,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        let view = self.active_label(page, label)?;
        if view.text == text && !view.confirmed {
            return Ok(None);
        }
        if coalesce && self.coalesce_open {
            let merge = matches!(
                self.undo_stack.last(),
                Some(ProofreadCommand::SetText { page: p, label: l, .. }) if *p == page && *l == label
            );
            if merge {
                proofread_com::set_text(&self.project, page, label, &text)?;
                if view.confirmed {
                    proofread_com::set_confirmed(&self.project, page, label, false)?;
                }
                if let Some(ProofreadCommand::SetText { new_text, .. }) = self.undo_stack.last_mut()
                {
                    *new_text = text.clone();
                }
                self.revision += 1;
                return Ok(Some(DocumentEvent::LabelUpdated {
                    page_index: page,
                    label_index: label,
                    revision: self.revision,
                }));
            }
        }
        let command = ProofreadCommand::SetText {
            page,
            label,
            old_text: view.text,
            old_confirmed: view.confirmed,
            new_text: text,
        };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn set_text_confirmed(
        &mut self,
        page: u32,
        label: u32,
        text: String,
        confirmed: bool,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        let view = self.active_label(page, label)?;
        if view.text == text && view.confirmed == confirmed {
            return Ok(None);
        }
        let command = ProofreadCommand::SetTextConfirmed {
            page,
            label,
            old_text: view.text,
            old_confirmed: view.confirmed,
            new_text: text,
            new_confirmed: confirmed,
        };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn set_position(
        &mut self,
        page: u32,
        label: u32,
        x: f64,
        y: f64,
        coalesce: bool,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        Self::check_coords(x, y)?;
        let view = self.active_label(page, label)?;
        if (view.x - x).abs() < f64::EPSILON && (view.y - y).abs() < f64::EPSILON {
            return Ok(None);
        }
        if coalesce && self.coalesce_open {
            let merge = matches!(
                self.undo_stack.last(),
                Some(ProofreadCommand::SetPosition { page: p, label: l, .. }) if *p == page && *l == label
            );
            if merge {
                proofread_com::set_position(&self.project, page, label, x, y)?;
                if let Some(ProofreadCommand::SetPosition { new_x, new_y, .. }) =
                    self.undo_stack.last_mut()
                {
                    *new_x = x;
                    *new_y = y;
                }
                self.revision += 1;
                return Ok(Some(DocumentEvent::LabelUpdated {
                    page_index: page,
                    label_index: label,
                    revision: self.revision,
                }));
            }
        }
        let command = ProofreadCommand::SetPosition {
            page,
            label,
            old_x: view.x,
            old_y: view.y,
            new_x: x,
            new_y: y,
        };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn set_category(
        &mut self,
        page: u32,
        label: u32,
        category: u32,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        self.check_category(category)?;
        let view = self.active_label(page, label)?;
        if view.category_index == category {
            return Ok(None);
        }
        let command = ProofreadCommand::SetCategory {
            page,
            label,
            old_category: view.category_index,
            new_category: category,
        };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn add_label(
        &mut self,
        page: u32,
        x: f64,
        y: f64,
        category: u32,
        text: String,
    ) -> Result<(u32, Option<DocumentEvent>), EngineError> {
        Self::check_coords(x, y)?;
        self.check_category(category)?;
        let index = proofread_com::add_proofread_label(&self.project, page, x, y, category, &text)?;
        let label_id = self.next_label_id;
        self.next_label_id += 1;
        if let Some(origins) = self.origins.get_mut(page as usize) {
            origins.insert(index as usize, None);
        }
        if let Some(ids) = self.label_ids.get_mut(page as usize) {
            ids.insert(index as usize, label_id);
        }
        let command = ProofreadCommand::AddLabel {
            page,
            index,
            label_id,
            x,
            y,
            category,
            text,
        };
        Ok((index, Some(self.commit(command))))
    }

    pub(crate) fn remove_label(
        &mut self,
        page: u32,
        label: u32,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        let view = self.active_label(page, label)?;
        let derived = self
            .origins
            .get(page as usize)
            .and_then(|origins| origins.get(label as usize))
            .copied()
            .flatten()
            .is_some();
        proofread_com::remove_proofread_label(&self.project, page, label)?;
        let command = if derived {
            ProofreadCommand::RemoveDerived { page, label }
        } else {
            let label_id = self
                .label_ids
                .get(page as usize)
                .and_then(|ids| ids.get(label as usize))
                .copied()
                .unwrap_or(0);
            self.remove_arrays(page, label);
            ProofreadCommand::RemoveAdded {
                page,
                index: label,
                label_id,
                saved: SavedLabel {
                    x: view.x,
                    y: view.y,
                    category_index: view.category_index,
                    text: view.text,
                    confirmed: view.confirmed,
                },
            }
        };
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn restore_label(
        &mut self,
        page: u32,
        label: u32,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        let derived = self
            .origins
            .get(page as usize)
            .and_then(|origins| origins.get(label as usize))
            .copied()
            .flatten()
            .is_some();
        if !derived {
            return Err(EngineError::InvalidArgument {
                message: "restore is only valid for derived proofread labels".into(),
            });
        }
        if !proofread_com::proofread_label(&self.project, page, label)?.deleted {
            return Ok(None);
        }
        proofread_com::restore_proofread_label(&self.project, page, label)?;
        let command = ProofreadCommand::RestoreDerived { page, label };
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn set_confirmed(
        &mut self,
        page: u32,
        label: u32,
        confirmed: bool,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        let view = proofread_com::proofread_label(&self.project, page, label)?;
        if view.deleted || view.confirmed == confirmed {
            return Ok(None);
        }
        let command = ProofreadCommand::SetConfirmed {
            page,
            label,
            old: view.confirmed,
            new: confirmed,
        };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn confirm_all(&mut self, page: u32) -> Result<Option<DocumentEvent>, EngineError> {
        let count = proofread_com::proofread_count(&self.project, page)?;
        let mut indices = Vec::new();
        for label in 0..count {
            let view = proofread_com::proofread_label(&self.project, page, label)?;
            if !view.deleted && !view.confirmed {
                indices.push(label);
            }
        }
        if indices.is_empty() {
            return Ok(None);
        }
        let command = ProofreadCommand::BatchConfirmed { page, indices };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn confirm_all_pages(&mut self) -> Result<Option<DocumentEvent>, EngineError> {
        let page_count = proofread_com::page_count(&self.project);
        let mut entries: Vec<(u32, Vec<u32>)> = Vec::new();
        for page in 0..page_count {
            let count = proofread_com::proofread_count(&self.project, page)?;
            let mut indices = Vec::new();
            for label in 0..count {
                let view = proofread_com::proofread_label(&self.project, page, label)?;
                if !view.deleted && !view.confirmed {
                    indices.push(label);
                }
            }
            if !indices.is_empty() {
                entries.push((page, indices));
            }
        }
        if entries.is_empty() {
            return Ok(None);
        }
        let command = ProofreadCommand::BatchConfirmedPages { entries };
        self.apply_command(&command)?;
        Ok(Some(self.commit(command)))
    }

    pub(crate) fn reorder_label(
        &mut self,
        page: u32,
        from: u32,
        to: u32,
    ) -> Result<Option<DocumentEvent>, EngineError> {
        if from == to {
            return Ok(None);
        }
        self.active_label(page, from)?;
        proofread_com::move_proofread_label(&self.project, page, from, to)?;
        self.move_arrays(page, from, to);
        let command = ProofreadCommand::MoveLabel { page, from, to };
        Ok(Some(self.commit(command)))
    }

    /// Batch-updates proofread text on multiple labels atomically as ONE single undoable command.
    /// Automatically skips soft-deleted labels so Replace All, Format Fix All, and
    /// Traditional/Simplified conversion work cleanly in v2 proofread projects.
    pub(crate) fn batch_set_translations(
        &mut self,
        updates: Vec<crate::model::TranslationUpdate>,
        description: String,
    ) -> Result<(u32, Option<DocumentEvent>), EngineError> {
        let mut seen = std::collections::HashSet::with_capacity(updates.len());
        let page_count = proofread_com::page_count(&self.project);
        let mut ops: Vec<ProofreadCommand> = Vec::with_capacity(updates.len());

        for upd in updates {
            if !seen.insert((upd.page_index, upd.label_index)) {
                return Err(EngineError::InvalidArgument {
                    message: format!(
                        "duplicate target ({}, {}) in batch translation update",
                        upd.page_index, upd.label_index
                    ),
                });
            }
            if upd.page_index >= page_count {
                return Err(EngineError::OutOfBounds {
                    message: format!(
                        "page index {} out of bounds (len {})",
                        upd.page_index, page_count
                    ),
                });
            }
            let label_count = proofread_com::proofread_count(&self.project, upd.page_index)?;
            if upd.label_index >= label_count {
                return Err(EngineError::OutOfBounds {
                    message: format!(
                        "label index {} out of bounds (len {})",
                        upd.label_index, label_count
                    ),
                });
            }
            let view =
                proofread_com::proofread_label(&self.project, upd.page_index, upd.label_index)?;
            if view.deleted {
                continue;
            }
            if view.text != upd.translation || view.confirmed {
                ops.push(ProofreadCommand::SetText {
                    page: upd.page_index,
                    label: upd.label_index,
                    old_text: view.text,
                    old_confirmed: view.confirmed,
                    new_text: upd.translation,
                });
            }
        }

        if ops.is_empty() {
            return Ok((0, None));
        }

        let applied_count = ops.len() as u32;
        let mut applied_ops: Vec<ProofreadCommand> = Vec::with_capacity(ops.len());
        for op in &ops {
            if let Err(err) = self.apply_command(op) {
                for applied in applied_ops.iter().rev() {
                    let _ = self.invert_command(applied);
                }
                return Err(err);
            }
            applied_ops.push(op.clone());
        }

        let desc = if description.trim().is_empty() {
            "Batch Edit Translations".to_string()
        } else {
            description
        };
        let batch = ProofreadCommand::BatchReconcile {
            description: desc,
            ops,
        };
        let event = self.commit(batch);
        Ok((applied_count, Some(event)))
    }

    pub(crate) fn reset_history_after_migration(&mut self) {
        self.undo_stack.clear();
        self.redo_stack.clear();
        self.saved_undo_depth = Some(0);
        self.coalesce_open = false;
        self.revision = 1;
    }

    /// Applies an accepted subset of external LP reconcile changes atomically as ONE single
    /// undoable command without writing to disk.
    ///
    /// Guarantees (R4):
    /// 1. Rejects stale reports when `expected_revision != self.revision`.
    /// 2. Pre-validates every change item before mutating any state.
    /// 3. Rolls back any partially executed sub-commands in reverse order if an error occurs mid-batch.
    pub(crate) fn apply_reconcile(
        &mut self,
        expected_revision: u64,
        changes: Vec<ReconcileChangeItem>,
    ) -> Result<(u32, Option<DocumentEvent>), EngineError> {
        if self.revision != expected_revision {
            return Err(EngineError::InvalidArgument {
                message: format!(
                    "reconcile report is stale (expected revision {expected_revision}, current {})",
                    self.revision
                ),
            });
        }
        if changes.is_empty() {
            return Ok((0, None));
        }

        let mut updates: Vec<ReconcileChangeItem> = Vec::new();
        let mut deletions: Vec<ReconcileChangeItem> = Vec::new();
        let mut additions: Vec<ReconcileChangeItem> = Vec::new();

        for item in changes {
            match item.kind {
                ReconcileChangeKind::Deleted => deletions.push(item),
                ReconcileChangeKind::Added => additions.push(item),
                ReconcileChangeKind::TextModified
                | ReconcileChangeKind::Moved
                | ReconcileChangeKind::CategoryChanged
                | ReconcileChangeKind::TextAndMoved
                | ReconcileChangeKind::Ambiguous => updates.push(item),
            }
        }

        // Delete in descending index order per page so physical removals of added labels
        // never invalidate earlier raw indices.
        deletions.sort_by(|a, b| {
            a.page_index
                .cmp(&b.page_index)
                .then_with(|| b.existing_label_index.cmp(&a.existing_label_index))
        });

        // --- Phase 1: Full pre-validation before any mutation ---
        let page_count = proofread_com::page_count(&self.project);
        let mut update_targets = std::collections::HashSet::new();
        for item in &updates {
            if item.page_index >= page_count {
                return Err(EngineError::OutOfBounds {
                    message: format!("reconcile page index {} out of bounds", item.page_index),
                });
            }
            let Some(label_idx) = item.existing_label_index else {
                return Err(EngineError::InvalidArgument {
                    message: "reconcile update is missing existing_label_index".into(),
                });
            };
            if !update_targets.insert((item.page_index, label_idx)) {
                return Err(EngineError::InvalidArgument {
                    message: format!(
                        "duplicate reconcile update for page {} label {}",
                        item.page_index, label_idx
                    ),
                });
            }
            let _ = self.active_label(item.page_index, label_idx)?;
            if let (Some(nx), Some(ny)) = (item.external_x, item.external_y) {
                if !nx.is_finite() || !ny.is_finite() {
                    return Err(EngineError::InvalidArgument {
                        message: "reconcile coordinates must be finite".into(),
                    });
                }
            }
            if let Some(new_cat) = item.external_category_index {
                self.check_category(new_cat)?;
            }
        }

        let mut seen_delete_targets = std::collections::HashSet::new();
        for item in &deletions {
            if item.page_index >= page_count {
                return Err(EngineError::OutOfBounds {
                    message: format!("reconcile page index {} out of bounds", item.page_index),
                });
            }
            let Some(label_idx) = item.existing_label_index else {
                return Err(EngineError::InvalidArgument {
                    message: "reconcile deletion is missing existing_label_index".into(),
                });
            };
            if update_targets.contains(&(item.page_index, label_idx)) {
                return Err(EngineError::InvalidArgument {
                    message: format!(
                        "conflicting reconcile update and delete for page {} label {}",
                        item.page_index, label_idx
                    ),
                });
            }
            if seen_delete_targets.insert((item.page_index, label_idx)) {
                let _ = self.active_label(item.page_index, label_idx)?;
            }
        }

        for item in &additions {
            if item.page_index >= page_count {
                return Err(EngineError::OutOfBounds {
                    message: format!("reconcile page index {} out of bounds", item.page_index),
                });
            }
            let x = item.external_x.unwrap_or(0.5);
            let y = item.external_y.unwrap_or(0.5);
            if !x.is_finite() || !y.is_finite() {
                return Err(EngineError::InvalidArgument {
                    message: "reconcile coordinates must be finite".into(),
                });
            }
            let category = item.external_category_index.unwrap_or(0);
            self.check_category(category)?;
        }

        // --- Phase 2: Transactional execution with reverse rollback on any failure ---
        let mut ops: Vec<ProofreadCommand> = Vec::new();
        let mut applied_items = 0u32;
        let saved_next_label_id = self.next_label_id;

        let exec_result: Result<(), EngineError> = (|| {
            // 1. In-place edits (text / position / category)
            for item in updates {
                let Some(label_idx) = item.existing_label_index else {
                    continue;
                };
                let view = self.active_label(item.page_index, label_idx)?;
                let mut item_changed = false;

                if let (Some(nx), Some(ny)) = (item.external_x, item.external_y) {
                    let x = nx.clamp(0.0, 1.0);
                    let y = ny.clamp(0.0, 1.0);
                    let q_old_x = (view.x * 10_000.0).round() as i64;
                    let q_old_y = (view.y * 10_000.0).round() as i64;
                    let q_new_x = (x * 10_000.0).round() as i64;
                    let q_new_y = (y * 10_000.0).round() as i64;
                    if q_old_x != q_new_x || q_old_y != q_new_y {
                        let cmd = ProofreadCommand::SetPosition {
                            page: item.page_index,
                            label: label_idx,
                            old_x: view.x,
                            old_y: view.y,
                            new_x: x,
                            new_y: y,
                        };
                        self.apply_command(&cmd)?;
                        ops.push(cmd);
                        item_changed = true;
                    }
                }

                if let Some(new_cat) = item.external_category_index {
                    self.check_category(new_cat)?;
                    if view.category_index != new_cat {
                        let cmd = ProofreadCommand::SetCategory {
                            page: item.page_index,
                            label: label_idx,
                            old_category: view.category_index,
                            new_category: new_cat,
                        };
                        self.apply_command(&cmd)?;
                        ops.push(cmd);
                        item_changed = true;
                    }
                }

                if let Some(new_text) = item.external_text {
                    if view.text != new_text {
                        let cmd = ProofreadCommand::SetText {
                            page: item.page_index,
                            label: label_idx,
                            old_text: view.text,
                            old_confirmed: view.confirmed,
                            new_text,
                        };
                        self.apply_command(&cmd)?;
                        ops.push(cmd);
                        item_changed = true;
                    }
                }

                if item_changed {
                    applied_items += 1;
                }
            }

            // 2. Deletions (descending raw index per page)
            let mut seen_deletes = std::collections::HashSet::new();
            for item in deletions {
                let Some(label_idx) = item.existing_label_index else {
                    continue;
                };
                if !seen_deletes.insert((item.page_index, label_idx)) {
                    continue;
                }
                let view = self.active_label(item.page_index, label_idx)?;
                let derived = self
                    .origins
                    .get(item.page_index as usize)
                    .and_then(|origins| origins.get(label_idx as usize))
                    .copied()
                    .flatten()
                    .is_some();
                let cmd = if derived {
                    ProofreadCommand::RemoveDerived {
                        page: item.page_index,
                        label: label_idx,
                    }
                } else {
                    let label_id = self
                        .label_ids
                        .get(item.page_index as usize)
                        .and_then(|ids| ids.get(label_idx as usize))
                        .copied()
                        .unwrap_or(0);
                    ProofreadCommand::RemoveAdded {
                        page: item.page_index,
                        index: label_idx,
                        label_id,
                        saved: SavedLabel {
                            x: view.x,
                            y: view.y,
                            category_index: view.category_index,
                            text: view.text,
                            confirmed: view.confirmed,
                        },
                    }
                };
                self.apply_command(&cmd)?;
                ops.push(cmd);
                applied_items += 1;
            }

            // 3. Additions (appended to proofread layer with origin = None)
            for item in additions {
                let x = item.external_x.unwrap_or(0.5).clamp(0.0, 1.0);
                let y = item.external_y.unwrap_or(0.5).clamp(0.0, 1.0);
                let category = item.external_category_index.unwrap_or(0);
                self.check_category(category)?;
                let text = item.external_text.unwrap_or_default();
                let index = proofread_com::proofread_count(&self.project, item.page_index)?;
                let label_id = self.next_label_id;
                self.next_label_id += 1;
                let cmd = ProofreadCommand::AddLabel {
                    page: item.page_index,
                    index,
                    label_id,
                    x,
                    y,
                    category,
                    text,
                };
                self.apply_command(&cmd)?;
                ops.push(cmd);
                applied_items += 1;
            }
            Ok(())
        })();

        if let Err(err) = exec_result {
            for op in ops.iter().rev() {
                let _ = self.invert_command(op);
            }
            self.next_label_id = saved_next_label_id;
            return Err(err);
        }

        if ops.is_empty() {
            return Ok((0, None));
        }

        let batch = ProofreadCommand::BatchReconcile {
            description: "同步外部改动".to_string(),
            ops,
        };
        let event = self.commit(batch);
        self.coalesce_open = false;
        Ok((applied_items, Some(event)))
    }

    pub(crate) fn undo(&mut self) -> Result<DocumentEvent, EngineError> {
        let command = self
            .undo_stack
            .last()
            .cloned()
            .ok_or(EngineError::NothingToUndo)?;
        self.invert_command(&command)?;
        self.coalesce_open = false;
        self.undo_stack.pop();
        self.redo_stack.push(command.clone());
        Ok(self.bump(&command))
    }

    pub(crate) fn redo(&mut self) -> Result<DocumentEvent, EngineError> {
        let command = self
            .redo_stack
            .last()
            .cloned()
            .ok_or(EngineError::NothingToRedo)?;
        self.apply_command(&command)?;
        self.coalesce_open = false;
        self.redo_stack.pop();
        self.undo_stack.push(command.clone());
        Ok(self.bump(&command))
    }
}

pub(crate) fn validate_project(project: &ProjectHandle) -> Result<(), EngineError> {
    if !proofread_com::is_proofread_mode(project) {
        return Err(EngineError::InvalidFormat {
            message: "proofread project must have proofread_mode = true".into(),
        });
    }
    let categories = proofread_com::category_count(project);
    let pages = proofread_com::page_count(project);
    for page in 0..pages {
        for label in 0..proofread_com::translation_count(project, page)? {
            let view = proofread_com::translation_label(project, page, label)?;
            if view.category_index >= categories {
                return Err(EngineError::InvalidFormat {
                    message: format!(
                        "translation label {label} on page {page} references category {} of {categories}",
                        view.category_index
                    ),
                });
            }
        }
        for label in 0..proofread_com::proofread_count(project, page)? {
            let view = proofread_com::proofread_label(project, page, label)?;
            if view.category_index >= categories {
                return Err(EngineError::InvalidFormat {
                    message: format!(
                        "proofread label {label} on page {page} references category {} of {categories}",
                        view.category_index
                    ),
                });
            }
        }
    }
    Ok(())
}
