use labelplus_sdk::model::{LabelData, PageData, ProjectData};

/// Default category hex palette matching LabelPlus / LabelPlusFX.
pub const DEFAULT_COLOR_HEX_LIST: [&str; 9] = [
    "FF0000", "0000FF", "008000", "1E90FF", "FFD700", "FF00FF", "A0522D", "FF4500", "9400D3",
];

pub fn default_color_for_index(index: usize) -> String {
    DEFAULT_COLOR_HEX_LIST[index % DEFAULT_COLOR_HEX_LIST.len()].to_string()
}

/// Validates and normalizes a 6-digit RGB hex string (accepts optional leading `#`).
pub fn normalize_color_hex(raw: &str) -> Option<String> {
    let trimmed = raw.trim().strip_prefix('#').unwrap_or(raw.trim());
    if trimmed.len() == 6 && trimmed.bytes().all(|b| b.is_ascii_hexdigit()) {
        Some(trimmed.to_ascii_uppercase())
    } else {
        None
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DocumentFormat {
    LpText,
    SdkJson,
    MeoJson,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategorySnapshot {
    pub index: u32,
    pub name: String,
    pub color_hex: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LabelSnapshot {
    pub index: u32,
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub translation: String,
    pub proofread_text: String,
    pub proofread_confirmed: bool,
    pub effective_text: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct PageSnapshot {
    pub index: u32,
    pub name: String,
    pub labels: Vec<LabelSnapshot>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ProjectSnapshot {
    pub lp_version_major: u32,
    pub lp_version_minor: u32,
    pub comment: String,
    pub categories: Vec<CategorySnapshot>,
    pub pages: Vec<PageSnapshot>,
    pub source_format: DocumentFormat,
    pub is_dirty: bool,
    pub can_undo: bool,
    pub can_redo: bool,
    pub undo_description: Option<String>,
    pub redo_description: Option<String>,
    pub revision: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DocumentEvent {
    ProjectReloaded {
        revision: u64,
    },
    CommentChanged {
        revision: u64,
    },
    CategoriesChanged {
        revision: u64,
    },
    PagesChanged {
        revision: u64,
    },
    PageLabelsChanged {
        page_index: u32,
        revision: u64,
    },
    LabelUpdated {
        page_index: u32,
        label_index: u32,
        revision: u64,
    },
    SavedStateChanged {
        is_dirty: bool,
        revision: u64,
    },
}

#[uniffi::export(callback_interface)]
pub trait SessionEventListener: Send + Sync {
    fn on_event(&self, event: DocumentEvent);
}

pub(crate) fn label_to_snapshot(index: u32, label: &LabelData) -> LabelSnapshot {
    LabelSnapshot {
        index,
        x: label.x,
        y: label.y,
        category_index: label.category_index,
        translation: label.translation.clone(),
        proofread_text: label.proofread_text.clone(),
        proofread_confirmed: label.proofread_confirmed,
        effective_text: label.effective_text().to_string(),
    }
}

pub(crate) fn page_to_snapshot(index: u32, page: &PageData) -> PageSnapshot {
    let labels = page
        .labels
        .iter()
        .enumerate()
        .map(|(i, lock)| {
            let guard = lock.read().unwrap_or_else(|e| e.into_inner());
            label_to_snapshot(i as u32, &guard)
        })
        .collect();
    PageSnapshot {
        index,
        name: page.name.clone(),
        labels,
    }
}

pub(crate) fn build_categories_snapshot(
    project: &ProjectData,
    colors: &[String],
) -> Vec<CategorySnapshot> {
    project
        .categories
        .iter()
        .enumerate()
        .map(|(i, name)| CategorySnapshot {
            index: i as u32,
            name: name.clone(),
            color_hex: colors
                .get(i)
                .cloned()
                .unwrap_or_else(|| default_color_for_index(i)),
        })
        .collect()
}
