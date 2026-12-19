use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};

use indexmap::IndexMap;
use labelplus_sdk::format::lp_text;
use labelplus_sdk::model::{DEFAULT_LP_VERSION, LabelData, PageData, ProjectData};
use serde::de::IgnoredAny;
use serde::{Deserialize, Serialize};

use crate::error::EngineError;
use crate::proofread_com::{self, ProjectHandle};
use crate::proofread_meta::{
    ProofreadCompanionStatus, decode_portable_path, load_meta, normalize_lp_for_digest, sha256_hex,
};
use crate::model::{
    DocumentFormat, default_color_for_index, normalize_and_validate_category_name,
    normalize_and_validate_page_name, normalize_color_hex,
};

static ATOMIC_TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

pub(crate) struct LoadedProject {
    pub project: ProjectData,
    pub category_colors: Vec<String>,
    pub source_format: DocumentFormat,
}

pub(crate) struct LoadedProofreadProject {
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
}

#[derive(Deserialize)]
struct OriginIndexDoc {
    #[serde(default)]
    pages: Vec<OriginIndexPage>,
}

#[derive(Deserialize)]
struct OriginIndexPage {
    #[serde(default)]
    proofread_labels: Vec<OriginIndexLabel>,
}

#[derive(Deserialize)]
struct OriginIndexLabel {
    #[serde(default)]
    origin_translation_index: Option<u32>,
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
    trans_map: IndexMap<String, Vec<MeoLabel>>,
}

/// Lightweight schema probes using `IgnoredAny` so `load_auto` never builds a full
/// `serde_json::Value` DOM just to sniff keys.
#[derive(Deserialize)]
struct AutoSchemaProbe {
    schema_version: Option<IgnoredAny>,
    #[serde(rename = "groupList")]
    group_list: Option<IgnoredAny>,
    #[serde(rename = "transMap")]
    trans_map: Option<IgnoredAny>,
}

fn default_meo_version() -> Vec<u32> {
    vec![DEFAULT_LP_VERSION.0, DEFAULT_LP_VERSION.1]
}

fn default_colors_for_count(count: usize) -> Vec<String> {
    (0..count).map(default_color_for_index).collect()
}

/// Enforces cross-format invariants on any loaded project:
/// - At least one category; each category name is valid (no empty, whitespace, or `|`) and unique.
/// - `category_colors` length matches `project.categories.len()`.
/// - Each page name is non-empty and unique.
/// - Every label has finite coordinates and an in-bounds `category_index`.
fn validate_loaded_project(
    project: &mut ProjectData,
    category_colors: &mut Vec<String>,
) -> Result<(), EngineError> {
    if project.categories.is_empty() {
        return Err(EngineError::InvalidFormat {
            message: "project must contain at least one category".into(),
        });
    }

    let mut seen_categories = HashSet::with_capacity(project.categories.len());
    for (idx, raw_name) in project.categories.iter_mut().enumerate() {
        let valid_name = normalize_and_validate_category_name(raw_name).map_err(|msg| {
            EngineError::InvalidFormat {
                message: format!("category at index {idx} is invalid: {msg}"),
            }
        })?;
        if !seen_categories.insert(valid_name.clone()) {
            return Err(EngineError::InvalidFormat {
                message: format!("duplicate category name '{valid_name}'"),
            });
        }
        *raw_name = valid_name;
    }

    let cat_count = project.categories.len();
    if category_colors.len() > cat_count {
        category_colors.truncate(cat_count);
    } else {
        for idx in category_colors.len()..cat_count {
            category_colors.push(default_color_for_index(idx));
        }
    }

    let mut seen_pages = HashSet::with_capacity(project.pages.len());
    for (page_idx, page_lock) in project.pages.iter().enumerate() {
        let mut page = page_lock.write().unwrap_or_else(|e| e.into_inner());
        let trimmed_page = normalize_and_validate_page_name(&page.name).map_err(|msg| {
            EngineError::InvalidFormat {
                message: format!("page at index {page_idx} is invalid: {msg}"),
            }
        })?;
        if !seen_pages.insert(trimmed_page.clone()) {
            return Err(EngineError::InvalidFormat {
                message: format!("duplicate page name '{trimmed_page}'"),
            });
        }
        page.name = trimmed_page;

        for (label_idx, label_lock) in page.labels.iter().enumerate() {
            let mut label = label_lock.write().unwrap_or_else(|e| e.into_inner());
            if !label.x.is_finite() || !label.y.is_finite() {
                return Err(EngineError::InvalidFormat {
                    message: format!(
                        "page '{}' label #{} contains non-finite coordinates",
                        page.name,
                        label_idx + 1
                    ),
                });
            }
            // Clamp legacy/external out-of-range coordinates into normalized [0.0, 1.0]
            // so pins remain visible and selectable without breaking external file import.
            if !(0.0..=1.0).contains(&label.x) {
                label.x = label.x.clamp(0.0, 1.0);
            }
            if !(0.0..=1.0).contains(&label.y) {
                label.y = label.y.clamp(0.0, 1.0);
            }
            if (label.category_index as usize) >= cat_count {
                return Err(EngineError::InvalidFormat {
                    message: format!(
                        "page '{}' label #{} references out-of-bounds category index {} (category count: {})",
                        page.name,
                        label_idx + 1,
                        label.category_index,
                        cat_count
                    ),
                });
            }
        }
    }

    Ok(())
}

