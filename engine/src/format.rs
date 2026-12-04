use std::collections::BTreeMap;
use std::fs;
use std::path::Path;
use std::sync::{Arc, RwLock};

use labelplus_sdk::format::{json as sdk_json, lp_text};
use labelplus_sdk::model::{DEFAULT_LP_VERSION, LabelData, PageData, ProjectData};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::EngineError;
use crate::model::{DocumentFormat, default_color_for_index, normalize_color_hex};

pub(crate) struct LoadedProject {
    pub project: ProjectData,
    pub category_colors: Vec<String>,
    pub source_format: DocumentFormat,
}

#[derive(Serialize, Deserialize)]
struct MeoGroup {
    name: String,
    #[serde(default)]
    color: String,
}

#[derive(Serialize, Deserialize)]
struct MeoLabel {
    index: i32,
    #[serde(rename = "groupId")]
    group_id: u32,
    x: f64,
    y: f64,
    #[serde(default)]
    text: String,
}

#[derive(Serialize, Deserialize)]
struct MeoFile {
    #[serde(default = "default_meo_version")]
    version: Vec<u32>,
    #[serde(default)]
    comment: String,
    #[serde(rename = "groupList")]
    group_list: Vec<MeoGroup>,
    #[serde(rename = "transMap")]
    trans_map: BTreeMap<String, Vec<MeoLabel>>,
}

fn default_meo_version() -> Vec<u32> {
    vec![DEFAULT_LP_VERSION.0, DEFAULT_LP_VERSION.1]
}

fn default_colors_for_count(count: usize) -> Vec<String> {
    (0..count).map(default_color_for_index).collect()
}

pub(crate) fn load_lp_text(input: &str) -> Result<LoadedProject, EngineError> {
    let project = lp_text::parse_lp_text(input)?;
    let category_colors = default_colors_for_count(project.categories.len());
    Ok(LoadedProject {
        project,
        category_colors,
        source_format: DocumentFormat::LpText,
    })
}

/// Strict SDK JSON loader: rejects arbitrary JSON objects (such as Meo JSON)
/// that lack `schema_version` or expected SDK keys, preventing silent empty-project loads.
pub(crate) fn load_sdk_json(input: &str) -> Result<LoadedProject, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let value: Value = serde_json::from_str(stripped).map_err(|e| EngineError::InvalidFormat {
        message: format!("invalid JSON: {e}"),
    })?;
    let obj = value.as_object().ok_or_else(|| EngineError::InvalidFormat {
        message: "SDK JSON root must be an object".into(),
    })?;
    if !obj.contains_key("schema_version") {
        return Err(EngineError::InvalidFormat {
            message: "missing required 'schema_version' field for SDK JSON".into(),
        });
    }
    if !obj.contains_key("pages") && !obj.contains_key("categories") {
        return Err(EngineError::InvalidFormat {
            message: "SDK JSON must contain 'pages' or 'categories'".into(),
        });
    }

    let project = sdk_json::from_json_str(stripped)?;
    let mut category_colors = default_colors_for_count(project.categories.len());

    // Optional forward-compatible color array if present in extended JSON.
    if let Some(arr) = obj.get("category_colors").and_then(Value::as_array) {
        for (idx, item) in arr.iter().enumerate() {
            if idx < category_colors.len()
                && let Some(hex) = item.as_str().and_then(normalize_color_hex)
            {
                category_colors[idx] = hex;
            }
        }
    }

    Ok(LoadedProject {
        project,
        category_colors,
        source_format: DocumentFormat::SdkJson,
    })
}

/// Loader for legacy LabelPlusFX Meo JSON (`version`, `comment`, `groupList`, `transMap`).
pub(crate) fn load_meo_json(input: &str) -> Result<LoadedProject, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let value: Value = serde_json::from_str(stripped).map_err(|e| EngineError::InvalidFormat {
        message: format!("invalid JSON: {e}"),
    })?;
    let obj = value.as_object().ok_or_else(|| EngineError::InvalidFormat {
        message: "Meo JSON root must be an object".into(),
    })?;
    if !obj.contains_key("groupList") || !obj.contains_key("transMap") {
        return Err(EngineError::InvalidFormat {
            message: "Meo JSON requires 'groupList' and 'transMap' fields".into(),
        });
    }

    let meo: MeoFile = serde_json::from_value(value).map_err(|e| EngineError::InvalidFormat {
        message: format!("invalid Meo JSON structure: {e}"),
    })?;

    let lp_version = match meo.version.as_slice() {
        [major, minor, ..] => (*major, *minor),
        _ => DEFAULT_LP_VERSION,
    };

    let mut categories = Vec::with_capacity(meo.group_list.len());
    let mut category_colors = Vec::with_capacity(meo.group_list.len());
    for (idx, group) in meo.group_list.into_iter().enumerate() {
        let name = ProjectData::normalize_category_name(&group.name);
        if name.is_empty() {
            return Err(EngineError::InvalidFormat {
                message: format!("Meo JSON group at index {idx} has empty name"),
            });
        }
        let color =
            normalize_color_hex(&group.color).unwrap_or_else(|| default_color_for_index(idx));
        categories.push(name);
        category_colors.push(color);
    }

    if categories.is_empty() {
        let default_project = ProjectData::new();
        category_colors = default_colors_for_count(default_project.categories.len());
        categories = default_project.categories;
    }

    let mut pages = Vec::with_capacity(meo.trans_map.len());
    for (page_name, mut raw_labels) in meo.trans_map {
        raw_labels.sort_by_key(|l| l.index);
        let mut page = PageData::new(page_name);
        for ml in raw_labels {
            if !ml.x.is_finite() || !ml.y.is_finite() {
                return Err(EngineError::InvalidFormat {
                    message: "Meo label contains non-finite coordinates".into(),
                });
            }
            page.labels.push(Arc::new(RwLock::new(LabelData::new(
                ml.x,
                ml.y,
                ml.group_id,
                ml.text,
            ))));
        }
        pages.push(Arc::new(RwLock::new(page)));
    }

    let project = ProjectData {
        lp_version,
        categories,
        comment: meo.comment,
        pages,
    };

    Ok(LoadedProject {
        project,
        category_colors,
        source_format: DocumentFormat::MeoJson,
    })
}

