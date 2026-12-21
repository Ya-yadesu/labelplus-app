use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::error::EngineError;
use crate::model::{DocumentFormat, ProjectSnapshot};
use crate::session::DocumentSession;

pub const BACKUP_FOLDER_NAME: &str = "backup";
pub const BACKUP_EXTENSION: &str = "bak";
pub const PROOFREAD_BACKUP_JSON_SUFFIX: &str = ".proofread.json.bak";
pub const PROOFREAD_BACKUP_LP_SUFFIX: &str = ".txt.bak";

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ProofreadBackupPairInfo {
    pub timestamp_name: String,
    pub json_path: String,
    pub lp_path: Option<String>,
    pub mod_timestamp_secs: f64,
}

#[uniffi::export]
pub fn is_proofread_backup_path(path: String) -> bool {
    Path::new(&path)
        .file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|name| strip_ascii_suffix_ignore_case(name, PROOFREAD_BACKUP_JSON_SUFFIX).is_some())
}

#[uniffi::export]
pub fn backup_source_bucket_name(file_path: String) -> String {
    source_bucket_name_for_path(Path::new(&file_path))
}

#[uniffi::export]
pub fn backup_root_directory(file_path: String) -> String {
    backup_root_dir_for_path(Path::new(&file_path))
        .to_string_lossy()
        .into_owned()
}

#[uniffi::export]
pub fn backup_directory(file_path: String) -> String {
    backup_dir_for_path(Path::new(&file_path))
        .to_string_lossy()
        .into_owned()
}

#[uniffi::export]
pub fn inferred_project_directory_for_backup(backup_path: String) -> String {
    let path = Path::new(&backup_path);
    let Some(parent) = path.parent() else {
        return String::new();
    };
    if parent.file_name().and_then(|n| n.to_str()) == Some(BACKUP_FOLDER_NAME) {
        return parent
            .parent()
            .unwrap_or(parent)
            .to_string_lossy()
            .into_owned();
    }
    if let Some(grand_parent) = parent.parent()
        && grand_parent.file_name().and_then(|n| n.to_str()) == Some(BACKUP_FOLDER_NAME)
    {
        return grand_parent
            .parent()
            .unwrap_or(grand_parent)
            .to_string_lossy()
            .into_owned();
    }
    parent.to_string_lossy().into_owned()
}

#[uniffi::export]
pub fn inferred_source_filename_for_backup(backup_path: String) -> Option<String> {
    let path = Path::new(&backup_path);
    let parent = path.parent()?;
    let grand_parent = parent.parent()?;
    if grand_parent.file_name().and_then(|n| n.to_str()) != Some(BACKUP_FOLDER_NAME) {
        return None;
    }
    let bucket = parent.file_name()?.to_str()?;
    if bucket.is_empty() || bucket == "default" {
        None
    } else {
        Some(bucket.to_string())
    }
}

#[uniffi::export]
pub fn inferred_source_format_for_backup(
    backup_path: String,
    fallback: DocumentFormat,
) -> DocumentFormat {
    let Some(source_name) = inferred_source_filename_for_backup(backup_path) else {
        return fallback;
    };
    let ext = Path::new(&source_name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_lowercase());
    match ext.as_deref() {
        Some("txt") => DocumentFormat::LpText,
        Some("json") => DocumentFormat::MeoJson,
        _ => fallback,
    }
}

#[uniffi::export]
pub fn create_standard_backup(
    session: Arc<DocumentSession>,
    file_path: String,
    timestamp_name: String,
    max_retained: u32,
) -> Result<String, EngineError> {
    let dir = backup_dir_for_path(Path::new(&file_path));
    fs::create_dir_all(&dir)?;
    let target = dir.join(format!("{timestamp_name}.{BACKUP_EXTENSION}"));
    let target_str = target.to_string_lossy().into_owned();
    session.write_backup_file(target_str.clone())?;
    prune_old_backups_in_dir(&dir, max_retained as usize);
    Ok(target_str)
}