pub(crate) fn load_lp_text(input: &str) -> Result<LoadedProject, EngineError> {
    let mut project = lp_text::parse_lp_text(input)?;
    let mut category_colors = default_colors_for_count(project.categories.len());
    validate_loaded_project(&mut project, &mut category_colors)?;
    Ok(LoadedProject {
        project,
        category_colors,
        source_format: DocumentFormat::LpText,
    })
}

/// Loader for legacy LabelPlusFX Meo JSON (`version`, `comment`, `groupList`, `transMap`).
/// Parses directly in a single pass into `IndexMap`-backed `MeoFile` to preserve page order.
pub(crate) fn load_meo_json(input: &str) -> Result<LoadedProject, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let meo: MeoFile = serde_json::from_str(stripped).map_err(|e| EngineError::InvalidFormat {
        message: format!("invalid Meo JSON structure (requires 'groupList' and 'transMap'): {e}"),
    })?;

    let lp_version = match meo.version.as_slice() {
        [major, minor, ..] => (*major, *minor),
        _ => DEFAULT_LP_VERSION,
    };

    let mut categories = Vec::with_capacity(meo.group_list.len());
    let mut category_colors = Vec::with_capacity(meo.group_list.len());
    for (idx, group) in meo.group_list.into_iter().enumerate() {
        let name = normalize_and_validate_category_name(&group.name).map_err(|msg| {
            EngineError::InvalidFormat {
                message: format!("Meo JSON group at index {idx} is invalid: {msg}"),
            }
        })?;
        let color =
            normalize_color_hex(&group.color).unwrap_or_else(|| default_color_for_index(idx));
        categories.push(name);
        category_colors.push(color);
    }

    let mut pages = Vec::with_capacity(meo.trans_map.len());
    for (page_name, mut raw_labels) in meo.trans_map {
        raw_labels.sort_by_key(|l| l.index);
        let mut page = PageData::new(page_name);
        for ml in raw_labels {
            page.labels.push(Arc::new(RwLock::new(LabelData::new(
                ml.x,
                ml.y,
                ml.group_id,
                ml.text,
            ))));
        }
        pages.push(Arc::new(RwLock::new(page)));
    }

    let mut project = ProjectData {
        lp_version,
        categories,
        comment: meo.comment,
        pages,
    };

    validate_loaded_project(&mut project, &mut category_colors)?;

    Ok(LoadedProject {
        project,
        category_colors,
        source_format: DocumentFormat::MeoJson,
    })
}

/// Auto-detects LP text or Meo JSON from file contents without building a full
/// `serde_json::Value` AST during format detection.
pub(crate) fn load_auto(input: &str) -> Result<LoadedProject, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let trimmed = stripped.trim_start();
    if trimmed.starts_with('{') {
        let probe: AutoSchemaProbe =
            serde_json::from_str(stripped).map_err(|e| EngineError::InvalidFormat {
                message: format!("invalid JSON: {e}"),
            })?;
        if probe.schema_version.is_some() {
            return Err(EngineError::InvalidFormat {
                message: "unsupported JSON schema_version (only Meo JSON with 'groupList' & 'transMap' is supported)".into(),
            });
        }
        if probe.group_list.is_some() && probe.trans_map.is_some() {
            return load_meo_json(stripped);
        }
        return Err(EngineError::InvalidFormat {
            message: "unrecognized JSON schema (expected Meo JSON with 'groupList' & 'transMap')".into(),
        });
    }

    load_lp_text(stripped)
}

