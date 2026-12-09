use std::path::PathBuf;
use std::sync::Arc;

use labelplus_sdk::model::DEFAULT_LP_VERSION;

use crate::error::EngineError;
use crate::format::LoadedProofreadProject;
use crate::model::{
    CategorySnapshot, DocumentFormat, LabelLayer, LabelSnapshot, ListenerEntry, PageSnapshot,
    ProjectSnapshot, SessionEventListener, default_color_for_index,
};
use crate::proofread_com::{self, ProjectHandle};

pub(crate) struct ProofreadState {
    pub project: ProjectHandle,
    pub category_colors: Vec<String>,
    pub project_path: Option<PathBuf>,
    pub lp_path: Option<PathBuf>,
    pub origins: Vec<Vec<Option<u32>>>,
    pub listeners: Vec<ListenerEntry>,
    pub next_listener_token: u64,
    pub revision: u64,
    pub dirty: bool,
}

impl ProofreadState {
    pub(crate) fn from_loaded(loaded: LoadedProofreadProject) -> Self {
        Self {
            project: loaded.project,
            category_colors: loaded.category_colors,
            project_path: loaded.project_path,
            lp_path: loaded.lp_path,
            origins: loaded.origins,
            listeners: Vec::new(),
            next_listener_token: 1,
            revision: 1,
            dirty: false,
        }
    }

    pub(crate) fn is_dirty(&self) -> bool {
        self.dirty
    }

    pub(crate) fn can_undo(&self) -> bool {
        false
    }

    pub(crate) fn can_redo(&self) -> bool {
        false
    }

    pub(crate) fn mark_saved(&mut self) {
        self.dirty = false;
        self.revision += 1;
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

    pub(crate) fn snapshot(&self) -> ProjectSnapshot {
        let page_count = proofread_com::page_count(&self.project);
        let mut pages = Vec::with_capacity(page_count as usize);
        for page_index in 0..page_count {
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
                    runtime_id: label_index as u64 + 1,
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
            pages.push(PageSnapshot {
                index: page_index,
                name,
                labels,
            });
        }

        let categories = (0..proofread_com::category_count(&self.project))
            .map(|index| CategorySnapshot {
                index,
                name: proofread_com::category_name(&self.project, index).unwrap_or_default(),
                color_hex: self
                    .category_colors
                    .get(index as usize)
                    .cloned()
                    .unwrap_or_else(|| default_color_for_index(index as usize)),
            })
            .collect();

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
            undo_description: None,
            redo_description: None,
            revision: self.revision,
        }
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