#[uniffi::export]
pub fn create_proofread_backup_pair(
    session: Arc<DocumentSession>,
    project_path: String,
    timestamp_name: String,
    max_retained: u32,
) -> Result<ProofreadBackupPairInfo, EngineError> {
    let dir = backup_dir_for_path(Path::new(&project_path));
    fs::create_dir_all(&dir)?;
    let json_path = dir.join(format!("{timestamp_name}{PROOFREAD_BACKUP_JSON_SUFFIX}"));
    let lp_path = dir.join(format!("{timestamp_name}{PROOFREAD_BACKUP_LP_SUFFIX}"));
    let json_str = json_path.to_string_lossy().into_owned();
    let lp_str = lp_path.to_string_lossy().into_owned();

    session.write_proofread_backup_pair(json_str.clone(), lp_str.clone())?;
    prune_old_proofread_backups_in_dir(&dir, max_retained as usize);
    let mod_timestamp_secs = file_mtime(&json_path)
        .map(system_time_to_secs)
        .unwrap_or(0.0);

    Ok(ProofreadBackupPairInfo {
        timestamp_name,
        json_path: json_str,
        lp_path: Some(lp_str),
        mod_timestamp_secs,
    })
}

#[uniffi::export]
pub fn find_newer_different_backup(
    file_path: String,
    current_snapshot: ProjectSnapshot,
) -> Option<String> {
    let source_path = Path::new(&file_path);
    let dir = backup_dir_for_path(source_path);
    let entries = fs::read_dir(&dir).ok()?;

    let file_mod = file_mtime(source_path).unwrap_or(UNIX_EPOCH);
    let mut candidates: Vec<(PathBuf, SystemTime)> = Vec::new();

    for entry in entries.flatten() {
        let path = entry.path();
        if is_hidden_entry(&path) {
            continue;
        }
        let is_bak = path
            .extension()
            .and_then(|e| e.to_str())
            .is_some_and(|ext| ext.eq_ignore_ascii_case(BACKUP_EXTENSION));
        if !is_bak {
            continue;
        }
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Ok(mtime) = meta.modified() else {
            continue;
        };
        candidates.push((path, mtime));
    }

    candidates.sort_by(|a, b| b.1.cmp(&a.1));
    let compare_colors = current_snapshot.source_format != DocumentFormat::LpText;
    let current_fp = project_fingerprint(&current_snapshot, compare_colors);

    for (cand_path, mtime) in candidates {
        if mtime <= file_mod {
            break;
        }
        let cand_str = cand_path.to_string_lossy().into_owned();
        let Ok(backup_session) = DocumentSession::from_file(cand_str.clone()) else {
            continue;
        };
        if project_fingerprint(&backup_session.snapshot(), compare_colors) == current_fp {
            return None;
        }
        return Some(cand_str);
    }
    None
}

#[uniffi::export]
pub fn find_newer_different_proofread_backup(
    project_path: String,
    current_snapshot: ProjectSnapshot,
) -> Option<ProofreadBackupPairInfo> {
    let proj_path = Path::new(&project_path);
    let dir = backup_dir_for_path(proj_path);
    let entries = fs::read_dir(&dir).ok()?;

    let project_mod = file_mtime(proj_path).unwrap_or(UNIX_EPOCH);
    let mut candidates: Vec<(PathBuf, String, SystemTime)> = Vec::new();

    for entry in entries.flatten() {
        let path = entry.path();
        if is_hidden_entry(&path) {
            continue;
        }
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        let Some(base_name) = strip_ascii_suffix_ignore_case(name, PROOFREAD_BACKUP_JSON_SUFFIX)
            .map(str::to_string)
        else {
            continue;
        };
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let Ok(mtime) = meta.modified() else {
            continue;
        };
        candidates.push((path, base_name, mtime));
    }

    candidates.sort_by(|a, b| b.2.cmp(&a.2));

    let current_fp = proofread_project_fingerprint(&current_snapshot);

    for (cand_path, base_name, mod_time) in candidates {
        if mod_time <= project_mod {
            break;
        }
        let cand_str = cand_path.to_string_lossy().into_owned();
        let Ok(backup_session) = DocumentSession::from_proofread_file(cand_str.clone()) else {
            continue;
        };
        if proofread_project_fingerprint(&backup_session.snapshot()) == current_fp {
            return None;
        }
        let companion_lp = dir.join(format!("{base_name}{PROOFREAD_BACKUP_LP_SUFFIX}"));
        let lp_path = companion_lp
            .is_file()
            .then(|| companion_lp.to_string_lossy().into_owned());
        return Some(ProofreadBackupPairInfo {
            timestamp_name: base_name,
            json_path: cand_str,
            lp_path,
            mod_timestamp_secs: system_time_to_secs(mod_time),
        });
    }
    None
}

