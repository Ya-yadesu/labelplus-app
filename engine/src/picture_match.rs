use std::cmp::Ordering;
use std::collections::{BTreeMap, HashMap, HashSet};

use crate::model::PageRenameEntry;

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PictureRemapConfidence {
    ExactStem,
    NumericMatch,
    FallbackOrder,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PictureRemapSuggestion {
    pub page_index: u32,
    pub original_name: String,
    pub suggested_name: String,
    pub confidence: PictureRemapConfidence,
}

/// Natural numeric-aware comparison (e.g., `2.jpg < 10.jpg`, case-insensitive with deterministic
/// exact-case tie-break) so macOS and Windows sort page filenames identically.
pub fn natural_compare(lhs: &str, rhs: &str) -> Ordering {
    let mut li = lhs.char_indices().peekable();
    let mut ri = rhs.char_indices().peekable();

    while let (Some(&(_, lc)), Some(&(_, rc))) = (li.peek(), ri.peek()) {
        if lc.is_ascii_digit() && rc.is_ascii_digit() {
            let l_start = li.peek().unwrap().0;
            let mut l_end = lhs.len();
            while let Some(&(idx, ch)) = li.peek() {
                if ch.is_ascii_digit() {
                    li.next();
                } else {
                    l_end = idx;
                    break;
                }
            }
            let r_start = ri.peek().unwrap().0;
            let mut r_end = rhs.len();
            while let Some(&(idx, ch)) = ri.peek() {
                if ch.is_ascii_digit() {
                    ri.next();
                } else {
                    r_end = idx;
                    break;
                }
            }

            let l_num = lhs[l_start..l_end].trim_start_matches('0');
            let r_num = rhs[r_start..r_end].trim_start_matches('0');
            let ord = l_num.len().cmp(&r_num.len()).then_with(|| l_num.cmp(r_num));
            if ord != Ordering::Equal {
                return ord;
            }
        } else {
            let l_lower = lc.to_lowercase();
            let r_lower = rc.to_lowercase();
            let ord = l_lower.cmp(r_lower);
            if ord != Ordering::Equal {
                return ord;
            }
            li.next();
            ri.next();
        }
    }

    match (li.peek().is_some(), ri.peek().is_some()) {
        (false, true) => Ordering::Less,
        (true, false) => Ordering::Greater,
        _ => lhs.cmp(rhs),
    }
}

#[uniffi::export]
pub fn natural_sort_strings(mut names: Vec<String>) -> Vec<String> {
    names.sort_by(|a, b| natural_compare(a, b));
    names
}

fn stem_of(filename: &str) -> &str {
    // Preserve path prefix if any, only stripping the final extension after the last path separator.
    let last_sep = filename.rfind(['/', '\\']);
    let search_from = last_sep.map(|i| i + 1).unwrap_or(0);
    match filename[search_from..].rfind('.') {
        Some(rel_dot) if rel_dot > 0 => &filename[..search_from + rel_dot],
        _ => filename,
    }
}

fn stem_lowercased(filename: &str) -> String {
    stem_of(filename).to_lowercase()
}

/// Extracts integer runs from the filename stem (stripping leading zeros),
/// e.g. `"ch01_002.png"` -> `[1, 2]`.
#[uniffi::export]
pub fn extract_numeric_signature(filename: String) -> Vec<u64> {
    extract_numeric_signature_str(&filename)
}

fn extract_numeric_signature_str(filename: &str) -> Vec<u64> {
    let stem = stem_of(filename);
    let mut numbers = Vec::new();
    let mut buffer = String::new();
    for ch in stem.chars() {
        if ch.is_ascii_digit() {
            buffer.push(ch);
        } else if !buffer.is_empty() {
            if let Ok(val) = buffer.parse::<u64>() {
                numbers.push(val);
            }
            buffer.clear();
        }
    }
    if !buffer.is_empty()
        && let Ok(val) = buffer.parse::<u64>()
    {
        numbers.push(val);
    }
    numbers
}

/// Produces collision-free non-repeating rename suggestions for missing page names.
///
/// - When `existing_page_indices` is `None`, pages whose name appears verbatim in
///   `available_images` are treated as existing.
/// - When `existing_page_indices` is `Some(...)`, the caller supplies filesystem-resolved
///   existence (handling case-insensitive APFS/NTFS volumes) along with any
///   `occupied_available_images` already claimed by existing pages.
#[uniffi::export]
pub fn suggest_picture_remaps(
    page_names: Vec<String>,
    existing_page_indices: Option<Vec<u32>>,
    available_images: Vec<String>,
    occupied_available_images: Vec<String>,
) -> Vec<PictureRemapSuggestion> {
    let available_set: HashSet<&str> = available_images.iter().map(String::as_str).collect();
    let existing_index_set: HashSet<usize> = match existing_page_indices {
        Some(indices) => indices.into_iter().map(|i| i as usize).collect(),
        None => page_names
            .iter()
            .enumerate()
            .filter_map(|(idx, name)| available_set.contains(name.as_str()).then_some(idx))
            .collect(),
    };

    let existing_valid_names: HashSet<&str> = page_names
        .iter()
        .enumerate()
        .filter_map(|(idx, name)| existing_index_set.contains(&idx).then_some(name.as_str()))
        .collect();
    let occupied_set: HashSet<&str> = occupied_available_images
        .iter()
        .map(String::as_str)
        .collect();

    let sorted_available = natural_sort_strings(available_images.clone());
    let mut remaining_images: Vec<String> = sorted_available
        .into_iter()
        .filter(|disk_name| {
            !existing_valid_names.contains(disk_name.as_str())
                && !occupied_set.contains(disk_name.as_str())
        })
        .collect();

    let missing_pages: Vec<(usize, String)> = page_names
        .iter()
        .enumerate()
        .filter_map(|(idx, name)| (!existing_index_set.contains(&idx)).then_some((idx, name.clone())))
        .collect();

    if missing_pages.is_empty() || remaining_images.is_empty() {
        return Vec::new();
    }

    let mut suggestions: HashMap<usize, PictureRemapSuggestion> = HashMap::new();
    let mut unresolved: Vec<(usize, String)> = Vec::new();

    // Pass 1: Exact case-insensitive stem match (e.g. 002.png <-> 002.jpg)
    for (idx, name) in &missing_pages {
        let target_stem = stem_lowercased(name);
        if let Some(pos) = remaining_images
            .iter()
            .position(|cand| stem_lowercased(cand) == target_stem)
        {
            let matched = remaining_images.remove(pos);
            suggestions.insert(
                *idx,
                PictureRemapSuggestion {
                    page_index: *idx as u32,
                    original_name: name.clone(),
                    suggested_name: matched,
                    confidence: PictureRemapConfidence::ExactStem,
                },
            );
        } else {
            unresolved.push((*idx, name.clone()));
        }
    }

    // Pass 2: Normalized numeric token sequence match (e.g. 002.jpg -> [2] <-> 02.jpg / 2.png)
    let mut still_unresolved: Vec<(usize, String)> = Vec::new();
    for (idx, name) in unresolved {
        let target_nums = extract_numeric_signature_str(&name);
        if !target_nums.is_empty()
            && let Some(pos) = remaining_images
                .iter()
                .position(|cand| extract_numeric_signature_str(cand) == target_nums)
        {
            let matched = remaining_images.remove(pos);
            suggestions.insert(
                idx,
                PictureRemapSuggestion {
                    page_index: idx as u32,
                    original_name: name,
                    suggested_name: matched,
                    confidence: PictureRemapConfidence::NumericMatch,
                },
            );
        } else {
            still_unresolved.push((idx, name));
        }
    }

    // Pass 2b: Unique trailing number fallback when prefix differs (e.g. page_02.jpg <-> ch01_002.jpg)
    let mut final_unresolved: Vec<(usize, String)> = Vec::new();
    for (idx, name) in still_unresolved {
        if let Some(&last_num) = extract_numeric_signature_str(&name).last() {
            let matching_positions: Vec<usize> = remaining_images
                .iter()
                .enumerate()
                .filter_map(|(pos, cand)| {
                    (extract_numeric_signature_str(cand).last() == Some(&last_num)).then_some(pos)
                })
                .collect();
            if matching_positions.len() == 1 {
                let matched = remaining_images.remove(matching_positions[0]);
                suggestions.insert(
                    idx,
                    PictureRemapSuggestion {
                        page_index: idx as u32,
                        original_name: name,
                        suggested_name: matched,
                        confidence: PictureRemapConfidence::NumericMatch,
                    },
                );
                continue;
            }
        }
        final_unresolved.push((idx, name));
    }

    // Pass 3: Positional natural-order fallback if remaining count aligns cleanly
    if !final_unresolved.is_empty() && final_unresolved.len() == remaining_images.len() {
        for ((idx, name), candidate) in final_unresolved.into_iter().zip(remaining_images) {
            suggestions.insert(
                idx,
                PictureRemapSuggestion {
                    page_index: idx as u32,
                    original_name: name,
                    suggested_name: candidate,
                    confidence: PictureRemapConfidence::FallbackOrder,
                },
            );
        }
    }

    missing_pages
        .into_iter()
        .filter_map(|(idx, _)| suggestions.remove(&idx))
        .collect()
}

/// Converts a list of desired `[page_index -> target_name]` renames into a collision-free
/// sequence of rename steps, inserting temporary placeholder names to break swaps or cycles.
#[uniffi::export]
pub fn plan_safe_rename_steps(
    current_page_names: Vec<String>,
    targets: Vec<PageRenameEntry>,
) -> Vec<PageRenameEntry> {
    let mut working = current_page_names;
    let mut deduped: BTreeMap<usize, String> = BTreeMap::new();
    for entry in targets {
        deduped.insert(entry.page_index as usize, entry.new_name);
    }

    let mut pending: Vec<(usize, String)> = deduped
        .into_iter()
        .filter_map(|(idx, raw_target)| {
            let target = raw_target.trim().to_string();
            if idx < working.len() && !target.is_empty() && working[idx] != target {
                Some((idx, target))
            } else {
                None
            }
        })
        .collect();

    if pending.is_empty() {
        return Vec::new();
    }

    // Reject duplicate final target names up front
    let mut final_names = working.clone();
    for (idx, target) in &pending {
        final_names[*idx] = target.clone();
    }
    let unique_finals: HashSet<&str> = final_names.iter().map(String::as_str).collect();
    if unique_finals.len() != final_names.len() {
        return Vec::new();
    }

    let mut steps = Vec::new();
    let mut temp_counter = 0usize;

    while !pending.is_empty() {
        if let Some(ready_pos) = pending
            .iter()
            .position(|(_, target)| !working.iter().any(|w| w == target))
        {
            let (idx, target) = pending.remove(ready_pos);
            working[idx] = target.clone();
            steps.push(PageRenameEntry {
                page_index: idx as u32,
                new_name: target,
            });
        } else {
            let (idx, ref target) = pending[0];
            let mut temp_name;
            loop {
                temp_counter += 1;
                temp_name = format!("__lp_remap_tmp_{temp_counter}_{target}");
                if !working.iter().any(|w| w == &temp_name)
                    && !final_names.iter().any(|f| f == &temp_name)
                {
                    break;
                }
            }
            working[idx] = temp_name.clone();
            steps.push(PageRenameEntry {
                page_index: idx as u32,
                new_name: temp_name,
            });
        }
    }

    steps
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn natural_sort_orders_numeric_runs_correctly() {
        let sorted = natural_sort_strings(vec![
            "10.jpg".into(),
            "2.jpg".into(),
            "1.jpg".into(),
            "ch02_10.png".into(),
            "ch02_2.png".into(),
        ]);
        assert_eq!(
            sorted,
            vec!["1.jpg", "2.jpg", "10.jpg", "ch02_2.png", "ch02_10.png"]
        );
    }

    #[test]
    fn suggest_remaps_covers_exact_stem_numeric_trailing_and_fallback() {
        let pages = vec![
            "001.jpg".into(),
            "002.png".into(),
            "003.jpg".into(),
            "page_04.jpg".into(),
            "cover.jpg".into(),
        ];
        let available = vec![
            "001.jpg".into(),
            "002.jpg".into(),
            "3.png".into(),
            "ch01_004.png".into(),
            "extra_art.webp".into(),
        ];
        let suggestions = suggest_picture_remaps(pages, None, available, vec![]);
        assert_eq!(suggestions.len(), 4);
        assert_eq!(suggestions[0].page_index, 1);
        assert_eq!(suggestions[0].suggested_name, "002.jpg");
        assert_eq!(suggestions[0].confidence, PictureRemapConfidence::ExactStem);

        assert_eq!(suggestions[1].page_index, 2);
        assert_eq!(suggestions[1].suggested_name, "3.png");
        assert_eq!(suggestions[1].confidence, PictureRemapConfidence::NumericMatch);

        assert_eq!(suggestions[2].page_index, 3);
        assert_eq!(suggestions[2].suggested_name, "ch01_004.png");
        assert_eq!(suggestions[2].confidence, PictureRemapConfidence::NumericMatch);

        assert_eq!(suggestions[3].page_index, 4);
        assert_eq!(suggestions[3].suggested_name, "extra_art.webp");
        assert_eq!(suggestions[3].confidence, PictureRemapConfidence::FallbackOrder);
    }

    #[test]
    fn plan_safe_rename_steps_breaks_swap_cycle_and_rejects_duplicates() {
        let mut names = vec!["a.jpg".to_string(), "b.jpg".to_string()];
        let steps = plan_safe_rename_steps(
            names.clone(),
            vec![
                PageRenameEntry {
                    page_index: 0,
                    new_name: "b.jpg".into(),
                },
                PageRenameEntry {
                    page_index: 1,
                    new_name: "a.jpg".into(),
                },
            ],
        );
        assert_eq!(steps.len(), 3);
        for step in steps {
            let idx = step.page_index as usize;
            assert!(!names.contains(&step.new_name));
            names[idx] = step.new_name;
        }
        assert_eq!(names, vec!["b.jpg", "a.jpg"]);

        let dup = plan_safe_rename_steps(
            vec!["a.jpg".into(), "b.jpg".into()],
            vec![PageRenameEntry {
                page_index: 0,
                new_name: "b.jpg".into(),
            }],
        );
        assert!(dup.is_empty());
    }
}