pub(crate) fn load_file(path: &Path) -> Result<LoadedProject, EngineError> {
    let content = fs::read_to_string(path)?;
    load_auto(&content)
}

pub(crate) fn load_proofread_json(input: &str) -> Result<LoadedProofreadProject, EngineError> {
    let project = ProjectHandle::from_sdk(labelplus_sdk::proofread::load_json(input)?);
    let category_colors =
        default_colors_for_count(proofread_com::category_count(&project) as usize);
    let origins = parse_origin_indices(input)?;
    if origins.len() != proofread_com::page_count(&project) as usize {
        return Err(EngineError::InvalidFormat { message: "origin page count mismatch".into() });
    }
    for (page, indices) in origins.iter().enumerate() {
        let translations = proofread_com::translation_count(&project, page as u32)?;
        if indices.len() != proofread_com::proofread_count(&project, page as u32)? as usize
            || indices.iter().flatten().any(|&index| index >= translations) {
            return Err(EngineError::InvalidFormat { message: format!("invalid origins on page {page}") });
        }
    }
    Ok(LoadedProofreadProject {
        project,
        category_colors,
        project_path: None,
        lp_path: None,
        reference_lp_path: None,
        reference_lp_digest: None,
        last_synced_lp_digest: None,
        lp_write_pending: false,
        companion_status: ProofreadCompanionStatus::Unbound,
        origins,
    })
}

/// Renders the frozen translation layer of a v2 proofread project as canonical LP text
/// so we can compute a deterministic baseline digest and detect if an existing `.txt`
/// file on disk is actually the original translation rather than a companion proofread LP.
pub(crate) fn export_translation_baseline_lp(project: &ProjectHandle) -> Result<String, EngineError> {
    let mut legacy = ProjectData::new();
    let cat_count = proofread_com::category_count(project);
    legacy.categories = (0..cat_count)
        .map(|i| proofread_com::category_name(project, i).unwrap_or_default())
        .collect();
    legacy.comment = proofread_com::comment(project);
    let page_count = proofread_com::page_count(project);
    legacy.pages.reserve(page_count as usize);
    for p_idx in 0..page_count {
        let name = proofread_com::page_name(project, p_idx)?;
        let count = proofread_com::translation_count(project, p_idx)?;
        let mut labels = Vec::with_capacity(count as usize);
        for l_idx in 0..count {
            let v = proofread_com::translation_label(project, p_idx, l_idx)?;
            labels.push(Arc::new(RwLock::new(LabelData::new(
                v.x,
                v.y,
                v.category_index,
                v.text,
            ))));
        }
        legacy
            .pages
            .push(Arc::new(RwLock::new(PageData { name, labels })));
    }
    Ok(export_lp_text(&legacy))
}

/// The COM ABI has no origin-index accessor, and its interface wrappers are recreated per
/// call so pointer identity cannot be used. The project JSON is the source of truth for
/// the binding, so read it once at load and keep it in the session.
fn parse_origin_indices(input: &str) -> Result<Vec<Vec<Option<u32>>>, EngineError> {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    let doc = serde_json::from_str::<OriginIndexDoc>(stripped)
        .map_err(|err| EngineError::InvalidFormat { message: err.to_string() })?;
    Ok(doc.pages
        .into_iter()
        .map(|page| {
            page.proofread_labels
                .into_iter()
                .map(|label| label.origin_translation_index)
                .collect()
        })
        .collect())
}

pub(crate) fn load_proofread_file(path: &Path) -> Result<LoadedProofreadProject, EngineError> {
    load_proofread_file_with_lp_path(path, None)
}

