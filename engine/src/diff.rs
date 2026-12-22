use std::borrow::Cow;
use std::collections::{HashMap, HashSet};

use unicode_segmentation::UnicodeSegmentation;

use crate::model::{CategorySnapshot, LabelSnapshot, PageSnapshot, ProjectSnapshot};

fn normalize_line_endings(text: &str) -> Cow<'_, str> {
    if !text.contains('\r') {
        return Cow::Borrowed(text);
    }
    Cow::Owned(text.replace("\r\n", "\n").replace('\r', "\n"))
}

/// Spatial distance threshold (normalized `[0, 1]` coordinates) beyond which a matched label
/// is flagged as `position_changed = true`.
pub(crate) const POSITION_CHANGED_EPSILON: f64 = 0.015;

/// Upper bound on match cost; pairs at or above this cost are treated as unmatched (Deleted / Added).
pub(crate) const MAX_MATCH_COST: f64 = 0.95;

/// Threshold above which a matched pair in external LP reconciliation is flagged as ambiguous
/// and routed to manual review rather than silently auto-applied.
pub(crate) const AMBIGUOUS_COST_THRESHOLD: f64 = 0.70;

#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct LabelMatchPair {
    pub reference_index: usize,
    pub candidate_index: usize,
    pub cost: f64,
}

