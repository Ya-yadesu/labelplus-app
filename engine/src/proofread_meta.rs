use std::fs;
use std::path::{Component, Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::error::EngineError;
use crate::format::write_atomic;

pub(crate) const PROOFREAD_META_SCHEMA_VERSION: u32 = 1;

/// Portable sidecar metadata stored alongside `<project>.proofread.json` as
/// `.<project>.meta.json` so custom companion LP bindings, protected reference
/// translation identity, and 3-way LP sync digests survive folder moves, NAS sync,
/// and cross-device transfers without modifying the SDK v2 JSON schema.
#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct ProofreadProjectMeta {
    #[serde(default = "default_meta_schema_version")]
    pub schema_version: u32,
    #[serde(default)]
    pub companion_lp_path: Option<String>,
    #[serde(default)]
    pub reference_lp_path: Option<String>,
    #[serde(default)]
    pub reference_lp_digest: Option<String>,
    #[serde(default)]
    pub last_synced_lp_digest: Option<String>,
    #[serde(default)]
    pub lp_write_pending: bool,
}

fn default_meta_schema_version() -> u32 {
    PROOFREAD_META_SCHEMA_VERSION
}

impl ProofreadProjectMeta {
    pub(crate) fn new() -> Self {
        Self {
            schema_version: PROOFREAD_META_SCHEMA_VERSION,
            companion_lp_path: None,
            reference_lp_path: None,
            reference_lp_digest: None,
            last_synced_lp_digest: None,
            lp_write_pending: false,
        }
    }
}

/// Companion binding state detected when loading a v2 proofread project.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ProofreadCompanionStatus {
    Bound {
        lp_path: String,
    },
    AmbiguousExistingFile {
        candidate_path: String,
        matches_reference_baseline: bool,
    },
    Unbound,
}

pub(crate) fn meta_path_for(project_path: &Path) -> Option<PathBuf> {
    let file_name = project_path.file_name()?.to_str()?;
    if file_name.is_empty() {
        return None;
    }
    Some(project_path.with_file_name(format!(".{file_name}.meta.json")))
}

pub(crate) fn load_meta(project_path: &Path) -> Option<ProofreadProjectMeta> {
    let path = meta_path_for(project_path)?;
    let raw = fs::read_to_string(path).ok()?;
    serde_json::from_str::<ProofreadProjectMeta>(&raw).ok()
}

pub(crate) fn save_meta(
    project_path: &Path,
    meta: &ProofreadProjectMeta,
) -> Result<(), EngineError> {
    let Some(path) = meta_path_for(project_path) else {
        return Ok(());
    };
    let json = serde_json::to_string_pretty(meta).map_err(|e| EngineError::InvalidFormat {
        message: format!("failed to serialize proofread metadata: {e}"),
    })?;
    write_atomic(&path, json.as_bytes())
}

pub(crate) fn remove_meta(project_path: &Path) {
    if let Some(path) = meta_path_for(project_path) {
        let _ = fs::remove_file(path);
    }
}

/// Encodes `target` relative to `base_dir` when they share a nearby parent so the
/// sidecar stays portable across directory moves, NAS sync, and different machines.
pub(crate) fn encode_portable_path(base_dir: &Path, target: &Path) -> String {
    let norm_base = normalize_lexical(base_dir);
    let norm_target = normalize_lexical(target);
    if let Ok(rel) = norm_target.strip_prefix(&norm_base) {
        if !rel.as_os_str().is_empty() {
            return rel.to_string_lossy().replace('\\', "/");
        }
    }
    if let Some(base_parent) = norm_base.parent() {
        if let Ok(rel) = norm_target.strip_prefix(base_parent) {
            if !rel.as_os_str().is_empty() {
                let mut prefixed = PathBuf::from("..");
                prefixed.push(rel);
                return prefixed.to_string_lossy().replace('\\', "/");
            }
        }
    }
    norm_target.to_string_lossy().into_owned()
}

pub(crate) fn decode_portable_path(base_dir: &Path, stored: &str) -> PathBuf {
    let trimmed = stored.trim();
    let candidate = Path::new(trimmed);
    if candidate.is_absolute() {
        normalize_lexical(candidate)
    } else {
        normalize_lexical(&base_dir.join(candidate))
    }
}

pub(crate) fn normalize_lexical(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for comp in path.components() {
        match comp {
            Component::CurDir => {}
            Component::ParentDir => {
                if matches!(out.components().next_back(), Some(Component::Normal(_))) {
                    out.pop();
                } else {
                    out.push(comp);
                }
            }
            other => out.push(other),
        }
    }
    out
}

