use std::collections::{HashMap, HashSet};

use crate::diff::{AMBIGUOUS_COST_THRESHOLD, match_labels};
use crate::error::EngineError;
use crate::format::load_lp_text;
use crate::model::{LabelLayer, LabelSnapshot};
use crate::proofread_com;
use crate::proofread_state::ProofreadState;

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ReconcileStatus {
    NoDrift,
    AutoApplicable,
    NeedsReview,
    StructuralConflict,
    StaleCompanionLp,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ReconcileChangeKind {
    TextModified,
    Moved,
    CategoryChanged,
    TextAndMoved,
    Deleted,
    Added,
    Ambiguous,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ReconcileChangeItem {
    pub id: u32,
    pub page_index: u32,
    pub page_name: String,
    pub kind: ReconcileChangeKind,
    pub ambiguous: bool,
    pub match_cost: Option<f64>,
    pub existing_label_index: Option<u32>,
    pub existing_display_number: Option<u32>,
    pub existing_text: Option<String>,
    pub existing_x: Option<f64>,
    pub existing_y: Option<f64>,
    pub existing_category_index: Option<u32>,
    pub existing_category_name: Option<String>,
    pub external_display_number: Option<u32>,
    pub external_text: Option<String>,
    pub external_x: Option<f64>,
    pub external_y: Option<f64>,
    pub external_category_index: Option<u32>,
    pub external_category_name: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ReconcileReport {
    pub status: ReconcileStatus,
    pub base_revision: u64,
    pub stale_reason: Option<String>,
    pub structural_reasons: Vec<String>,
    pub changes: Vec<ReconcileChangeItem>,
    pub visible_label_count: u32,
    pub auto_accept_limit: u32,
    pub external_lp_path: Option<String>,
}

fn normalize_newlines(input: &str) -> String {
    input
        .strip_prefix('\u{FEFF}')
        .unwrap_or(input)
        .replace("\r\n", "\n")
        .replace('\r', "\n")
}

fn quantize_4(v: f64) -> i64 {
    (v * 10_000.0).round() as i64
}

fn compute_auto_accept_limit(visible_label_count: u32) -> u32 {
    let ten_percent = ((visible_label_count as f64) * 0.10).floor() as u32;
    ten_percent.min(10).max(3)
}

/// Compares the proofread project's flattened LP output against an external LP text file
/// using normalized 4-decimal LP semantics, structural guards, and cost-aware label matching.
///
/// `allow_auto_apply` should only be `true` when 3-way digest verification confirms the
/// drift came exclusively from external edits to the companion LP (never when JSON is newer
/// or provenance is ambiguous).
pub(crate) fn analyze_external_lp(
    state: &ProofreadState,
    external_lp_raw: &str,
    external_lp_path: Option<String>,
    allow_auto_apply: bool,
) -> Result<ReconcileReport, EngineError> {
    let base_revision = state.revision;
    let project_lp = normalize_newlines(&state.export_lp_text()?);
    let external_lp = normalize_newlines(external_lp_raw);

    let proj_page_count = proofread_com::page_count(&state.project);
    let mut visible_label_count = 0u32;
    for p_idx in 0..proj_page_count {
        let count = proofread_com::proofread_count(&state.project, p_idx)?;
        for l_idx in 0..count {
            if !proofread_com::proofread_label(&state.project, p_idx, l_idx)?.deleted {
                visible_label_count += 1;
            }
        }
    }
    let auto_accept_limit = compute_auto_accept_limit(visible_label_count);

    // Fast path: normalized LP strings match byte-for-byte -> zero drift.
    if project_lp == external_lp {
        return Ok(ReconcileReport {
            status: ReconcileStatus::NoDrift,
            base_revision,
            stale_reason: None,
            structural_reasons: Vec::new(),
            changes: Vec::new(),
            visible_label_count,
            auto_accept_limit,
            external_lp_path,
        });
    }

    let external_loaded = load_lp_text(&external_lp)?;
    let ext_project = &external_loaded.project;

    // 1. Structural check: Categories aligned by name set (ignoring order, rejecting duplicates or set diffs)
    let proj_cat_count = proofread_com::category_count(&state.project);
    let mut proj_cat_names: Vec<String> = Vec::with_capacity(proj_cat_count as usize);
    let mut proj_cat_by_name: HashMap<String, u32> = HashMap::with_capacity(proj_cat_count as usize);
    let mut structural_reasons: Vec<String> = Vec::new();

    for idx in 0..proj_cat_count {
        let name = proofread_com::category_name(&state.project, idx).unwrap_or_default();
        if proj_cat_by_name.insert(name.clone(), idx).is_some() {
            structural_reasons.push(format!("工程内存在重复分组「{name}」"));
        }
        proj_cat_names.push(name);
    }

    let mut ext_cat_to_proj_cat: HashMap<u32, u32> = HashMap::new();
    let mut ext_seen_cats: HashSet<String> = HashSet::new();
    for (ext_idx, ext_name) in ext_project.categories.iter().enumerate() {
        if !ext_seen_cats.insert(ext_name.clone()) {
            structural_reasons.push(format!("外部 LP 存在重复分组「{ext_name}」"));
            continue;
        }
        if let Some(&proj_idx) = proj_cat_by_name.get(ext_name) {
            ext_cat_to_proj_cat.insert(ext_idx as u32, proj_idx);
        } else {
            structural_reasons.push(format!("外部 LP 新增或重命名了分组「{ext_name}」"));
        }
    }
    for proj_name in &proj_cat_names {
        if !ext_seen_cats.contains(proj_name) {
            structural_reasons.push(format!("外部 LP 删除了工程分组「{proj_name}」"));
        }
    }

    // 2. Structural check: Pages must have identical names in identical order
    let mut proj_page_names: Vec<String> = Vec::with_capacity(proj_page_count as usize);
    for p_idx in 0..proj_page_count {
        proj_page_names.push(proofread_com::page_name(&state.project, p_idx)?);
    }
    let ext_page_names: Vec<String> = ext_project
        .pages
        .iter()
        .map(|p| p.read().unwrap_or_else(|e| e.into_inner()).name.clone())
        .collect();

    if proj_page_names != ext_page_names {
        let proj_set: HashSet<&str> = proj_page_names.iter().map(String::as_str).collect();
        let ext_set: HashSet<&str> = ext_page_names.iter().map(String::as_str).collect();
        let added_pages: Vec<&str> = ext_page_names
            .iter()
            .map(String::as_str)
            .filter(|n| !proj_set.contains(*n))
            .collect();
        let removed_pages: Vec<&str> = proj_page_names
            .iter()
            .map(String::as_str)
            .filter(|n| !ext_set.contains(*n))
            .collect();
        if !added_pages.is_empty() {
            structural_reasons.push(format!(
                "外部 LP 新增页面：{}",
                added_pages.iter().copied().take(5).collect::<Vec<_>>().join("、")
            ));
        }
        if !removed_pages.is_empty() {
            structural_reasons.push(format!(
                "外部 LP 删除或重命名页面：{}",
                removed_pages.iter().copied().take(5).collect::<Vec<_>>().join("、")
            ));
        }
        if added_pages.is_empty() && removed_pages.is_empty() {
            structural_reasons.push("外部 LP 调整了页面顺序".to_string());
        }
    }

    if !structural_reasons.is_empty() {
        return Ok(ReconcileReport {
            status: ReconcileStatus::StructuralConflict,
            base_revision,
            stale_reason: None,
            structural_reasons,
            changes: Vec::new(),
            visible_label_count,
            auto_accept_limit,
            external_lp_path,
        });
    }

    // 3. Per-page label alignment in project category index space
    let proj_cat_map: HashMap<u32, &str> = proj_cat_names
        .iter()
        .enumerate()
        .map(|(i, name)| (i as u32, name.as_str()))
        .collect();

    let mut changes: Vec<ReconcileChangeItem> = Vec::new();
    let mut next_change_id = 0u32;

    for p_idx in 0..proj_page_count {
        let page_name = &proj_page_names[p_idx as usize];
        let raw_count = proofread_com::proofread_count(&state.project, p_idx)?;

        // Active (non-deleted) proofread labels only — soft-deleted labels are absent from flattened LP.
        let mut active_raw_indices: Vec<u32> = Vec::new();
        let mut active_snapshots: Vec<LabelSnapshot> = Vec::new();
        let mut display_seq = 0u32;
        for raw_idx in 0..raw_count {
            let view = proofread_com::proofread_label(&state.project, p_idx, raw_idx)?;
            if view.deleted {
                continue;
            }
            display_seq += 1;
            active_raw_indices.push(raw_idx);
            let normalized_text = normalize_newlines(&view.text);
            active_snapshots.push(LabelSnapshot {
                index: display_seq - 1,
                runtime_id: display_seq as u64,
                x: view.x,
                y: view.y,
                category_index: view.category_index,
                translation: normalized_text.clone(),
                proofread_text: String::new(),
                proofread_confirmed: view.confirmed,
                effective_text: normalized_text,
                layer: LabelLayer::Proofread,
                origin_index: None,
                origin_x: None,
                origin_y: None,
                origin_category_index: None,
                origin_text: None,
                is_deleted: false,
            });
        }

        let ext_page = ext_project.pages[p_idx as usize]
            .read()
            .unwrap_or_else(|e| e.into_inner());
        let mut ext_snapshots: Vec<LabelSnapshot> = Vec::with_capacity(ext_page.labels.len());
        for (ext_idx, lbl_lock) in ext_page.labels.iter().enumerate() {
            let lbl = lbl_lock.read().unwrap_or_else(|e| e.into_inner());
            let remapped_cat = *ext_cat_to_proj_cat
                .get(&lbl.category_index)
                .unwrap_or(&0);
            let normalized_text = normalize_newlines(lbl.effective_text());
            ext_snapshots.push(LabelSnapshot {
                index: ext_idx as u32,
                runtime_id: (ext_idx + 1) as u64,
                x: lbl.x,
                y: lbl.y,
                category_index: remapped_cat,
                translation: normalized_text.clone(),
                proofread_text: String::new(),
                proofread_confirmed: false,
                effective_text: normalized_text,
                layer: LabelLayer::Translation,
                origin_index: None,
                origin_x: None,
                origin_y: None,
                origin_category_index: None,
                origin_text: None,
                is_deleted: false,
            });
        }

        let pairs = match_labels(&active_snapshots, &ext_snapshots, &proj_cat_map, &proj_cat_map);
        let mut matched_proj: HashSet<usize> = HashSet::new();
        let mut matched_ext: HashSet<usize> = HashSet::new();

        for pair in pairs {
            matched_proj.insert(pair.reference_index);
            matched_ext.insert(pair.candidate_index);

            let proj_lbl = &active_snapshots[pair.reference_index];
            let ext_lbl = &ext_snapshots[pair.candidate_index];
            let raw_idx = active_raw_indices[pair.reference_index];

            let text_changed = proj_lbl.effective_text != ext_lbl.effective_text;
            let pos_changed = quantize_4(proj_lbl.x) != quantize_4(ext_lbl.x)
                || quantize_4(proj_lbl.y) != quantize_4(ext_lbl.y);
            let cat_changed = proj_lbl.category_index != ext_lbl.category_index;

            if !text_changed && !pos_changed && !cat_changed {
                continue;
            }

            let ambiguous = pair.cost >= AMBIGUOUS_COST_THRESHOLD;
            let kind = if ambiguous {
                ReconcileChangeKind::Ambiguous
            } else if (text_changed && (pos_changed || cat_changed)) || (pos_changed && cat_changed)
            {
                ReconcileChangeKind::TextAndMoved
            } else if text_changed {
                ReconcileChangeKind::TextModified
            } else if pos_changed {
                ReconcileChangeKind::Moved
            } else {
                ReconcileChangeKind::CategoryChanged
            };

            changes.push(ReconcileChangeItem {
                id: next_change_id,
                page_index: p_idx,
                page_name: page_name.clone(),
                kind,
                ambiguous,
                match_cost: Some(pair.cost),
                existing_label_index: Some(raw_idx),
                existing_display_number: Some(pair.reference_index as u32 + 1),
                existing_text: Some(proj_lbl.effective_text.clone()),
                existing_x: Some(proj_lbl.x),
                existing_y: Some(proj_lbl.y),
                existing_category_index: Some(proj_lbl.category_index),
                existing_category_name: proj_cat_map
                    .get(&proj_lbl.category_index)
                    .map(|s| (*s).to_string()),
                external_display_number: Some(pair.candidate_index as u32 + 1),
                external_text: Some(ext_lbl.effective_text.clone()),
                external_x: Some(ext_lbl.x),
                external_y: Some(ext_lbl.y),
                external_category_index: Some(ext_lbl.category_index),
                external_category_name: proj_cat_map
                    .get(&ext_lbl.category_index)
                    .map(|s| (*s).to_string()),
            });
            next_change_id += 1;
        }

        // Unmatched active project labels -> Deleted in external LP
        for (active_idx, proj_lbl) in active_snapshots.iter().enumerate() {
            if matched_proj.contains(&active_idx) {
                continue;
            }
            let raw_idx = active_raw_indices[active_idx];
            changes.push(ReconcileChangeItem {
                id: next_change_id,
                page_index: p_idx,
                page_name: page_name.clone(),
                kind: ReconcileChangeKind::Deleted,
                ambiguous: false,
                match_cost: None,
                existing_label_index: Some(raw_idx),
                existing_display_number: Some(active_idx as u32 + 1),
                existing_text: Some(proj_lbl.effective_text.clone()),
                existing_x: Some(proj_lbl.x),
                existing_y: Some(proj_lbl.y),
                existing_category_index: Some(proj_lbl.category_index),
                existing_category_name: proj_cat_map
                    .get(&proj_lbl.category_index)
                    .map(|s| (*s).to_string()),
                external_display_number: None,
                external_text: None,
                external_x: None,
                external_y: None,
                external_category_index: None,
                external_category_name: None,
            });
            next_change_id += 1;
        }

        // Unmatched external labels -> Added in external LP
        for (ext_idx, ext_lbl) in ext_snapshots.iter().enumerate() {
            if matched_ext.contains(&ext_idx) {
                continue;
            }
            changes.push(ReconcileChangeItem {
                id: next_change_id,
                page_index: p_idx,
                page_name: page_name.clone(),
                kind: ReconcileChangeKind::Added,
                ambiguous: false,
                match_cost: None,
                existing_label_index: None,
                existing_display_number: None,
                existing_text: None,
                existing_x: None,
                existing_y: None,
                existing_category_index: None,
                existing_category_name: None,
                external_display_number: Some(ext_idx as u32 + 1),
                external_text: Some(ext_lbl.effective_text.clone()),
                external_x: Some(ext_lbl.x),
                external_y: Some(ext_lbl.y),
                external_category_index: Some(ext_lbl.category_index),
                external_category_name: proj_cat_map
                    .get(&ext_lbl.category_index)
                    .map(|s| (*s).to_string()),
            });
            next_change_id += 1;
        }
    }

    // If external file only had harmless formatting/ordering differences -> treat as NoDrift.
    if changes.is_empty() {
        return Ok(ReconcileReport {
            status: ReconcileStatus::NoDrift,
            base_revision,
            stale_reason: None,
            structural_reasons: Vec::new(),
            changes: Vec::new(),
            visible_label_count,
            auto_accept_limit,
            external_lp_path,
        });
    }

    // R3: Conservative review policy — unmatched Added/Deleted changes (including severely moved +
    // rewritten labels whose match cost >= MAX_MATCH_COST) ALWAYS require manual review so we never
    // silently break origin bindings or confirmation state.
    let requires_manual_review = !allow_auto_apply
        || changes.iter().any(|c| {
            c.ambiguous
                || matches!(
                    c.kind,
                    ReconcileChangeKind::Added | ReconcileChangeKind::Deleted
                )
        });
    let status = if !requires_manual_review && changes.len() <= auto_accept_limit as usize {
        ReconcileStatus::AutoApplicable
    } else {
        ReconcileStatus::NeedsReview
    };

    Ok(ReconcileReport {
        status,
        base_revision,
        stale_reason: None,
        structural_reasons: Vec::new(),
        changes,
        visible_label_count,
        auto_accept_limit,
        external_lp_path,
    })
}
