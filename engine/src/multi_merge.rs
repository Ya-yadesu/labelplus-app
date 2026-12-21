use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use crate::error::EngineError;
use crate::model::{CategoryPreset, DocumentFormat, ProjectSnapshot};
use crate::picture_match::natural_sort_strings;
use crate::session::DocumentSession;

#[derive(Clone, Debug, uniffi::Record)]
pub struct MergeSourceInput {
    pub source_id: String,
    pub file_name: String,
    pub snapshot: ProjectSnapshot,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, uniffi::Record)]
pub struct MergeCandidateRef {
    pub source_id: String,
    pub page_index: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MergeSlotSelection {
    pub image_name: String,
    pub selected_candidate: Option<MergeCandidateRef>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MergeTranslationCandidate {
    pub source_id: String,
    pub page_index: u32,
    pub source_file_name: String,
    pub page_name_in_source: String,
    pub label_count: u32,
    pub first_line_preview: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MergeImageSlot {
    pub image_name: String,
    pub is_on_disk: bool,
    pub candidates: Vec<MergeTranslationCandidate>,
    pub selected_candidate: Option<MergeCandidateRef>,
    pub has_same_source_multiple_matches: bool,
    pub has_conflict: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MultiMergePlanResult {
    pub disk_slots: Vec<MergeImageSlot>,
    pub extra_slots: Vec<MergeImageSlot>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MergeTargetSlot {
    pub image_name: String,
    pub selected_candidate: Option<MergeCandidateRef>,
}

/// Normalizes a full relative page path (unifies `\` -> `/`, trims leading `./` & `/`, lowercases).
#[uniffi::export]
pub fn normalize_merge_relative_path(raw_name: String) -> String {
    normalize_rel_path(&raw_name)
}

/// Normalizes a page name to its lowercased basename (handles Windows backslash paths like `sub\001.jpg`).
#[uniffi::export]
pub fn normalize_merge_basename(raw_name: String) -> String {
    normalize_base_name(&raw_name)
}

fn normalize_rel_path(raw_name: &str) -> String {
    let unified = raw_name.trim().replace('\\', "/");
    let parts: Vec<&str> = unified
        .split('/')
        .filter(|seg| !seg.is_empty() && *seg != ".")
        .collect();
    parts.join("/").to_lowercase()
}

fn normalize_base_name(raw_name: &str) -> String {
    let rel = normalize_rel_path(raw_name);
    rel.rsplit('/').next().unwrap_or("").to_string()
}

fn make_slot(
    image_name: String,
    is_on_disk: bool,
    candidates: Vec<MergeTranslationCandidate>,
    selected_candidate: Option<MergeCandidateRef>,
) -> MergeImageSlot {
    let unique_sources: HashSet<&str> = candidates.iter().map(|c| c.source_id.as_str()).collect();
    let has_same_source_multiple_matches = unique_sources.len() < candidates.len();
    let non_empty_count = candidates.iter().filter(|c| c.label_count > 0).count();
    let has_conflict = non_empty_count > 1
        || (candidates.len() > 1 && non_empty_count == 0)
        || has_same_source_multiple_matches;

    MergeImageSlot {
        image_name,
        is_on_disk,
        candidates,
        selected_candidate,
        has_same_source_multiple_matches,
        has_conflict,
    }
}

fn resolve_default_selection(
    image_name: &str,
    candidates: &[MergeTranslationCandidate],
    existing_map: &HashMap<&str, Option<&MergeCandidateRef>>,
) -> Option<MergeCandidateRef> {
    if let Some(existing_entry) = existing_map.get(image_name) {
        match existing_entry {
            Some(kept) => {
                if candidates
                    .iter()
                    .any(|c| c.source_id == kept.source_id && c.page_index == kept.page_index)
                {
                    return Some((*kept).clone());
                }
            }
            None => return None,
        }
    }
    if let Some(non_empty) = candidates.iter().find(|c| c.label_count > 0) {
        return Some(MergeCandidateRef {
            source_id: non_empty.source_id.clone(),
            page_index: non_empty.page_index,
        });
    }
    candidates.first().map(|c| MergeCandidateRef {
        source_id: c.source_id.clone(),
        page_index: c.page_index,
    })
}

/// Pure alignment plan builder mapping `disk_images` to matching pages across `sources`.
/// Matching priority:
/// 1. Exact normalized relative path match (for flat disk names where `rel_key == base_key`,
///    also includes basename matches such as `sub\1.jpg`).
/// 2. Basename fallback (retaining all matching pages as distinct page-level candidates).
#[uniffi::export]
pub fn build_multi_merge_plan(
    disk_images: Vec<String>,
    sources: Vec<MergeSourceInput>,
    existing_selections: Vec<MergeSlotSelection>,
) -> MultiMergePlanResult {
    let mut candidates_by_rel: HashMap<String, Vec<MergeTranslationCandidate>> = HashMap::new();
    let mut candidates_by_base: HashMap<String, Vec<MergeTranslationCandidate>> = HashMap::new();
    let mut all_source_pages: Vec<(String, String, MergeTranslationCandidate)> = Vec::new();

    for source in &sources {
        for (page_idx, page) in source.snapshot.pages.iter().enumerate() {
            let rel_key = normalize_rel_path(&page.name);
            let base_key = normalize_base_name(&page.name);
            let active_label_count = page.labels.iter().filter(|lbl| !lbl.is_deleted).count() as u32;
            let first_line_preview: String = page
                .labels
                .iter()
                .filter(|lbl| !lbl.is_deleted)
                .find_map(|lbl| {
                    let trimmed = lbl.effective_text.trim();
                    if trimmed.is_empty() {
                        None
                    } else {
                        Some(
                            trimmed
                                .replace("\r\n", "\n")
                                .replace('\r', "\n")
                                .replace('\n', " ↵ "),
                        )
                    }
                })
                .unwrap_or_default()
                .chars()
                .take(48)
                .collect();

            let candidate = MergeTranslationCandidate {
                source_id: source.source_id.clone(),
                page_index: page_idx as u32,
                source_file_name: source.file_name.clone(),
                page_name_in_source: page.name.clone(),
                label_count: active_label_count,
                first_line_preview,
            };

            candidates_by_rel
                .entry(rel_key.clone())
                .or_default()
                .push(candidate.clone());
            candidates_by_base
                .entry(base_key)
                .or_default()
                .push(candidate.clone());
            all_source_pages.push((rel_key, page.name.clone(), candidate));
        }
    }

    let existing_map: HashMap<&str, Option<&MergeCandidateRef>> = existing_selections
        .iter()
        .map(|sel| (sel.image_name.as_str(), sel.selected_candidate.as_ref()))
        .collect();

    let mut consumed_candidates: HashSet<(String, u32)> = HashSet::new();
    let disk_slots: Vec<MergeImageSlot> = disk_images
        .into_iter()
        .map(|image_name| {
            let rel_key = normalize_rel_path(&image_name);
            let base_key = normalize_base_name(&image_name);
            let cands = if let Some(exact_rel) = candidates_by_rel.get(&rel_key) {
                if rel_key == base_key {
                    candidates_by_base
                        .get(&base_key)
                        .cloned()
                        .unwrap_or_else(|| exact_rel.clone())
                } else {
                    exact_rel.clone()
                }
            } else {
                candidates_by_base
                    .get(&base_key)
                    .cloned()
                    .unwrap_or_default()
            };
            for c in &cands {
                consumed_candidates.insert((c.source_id.clone(), c.page_index));
            }
            let selected = resolve_default_selection(&image_name, &cands, &existing_map);
            make_slot(image_name, true, cands, selected)
        })
        .collect();

    let mut extra_names_by_rel: HashMap<String, String> = HashMap::new();
    let mut extra_candidates_by_rel: HashMap<String, Vec<MergeTranslationCandidate>> = HashMap::new();
    for (rel_key, page_name, candidate) in all_source_pages {
        if consumed_candidates.contains(&(candidate.source_id.clone(), candidate.page_index)) {
            continue;
        }
        extra_names_by_rel
            .entry(rel_key.clone())
            .or_insert(page_name);
        extra_candidates_by_rel
            .entry(rel_key)
            .or_default()
            .push(candidate);
    }

    let sorted_extra_names = natural_sort_strings(extra_names_by_rel.into_values().collect());
    let extra_slots: Vec<MergeImageSlot> = sorted_extra_names
        .into_iter()
        .map(|page_name| {
            let rel_key = normalize_rel_path(&page_name);
            let cands = extra_candidates_by_rel
                .remove(&rel_key)
                .unwrap_or_default();
            let selected = resolve_default_selection(&page_name, &cands, &existing_map);
            make_slot(page_name, false, cands, selected)
        })
        .collect();

    MultiMergePlanResult {
        disk_slots,
        extra_slots,
    }
}

/// Merges the selected slots into a brand-new `DocumentSession`, unifying categories by name,
/// remapping every label's `category_index` in O(1), merging unique non-empty comments,
/// and marking the session recovered (dirty) with `default_format`.
#[uniffi::export]
pub fn build_merged_document_session(
    sources: Vec<MergeSourceInput>,
    target_slots: Vec<MergeTargetSlot>,
    presets: Vec<CategoryPreset>,
    default_format: DocumentFormat,
) -> Result<Arc<DocumentSession>, EngineError> {
    if target_slots.is_empty() {
        return Err(EngineError::InvalidArgument {
            message: "no pages to merge".into(),
        });
    }

    let source_by_id: HashMap<&str, &MergeSourceInput> = sources
        .iter()
        .map(|s| (s.source_id.as_str(), s))
        .collect();

    // 1. Unify categories across all sources (preserving order & matching preset colors).
    let preset_color_by_name: HashMap<&str, &str> = presets
        .iter()
        .map(|p| (p.name.trim(), p.color_hex.as_str()))
        .collect();

    let mut unified_presets: Vec<CategoryPreset> = Vec::new();
    let mut cat_index_by_name: HashMap<String, u32> = HashMap::new();

    for source in &sources {
        for cat in &source.snapshot.categories {
            let name = cat.name.trim();
            if name.is_empty() || cat_index_by_name.contains_key(name) {
                continue;
            }
            let idx = unified_presets.len() as u32;
            cat_index_by_name.insert(name.to_string(), idx);
            let color_hex = preset_color_by_name
                .get(name)
                .map(|s| (*s).to_string())
                .unwrap_or_else(|| cat.color_hex.clone());
            unified_presets.push(CategoryPreset {
                name: name.to_string(),
                color_hex,
            });
        }
    }
    if unified_presets.is_empty() {
        for (idx, preset) in presets.iter().enumerate() {
            cat_index_by_name.insert(preset.name.trim().to_string(), idx as u32);
        }
        unified_presets = presets;
    }

    // Precompute per-source category index remap tables once.
    let mut category_remap_by_source: HashMap<&str, HashMap<u32, u32>> =
        HashMap::with_capacity(sources.len());
    for source in &sources {
        let mut remap = HashMap::with_capacity(source.snapshot.categories.len());
        for cat in &source.snapshot.categories {
            let name = cat.name.trim();
            let mapped = cat_index_by_name.get(name).copied().unwrap_or(0);
            remap.insert(cat.index, mapped);
        }
        category_remap_by_source.insert(source.source_id.as_str(), remap);
    }

    let page_names: Vec<String> = target_slots.iter().map(|s| s.image_name.clone()).collect();
    let session = DocumentSession::with_presets_and_pages(
        unified_presets,
        page_names,
        default_format,
    )?;

    // 2. Merge unique non-empty project comments.
    let mut seen_comments: HashSet<String> = HashSet::new();
    let mut merged_comments: Vec<String> = Vec::new();
    for source in &sources {
        let trimmed = source.snapshot.comment.trim();
        if !trimmed.is_empty() && seen_comments.insert(trimmed.to_string()) {
            merged_comments.push(trimmed.to_string());
        }
    }
    if !merged_comments.is_empty() {
        session.set_comment(merged_comments.join("\n"))?;
    }

    // 3. Populate labels for each page directly via O(1) page_index & precomputed category remap.
    for (page_idx, slot) in target_slots.iter().enumerate() {
        let Some(ref cand_ref) = slot.selected_candidate else {
            continue;
        };
        let Some(source) = source_by_id.get(cand_ref.source_id.as_str()) else {
            continue;
        };
        let src_page_idx = cand_ref.page_index as usize;
        let Some(source_page) = source.snapshot.pages.get(src_page_idx) else {
            continue;
        };
        let remap = category_remap_by_source.get(source.source_id.as_str());
        for label in &source_page.labels {
            if label.is_deleted {
                continue;
            }
            let target_cat = remap
                .and_then(|r| r.get(&label.category_index).copied())
                .unwrap_or(0);
            let x = label.x.clamp(0.0, 1.0);
            let y = label.y.clamp(0.0, 1.0);
            let _ = session.add_label(
                page_idx as u32,
                x,
                y,
                target_cat,
                label.effective_text.clone(),
            )?;
        }
    }

    session.finalize_merged_session(default_format);
    Ok(session)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{CategorySnapshot, LabelLayer, LabelSnapshot, PageSnapshot};

    fn make_label(idx: u32, id: u64, cat: u32, text: &str) -> LabelSnapshot {
        LabelSnapshot {
            index: idx,
            runtime_id: id,
            x: 0.2,
            y: 0.3,
            category_index: cat,
            translation: text.into(),
            proofread_text: String::new(),
            proofread_confirmed: false,
            effective_text: text.into(),
            layer: LabelLayer::Translation,
            origin_index: None,
            origin_x: None,
            origin_y: None,
            origin_category_index: None,
            origin_text: None,
            is_deleted: false,
        }
    }

    fn make_source(
        id: &str,
        file_name: &str,
        comment: &str,
        cats: &[(&str, &str)],
        pages: Vec<(&str, Vec<LabelSnapshot>)>,
    ) -> MergeSourceInput {
        MergeSourceInput {
            source_id: id.into(),
            file_name: file_name.into(),
            snapshot: ProjectSnapshot {
                lp_version_major: 1,
                lp_version_minor: 0,
                comment: comment.into(),
                categories: cats
                    .iter()
                    .enumerate()
                    .map(|(i, (name, color))| CategorySnapshot {
                        index: i as u32,
                        name: (*name).into(),
                        color_hex: (*color).into(),
                    })
                    .collect(),
                pages: pages
                    .into_iter()
                    .enumerate()
                    .map(|(i, (name, labels))| PageSnapshot {
                        index: i as u32,
                        name: name.into(),
                        labels,
                    })
                    .collect(),
                source_format: DocumentFormat::LpText,
                is_dirty: false,
                can_undo: false,
                can_redo: false,
                undo_description: None,
                redo_description: None,
                revision: 1,
            },
        }
    }

    #[test]
    fn normalizes_paths_and_basenames_cross_platform() {
        assert_eq!(
            normalize_merge_relative_path(r" ./Sub\Chapter01//001.JPG ".into()),
            "sub/chapter01/001.jpg"
        );
        assert_eq!(
            normalize_merge_basename(r"sub\2.jpg".into()),
            "2.jpg"
        );
    }

    #[test]
    fn aligns_disk_images_detects_conflicts_and_merges_categories() {
        let src_a = make_source(
            "src-a",
            "partA.txt",
            "A备注",
            &[("框内", "FF0000"), ("框外", "00FF00")],
            vec![
                ("1.jpg", vec![make_label(0, 1, 0, "A第一页\r\n第二行")]),
                ("2.jpg", vec![]),
                ("extra_10.jpg", vec![make_label(0, 2, 0, "额外页10")]),
                ("extra_2.jpg", vec![make_label(0, 3, 0, "额外页2")]),
            ],
        );
        let src_b = make_source(
            "src-b",
            "partB.txt",
            "B备注",
            &[("框外", "00FF00"), ("拟声", "0000FF")],
            vec![
                (r"sub\2.jpg", vec![make_label(0, 10, 1, "轰隆")]),
                ("1.jpg", vec![make_label(0, 11, 0, "B第一页")]),
            ],
        );

        let plan = build_multi_merge_plan(
            vec!["1.jpg".into(), "2.jpg".into(), "10.jpg".into()],
            vec![src_a.clone(), src_b.clone()],
            vec![],
        );

        assert_eq!(plan.disk_slots.len(), 3);
        assert!(plan.disk_slots[0].has_conflict);
        assert!(!plan.disk_slots[1].has_conflict);
        assert_eq!(
            plan.disk_slots[1].selected_candidate,
            Some(MergeCandidateRef {
                source_id: "src-b".into(),
                page_index: 0,
            })
        );
        assert!(plan.disk_slots[2].selected_candidate.is_none());
        // Extra pages sorted naturally
        assert_eq!(
            plan.extra_slots.iter().map(|s| s.image_name.as_str()).collect::<Vec<_>>(),
            vec!["extra_2.jpg", "extra_10.jpg"]
        );

        let targets: Vec<MergeTargetSlot> = plan
            .disk_slots
            .iter()
            .map(|s| MergeTargetSlot {
                image_name: s.image_name.clone(),
                selected_candidate: s.selected_candidate.clone(),
            })
            .collect();
        let merged = build_merged_document_session(
            vec![src_a, src_b],
            targets,
            vec![],
            DocumentFormat::LpText,
        )
        .unwrap();
        let snap = merged.snapshot();
        assert_eq!(
            snap.categories.iter().map(|c| c.name.as_str()).collect::<Vec<_>>(),
            vec!["框内", "框外", "拟声"]
        );
        assert_eq!(plan.disk_slots[0].candidates[0].first_line_preview, "A第一页 ↵ 第二行");
        assert_eq!(snap.pages[0].labels[0].effective_text, "A第一页\r\n第二行");
        assert_eq!(snap.pages[0].labels[0].category_index, 0);
        assert_eq!(snap.pages[1].labels[0].effective_text, "轰隆");
        assert_eq!(snap.pages[1].labels[0].category_index, 2);
        assert!(snap.pages[2].labels.is_empty());
        assert_eq!(snap.comment, "A备注\nB备注");
        assert!(snap.is_dirty);
        assert!(!snap.can_undo);
        assert!(!snap.can_redo);
    }

    #[test]
    fn same_source_duplicate_basenames_flag_conflict_and_respect_explicit_selection() {
        let src = make_source(
            "src-1",
            "combined.txt",
            "",
            &[("框内", "FF0000"), ("框外", "00FF00")],
            vec![
                ("chapter01/001.jpg", vec![make_label(0, 1, 0, "第一章")]),
                ("chapter02/001.jpg", vec![make_label(0, 2, 1, "第二章")]),
            ],
        );
        let plan = build_multi_merge_plan(
            vec!["001.jpg".into()],
            vec![src.clone()],
            vec![MergeSlotSelection {
                image_name: "001.jpg".into(),
                selected_candidate: Some(MergeCandidateRef {
                    source_id: "src-1".into(),
                    page_index: 1,
                }),
            }],
        );
        assert!(plan.disk_slots[0].has_same_source_multiple_matches);
        assert!(plan.disk_slots[0].has_conflict);
        assert_eq!(
            plan.disk_slots[0].selected_candidate,
            Some(MergeCandidateRef {
                source_id: "src-1".into(),
                page_index: 1,
            })
        );

        // Explicit None selection keeps slot unselected
        let plan_none = build_multi_merge_plan(
            vec!["001.jpg".into()],
            vec![src],
            vec![MergeSlotSelection {
                image_name: "001.jpg".into(),
                selected_candidate: None,
            }],
        );
        assert!(plan_none.disk_slots[0].selected_candidate.is_none());
    }

    #[test]
    fn subdirectory_same_basename_unmatched_page_goes_to_extra_slots_and_skips_deleted_labels() {
        let mut deleted_lbl = make_label(0, 1, 0, "已删译文");
        deleted_lbl.is_deleted = true;
        let active_lbl = make_label(1, 2, 0, "有效译文");

        let src = make_source(
            "src-sub",
            "vol.txt",
            "",
            &[("框内", "FF0000")],
            vec![
                ("ch1/001.jpg", vec![deleted_lbl, active_lbl]),
                ("ch2/001.jpg", vec![make_label(0, 3, 0, "第二话首图")]),
            ],
        );

        let plan = build_multi_merge_plan(vec!["ch1/001.jpg".into()], vec![src], vec![]);
        assert_eq!(plan.disk_slots.len(), 1);
        assert_eq!(plan.disk_slots[0].candidates.len(), 1);
        assert_eq!(plan.disk_slots[0].candidates[0].page_name_in_source, "ch1/001.jpg");
        assert_eq!(plan.disk_slots[0].candidates[0].label_count, 1);
        assert_eq!(plan.disk_slots[0].candidates[0].first_line_preview, "有效译文");

        // `ch2/001.jpg` shares basename `001.jpg` with disk image `ch1/001.jpg`,
        // but was not consumed by the exact-relative disk slot so it must be preserved in `extra_slots`.
        assert_eq!(plan.extra_slots.len(), 1);
        assert_eq!(plan.extra_slots[0].image_name, "ch2/001.jpg");
        assert_eq!(plan.extra_slots[0].candidates.len(), 1);
        assert_eq!(plan.extra_slots[0].candidates[0].first_line_preview, "第二话首图");
    }
}
