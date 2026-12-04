use std::sync::{Arc, RwLock};

use labelplus_sdk::model::{LabelData, PageData, ProjectData};

use crate::error::EngineError;
use crate::model::DocumentEvent;

pub(crate) struct EngineState {
    pub project: ProjectData,
    pub category_colors: Vec<String>,
}

impl EngineState {
    pub(crate) fn validate_page_index(&self, page_index: u32) -> Result<usize, EngineError> {
        let idx = page_index as usize;
        if idx >= self.project.pages.len() {
            return Err(EngineError::OutOfBounds {
                message: format!(
                    "page index {page_index} out of bounds (len {})",
                    self.project.pages.len()
                ),
            });
        }
        Ok(idx)
    }

    pub(crate) fn validate_category_index(&self, category_index: u32) -> Result<usize, EngineError> {
        let idx = category_index as usize;
        if idx >= self.project.categories.len() {
            return Err(EngineError::OutOfBounds {
                message: format!(
                    "category index {category_index} out of bounds (len {})",
                    self.project.categories.len()
                ),
            });
        }
        Ok(idx)
    }

    pub(crate) fn is_category_in_use(&self, category_index: u32) -> bool {
        for page_lock in &self.project.pages {
            let page = page_lock.read().unwrap_or_else(|e| e.into_inner());
            for label_lock in &page.labels {
                let label = label_lock.read().unwrap_or_else(|e| e.into_inner());
                if label.category_index == category_index {
                    return true;
                }
            }
        }
        false
    }

    pub(crate) fn shift_label_categories(&self, from_index: u32, delta: i32) {
        for page_lock in &self.project.pages {
            let page = page_lock.read().unwrap_or_else(|e| e.into_inner());
            for label_lock in &page.labels {
                let mut label = label_lock.write().unwrap_or_else(|e| e.into_inner());
                if delta < 0 && label.category_index > from_index {
                    label.category_index -= (-delta) as u32;
                } else if delta > 0 && label.category_index >= from_index {
                    label.category_index += delta as u32;
                }
            }
        }
    }
}

#[derive(Clone, Debug)]
pub(crate) enum Command {
    SetComment {
        old_comment: String,
        new_comment: String,
    },
    AddCategory {
        index: usize,
        name: String,
        color_hex: String,
    },
    UpdateCategory {
        index: usize,
        old_name: String,
        new_name: String,
        old_color: String,
        new_color: String,
    },
    RemoveCategory {
        index: usize,
        name: String,
        color_hex: String,
    },
    AddPage {
        index: usize,
        name: String,
    },
    RenamePage {
        index: usize,
        old_name: String,
        new_name: String,
    },
    RemovePage {
        index: usize,
        name: String,
        labels: Vec<LabelData>,
    },
    MovePage {
        from_index: usize,
        to_index: usize,
    },
    AddLabel {
        page_index: u32,
        insert_index: usize,
        label: LabelData,
    },
    RemoveLabel {
        page_index: u32,
        label_index: usize,
        label: LabelData,
    },
    MoveLabelPosition {
        page_index: u32,
        label_index: u32,
        old_x: f64,
        old_y: f64,
        new_x: f64,
        new_y: f64,
    },
    SetLabelTranslation {
        page_index: u32,
        label_index: u32,
        old_text: String,
        new_text: String,
    },
    SetLabelProofread {
        page_index: u32,
        label_index: u32,
        old_text: String,
        new_text: String,
        old_confirmed: bool,
        new_confirmed: bool,
    },
    SetLabelCategory {
        page_index: u32,
        label_index: u32,
        old_category: u32,
        new_category: u32,
    },
    ReorderLabel {
        page_index: u32,
        from_index: usize,
        to_index: usize,
    },
}