#[uniffi::export]
pub fn prune_old_backups(directory_path: String, keep: u32) {
    prune_old_backups_in_dir(Path::new(&directory_path), keep as usize);
}

#[uniffi::export]
pub fn prune_old_proofread_backups(directory_path: String, keep: u32) {
    prune_old_proofread_backups_in_dir(Path::new(&directory_path), keep as usize);
}

fn source_bucket_name_for_path(file_path: &Path) -> String {
    let raw = file_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("");
    let sanitized = raw
        .replace(['/', '\\', ':'], "_")
        .trim()
        .to_string();
    if sanitized.is_empty() {
        "default".to_string()
    } else {
        sanitized
    }
}

fn backup_root_dir_for_path(file_path: &Path) -> PathBuf {
    let parent = file_path.parent().unwrap_or_else(|| Path::new("."));
    parent.join(BACKUP_FOLDER_NAME)
}

fn backup_dir_for_path(file_path: &Path) -> PathBuf {
    backup_root_dir_for_path(file_path).join(source_bucket_name_for_path(file_path))
}

fn strip_ascii_suffix_ignore_case<'a>(name: &'a str, ascii_suffix: &str) -> Option<&'a str> {
    let offset = name.len().checked_sub(ascii_suffix.len())?;
    let tail = name.get(offset..)?;
    tail.eq_ignore_ascii_case(ascii_suffix)
        .then(|| &name[..offset])
}

fn is_hidden_entry(path: &Path) -> bool {
    path.file_name()
        .and_then(|n| n.to_str())
        .is_some_and(|name| name.starts_with('.'))
}

fn file_mtime(path: &Path) -> Option<SystemTime> {
    fs::metadata(path).ok()?.modified().ok()
}

fn system_time_to_secs(t: SystemTime) -> f64 {
    match t.duration_since(UNIX_EPOCH) {
        Ok(d) => d.as_secs_f64(),
        Err(e) => -(e.duration().as_secs_f64()),
    }
}

fn prune_old_backups_in_dir(dir: &Path, keep: usize) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut backups: Vec<(PathBuf, SystemTime)> = entries
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            if is_hidden_entry(&path) {
                return None;
            }
            let is_bak = path
                .extension()
                .and_then(|e| e.to_str())
                .is_some_and(|ext| ext.eq_ignore_ascii_case(BACKUP_EXTENSION));
            if !is_bak {
                return None;
            }
            let meta = entry.metadata().ok()?;
            if !meta.is_file() {
                return None;
            }
            let mtime = meta.modified().ok().unwrap_or(UNIX_EPOCH);
            Some((path, mtime))
        })
        .collect();

    if backups.len() <= keep {
        return;
    }
    backups.sort_by(|a, b| b.1.cmp(&a.1));
    for (old_path, _) in backups.into_iter().skip(keep) {
        let _ = fs::remove_file(old_path);
    }
}

fn prune_old_proofread_backups_in_dir(dir: &Path, keep: usize) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut json_backups: Vec<(PathBuf, String, SystemTime)> = entries
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            if is_hidden_entry(&path) {
                return None;
            }
            let name = path.file_name()?.to_str()?;
            let base_name =
                strip_ascii_suffix_ignore_case(name, PROOFREAD_BACKUP_JSON_SUFFIX)?.to_string();
            let meta = entry.metadata().ok()?;
            if !meta.is_file() {
                return None;
            }
            let mtime = meta.modified().ok().unwrap_or(UNIX_EPOCH);
            Some((path, base_name, mtime))
        })
        .collect();

    if json_backups.len() <= keep {
        return;
    }
    json_backups.sort_by(|a, b| b.2.cmp(&a.2));
    for (old_json, base_name, _) in json_backups.into_iter().skip(keep) {
        let old_lp = dir.join(format!("{base_name}{PROOFREAD_BACKUP_LP_SUFFIX}"));
        let _ = fs::remove_file(old_json);
        let _ = fs::remove_file(old_lp);
    }
}