pub(crate) fn load_proofread_file_with_lp_path(
    path: &Path,
    custom_lp_path: Option<&Path>,
) -> Result<LoadedProofreadProject, EngineError> {
    let mut loaded = load_proofread_json(&fs::read_to_string(path)?)?;
    loaded.project_path = Some(path.to_path_buf());
    let base_dir = path.parent().unwrap_or_else(|| Path::new("."));

    // 1. Load portable sidecar metadata when present (travels with moved/synced folders).
    let meta = load_meta(path);
    if let Some(ref m) = meta {
        loaded.reference_lp_path = m
            .reference_lp_path
            .as_deref()
            .map(|raw| decode_portable_path(base_dir, raw));
        loaded.reference_lp_digest = m.reference_lp_digest.clone();
        loaded.last_synced_lp_digest = m.last_synced_lp_digest.clone();
        loaded.lp_write_pending = m.lp_write_pending;
    }

    // Always compute baseline digest if not stored in metadata.
    if loaded.reference_lp_digest.is_none() {
        if let Ok(baseline_lp) = export_translation_baseline_lp(&loaded.project) {
            loaded.reference_lp_digest = Some(sha256_hex(normalize_lp_for_digest(&baseline_lp).as_bytes()));
        }
    }

    // 2. Resolve companion LP binding:
    //    Priority: portable sidecar meta > explicit caller path > safe default sibling inference.
    if let Some(ref m) = meta {
        if let Some(ref stored_lp) = m.companion_lp_path {
            let resolved = decode_portable_path(base_dir, stored_lp);
            loaded.companion_status = ProofreadCompanionStatus::Bound {
                lp_path: resolved.to_string_lossy().into_owned(),
            };
            loaded.lp_path = Some(resolved);
            return Ok(loaded);
        }
    }

    if let Some(explicit) = custom_lp_path {
        loaded.companion_status = ProofreadCompanionStatus::Bound {
            lp_path: explicit.to_string_lossy().into_owned(),
        };
        loaded.lp_path = Some(explicit.to_path_buf());
        return Ok(loaded);
    }

    // No sidecar metadata and no explicit path -> infer sibling `<stem>.txt`,
    // but REFUSE to auto-bind if an existing sibling file might be the original translation
    // or differs from the project's proofread layer (R1 safety guard).
    if let Some(default_lp) = proofread_lp_path(path) {
        if default_lp.is_file() {
            if let Ok(disk_raw) = fs::read_to_string(&default_lp) {
                let disk_digest = sha256_hex(normalize_lp_for_digest(&disk_raw).as_bytes());
                let canonical_disk_digest = load_lp_text(&disk_raw)
                    .ok()
                    .map(|p| export_lp_text(&p.project))
                    .map(|c| sha256_hex(normalize_lp_for_digest(&c).as_bytes()));
                let digest_matches = |expected: &str| {
                    expected == disk_digest
                        || canonical_disk_digest.as_deref() == Some(expected)
                };
                let proofread_digest = proofread_com::export_lp_text(&loaded.project)
                    .ok()
                    .map(|s| sha256_hex(normalize_lp_for_digest(&s).as_bytes()));
                let matches_baseline = loaded
                    .reference_lp_digest
                    .as_deref()
                    .is_some_and(digest_matches);
                let matches_edited_proofread = proofread_digest
                    .as_deref()
                    .is_some_and(digest_matches)
                    && !matches_baseline;

                if matches_edited_proofread {
                    loaded.companion_status = ProofreadCompanionStatus::Bound {
                        lp_path: default_lp.to_string_lossy().into_owned(),
                    };
                    loaded.lp_path = Some(default_lp);
                } else {
                    // Ambiguous existing file without portable binding: leave unbound until confirmed!
                    loaded.companion_status = ProofreadCompanionStatus::AmbiguousExistingFile {
                        candidate_path: default_lp.to_string_lossy().into_owned(),
                        matches_reference_baseline: matches_baseline,
                    };
                    loaded.lp_path = None;
                }
            } else {
                loaded.companion_status = ProofreadCompanionStatus::AmbiguousExistingFile {
                    candidate_path: default_lp.to_string_lossy().into_owned(),
                    matches_reference_baseline: false,
                };
                loaded.lp_path = None;
            }
        } else {
            // Default sibling `.txt` does not exist yet -> creating a new file cannot clobber anything.
            loaded.companion_status = ProofreadCompanionStatus::Bound {
                lp_path: default_lp.to_string_lossy().into_owned(),
            };
            loaded.lp_path = Some(default_lp);
        }
    } else {
        loaded.companion_status = ProofreadCompanionStatus::Unbound;
        loaded.lp_path = None;
    }

    Ok(loaded)
}

#[derive(Deserialize)]
struct SchemaVersionProbe {
    schema_version: Option<u32>,
}

/// Detects a v2 proofread project without building a full JSON DOM.
pub(crate) fn is_proofread_json(input: &str) -> bool {
    let stripped = input.strip_prefix('\u{FEFF}').unwrap_or(input);
    if !stripped.trim_start().starts_with('{') {
        return false;
    }
    serde_json::from_str::<SchemaVersionProbe>(stripped)
        .ok()
        .and_then(|probe| probe.schema_version)
        == Some(2)
}