impl Command {
    pub(crate) fn description(&self) -> String {
        match self {
            Command::SetComment { .. } => "Edit Comment".into(),
            Command::AddCategory { name, .. } => format!("Add Category '{name}'"),
            Command::UpdateCategory { new_name, .. } => format!("Update Category '{new_name}'"),
            Command::RemoveCategory { name, .. } => format!("Remove Category '{name}'"),
            Command::AddPage { name, .. } => format!("Add Page '{name}'"),
            Command::RenamePage { new_name, .. } => format!("Rename Page '{new_name}'"),
            Command::RemovePage { name, .. } => format!("Remove Page '{name}'"),
            Command::MovePage { .. } => "Move Page".into(),
            Command::AddLabel { .. } => "Add Label".into(),
            Command::RemoveLabel { .. } => "Remove Label".into(),
            Command::MoveLabelPosition { .. } => "Move Label".into(),
            Command::SetLabelTranslation { .. } => "Edit Translation".into(),
            Command::SetLabelProofread { .. } => "Edit Proofread".into(),
            Command::SetLabelCategory { .. } => "Change Label Category".into(),
            Command::ReorderLabel { .. } => "Reorder Label".into(),
        }
    }

    /// Merges rapid consecutive edits on the same target (e.g. dragging a label)
    /// into a single undo entry when `coalesce` is requested by the caller.
    pub(crate) fn try_coalesce(&mut self, incoming: &Command) -> bool {
        match (self, incoming) {
            (
                Command::MoveLabelPosition {
                    page_index: p1,
                    label_index: l1,
                    new_x,
                    new_y,
                    ..
                },
                Command::MoveLabelPosition {
                    page_index: p2,
                    label_index: l2,
                    new_x: in_x,
                    new_y: in_y,
                    ..
                },
            ) if p1 == p2 && l1 == l2 => {
                *new_x = *in_x;
                *new_y = *in_y;
                true
            }
            (
                Command::SetLabelTranslation {
                    page_index: p1,
                    label_index: l1,
                    new_text,
                    ..
                },
                Command::SetLabelTranslation {
                    page_index: p2,
                    label_index: l2,
                    new_text: in_text,
                    ..
                },
            ) if p1 == p2 && l1 == l2 => {
                *new_text = in_text.clone();
                true
            }
            _ => false,
        }
    }