#[derive(PartialEq, Eq)]
struct LabelFingerprint {
    x_quantized: i64,
    y_quantized: i64,
    category_index: u32,
    text: String,
}

#[derive(PartialEq, Eq)]
struct PageFingerprint {
    name: String,
    labels: Vec<LabelFingerprint>,
}

#[derive(PartialEq, Eq)]
struct CategoryFingerprint {
    name: String,
    color_hex: Option<String>,
}

#[derive(PartialEq, Eq)]
struct ProjectFingerprint {
    comment: String,
    categories: Vec<CategoryFingerprint>,
    pages: Vec<PageFingerprint>,
}

fn normalize_lf(s: &str) -> String {
    s.replace("\r\n", "\n").replace('\r', "\n")
}

fn project_fingerprint(
    snapshot: &ProjectSnapshot,
    include_category_colors: bool,
) -> ProjectFingerprint {
    ProjectFingerprint {
        comment: normalize_lf(&snapshot.comment),
        categories: snapshot
            .categories
            .iter()
            .map(|cat| CategoryFingerprint {
                name: cat.name.clone(),
                color_hex: include_category_colors.then(|| cat.color_hex.to_uppercase()),
            })
            .collect(),
        pages: snapshot
            .pages
            .iter()
            .map(|page| PageFingerprint {
                name: page.name.clone(),
                labels: page
                    .labels
                    .iter()
                    .map(|lbl| LabelFingerprint {
                        x_quantized: (lbl.x * 10_000.0).round() as i64,
                        y_quantized: (lbl.y * 10_000.0).round() as i64,
                        category_index: lbl.category_index,
                        text: normalize_lf(&lbl.effective_text),
                    })
                    .collect(),
            })
            .collect(),
    }
}

#[derive(PartialEq, Eq)]
struct ProofreadLabelFingerprint {
    x_quantized: i64,
    y_quantized: i64,
    category_index: u32,
    text: String,
    confirmed: bool,
    deleted: bool,
    origin_index: Option<u32>,
    origin_text: Option<String>,
}

#[derive(PartialEq, Eq)]
struct ProofreadPageFingerprint {
    name: String,
    labels: Vec<ProofreadLabelFingerprint>,
}

#[derive(PartialEq, Eq)]
struct ProofreadProjectFingerprint {
    comment: String,
    categories: Vec<String>,
    pages: Vec<ProofreadPageFingerprint>,
}