pub(crate) fn match_labels(
    ref_labels: &[LabelSnapshot],
    cand_labels: &[LabelSnapshot],
    ref_cats: &HashMap<u32, &str>,
    cand_cats: &HashMap<u32, &str>,
) -> Vec<LabelMatchPair> {
    let n_ref = ref_labels.len();
    let n_cand = cand_labels.len();
    if n_ref == 0 || n_cand == 0 {
        return Vec::new();
    }

    let mut cost_matrix = vec![vec![MAX_MATCH_COST; n_cand]; n_ref];
    for (i, r) in ref_labels.iter().enumerate() {
        let r_cat = ref_cats.get(&r.category_index).copied();
        for (j, c) in cand_labels.iter().enumerate() {
            let c_cat = cand_cats.get(&c.category_index).copied();
            cost_matrix[i][j] = pair_match_cost(r, c, i, j, n_ref, n_cand, r_cat, c_cat);
        }
    }

    hungarian_min_cost_assignment(&cost_matrix)
        .into_iter()
        .filter_map(|(r_idx, c_idx)| {
            let cost = cost_matrix[r_idx][c_idx];
            if cost < MAX_MATCH_COST {
                Some(LabelMatchPair {
                    reference_index: r_idx,
                    candidate_index: c_idx,
                    cost,
                })
            } else {
                None
            }
        })
        .collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DiffSegmentKind {
    Equal,
    Delete,
    Insert,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct DiffSegment {
    pub kind: DiffSegmentKind,
    pub text: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum LabelDiffStatus {
    Unchanged,
    Modified,
    Added,
    Deleted,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct LabelDiffEntry {
    pub status: LabelDiffStatus,
    pub reference_index: Option<u32>,
    pub candidate_index: Option<u32>,
    pub candidate_runtime_id: Option<u64>,
    pub reference_x: Option<f64>,
    pub reference_y: Option<f64>,
    pub candidate_x: Option<f64>,
    pub candidate_y: Option<f64>,
    pub reference_category_name: Option<String>,
    pub candidate_category_name: Option<String>,
    pub reference_text: String,
    pub candidate_text: String,
    pub text_changed: bool,
    pub position_changed: bool,
    pub category_changed: bool,
    pub text_diff: Vec<DiffSegment>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct PageDiffSnapshot {
    pub page_name: String,
    pub entries: Vec<LabelDiffEntry>,
    pub unchanged_count: u32,
    pub modified_count: u32,
    pub added_count: u32,
    pub deleted_count: u32,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ProjectDiffSnapshot {
    pub pages: Vec<PageDiffSnapshot>,
    pub total_unchanged: u32,
    pub total_modified: u32,
    pub total_added: u32,
    pub total_deleted: u32,
}

/// Computes a global coordinate + text optimal diff between a read-only `reference` translation
/// project and an editable `candidate` proofread project.
#[uniffi::export]
pub fn diff_projects(
    reference: ProjectSnapshot,
    candidate: ProjectSnapshot,
) -> ProjectDiffSnapshot {
    let ref_cats: HashMap<u32, &str> = reference
        .categories
        .iter()
        .map(|c| (c.index, c.name.as_str()))
        .collect();
    let cand_cats: HashMap<u32, &str> = candidate
        .categories
        .iter()
        .map(|c| (c.index, c.name.as_str()))
        .collect();

    let ref_pages_by_name: HashMap<&str, &PageSnapshot> = reference
        .pages
        .iter()
        .map(|p| (p.name.as_str(), p))
        .collect();
    let cand_pages_by_name: HashMap<&str, &PageSnapshot> = candidate
        .pages
        .iter()
        .map(|p| (p.name.as_str(), p))
        .collect();

    // Preserve candidate page order first, then append any reference-only pages.
    let mut ordered_names: Vec<&str> = Vec::new();
    let mut seen: HashSet<&str> = HashSet::new();
    for page in &candidate.pages {
        if seen.insert(page.name.as_str()) {
            ordered_names.push(page.name.as_str());
        }
    }
    for page in &reference.pages {
        if seen.insert(page.name.as_str()) {
            ordered_names.push(page.name.as_str());
        }
    }

    let mut page_diffs = Vec::with_capacity(ordered_names.len());
    let mut total_unchanged = 0u32;
    let mut total_modified = 0u32;
    let mut total_added = 0u32;
    let mut total_deleted = 0u32;

    for name in ordered_names {
        let ref_labels = ref_pages_by_name
            .get(name)
            .map(|p| p.labels.as_slice())
            .unwrap_or(&[]);
        let cand_labels = cand_pages_by_name
            .get(name)
            .map(|p| p.labels.as_slice())
            .unwrap_or(&[]);

        let page_diff = diff_page(name, ref_labels, cand_labels, &ref_cats, &cand_cats);
        total_unchanged += page_diff.unchanged_count;
        total_modified += page_diff.modified_count;
        total_added += page_diff.added_count;
        total_deleted += page_diff.deleted_count;
        page_diffs.push(page_diff);
    }

    ProjectDiffSnapshot {
        pages: page_diffs,
        total_unchanged,
        total_modified,
        total_added,
        total_deleted,
    }
}

/// Computes the diff for a single page incrementally so typing or 60fps dragging never re-diffs
/// unaffected pages across a large multi-chapter project.
#[uniffi::export]
pub fn diff_single_page(
    page_name: String,
    reference_categories: Vec<CategorySnapshot>,
    candidate_categories: Vec<CategorySnapshot>,
    reference_labels: Vec<LabelSnapshot>,
    candidate_labels: Vec<LabelSnapshot>,
) -> PageDiffSnapshot {
    let ref_cats: HashMap<u32, &str> = reference_categories
        .iter()
        .map(|c| (c.index, c.name.as_str()))
        .collect();
    let cand_cats: HashMap<u32, &str> = candidate_categories
        .iter()
        .map(|c| (c.index, c.name.as_str()))
        .collect();
    diff_page(
        &page_name,
        &reference_labels,
        &candidate_labels,
        &ref_cats,
        &cand_cats,
    )
}

/// Synthesizes a full-project diff directly from a v2 proofread `ProjectSnapshot` using exact
/// `origin_*` and `is_deleted` fields (no heuristic Hungarian matching needed).
pub(crate) fn diff_v2_proofread_project_in_snapshot(
    snapshot: &ProjectSnapshot,
) -> ProjectDiffSnapshot {
    let mut pages = Vec::with_capacity(snapshot.pages.len());
    let mut total_unchanged = 0u32;
    let mut total_modified = 0u32;
    let mut total_added = 0u32;
    let mut total_deleted = 0u32;

    for page in &snapshot.pages {
        let page_diff = diff_v2_proofread_page_in_snapshot(page, &snapshot.categories);
        total_unchanged += page_diff.unchanged_count;
        total_modified += page_diff.modified_count;
        total_added += page_diff.added_count;
        total_deleted += page_diff.deleted_count;
        pages.push(page_diff);
    }

    ProjectDiffSnapshot {
        pages,
        total_unchanged,
        total_modified,
        total_added,
        total_deleted,
    }
}

/// Synthesizes a single-page diff directly from a v2 proofread `PageSnapshot` and its categories.
pub(crate) fn diff_v2_proofread_page_in_snapshot(
    page: &PageSnapshot,
    categories: &[CategorySnapshot],
) -> PageDiffSnapshot {
    let cat_names: HashMap<u32, &str> = categories
        .iter()
        .map(|c| (c.index, c.name.as_str()))
        .collect();

    let mut entries = Vec::with_capacity(page.labels.len());
    let mut unchanged_count = 0u32;
    let mut modified_count = 0u32;
    let mut added_count = 0u32;
    let mut deleted_count = 0u32;

    for (raw_idx, label) in page.labels.iter().enumerate() {
        let cand_cat_name = cat_names
            .get(&label.category_index)
            .map(|s| (*s).to_string());
        if label.is_deleted {
            deleted_count += 1;
            let ref_cat_index = label.origin_category_index.unwrap_or(label.category_index);
            let ref_cat_name = cat_names.get(&ref_cat_index).map(|s| (*s).to_string());
            let ref_text = label
                .origin_text
                .as_deref()
                .unwrap_or(label.effective_text.as_str());
            let text_diff = if ref_text.is_empty() {
                Vec::new()
            } else {
                vec![DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: ref_text.to_string(),
                }]
            };
            entries.push(LabelDiffEntry {
                status: LabelDiffStatus::Deleted,
                reference_index: label.origin_index,
                candidate_index: None,
                candidate_runtime_id: Some(label.runtime_id),
                reference_x: Some(label.origin_x.unwrap_or(label.x)),
                reference_y: Some(label.origin_y.unwrap_or(label.y)),
                candidate_x: None,
                candidate_y: None,
                reference_category_name: ref_cat_name,
                candidate_category_name: None,
                reference_text: ref_text.to_string(),
                candidate_text: String::new(),
                text_changed: true,
                position_changed: false,
                category_changed: false,
                text_diff,
            });
        } else if let Some(origin_idx) = label.origin_index {
            let ref_text = label.origin_text.as_deref().unwrap_or("");
            let cand_text = label.effective_text.as_str();
            let norm_ref_text = normalize_line_endings(ref_text);
            let norm_cand_text = normalize_line_endings(cand_text);
            let ref_x = label.origin_x.unwrap_or(label.x);
            let ref_y = label.origin_y.unwrap_or(label.y);
            let ref_cat_index = label.origin_category_index.unwrap_or(label.category_index);
            let ref_cat_name = cat_names.get(&ref_cat_index).map(|s| (*s).to_string());

            let text_changed = norm_ref_text != norm_cand_text;
            let position_changed = (ref_x - label.x).hypot(ref_y - label.y) > POSITION_CHANGED_EPSILON;
            let category_changed = ref_cat_index != label.category_index;

            let (status, text_diff) = if text_changed || position_changed || category_changed {
                modified_count += 1;
                let diff = if text_changed {
                    compute_text_diff(&norm_ref_text, &norm_cand_text)
                } else {
                    Vec::new()
                };
                (LabelDiffStatus::Modified, diff)
            } else {
                unchanged_count += 1;
                (LabelDiffStatus::Unchanged, Vec::new())
            };

            entries.push(LabelDiffEntry {
                status,
                reference_index: Some(origin_idx),
                candidate_index: Some(raw_idx as u32),
                candidate_runtime_id: Some(label.runtime_id),
                reference_x: Some(ref_x),
                reference_y: Some(ref_y),
                candidate_x: Some(label.x),
                candidate_y: Some(label.y),
                reference_category_name: ref_cat_name,
                candidate_category_name: cand_cat_name,
                reference_text: ref_text.to_string(),
                candidate_text: cand_text.to_string(),
                text_changed,
                position_changed,
                category_changed,
                text_diff,
            });
        } else {
            added_count += 1;
            let cand_text = label.effective_text.as_str();
            let text_diff = if cand_text.is_empty() {
                Vec::new()
            } else {
                vec![DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: cand_text.to_string(),
                }]
            };
            entries.push(LabelDiffEntry {
                status: LabelDiffStatus::Added,
                reference_index: None,
                candidate_index: Some(raw_idx as u32),
                candidate_runtime_id: Some(label.runtime_id),
                reference_x: None,
                reference_y: None,
                candidate_x: Some(label.x),
                candidate_y: Some(label.y),
                reference_category_name: None,
                candidate_category_name: cand_cat_name,
                reference_text: String::new(),
                candidate_text: cand_text.to_string(),
                text_changed: true,
                position_changed: false,
                category_changed: false,
                text_diff,
            });
        }
    }

    PageDiffSnapshot {
        page_name: page.name.clone(),
        entries,
        unchanged_count,
        modified_count,
        added_count,
        deleted_count,
    }
}

#[uniffi::export]
pub fn diff_v2_proofread_project(snapshot: ProjectSnapshot) -> ProjectDiffSnapshot {
    diff_v2_proofread_project_in_snapshot(&snapshot)
}

#[uniffi::export]
pub fn diff_v2_proofread_page(
    page: PageSnapshot,
    categories: Vec<CategorySnapshot>,
) -> PageDiffSnapshot {
    diff_v2_proofread_page_in_snapshot(&page, &categories)
}

#[uniffi::export]
pub fn compute_inline_text_diff(old_text: String, new_text: String) -> Vec<DiffSegment> {
    compute_text_diff(&old_text, &new_text)
}

fn diff_page(
    page_name: &str,
    ref_labels: &[LabelSnapshot],
    cand_labels: &[LabelSnapshot],
    ref_cats: &HashMap<u32, &str>,
    cand_cats: &HashMap<u32, &str>,
) -> PageDiffSnapshot {
    let n_ref = ref_labels.len();
    let n_cand = cand_labels.len();

    let pairs = match_labels(ref_labels, cand_labels, ref_cats, cand_cats);
    let mut matched_ref: HashSet<usize> = HashSet::new();
    let mut matched_cand: HashSet<usize> = HashSet::new();
    let mut entries: Vec<LabelDiffEntry> = Vec::with_capacity(n_ref.max(n_cand));

    let mut unchanged_count = 0u32;
    let mut modified_count = 0u32;
    let mut added_count = 0u32;
    let mut deleted_count = 0u32;

    for pair in pairs {
        let r_idx = pair.reference_index;
        let c_idx = pair.candidate_index;
        matched_ref.insert(r_idx);
        matched_cand.insert(c_idx);

        let r = &ref_labels[r_idx];
        let c = &cand_labels[c_idx];
        let r_cat = ref_cats.get(&r.category_index).map(|s| (*s).to_string());
        let c_cat = cand_cats.get(&c.category_index).map(|s| (*s).to_string());

        let r_text = r.effective_text.as_str();
        let c_text = c.effective_text.as_str();
        let text_changed = r_text != c_text;
        let dist = (r.x - c.x).hypot(r.y - c.y);
        let position_changed = dist > POSITION_CHANGED_EPSILON;
        let category_changed = r_cat != c_cat;

        let (status, text_diff) = if text_changed || position_changed || category_changed {
            modified_count += 1;
            let diff = if text_changed {
                compute_text_diff(r_text, c_text)
            } else {
                Vec::new()
            };
            (LabelDiffStatus::Modified, diff)
        } else {
            unchanged_count += 1;
            (LabelDiffStatus::Unchanged, Vec::new())
        };

        entries.push(LabelDiffEntry {
            status,
            reference_index: Some(r_idx as u32),
            candidate_index: Some(c_idx as u32),
            candidate_runtime_id: Some(c.runtime_id),
            reference_x: Some(r.x),
            reference_y: Some(r.y),
            candidate_x: Some(c.x),
            candidate_y: Some(c.y),
            reference_category_name: r_cat,
            candidate_category_name: c_cat,
            reference_text: r_text.to_string(),
            candidate_text: c_text.to_string(),
            text_changed,
            position_changed,
            category_changed,
            text_diff,
        });
    }

    for (c_idx, c) in cand_labels.iter().enumerate() {
        if matched_cand.contains(&c_idx) {
            continue;
        }
        added_count += 1;
        let c_cat = cand_cats.get(&c.category_index).map(|s| (*s).to_string());
        let c_text = c.effective_text.clone();
        let text_diff = if c_text.is_empty() {
            Vec::new()
        } else {
            vec![DiffSegment {
                kind: DiffSegmentKind::Insert,
                text: c_text.clone(),
            }]
        };
        entries.push(LabelDiffEntry {
            status: LabelDiffStatus::Added,
            reference_index: None,
            candidate_index: Some(c_idx as u32),
            candidate_runtime_id: Some(c.runtime_id),
            reference_x: None,
            reference_y: None,
            candidate_x: Some(c.x),
            candidate_y: Some(c.y),
            reference_category_name: None,
            candidate_category_name: c_cat,
            reference_text: String::new(),
            candidate_text: c_text,
            text_changed: true,
            position_changed: false,
            category_changed: false,
            text_diff,
        });
    }

    for (r_idx, r) in ref_labels.iter().enumerate() {
        if matched_ref.contains(&r_idx) {
            continue;
        }
        deleted_count += 1;
        let r_cat = ref_cats.get(&r.category_index).map(|s| (*s).to_string());
        let r_text = r.effective_text.clone();
        let text_diff = if r_text.is_empty() {
            Vec::new()
        } else {
            vec![DiffSegment {
                kind: DiffSegmentKind::Delete,
                text: r_text.clone(),
            }]
        };
        entries.push(LabelDiffEntry {
            status: LabelDiffStatus::Deleted,
            reference_index: Some(r_idx as u32),
            candidate_index: None,
            candidate_runtime_id: None,
            reference_x: Some(r.x),
            reference_y: Some(r.y),
            candidate_x: None,
            candidate_y: None,
            reference_category_name: r_cat,
            candidate_category_name: None,
            reference_text: r_text,
            candidate_text: String::new(),
            text_changed: true,
            position_changed: false,
            category_changed: false,
            text_diff,
        });
    }

    // Sort candidate entries in exact candidate index order, interleaving deleted items near their original index.
    entries.sort_by(|a, b| {
        let key_a = match (a.candidate_index, a.reference_index) {
            (Some(ci), _) => (ci * 2, 0u32),
            (None, Some(ri)) => (ri * 2, 1u32),
            (None, None) => (u32::MAX, 2u32),
        };
        let key_b = match (b.candidate_index, b.reference_index) {
            (Some(ci), _) => (ci * 2, 0u32),
            (None, Some(ri)) => (ri * 2, 1u32),
            (None, None) => (u32::MAX, 2u32),
        };
        key_a.cmp(&key_b)
    });

    PageDiffSnapshot {
        page_name: page_name.to_string(),
        entries,
        unchanged_count,
        modified_count,
        added_count,
        deleted_count,
    }
}

#[allow(clippy::too_many_arguments)]
fn pair_match_cost(
    r: &LabelSnapshot,
    c: &LabelSnapshot,
    r_idx: usize,
    c_idx: usize,
    n_ref: usize,
    n_cand: usize,
    r_cat: Option<&str>,
    c_cat: Option<&str>,
) -> f64 {
    let dist = (r.x - c.x).hypot(r.y - c.y);
    let r_non_empty = !r.effective_text.trim().is_empty();
    let c_non_empty = !c.effective_text.trim().is_empty();
    let sim = normalized_text_similarity(&r.effective_text, &c.effective_text);
    let cat_penalty = if r_cat == c_cat { 0.0 } else { 0.05 };
    let rel_r = r_idx as f64 / (n_ref.max(1) as f64);
    let rel_c = c_idx as f64 / (n_cand.max(1) as f64);
    let order_tiebreak = 0.015 * (rel_r - rel_c).abs();

    let raw_cost = if dist <= 0.12 {
        // Nearby bubble: strong spatial affinity, allows full rewrites of the translation text.
        dist * 2.5 + (1.0 - sim) * 0.45 + cat_penalty + order_tiebreak
    } else if r_non_empty && c_non_empty && sim >= 0.45 {
        // Bubble moved significantly: still pair accurately when non-empty translation text matches well.
        0.30 + dist * 0.65 + (1.0 - sim) * 0.85 + cat_penalty + order_tiebreak
    } else {
        MAX_MATCH_COST
    };

    raw_cost.min(MAX_MATCH_COST)
}

fn normalized_text_similarity(a: &str, b: &str) -> f64 {
    if a == b {
        return 1.0;
    }
    let a_chars: Vec<char> = a.chars().collect();
    let b_chars: Vec<char> = b.chars().collect();
    let max_len = a_chars.len().max(b_chars.len());
    if max_len == 0 {
        return 1.0;
    }
    if a_chars.is_empty() || b_chars.is_empty() {
        return 0.0;
    }

    // Use two-row LCS length when within reasonable size; fallback to character bag overlap for giant texts.
    if a_chars
        .len()
        .checked_mul(b_chars.len())
        .is_some_and(|cells| cells <= 200_000)
    {
        let mut prev = vec![0usize; b_chars.len() + 1];
        let mut curr = vec![0usize; b_chars.len() + 1];
        for &ac in &a_chars {
            for (j, &bc) in b_chars.iter().enumerate() {
                curr[j + 1] = if ac == bc {
                    prev[j] + 1
                } else {
                    prev[j + 1].max(curr[j])
                };
            }
            std::mem::swap(&mut prev, &mut curr);
        }
        prev[b_chars.len()] as f64 / max_len as f64
    } else {
        let mut counts: HashMap<char, usize> = HashMap::new();
        for &ch in &a_chars {
            *counts.entry(ch).or_insert(0) += 1;
        }
        let mut overlap = 0usize;
        for &ch in &b_chars {
            if let Some(v) = counts.get_mut(&ch)
                && *v > 0
            {
                *v -= 1;
                overlap += 1;
            }
        }
        overlap as f64 / max_len as f64
    }
}

/// Classic Hungarian / Kuhn-Munkres rectangular minimum-cost assignment (`O(min(n,m)^2 * max(n,m))`).
/// Returns `(row_index, col_index)` pairs for each assigned row (or column when `rows > cols`).
fn hungarian_min_cost_assignment(matrix: &[Vec<f64>]) -> Vec<(usize, usize)> {
    let rows = matrix.len();
    if rows == 0 {
        return Vec::new();
    }
    let cols = matrix[0].len();
    if cols == 0 {
        return Vec::new();
    }

    if rows > cols {
        // Transpose so `n <= m`, solve, then swap indices back.
        let mut transposed = vec![vec![0.0; rows]; cols];
        for (r, row) in matrix.iter().enumerate() {
            for (c, &val) in row.iter().enumerate() {
                transposed[c][r] = val;
            }
        }
        return hungarian_min_cost_assignment(&transposed)
            .into_iter()
            .map(|(c, r)| (r, c))
            .collect();
    }

    let n = rows;
    let m = cols;
    let mut u = vec![0.0; n + 1];
    let mut v = vec![0.0; m + 1];
    let mut p = vec![0usize; m + 1];
    let mut way = vec![0usize; m + 1];

    for i in 1..=n {
        p[0] = i;
        let mut j0 = 0usize;
        let mut minv = vec![f64::INFINITY; m + 1];
        let mut used = vec![false; m + 1];

        loop {
            used[j0] = true;
            let i0 = p[j0];
            let mut delta = f64::INFINITY;
            let mut j1 = 0usize;

            for j in 1..=m {
                if !used[j] {
                    let cur = matrix[i0 - 1][j - 1] - u[i0] - v[j];
                    if cur < minv[j] {
                        minv[j] = cur;
                        way[j] = j0;
                    }
                    if minv[j] < delta {
                        delta = minv[j];
                        j1 = j;
                    }
                }
            }

            for j in 0..=m {
                if used[j] {
                    u[p[j]] += delta;
                    v[j] -= delta;
                } else {
                    minv[j] -= delta;
                }
            }

            j0 = j1;
            if p[j0] == 0 {
                break;
            }
        }

        loop {
            let j1 = way[j0];
            p[j0] = p[j1];
            j0 = j1;
            if j0 == 0 {
                break;
            }
        }
    }

    let mut result = Vec::with_capacity(n);
    for (j, &row_one_based) in p.iter().enumerate().skip(1) {
        if row_one_based > 0 {
            result.push((row_one_based - 1, j - 1));
        }
    }
    result
}

/// Computes grapheme-level inline diff segments (`Equal` / `Delete` / `Insert`) with merged runs.
pub fn compute_text_diff(old_text: &str, new_text: &str) -> Vec<DiffSegment> {
    if old_text == new_text {
        return if old_text.is_empty() {
            Vec::new()
        } else {
            vec![DiffSegment {
                kind: DiffSegmentKind::Equal,
                text: old_text.to_string(),
            }]
        };
    }

    let a: Vec<&str> = old_text.graphemes(true).collect();
    let b: Vec<&str> = new_text.graphemes(true).collect();
    let n = a.len();
    let m = b.len();

    // Trim shared prefix & suffix first to keep LCS DP compact even on long strings.
    let mut prefix = 0;
    while prefix < n && prefix < m && a[prefix] == b[prefix] {
        prefix += 1;
    }
    let mut suffix = 0;
    while suffix < (n - prefix) && suffix < (m - prefix) && a[n - 1 - suffix] == b[m - 1 - suffix] {
        suffix += 1;
    }

    let mut out: Vec<DiffSegment> = Vec::new();
    if prefix > 0 {
        push_segment(&mut out, DiffSegmentKind::Equal, a[..prefix].concat());
    }

    let a_mid = &a[prefix..n - suffix];
    let b_mid = &b[prefix..m - suffix];
    let na = a_mid.len();
    let nb = b_mid.len();

    if na == 0 && nb > 0 {
        push_segment(&mut out, DiffSegmentKind::Insert, b_mid.concat());
    } else if nb == 0 && na > 0 {
        push_segment(&mut out, DiffSegmentKind::Delete, a_mid.concat());
    } else if na.checked_mul(nb).is_some_and(|cells| cells <= 250_000) {
        let stride = nb + 1;
        let mut dp = vec![0u32; (na + 1) * stride];
        for i in (0..na).rev() {
            let row = i * stride;
            let next_row = (i + 1) * stride;
            for j in (0..nb).rev() {
                dp[row + j] = if a_mid[i] == b_mid[j] {
                    dp[next_row + j + 1] + 1
                } else {
                    dp[next_row + j].max(dp[row + j + 1])
                };
            }
        }

        let mut i = 0;
        let mut j = 0;
        while i < na && j < nb {
            if a_mid[i] == b_mid[j] {
                push_str(&mut out, DiffSegmentKind::Equal, a_mid[i]);
                i += 1;
                j += 1;
            } else if dp[(i + 1) * stride + j] >= dp[i * stride + j + 1] {
                push_str(&mut out, DiffSegmentKind::Delete, a_mid[i]);
                i += 1;
            } else {
                push_str(&mut out, DiffSegmentKind::Insert, b_mid[j]);
                j += 1;
            }
        }
        while i < na {
            push_str(&mut out, DiffSegmentKind::Delete, a_mid[i]);
            i += 1;
        }
        while j < nb {
            push_str(&mut out, DiffSegmentKind::Insert, b_mid[j]);
            j += 1;
        }
    } else {
        push_segment(&mut out, DiffSegmentKind::Delete, a_mid.concat());
        push_segment(&mut out, DiffSegmentKind::Insert, b_mid.concat());
    }

    if suffix > 0 {
        push_segment(
            &mut out,
            DiffSegmentKind::Equal,
            a[n - suffix..].concat(),
        );
    }
    out
}

fn push_segment(out: &mut Vec<DiffSegment>, kind: DiffSegmentKind, text: String) {
    if text.is_empty() {
        return;
    }
    if let Some(last) = out.last_mut()
        && last.kind == kind
    {
        last.text.push_str(&text);
        return;
    }
    out.push(DiffSegment { kind, text });
}

fn push_str(out: &mut Vec<DiffSegment>, kind: DiffSegmentKind, slice: &str) {
    if slice.is_empty() {
        return;
    }
    if let Some(last) = out.last_mut()
        && last.kind == kind
    {
        last.text.push_str(slice);
        return;
    }
    out.push(DiffSegment {
        kind,
        text: slice.to_string(),
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::DocumentSession;

    const SAMPLE_LP: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2000,0.3000,1]\n第一句原文\n\n----------------[2]----------------[0.5000,0.5000,1]\n将被删除\n\n----------------[3]----------------[0.8000,0.8000,1]\n未改内容\n\n";

    #[test]
    fn v2_session_project_and_page_diff_cover_all_statuses_and_inline_segments() {
        let dir = std::env::temp_dir().join(format!(
            "lp-v2-diff-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let proj_path = dir.join("ch01.proofread.json");
        let comp_path = dir.join("ch01_校对.txt");

        let session = DocumentSession::create_proofread_from_lp_text_with_paths(
            SAMPLE_LP.to_string(),
            proj_path.to_string_lossy().into_owned(),
            comp_path.to_string_lossy().into_owned(),
            None,
            Vec::new(),
            false,
        )
        .unwrap();

        // Modify label 0 text, position, and category
        session
            .set_label_translation(0, 0, "第一句校对".into(), false)
            .unwrap();
        session.move_label_position(0, 0, 0.25, 0.35, false).unwrap();
        session.set_label_category(0, 0, 1).unwrap();
        // Soft-delete label 1
        session.remove_label(0, 1).unwrap();
        // Add a new proofread label
        session
            .add_label(0, 0.1, 0.9, 1, "校对新增".into())
            .unwrap();

        let proj_diff = session.proofread_project_diff().unwrap();
        assert_eq!(proj_diff.pages.len(), 1);
        assert_eq!(proj_diff.total_unchanged, 1);
        assert_eq!(proj_diff.total_modified, 1);
        assert_eq!(proj_diff.total_deleted, 1);
        assert_eq!(proj_diff.total_added, 1);

        let page_diff = session.proofread_page_diff(0).unwrap();
        assert_eq!(page_diff, proj_diff.pages[0]);
        assert_eq!(
            page_diff,
            diff_v2_proofread_page(
                session.snapshot().pages[0].clone(),
                session.snapshot().categories
            )
        );
        assert!(session.proofread_page_diff(99).is_err());

        let modified = &page_diff.entries[0];
        assert_eq!(modified.status, LabelDiffStatus::Modified);
        assert!(modified.text_changed);
        assert!(modified.position_changed);
        assert!(modified.category_changed);
        assert_eq!(modified.reference_category_name.as_deref(), Some("框内"));
        assert_eq!(modified.candidate_category_name.as_deref(), Some("框外"));
        assert_eq!(
            modified.text_diff,
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "第一句".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "原文".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "校对".into(),
                },
            ]
        );

        let deleted = &page_diff.entries[1];
        assert_eq!(deleted.status, LabelDiffStatus::Deleted);
        assert_eq!(deleted.reference_index, Some(1));
        assert_eq!(deleted.candidate_index, None);
        assert!(deleted.candidate_runtime_id.is_some());
        assert_eq!(deleted.reference_text, "将被删除");

        let unchanged = &page_diff.entries[2];
        assert_eq!(unchanged.status, LabelDiffStatus::Unchanged);
        assert!(unchanged.text_diff.is_empty());

        let added = &page_diff.entries[3];
        assert_eq!(added.status, LabelDiffStatus::Added);
        assert_eq!(added.reference_index, None);
        assert_eq!(added.candidate_text, "校对新增");
        assert_eq!(
            added.text_diff,
            vec![DiffSegment {
                kind: DiffSegmentKind::Insert,
                text: "校对新增".into(),
            }]
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn standard_session_rejects_proofread_diff_calls() {
        let session = DocumentSession::from_lp_text(SAMPLE_LP.to_string()).unwrap();
        assert!(matches!(
            session.proofread_project_diff(),
            Err(crate::error::EngineError::InvalidArgument { .. })
        ));
        assert!(matches!(
            session.proofread_page_diff(0),
            Err(crate::error::EngineError::InvalidArgument { .. })
        ));
    }

    #[test]
    fn compute_text_diff_handles_empty_equal_graphemes_and_threshold_fallback() {
        // Empty and identical strings
        assert!(compute_text_diff("", "").is_empty());
        assert_eq!(
            compute_text_diff("相同文本", "相同文本"),
            vec![DiffSegment {
                kind: DiffSegmentKind::Equal,
                text: "相同文本".into(),
            }]
        );
        assert_eq!(
            compute_text_diff("", "新增"),
            vec![DiffSegment {
                kind: DiffSegmentKind::Insert,
                text: "新增".into(),
            }]
        );
        assert_eq!(
            compute_text_diff("删除", ""),
            vec![DiffSegment {
                kind: DiffSegmentKind::Delete,
                text: "删除".into(),
            }]
        );

        // Emoji ZWJ family and skin-tone modifiers must never be split mid-cluster
        let family_1 = "Hi 👨‍👩‍👧‍👦!";
        let family_2 = "Hi 👨‍👩‍👦‍👦!";
        assert_eq!(
            compute_text_diff(family_1, family_2),
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "Hi ".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "👨‍👩‍👧‍👦".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "👨‍👩‍👦‍👦".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "!".into(),
                },
            ]
        );

        let wave_light = "👋🏻";
        let wave_dark = "👋🏿";
        assert_eq!(
            compute_text_diff(wave_light, wave_dark),
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "👋🏻".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "👋🏿".into(),
                },
            ]
        );

        // Japanese NFD combining dakuten (か + \u{3099} vs か) stays intact as a single grapheme
        let nfd_ga = "か\u{3099}です";
        let nfd_ka = "かです";
        assert_eq!(
            compute_text_diff(nfd_ga, nfd_ka),
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "か\u{3099}".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "か".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "です".into(),
                },
            ]
        );

        // Above DP cell threshold (501 * 501 = 251_001 > 250_000) falls back cleanly to coarse Delete+Insert
        let big_a = format!("HEAD{}TAIL", "a".repeat(501));
        let big_b = format!("HEAD{}TAIL", "b".repeat(501));
        assert_eq!(
            compute_text_diff(&big_a, &big_b),
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "HEAD".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "a".repeat(501),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "b".repeat(501),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "TAIL".into(),
                },
            ]
        );
    }

    #[test]
    fn v2_page_diff_normalizes_crlf_and_cr_line_endings() {
        let categories = vec![CategorySnapshot {
            index: 0,
            name: "框内".into(),
            color_hex: "#000000".into(),
        }];
        let page = PageSnapshot {
            index: 0,
            name: "001.jpg".into(),
            labels: vec![
                LabelSnapshot {
                    index: 0,
                    runtime_id: 1,
                    x: 0.2,
                    y: 0.3,
                    category_index: 0,
                    translation: "第一行\n第二行\n第三行".into(),
                    proofread_text: "第一行\n第二行\n第三行".into(),
                    effective_text: "第一行\n第二行\n第三行".into(),
                    layer: crate::model::LabelLayer::Proofread,
                    is_deleted: false,
                    proofread_confirmed: false,
                    origin_index: Some(0),
                    origin_text: Some("第一行\r\n第二行\r第三行".into()),
                    origin_x: Some(0.2),
                    origin_y: Some(0.3),
                    origin_category_index: Some(0),
                },
                LabelSnapshot {
                    index: 1,
                    runtime_id: 2,
                    x: 0.5,
                    y: 0.5,
                    category_index: 0,
                    translation: "甲\n丙".into(),
                    proofread_text: "甲\n丙".into(),
                    effective_text: "甲\n丙".into(),
                    layer: crate::model::LabelLayer::Proofread,
                    is_deleted: false,
                    proofread_confirmed: false,
                    origin_index: Some(1),
                    origin_text: Some("甲\r\n乙".into()),
                    origin_x: Some(0.5),
                    origin_y: Some(0.5),
                    origin_category_index: Some(0),
                },
            ],
        };

        let diff = diff_v2_proofread_page_in_snapshot(&page, &categories);
        assert_eq!(diff.unchanged_count, 1);
        assert_eq!(diff.modified_count, 1);
        assert_eq!(diff.entries[0].status, LabelDiffStatus::Unchanged);
        assert!(!diff.entries[0].text_changed);
        assert!(diff.entries[0].text_diff.is_empty());

        assert_eq!(diff.entries[1].status, LabelDiffStatus::Modified);
        assert!(diff.entries[1].text_changed);
        assert_eq!(
            diff.entries[1].text_diff,
            vec![
                DiffSegment {
                    kind: DiffSegmentKind::Equal,
                    text: "甲\n".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Delete,
                    text: "乙".into(),
                },
                DiffSegment {
                    kind: DiffSegmentKind::Insert,
                    text: "丙".into(),
                },
            ]
        );
    }
}
