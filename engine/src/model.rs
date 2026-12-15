use labelplus_sdk::model::{LabelData, PageData, ProjectData};
use std::sync::Arc;

/// Default category hex palette matching LabelPlus / LabelPlusFX.
pub const DEFAULT_COLOR_HEX_LIST: [&str; 9] = [
    "FF0000", "0000FF", "008000", "1E90FF", "FFD700", "FF00FF", "A0522D", "FF4500", "9400D3",
];

pub fn default_color_for_index(index: usize) -> String {
    DEFAULT_COLOR_HEX_LIST[index % DEFAULT_COLOR_HEX_LIST.len()].to_string()
}

/// Validates and normalizes a 6-digit RGB or 8-digit RGBA hex string (accepts optional leading `#`).
/// Compatible with legacy LabelPlusFX `CColor.isColorHex()` (`RRGGBB` or `RRGGBBAA`).
pub fn normalize_color_hex(raw: &str) -> Option<String> {
    let trimmed = raw.trim().strip_prefix('#').unwrap_or(raw.trim());
    if (trimmed.len() == 6 || trimmed.len() == 8)
        && trimmed.bytes().all(|b| b.is_ascii_hexdigit())
    {
        Some(trimmed.to_ascii_uppercase())
    } else {
        None
    }
}

/// Validates and trims a category name following legacy LabelPlusFX `TransGroup` rules:
/// must be non-empty and must not contain whitespace or `|`.
pub fn normalize_and_validate_category_name(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("category name cannot be empty".into());
    }
    if trimmed.chars().any(|c| c == '|' || c.is_whitespace()) {
        return Err(format!(
            "category name '{trimmed}' cannot contain whitespace or '|'"
        ));
    }
    Ok(trimmed.to_string())
}

/// Validates and trims a page name so LP text export (`>>>>>>>>[name]<<<<<<<<`) stays lossless:
/// rejects empty names, `\r`/`\n` newlines, and the LP page-header delimiter `]<<<<<<<<`.
pub fn normalize_and_validate_page_name(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err("page name cannot be empty".into());
    }
    if trimmed.contains('\r') || trimmed.contains('\n') {
        return Err("page name cannot contain line breaks".into());
    }
    if trimmed.contains("]<<<<<<<<") || trimmed.contains(">>>>>>>>[") {
        return Err("page name cannot contain LP page header delimiters".into());
    }
    Ok(trimmed.to_string())
}

/// Validates project comments so they cannot inject a forged LP page header line (`>>>>>>>>[...]<<<<<<<<`)
/// that would corrupt LP `.txt` re-parsing.
pub fn validate_comment_for_lp(comment: &str) -> Result<(), String> {
    for line in comment.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with(">>>>>>>>[") && trimmed.ends_with("]<<<<<<<<") {
            return Err("comment cannot contain an LP page header line '>>>>>>>>[...]<<<<<<<<'".into());
        }
    }
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DocumentFormat {
    LpText,
    MeoJson,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SessionKind {
    Translation,
    Proofread,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategoryPreset {
    pub name: String,
    pub color_hex: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TranslationUpdate {
    pub page_index: u32,
    pub label_index: u32,
    pub translation: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ProofreadConfirmedTarget {
    pub page_name: String,
    pub active_label_index: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PageRenameEntry {
    pub page_index: u32,
    pub new_name: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct RestoreLabelInput {
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub translation: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CategorySnapshot {
    pub index: u32,
    pub name: String,
    pub color_hex: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum LabelLayer {
    Translation,
    Proofread,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LabelSnapshot {
    pub index: u32,
    pub runtime_id: u64,
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub translation: String,
    pub proofread_text: String,
    pub proofread_confirmed: bool,
    pub effective_text: String,
    pub layer: LabelLayer,
    pub origin_index: Option<u32>,
    pub origin_x: Option<f64>,
    pub origin_y: Option<f64>,
    pub origin_category_index: Option<u32>,
    pub origin_text: Option<String>,
    pub is_deleted: bool,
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

pub(crate) struct ListenerEntry {
    pub(crate) token: u64,
    pub(crate) listener: Arc<dyn SessionEventListener>,
}

pub(crate) fn label_to_snapshot(index: u32, runtime_id: u64, label: &LabelData) -> LabelSnapshot {
    LabelSnapshot {
        index,
        runtime_id,
        x: label.x,
        y: label.y,
        category_index: label.category_index,
        translation: label.translation.clone(),
        proofread_text: label.proofread_text.clone(),
        proofread_confirmed: label.proofread_confirmed,
        effective_text: label.effective_text().to_string(),
        layer: LabelLayer::Translation,
        origin_index: None,
        origin_x: None,
        origin_y: None,
        origin_category_index: None,
        origin_text: None,
        is_deleted: false,
    }
}

pub(crate) fn page_to_snapshot(index: u32, page: &PageData, label_ids: &[u64]) -> PageSnapshot {
    let labels = page
        .labels
        .iter()
        .enumerate()
        .map(|(i, lock)| {
            let guard = lock.read().unwrap_or_else(|e| e.into_inner());
            let runtime_id = label_ids.get(i).copied().unwrap_or(0);
            label_to_snapshot(i as u32, runtime_id, &guard)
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