pub(crate) fn proofread_project_path(proofread_path: &Path) -> PathBuf {
    let stem = proofread_path
        .file_stem()
        .and_then(|stem| stem.to_str())
        .unwrap_or_default();
    proofread_path.with_file_name(format!("{stem}.proofread.json"))
}

pub(crate) fn has_extension_ignore_ascii_case(path: &Path, expected: &str) -> bool {
    path.extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case(expected))
}

pub(crate) fn proofread_lp_path(project_path: &Path) -> Option<PathBuf> {
    let name = project_path.file_name()?.to_str()?;
    let suffix = ".proofread.json";
    let offset = name.len().checked_sub(suffix.len())?;
    let tail = name.get(offset..)?;
    if !tail.eq_ignore_ascii_case(suffix) {
        return None;
    }
    let stem = name.get(..offset)?;
    (!stem.is_empty()).then(|| project_path.with_file_name(format!("{stem}.txt")))
}

/// Canonical UTF-8 BOM written to LP `.txt` files on disk for legacy LabelPlus / LabelPlusFX
/// and Windows Photoshop script compatibility.
pub(crate) const UTF8_BOM: &[u8] = &[0xEF, 0xBB, 0xBF];

/// Exports canonical BOM-free UTF-8 LP text (`String`).
///
/// Contract (#15):
/// - In-memory string APIs (`export_lp_text`, `export_page_lp_text`) always return BOM-free UTF-8
///   strings so Rust and Swift UniFFI callers observe identical text (Apple Foundation's
///   `String(bytes:encoding:.utf8)` strips leading BOMs on FFI lift) and clipboard/preview text
///   never contains an invisible `\u{FEFF}`.
/// - On-disk LP `.txt` writers (`save_to_file(..., LpText)`, `save_page_lp_text`) consistently
///   prepend a single `UTF8_BOM` (`0xEF 0xBB 0xBF`) to the exact bytes of `export_lp_text`.
pub(crate) fn export_lp_text(project: &ProjectData) -> String {
    let raw = lp_text::export_lp_text(project);
    raw.strip_prefix('\u{FEFF}').unwrap_or(&raw).to_string()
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

    let mut trans_map: IndexMap<String, Vec<MeoLabel>> =
        IndexMap::with_capacity(project.pages.len());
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

fn temp_path_for(target: &Path) -> PathBuf {
    let parent = target
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let file_name = target
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("labelplus");
    let pid = std::process::id();
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seq = ATOMIC_TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    parent.join(format!(".{file_name}.lp_tmp.{pid}.{nanos}.{seq}"))
}

/// If `path` is a symlink, resolves its target path so atomic replacement updates
/// the symlink's target in-place instead of clobbering the symlink itself.
fn resolve_atomic_target_path(path: &Path) -> PathBuf {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_symlink() => {
            if let Ok(canon) = fs::canonicalize(path) {
                return canon;
            }
            // Dangling symlink: resolve relative link target against the symlink's parent directory.
            if let Ok(link_target) = fs::read_link(path) {
                if link_target.is_absolute() {
                    return link_target;
                }
                if let Some(parent) = path.parent() {
                    return parent.join(link_target);
                }
                return link_target;
            }
            path.to_path_buf()
        }
        _ => path.to_path_buf(),
    }
}

/// Atomically writes `data` to `path` via a same-directory temporary file, `sync_all`, and `rename`.
/// Preserves symlinks by writing atomically to the resolved symlink target.
pub(crate) fn write_atomic(path: &Path, data: &[u8]) -> Result<(), EngineError> {
    publish_atomic(&resolve_atomic_target_path(path), data, true)
}

pub(crate) fn write_new_atomic(path: &Path, data: &[u8]) -> Result<(), EngineError> {
    publish_atomic(path, data, false)
}

#[cfg(target_os = "macos")]
fn rename_exclusive_macos(from: &Path, to: &Path) -> Result<(), std::io::Error> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;

    const RENAME_EXCL: u32 = 0x0000_0004;
    unsafe extern "C" {
        fn renamex_np(
            from: *const std::ffi::c_char,
            to: *const std::ffi::c_char,
            flags: u32,
        ) -> std::ffi::c_int;
    }

    let c_from = CString::new(from.as_os_str().as_bytes())
        .map_err(|_| std::io::Error::new(std::io::ErrorKind::InvalidInput, "NUL byte in path"))?;
    let c_to = CString::new(to.as_os_str().as_bytes())
        .map_err(|_| std::io::Error::new(std::io::ErrorKind::InvalidInput, "NUL byte in path"))?;
    let rc = unsafe { renamex_np(c_from.as_ptr(), c_to.as_ptr(), RENAME_EXCL) };
    if rc == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