    pub(crate) fn apply(
        &self,
        state: &mut EngineState,
        revision: u64,
    ) -> Result<DocumentEvent, EngineError> {
        match self {
            Command::SetComment { new_comment, .. } => {
                state.project.comment = new_comment.clone();
                Ok(DocumentEvent::CommentChanged { revision })
            }
            Command::AddCategory {
                index,
                name,
                color_hex,
            } => {
                state.project.categories.insert(*index, name.clone());
                state.category_colors.insert(*index, color_hex.clone());
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::UpdateCategory {
                index,
                new_name,
                new_color,
                ..
            } => {
                state.project.categories[*index] = new_name.clone();
                state.category_colors[*index] = new_color.clone();
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::RemoveCategory { index, .. } => {
                state.project.categories.remove(*index);
                state.category_colors.remove(*index);
                state.shift_label_categories(*index as u32, -1);
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::AddPage { index, name } => {
                let page = Arc::new(RwLock::new(PageData::new(name.clone())));
                state.project.pages.insert(*index, page);
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::RenamePage {
                index, new_name, ..
            } => {
                let mut page = state.project.pages[*index]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.name = new_name.clone();
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::RemovePage { index, .. } => {
                state.project.pages.remove(*index);
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::MovePage {
                from_index,
                to_index,
            } => {
                let item = state.project.pages.remove(*from_index);
                state.project.pages.insert(*to_index, item);
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::AddLabel {
                page_index,
                insert_index,
                label,
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.labels
                    .insert(*insert_index, Arc::new(RwLock::new(label.clone())));
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
            Command::RemoveLabel {
                page_index,
                label_index,
                ..
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.labels.remove(*label_index);
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
            Command::MoveLabelPosition {
                page_index,
                label_index,
                new_x,
                new_y,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.x = *new_x;
                label.y = *new_y;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelTranslation {
                page_index,
                label_index,
                new_text,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.translation = new_text.clone();
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelProofread {
                page_index,
                label_index,
                new_text,
                new_confirmed,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.proofread_text = new_text.clone();
                label.proofread_confirmed = *new_confirmed;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelCategory {
                page_index,
                label_index,
                new_category,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.category_index = *new_category;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::ReorderLabel {
                page_index,
                from_index,
                to_index,
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                let item = page.labels.remove(*from_index);
                page.labels.insert(*to_index, item);
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
        }
    }

    pub(crate) fn revert(
        &self,
        state: &mut EngineState,
        revision: u64,
    ) -> Result<DocumentEvent, EngineError> {
        match self {
            Command::SetComment { old_comment, .. } => {
                state.project.comment = old_comment.clone();
                Ok(DocumentEvent::CommentChanged { revision })
            }
            Command::AddCategory { index, .. } => {
                state.project.categories.remove(*index);
                state.category_colors.remove(*index);
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::UpdateCategory {
                index,
                old_name,
                old_color,
                ..
            } => {
                state.project.categories[*index] = old_name.clone();
                state.category_colors[*index] = old_color.clone();
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::RemoveCategory {
                index,
                name,
                color_hex,
            } => {
                state.shift_label_categories(*index as u32, 1);
                state.project.categories.insert(*index, name.clone());
                state.category_colors.insert(*index, color_hex.clone());
                Ok(DocumentEvent::CategoriesChanged { revision })
            }
            Command::AddPage { index, .. } => {
                state.project.pages.remove(*index);
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::RenamePage {
                index, old_name, ..
            } => {
                let mut page = state.project.pages[*index]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.name = old_name.clone();
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::RemovePage {
                index,
                name,
                labels,
            } => {
                let mut page = PageData::new(name.clone());
                for label in labels {
                    page.labels.push(Arc::new(RwLock::new(label.clone())));
                }
                state
                    .project
                    .pages
                    .insert(*index, Arc::new(RwLock::new(page)));
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::MovePage {
                from_index,
                to_index,
            } => {
                let item = state.project.pages.remove(*to_index);
                state.project.pages.insert(*from_index, item);
                Ok(DocumentEvent::PagesChanged { revision })
            }
            Command::AddLabel {
                page_index,
                insert_index,
                ..
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.labels.remove(*insert_index);
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
            Command::RemoveLabel {
                page_index,
                label_index,
                label,
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                page.labels
                    .insert(*label_index, Arc::new(RwLock::new(label.clone())));
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
            Command::MoveLabelPosition {
                page_index,
                label_index,
                old_x,
                old_y,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.x = *old_x;
                label.y = *old_y;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelTranslation {
                page_index,
                label_index,
                old_text,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.translation = old_text.clone();
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelProofread {
                page_index,
                label_index,
                old_text,
                old_confirmed,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.proofread_text = old_text.clone();
                label.proofread_confirmed = *old_confirmed;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::SetLabelCategory {
                page_index,
                label_index,
                old_category,
                ..
            } => {
                let page = state.project.pages[*page_index as usize]
                    .read()
                    .unwrap_or_else(|e| e.into_inner());
                let mut label = page.labels[*label_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                label.category_index = *old_category;
                Ok(DocumentEvent::LabelUpdated {
                    page_index: *page_index,
                    label_index: *label_index,
                    revision,
                })
            }
            Command::ReorderLabel {
                page_index,
                from_index,
                to_index,
            } => {
                let mut page = state.project.pages[*page_index as usize]
                    .write()
                    .unwrap_or_else(|e| e.into_inner());
                let item = page.labels.remove(*to_index);
                page.labels.insert(*from_index, item);
                Ok(DocumentEvent::PageLabelsChanged {
                    page_index: *page_index,
                    revision,
                })
            }
        }
    }
}