/// Auto-detects LP text, SDK JSON, or Meo JSON from file contents.
pub(crate) fn load_auto(input: &str) -> Result<LoadedProject, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let trimmed = stripped.trim_start();
    if trimmed.starts_with('{') {
        let value: Value =
            serde_json::from_str(stripped).map_err(|e| EngineError::InvalidFormat {
                message: format!("invalid JSON: {e}"),
            })?;
        if let Some(obj) = value.as_object() {
            if obj.contains_key("schema_version") {
                return load_sdk_json(stripped);
            }
            if obj.contains_key("groupList") && obj.contains_key("transMap") {
                return load_meo_json(stripped);
            }
        }
        return Err(EngineError::InvalidFormat {
            message: "unrecognized JSON schema (expected SDK JSON with 'schema_version' or Meo JSON with 'groupList' & 'transMap')".into(),
        });
    }

    load_lp_text(stripped)
}

pub(crate) fn load_file(path: &Path) -> Result<LoadedProject, EngineError> {
    let content = fs::read_to_string(path)?;
    load_auto(&content)
}

pub(crate) fn export_lp_text(project: &ProjectData) -> String {
    lp_text::export_lp_text(project)
}

pub(crate) fn export_sdk_json(project: &ProjectData) -> Result<String, EngineError> {
    Ok(sdk_json::to_json_string(project)?)
}

pub(crate) fn export_meo_json(
    project: &ProjectData,
    category_colors: &[String],
) -> Result<String, EngineError> {
    let group_list: Vec<MeoGroup> = project
        .categories
        .iter()
        .enumerate()
        .map(|(idx, name)| MeoGroup {
            name: name.clone(),
            color: category_colors
                .get(idx)
                .cloned()
                .unwrap_or_else(|| default_color_for_index(idx)),
        })
        .collect();

    let mut trans_map: BTreeMap<String, Vec<MeoLabel>> = BTreeMap::new();
    for page_lock in &project.pages {
        let page = page_lock.read().unwrap_or_else(|e| e.into_inner());
        let labels = page
            .labels
            .iter()
            .enumerate()
            .map(|(idx, label_lock)| {
                let label = label_lock.read().unwrap_or_else(|e| e.into_inner());
                MeoLabel {
                    index: (idx + 1) as i32,
                    group_id: label.category_index,
                    x: label.x,
                    y: label.y,
                    text: label.effective_text().to_string(),
                }
            })
            .collect();
        trans_map.insert(page.name.clone(), labels);
    }

    let meo = MeoFile {
        version: vec![project.lp_version.0, project.lp_version.1],
        comment: project.comment.clone(),
        group_list,
        trans_map,
    };

    serde_json::to_string_pretty(&meo).map_err(|e| EngineError::InvalidFormat {
        message: format!("failed to serialize Meo JSON: {e}"),
    })
}

pub(crate) fn write_file_for_format(
    path: &Path,
    project: &ProjectData,
    category_colors: &[String],
    format: DocumentFormat,
) -> Result<(), EngineError> {
    match format {
        DocumentFormat::LpText => {
            let text = export_lp_text(project);
            // Prefix UTF-8 BOM to maintain full compatibility with LabelPlus / LabelPlusFX.
            let mut bytes = Vec::with_capacity(3 + text.len());
            bytes.extend_from_slice(&[0xEF, 0xBB, 0xBF]);
            bytes.extend_from_slice(text.as_bytes());
            fs::write(path, bytes)?;
        }
        DocumentFormat::SdkJson => {
            let text = export_sdk_json(project)?;
            fs::write(path, text)?;
        }
        DocumentFormat::MeoJson => {
            let text = export_meo_json(project, category_colors)?;
            fs::write(path, text)?;
        }
    }
    Ok(())
}