fn is_link_or_rename_excl_unsupported(err: &std::io::Error) -> bool {
    if err.kind() == std::io::ErrorKind::Unsupported {
        return true;
    }
    #[cfg(unix)]
    {
        // macOS/BSD & Linux errno values for unsupported hard_link / renamex_np on exFAT, FAT32, SMB, FUSE
        return matches!(err.raw_os_error(), Some(45 | 102 | 95 | 78 | 22 | 18 | 1));
    }
    #[cfg(windows)]
    {
        // Windows error codes for unsupported hard_link on FAT32/exFAT/SMB:
        // ERROR_INVALID_FUNCTION (1), ERROR_NOT_SAME_DEVICE (17),
        // ERROR_NOT_SUPPORTED (50), ERROR_INVALID_PARAMETER (87)
        return matches!(err.raw_os_error(), Some(1 | 17 | 50 | 87));
    }
    #[cfg(not(any(unix, windows)))]
    {
        false
    }
}

fn rename_replace_atomic(from: &Path, to: &Path) -> Result<(), std::io::Error> {
    #[cfg(windows)]
    {
        // On Windows, AV scanners / Explorer indexers may hold a brief transient lock on `to`.
        // Retry ERROR_ACCESS_DENIED (5) and ERROR_SHARING_VIOLATION (32) with short backoff.
        for attempt in 0..4u32 {
            match fs::rename(from, to) {
                Ok(()) => return Ok(()),
                Err(err) if attempt < 3 && matches!(err.raw_os_error(), Some(5 | 32)) => {
                    std::thread::sleep(std::time::Duration::from_millis(15 * u64::from(attempt + 1)));
                }
                Err(err) => return Err(err),
            }
        }
        unreachable!()
    }
    #[cfg(not(windows))]
    {
        fs::rename(from, to)
    }
}

fn map_create_new_io_error(err: std::io::Error, target_path: &Path) -> EngineError {
    if err.kind() == std::io::ErrorKind::AlreadyExists {
        EngineError::AlreadyExists {
            path: target_path.to_string_lossy().into_owned(),
        }
    } else {
        err.into()
    }
}

/// Non-atomic fallback for filesystems lacking both `RENAME_EXCL` and hard links
/// (e.g. FAT32 / exFAT / SMB / FUSE). Exclusively creates `target_path` and removes
/// the newly created file if writing or syncing fails so no truncated/empty file remains.
pub(crate) fn write_new_direct_fallback_with<F>(
    target_path: &Path,
    write_fn: F,
) -> Result<(), std::io::Error>
where
    F: FnOnce(&mut fs::File) -> Result<(), std::io::Error>,
{
    let mut direct = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(target_path)?;
    let write_res = write_fn(&mut direct);
    drop(direct);
    if let Err(err) = write_res {
        let _ = fs::remove_file(target_path);
        return Err(err);
    }
    Ok(())
}