fn proofread_project_fingerprint(snapshot: &ProjectSnapshot) -> ProofreadProjectFingerprint {
    ProofreadProjectFingerprint {
        comment: normalize_lf(&snapshot.comment),
        categories: snapshot.categories.iter().map(|c| c.name.clone()).collect(),
        pages: snapshot
            .pages
            .iter()
            .map(|page| ProofreadPageFingerprint {
                name: page.name.clone(),
                labels: page
                    .labels
                    .iter()
                    .map(|lbl| ProofreadLabelFingerprint {
                        x_quantized: (lbl.x * 10_000.0).round() as i64,
                        y_quantized: (lbl.y * 10_000.0).round() as i64,
                        category_index: lbl.category_index,
                        text: normalize_lf(&lbl.effective_text),
                        confirmed: lbl.proofread_confirmed,
                        deleted: lbl.is_deleted,
                        origin_index: lbl.origin_index,
                        origin_text: lbl.origin_text.as_deref().map(normalize_lf),
                    })
                    .collect(),
            })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::CategoryPreset;

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "{}-{}-{}",
            name,
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn infers_project_dir_source_filename_and_format_for_new_and_legacy_layouts() {
        let new_txt = "/tmp/proj/backup/第01话.txt/26-12-20#01-02-03.bak";
        assert_eq!(
            inferred_project_directory_for_backup(new_txt.into()),
            "/tmp/proj"
        );
        assert_eq!(
            inferred_source_filename_for_backup(new_txt.into()).as_deref(),
            Some("第01话.txt")
        );
        assert_eq!(
            inferred_source_format_for_backup(new_txt.into(), DocumentFormat::MeoJson),
            DocumentFormat::LpText
        );

        let legacy = "/tmp/proj/backup/26-12-20#01-02-03.bak";
        assert_eq!(
            inferred_project_directory_for_backup(legacy.into()),
            "/tmp/proj"
        );
        assert_eq!(inferred_source_filename_for_backup(legacy.into()), None);
        assert_eq!(
            inferred_source_format_for_backup(legacy.into(), DocumentFormat::MeoJson),
            DocumentFormat::MeoJson
        );
    }

    #[test]
    fn standard_backup_detects_semantic_diff_and_ignores_identical() {
        let dir = temp_dir("lp-backup-std");
        let txt_path = dir.join("ch01.txt");
        let session = DocumentSession::with_presets_and_pages(
            vec![CategoryPreset {
                name: "框内".into(),
                color_hex: "FF0000".into(),
            }],
            vec!["001.jpg".into()],
            DocumentFormat::LpText,
        )
        .unwrap();
        session
            .add_label(0, 0.2, 0.3, 0, "原文".into())
            .unwrap();
        session
            .save_to_file(txt_path.to_string_lossy().into_owned(), DocumentFormat::LpText)
            .unwrap();
        let baseline = session.snapshot();

        std::thread::sleep(std::time::Duration::from_millis(20));
        let identical_bak = create_standard_backup(
            Arc::clone(&session),
            txt_path.to_string_lossy().into_owned(),
            "26-12-20#01-00-01".into(),
            20,
        )
        .unwrap();
        assert!(Path::new(&identical_bak).exists());
        assert_eq!(
            find_newer_different_backup(txt_path.to_string_lossy().into_owned(), baseline.clone()),
            None
        );

        std::thread::sleep(std::time::Duration::from_millis(20));
        session
            .set_label_translation(0, 0, "改过的原文".into(), false)
            .unwrap();
        let diff_bak = create_standard_backup(
            Arc::clone(&session),
            txt_path.to_string_lossy().into_owned(),
            "26-12-20#01-00-02".into(),
            20,
        )
        .unwrap();
        assert_eq!(
            find_newer_different_backup(txt_path.to_string_lossy().into_owned(), baseline.clone()),
            Some(diff_bak.clone())
        );

        // A newer corrupt .bak must be skipped so the previous valid backup is still surfaced
        std::thread::sleep(std::time::Duration::from_millis(20));
        let corrupt_bak = backup_dir_for_path(&txt_path).join("26-12-20#01-00-03.bak");
        fs::write(&corrupt_bak, "{not valid backup content").unwrap();
        assert_eq!(
            find_newer_different_backup(txt_path.to_string_lossy().into_owned(), baseline),
            Some(diff_bak)
        );

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn ascii_suffix_stripping_is_utf8_safe_and_pruning_ignores_directories() {
        assert_eq!(
            strip_ascii_suffix_ignore_case("26-12-20#01-02-03.PROOFREAD.JSON.BAK", PROOFREAD_BACKUP_JSON_SUFFIX),
            Some("26-12-20#01-02-03")
        );
        // U+212A Kelvin sign lowercases to ASCII 'k' with different UTF-8 byte length; must not match or mis-slice.
        assert_eq!(
            strip_ascii_suffix_ignore_case("26-12-20.proofread.json.ba\u{212A}", PROOFREAD_BACKUP_JSON_SUFFIX),
            None
        );
        assert!(!is_proofread_backup_path(
            "/tmp/26-12-20.proofread.json.ba\u{212A}".into()
        ));

        let dir = temp_dir("lp-backup-prune-dir");
        fs::create_dir(dir.join("nested.bak")).unwrap();
        fs::write(dir.join("a.bak"), "one").unwrap();
        std::thread::sleep(std::time::Duration::from_millis(15));
        fs::write(dir.join("b.bak"), "two").unwrap();

        prune_old_backups_in_dir(&dir, 2);
        // The `nested.bak` directory must not count toward the file quota and evict `a.bak`.
        assert!(dir.join("a.bak").is_file());
        assert!(dir.join("b.bak").is_file());
        assert!(dir.join("nested.bak").is_dir());

        let _ = fs::remove_dir_all(&dir);
    }
}