pub(crate) fn paths_refer_to_same_file(a: &Path, b: &Path) -> bool {
    if normalize_lexical(a) == normalize_lexical(b) {
        return true;
    }
    match (fs::canonicalize(a), fs::canonicalize(b)) {
        (Ok(ca), Ok(cb)) => ca == cb,
        _ => false,
    }
}

/// Detects an associated `.proofread.json` project in the same directory when opening a `.txt` file.
/// Priority:
/// 1) A project whose portable `.meta.json` sidecar explicitly binds `companion_lp_path` to `txt_path`
///    (never matching a project whose `reference_lp_path` is `txt_path`).
/// 2) A same-stem `<stem>.proofread.json` project that does not treat `txt_path` as its read-only
///    reference or bind a different companion LP.
#[uniffi::export]
pub fn detect_companion_proofread_project(txt_path: String) -> Option<String> {
    let target = Path::new(&txt_path);
    if !crate::format::has_extension_ignore_ascii_case(target, "txt") {
        return None;
    }
    let dir = target.parent()?;
    let entries = fs::read_dir(dir).ok()?;

    let mut projects: Vec<PathBuf> = entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|name| {
                    !name.starts_with('.') && name.to_lowercase().ends_with(".proofread.json")
                })
        })
        .collect();
    projects.sort_by(|a, b| {
        let an = a.file_name().and_then(|n| n.to_str()).unwrap_or("");
        let bn = b.file_name().and_then(|n| n.to_str()).unwrap_or("");
        crate::picture_match::natural_compare(an, bn)
    });

    let expected_same_stem = target
        .file_stem()
        .and_then(|s| s.to_str())
        .map(|stem| format!("{stem}.proofread.json").to_lowercase())
        .unwrap_or_default();

    let mut same_stem_candidate: Option<PathBuf> = None;

    for proj_path in projects {
        let is_valid = fs::read_to_string(&proj_path)
            .map(|c| crate::format::is_proofread_json(&c))
            .unwrap_or(false);
        if !is_valid {
            continue;
        }
        let meta = load_meta(&proj_path);
        let ref_path = meta
            .as_ref()
            .and_then(|m| m.reference_lp_path.as_deref())
            .filter(|s| !s.trim().is_empty())
            .map(|raw| decode_portable_path(dir, raw));
        if ref_path
            .as_deref()
            .is_some_and(|r| paths_refer_to_same_file(r, target))
        {
            continue;
        }
        let comp_path = meta
            .as_ref()
            .and_then(|m| m.companion_lp_path.as_deref())
            .filter(|s| !s.trim().is_empty())
            .map(|raw| decode_portable_path(dir, raw));
        if comp_path
            .as_deref()
            .is_some_and(|c| paths_refer_to_same_file(c, target))
        {
            return Some(proj_path.to_string_lossy().into_owned());
        }
        let proj_name_lower = proj_path
            .file_name()
            .and_then(|n| n.to_str())
            .map(|s| s.to_lowercase())
            .unwrap_or_default();
        if proj_name_lower == expected_same_stem && comp_path.is_none() {
            same_stem_candidate = Some(proj_path);
        }
    }

    same_stem_candidate.map(|p| p.to_string_lossy().into_owned())
}

pub(crate) fn normalize_lp_for_digest(raw: &str) -> String {
    raw.strip_prefix('\u{FEFF}')
        .unwrap_or(raw)
        .replace("\r\n", "\n")
        .replace('\r', "\n")
}

/// Self-contained FIPS 180-4 SHA-256 hex digest (zero external crates).
pub(crate) fn sha256_hex(data: &[u8]) -> String {
    const K: [u32; 64] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
        0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
        0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
        0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
        0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
        0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
        0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
        0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
        0xc67178f2,
    ];

    let mut h: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];

    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut padded = Vec::with_capacity(data.len() + 72);
    padded.extend_from_slice(data);
    padded.push(0x80);
    while (padded.len() % 64) != 56 {
        padded.push(0);
    }
    padded.extend_from_slice(&bit_len.to_be_bytes());

    for chunk in padded.chunks_exact(64) {
        let mut w = [0u32; 64];
        for (i, word) in chunk.chunks_exact(4).enumerate() {
            w[i] = u32::from_be_bytes([word[0], word[1], word[2], word[3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }

        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut hh] = h;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = hh
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);

            hh = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }

        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
        h[5] = h[5].wrapping_add(f);
        h[6] = h[6].wrapping_add(g);
        h[7] = h[7].wrapping_add(hh);
    }

    let mut hex = String::with_capacity(64);
    for word in h {
        use std::fmt::Write;
        let _ = write!(&mut hex, "{word:08x}");
    }
    hex
}