fn publish_atomic(target_path: &Path, data: &[u8], overwrite: bool) -> Result<(), EngineError> {
    let existing_perms = fs::metadata(target_path).ok().map(|m| m.permissions());
    let tmp_path = temp_path_for(target_path);

    let write_result = (|| -> Result<(), std::io::Error> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp_path)?;
        file.write_all(data)?;
        file.sync_all()?;
        drop(file);
        if let Some(perms) = existing_perms {
            let _ = fs::set_permissions(&tmp_path, perms);
        }
        if overwrite {
            rename_replace_atomic(&tmp_path, target_path)?;
            return Ok(());
        }

        // Non-overwriting publish:
        // 1. On macOS, prefer `renamex_np(..., RENAME_EXCL)` which is atomic and works on APFS & exFAT.
        #[cfg(target_os = "macos")]
        {
            match rename_exclusive_macos(&tmp_path, target_path) {
                Ok(()) => return Ok(()),
                Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => return Err(err),
                Err(err) if is_link_or_rename_excl_unsupported(&err) => {}
                Err(err) => return Err(err),
            }
        }

        // 2. Fallback to hard_link + unlink temp file (atomic on POSIX filesystems supporting links).
        match fs::hard_link(&tmp_path, target_path) {
            Ok(()) => {
                let _ = fs::remove_file(&tmp_path);
                return Ok(());
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => return Err(err),
            Err(err) if is_link_or_rename_excl_unsupported(&err) => {
                // 3. Final non-atomic fallback with guaranteed cleanup on mid-write failure.
                write_new_direct_fallback_with(target_path, |direct| {
                    direct.write_all(data)?;
                    direct.sync_all()
                })?;
                let _ = fs::remove_file(&tmp_path);
                return Ok(());
            }
            Err(err) => return Err(err),
        }
    })();

    if let Err(err) = write_result {
        let _ = fs::remove_file(&tmp_path);
        return Err(if !overwrite {
            map_create_new_io_error(err, target_path)
        } else {
            err.into()
        });
    }
    Ok(())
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
            let mut bytes = Vec::with_capacity(UTF8_BOM.len() + text.len());
            bytes.extend_from_slice(UTF8_BOM);
            bytes.extend_from_slice(text.as_bytes());
            write_atomic(path, &bytes)?;
        }
        DocumentFormat::MeoJson => {
            let text = export_meo_json(project, category_colors)?;
            write_atomic(path, text.as_bytes())?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::{DocumentSession, EngineError, SessionKind};

    const PROOFREAD_LP: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,0]\n第二句\n\n";

    fn proofread_temp_dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "{}-{}-{}",
            name,
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn proofread_creation_protects_existing_lp_without_json() {
        let dir = proofread_temp_dir("lp-protected");
        let lp = dir.join("original.txt");
        std::fs::write(&lp, "manual edits").unwrap();
        assert!(matches!(DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.into(), lp.to_string_lossy().into_owned(), vec![], false
        ), Err(EngineError::AlreadyExists { .. })));
        assert!(!dir.join("original.proofread.json").exists());
        assert!(crate::format::write_new_atomic(&lp, b"replacement").is_err());
        assert_eq!(std::fs::read_to_string(lp).unwrap(), "manual edits");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn create_proofread_rolls_back_orphan_json_when_lp_write_fails_and_maps_already_exists() {
        let dir = proofread_temp_dir("lp-proofread-rollback");
        let project_path = dir.join("orphan.proofread.json");
        // Point lp_path inside a non-existent directory so the second write fails after project_path succeeds.
        let bad_lp_path = dir.join("missing_subdir").join("orphan.txt");
        let err = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            project_path.to_string_lossy().into_owned(),
            bad_lp_path.to_string_lossy().into_owned(),
            None,
            Vec::new(),
            false,
        );
        assert!(err.is_err());
        // Rollback must remove the newly written .proofread.json so no orphan remains on disk!
        assert!(!project_path.exists());

        // `write_new_atomic` hitting an existing file must map to EngineError::AlreadyExists
        let existing = dir.join("existing.txt");
        std::fs::write(&existing, "already here").unwrap();
        assert!(matches!(
            crate::format::write_new_atomic(&existing, b"new"),
            Err(EngineError::AlreadyExists { .. })
        ));

        // Case-insensitive .TXT extension accepted cleanly
        let upper_lp = dir.join("UPPER_CASE.TXT");
        let created = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            upper_lp.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();
        assert!(upper_lp.exists());
        assert_eq!(created.session_kind(), SessionKind::Proofread);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_lp_path_handles_multibyte_utf8_without_panic_and_fallback_cleans_up_on_error() {
        // R6: Multibyte UTF-8 filenames where `len - suffix.len()` lands inside a UTF-8 char must never panic
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/中文测试文件.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/日本語ファイル.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/.proofread.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/第01话.PROOFREAD.JSON")),
            Some(std::path::PathBuf::from("/tmp/第01话.txt"))
        );

        // R7: Direct fallback write cleans up newly created target file if write/sync fails mid-way
        let dir = proofread_temp_dir("lp-fallback-cleanup");
        let target = dir.join("partial.txt");
        let err = crate::format::write_new_direct_fallback_with(&target, |file| {
            use std::io::Write;
            file.write_all(b"partial")?;
            Err(std::io::Error::new(
                std::io::ErrorKind::StorageFull,
                "simulated disk full",
            ))
        });
        assert!(err.is_err());
        assert!(!target.exists(), "failed fallback write must not leave a truncated file on disk");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