#[cfg(test)]
mod tests {
    use crate::{DocumentSession, ProofreadCompanionStatus};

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
    fn r1_portable_sidecar_survives_directory_move_and_blocks_ambiguous_reference_overwrite() {
        let root = proofread_temp_dir("lp-r1-portable");
        let dir_a = root.join("vol_a");
        let dir_b = root.join("vol_b");
        std::fs::create_dir_all(&dir_a).unwrap();

        let ref_a = dir_a.join("第01话.txt");
        let proj_a = dir_a.join("第01话.proofread.json");
        let comp_a = dir_a.join("第01话_校对.txt");
        std::fs::write(&ref_a, PROOFREAD_LP).unwrap();

        // Create independent-named project with protected reference path
        let session = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            proj_a.to_string_lossy().into_owned(),
            comp_a.to_string_lossy().into_owned(),
            Some(ref_a.to_string_lossy().into_owned()),
            Vec::new(),
            false,
        )
        .unwrap();
        // Refuses to retarget companion onto original reference
        assert!(session
            .set_proofread_companion_lp_path(ref_a.to_string_lossy().into_owned())
            .is_err());

        // Move entire directory vol_a -> vol_b (simulating folder move / NAS sync / another Mac)
        std::fs::rename(&dir_a, &dir_b).unwrap();
        let proj_b = dir_b.join("第01话.proofread.json");
        let comp_b = dir_b.join("第01话_校对.txt");
        let ref_b = dir_b.join("第01话.txt");

        let reopened =
            DocumentSession::from_proofread_file(proj_b.to_string_lossy().into_owned()).unwrap();
        assert_eq!(
            reopened.proofread_companion_status(),
            ProofreadCompanionStatus::Bound {
                lp_path: comp_b.to_string_lossy().into_owned(),
            }
        );
        assert_eq!(
            reopened.proofread_reference_lp_path().as_deref(),
            Some(ref_b.to_string_lossy().as_ref())
        );
        // Reference protection still blocks overwriting 第01话.txt even in the moved folder!
        assert!(reopened
            .set_proofread_companion_lp_path(ref_b.to_string_lossy().into_owned())
            .is_err());
        assert!(reopened
            .export_proofread_lp_copy_with_overwrite(ref_b.to_string_lossy().into_owned(), true)
            .is_err());

        // Now remove the sidecar meta (simulating standalone JSON sent without sidecar + wiped UserDefaults)
        crate::proofread_meta::remove_meta(&proj_b);
        let standalone =
            DocumentSession::from_proofread_file(proj_b.to_string_lossy().into_owned()).unwrap();
        // Must detect existing 第01话.txt as ambiguous reference baseline and refuse to auto-bind or overwrite it!
        assert_eq!(
            standalone.proofread_companion_status(),
            ProofreadCompanionStatus::AmbiguousExistingFile {
                candidate_path: ref_b.to_string_lossy().into_owned(),
                matches_reference_baseline: true,
            }
        );
        assert_eq!(standalone.proofread_companion_lp_path(), None);
        assert!(standalone.save_proofread().is_err());
        assert_eq!(std::fs::read_to_string(&ref_b).unwrap(), PROOFREAD_LP);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn detects_companion_proofread_project_by_sidecar_and_same_stem_while_excluding_reference() {
        let dir = proofread_temp_dir("lp-detect-companion");
        let ref_txt = dir.join("ch01.txt");
        let comp_txt = dir.join("ch01_校对.txt");
        let proj = dir.join("ch01.proofread.json");
        std::fs::write(&ref_txt, PROOFREAD_LP).unwrap();

        let _session = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            proj.to_string_lossy().into_owned(),
            comp_txt.to_string_lossy().into_owned(),
            Some(ref_txt.to_string_lossy().into_owned()),
            Vec::new(),
            false,
        )
        .unwrap();

        // 1. Companion .txt resolves to the bound project via sidecar
        assert_eq!(
            super::detect_companion_proofread_project(comp_txt.to_string_lossy().into_owned()),
            Some(proj.to_string_lossy().into_owned())
        );
        // 2. Read-only reference .txt is strictly excluded even though it shares the same stem
        assert_eq!(
            super::detect_companion_proofread_project(ref_txt.to_string_lossy().into_owned()),
            None
        );

        // 3. Without sidecar metadata, same-stem .txt falls back to <stem>.proofread.json
        crate::proofread_meta::remove_meta(&proj);
        assert_eq!(
            super::detect_companion_proofread_project(ref_txt.to_string_lossy().into_owned()),
            Some(proj.to_string_lossy().into_owned())
        );
        assert_eq!(
            super::detect_companion_proofread_project(comp_txt.to_string_lossy().into_owned()),
            None
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}
