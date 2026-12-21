use regex::{Captures, Regex, RegexBuilder};

use crate::model::{ProjectSnapshot, TranslationUpdate};

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SearchMatch {
    pub id: String,
    pub page_index: u32,
    pub page_name: String,
    pub label_index: u32,
    pub runtime_id: u64,
    pub utf16_location: u32,
    pub utf16_length: u32,
    pub matched_text: String,
    pub preview_snippet: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SearchMatchesResult {
    pub matches: Vec<SearchMatch>,
    pub regex_error: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ReplaceAllResult {
    pub updates: Vec<TranslationUpdate>,
    pub replacement_count: u32,
    pub regex_error: Option<String>,
}

/// Extracts a concise single-line error reason from `regex::Error` so compact UI banners
/// show the actual cause rather than the generic first line `"regex parse error:"`.
fn format_regex_error(err: regex::Error) -> String {
    let raw = err.to_string();
    for line in raw.lines().rev() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("error:") {
            let reason = rest.trim();
            if !reason.is_empty() {
                return reason.to_string();
            }
        }
    }
    raw.lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .unwrap_or("invalid regular expression")
        .to_string()
}

/// Expands regex replacement templates with compatibility for both ICU (`NSRegularExpression`)
/// and Rust `regex` conventions:
/// - `$$` and `\$` -> literal `$`
/// - `\\` -> literal `\`
/// - `${1}` / `${name}` -> braced numeric or named capture group
/// - `$0`, `$1`, ... -> numeric capture group (stops at first non-digit, so `$1foo` works)
/// - `$name` -> named capture group starting with ASCII letter or `_`
fn expand_replacement_template(caps: &Captures<'_>, template: &str, out: &mut String) {
    let bytes = template.as_bytes();
    let mut i = 0usize;

    while i < bytes.len() {
        match bytes[i] {
            b'\\' => {
                if i + 1 < bytes.len() && matches!(bytes[i + 1], b'$' | b'\\') {
                    out.push(bytes[i + 1] as char);
                    i += 2;
                } else {
                    out.push('\\');
                    i += 1;
                }
            }
            b'$' => {
                if i + 1 >= bytes.len() {
                    out.push('$');
                    i += 1;
                    continue;
                }
                let next = bytes[i + 1];
                if next == b'$' {
                    out.push('$');
                    i += 2;
                } else if next == b'{' {
                    if let Some(rel_close) = template[i + 2..].find('}') {
                        let inner = &template[i + 2..i + 2 + rel_close];
                        if !inner.is_empty() {
                            if inner.bytes().all(|b| b.is_ascii_digit()) {
                                if let Ok(idx) = inner.parse::<usize>()
                                    && let Some(m) = caps.get(idx)
                                {
                                    out.push_str(m.as_str());
                                }
                                i = i + 2 + rel_close + 1;
                                continue;
                            }
                            let mut inner_bytes = inner.bytes();
                            let is_valid_ident = inner_bytes
                                .next()
                                .is_some_and(|b| b.is_ascii_alphabetic() || b == b'_')
                                && inner_bytes.all(|b| b.is_ascii_alphanumeric() || b == b'_');
                            if is_valid_ident {
                                if let Some(m) = caps.name(inner) {
                                    out.push_str(m.as_str());
                                }
                                i = i + 2 + rel_close + 1;
                                continue;
                            }
                        }
                    }
                    out.push('$');
                    i += 1;
                } else if next.is_ascii_digit() {
                    let start = i + 1;
                    let mut end = start + 1;
                    while end < bytes.len() && bytes[end].is_ascii_digit() {
                        end += 1;
                    }
                    if let Ok(idx) = template[start..end].parse::<usize>()
                        && let Some(m) = caps.get(idx)
                    {
                        out.push_str(m.as_str());
                    }
                    i = end;
                } else if next.is_ascii_alphabetic() || next == b'_' {
                    let start = i + 1;
                    let mut end = start + 1;
                    while end < bytes.len()
                        && (bytes[end].is_ascii_alphanumeric() || bytes[end] == b'_')
                    {
                        end += 1;
                    }
                    let name = &template[start..end];
                    if let Some(m) = caps.name(name) {
                        out.push_str(m.as_str());
                    }
                    i = end;
                } else {
                    out.push('$');
                    i += 1;
                }
            }
            _ => {
                let ch = template[i..].chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        }
    }
}

fn build_search_regex(query: &str, ignore_case: bool, use_regex: bool) -> Result<Regex, String> {
    let pattern = if use_regex {
        query.to_string()
    } else {
        regex::escape(query)
    };
    RegexBuilder::new(&pattern)
        .case_insensitive(ignore_case)
        .build()
        .map_err(format_regex_error)
}

fn utf16_range_to_byte_range(
    text: &str,
    utf16_location: u32,
    utf16_length: u32,
) -> Option<(usize, usize)> {
    let target_start = utf16_location as usize;
    let target_end = target_start.checked_add(utf16_length as usize)?;

    let mut cur_utf16 = 0usize;
    let mut byte_start: Option<usize> = None;
    let mut byte_end: Option<usize> = None;

    for (byte_idx, ch) in text.char_indices() {
        if cur_utf16 == target_start {
            byte_start = Some(byte_idx);
        }
        if cur_utf16 == target_end {
            byte_end = Some(byte_idx);
            break;
        }
        cur_utf16 += ch.len_utf16();
    }
    if byte_start.is_none() && cur_utf16 == target_start {
        byte_start = Some(text.len());
    }
    if byte_end.is_none() && cur_utf16 == target_end {
        byte_end = Some(text.len());
    }

    match (byte_start, byte_end) {
        (Some(s), Some(e)) if s <= e => Some((s, e)),
        _ => None,
    }
}

fn make_snippet(
    text: &str,
    char_offsets: &[usize],
    match_byte_start: usize,
    match_byte_end: usize,
) -> String {
    const CONTEXT_RADIUS: usize = 18;
    let total_chars = char_offsets.len();
    let start_char = char_offsets
        .binary_search(&match_byte_start)
        .unwrap_or(0);
    let end_char = if match_byte_end >= text.len() {
        total_chars
    } else {
        char_offsets
            .binary_search(&match_byte_end)
            .unwrap_or(total_chars)
    };

    let win_start_char = start_char.saturating_sub(CONTEXT_RADIUS);
    let win_end_char = (end_char + CONTEXT_RADIUS).min(total_chars);

    let win_start_byte = char_offsets.get(win_start_char).copied().unwrap_or(0);
    let win_end_byte = if win_end_char >= total_chars {
        text.len()
    } else {
        char_offsets[win_end_char]
    };

    let mut snippet = text[win_start_byte..win_end_byte]
        .replace("\r\n", " ")
        .replace('\r', " ")
        .replace('\n', " ");
    if win_start_char > 0 {
        snippet.insert(0, '…');
    }
    if win_end_char < total_chars {
        snippet.push('…');
    }
    snippet
}

pub(crate) fn find_all_search_matches_in_snapshot(
    snapshot: &ProjectSnapshot,
    query: &str,
    ignore_case: bool,
    use_regex: bool,
) -> SearchMatchesResult {
    if query.is_empty() {
        return SearchMatchesResult {
            matches: Vec::new(),
            regex_error: None,
        };
    }

    let regex = match build_search_regex(query, ignore_case, use_regex) {
        Ok(r) => r,
        Err(err) => {
            return SearchMatchesResult {
                matches: Vec::new(),
                regex_error: Some(err),
            };
        }
    };

    let mut results = Vec::new();
    for (page_idx, page) in snapshot.pages.iter().enumerate() {
        for (label_idx, label) in page.labels.iter().enumerate() {
            if label.is_deleted || label.effective_text.is_empty() {
                continue;
            }
            let text = &label.effective_text;
            let mut m_idx = 0usize;
            let mut last_byte = 0usize;
            let mut last_utf16 = 0usize;
            let mut char_offsets: Option<Vec<usize>> = None;

            for m in regex.find_iter(text) {
                if m.start() == m.end() {
                    continue;
                }
                last_utf16 += text[last_byte..m.start()].encode_utf16().count();
                let utf16_loc = last_utf16 as u32;
                let utf16_len = text[m.start()..m.end()].encode_utf16().count() as u32;
                last_utf16 += utf16_len as usize;
                last_byte = m.end();

                let offsets = char_offsets
                    .get_or_insert_with(|| text.char_indices().map(|(i, _)| i).collect());

                results.push(SearchMatch {
                    id: format!(
                        "{page_idx}-{label_idx}-{}-{utf16_loc}-{utf16_len}-{m_idx}",
                        label.runtime_id
                    ),
                    page_index: page_idx as u32,
                    page_name: page.name.clone(),
                    label_index: label_idx as u32,
                    runtime_id: label.runtime_id,
                    utf16_location: utf16_loc,
                    utf16_length: utf16_len,
                    matched_text: m.as_str().to_string(),
                    preview_snippet: make_snippet(text, offsets, m.start(), m.end()),
                });
                m_idx += 1;
            }
        }
    }

    SearchMatchesResult {
        matches: results,
        regex_error: None,
    }
}

#[uniffi::export]
pub fn find_all_search_matches(
    snapshot: ProjectSnapshot,
    query: String,
    ignore_case: bool,
    use_regex: bool,
) -> SearchMatchesResult {
    find_all_search_matches_in_snapshot(&snapshot, &query, ignore_case, use_regex)
}

#[uniffi::export]
pub fn next_search_match_index(
    matches: Vec<SearchMatch>,
    current_index: Option<u32>,
    anchor_page_index: Option<u32>,
    anchor_label_index: Option<u32>,
    wrap_around: bool,
) -> Option<u32> {
    if matches.is_empty() {
        return None;
    }
    if let Some(cur) = current_index {
        let cur_usize = cur as usize;
        if cur_usize < matches.len() {
            if cur_usize + 1 < matches.len() {
                return Some((cur_usize + 1) as u32);
            }
            return wrap_around.then_some(0);
        }
    }

    if let Some(p) = anchor_page_index {
        let l = anchor_label_index.unwrap_or(0);
        if let Some(first_after) = matches
            .iter()
            .position(|m| m.page_index > p || (m.page_index == p && m.label_index >= l))
        {
            return Some(first_after as u32);
        }
        return wrap_around.then_some(0);
    }
    Some(0)
}

#[uniffi::export]
pub fn previous_search_match_index(
    matches: Vec<SearchMatch>,
    current_index: Option<u32>,
    anchor_page_index: Option<u32>,
    anchor_label_index: Option<u32>,
    wrap_around: bool,
) -> Option<u32> {
    if matches.is_empty() {
        return None;
    }
    let last = (matches.len() - 1) as u32;
    if let Some(cur) = current_index {
        let cur_usize = cur as usize;
        if cur_usize < matches.len() {
            if cur_usize > 0 {
                return Some((cur_usize - 1) as u32);
            }
            return wrap_around.then_some(last);
        }
    }

    if let Some(p) = anchor_page_index {
        let l = anchor_label_index.unwrap_or(u32::MAX);
        if let Some(last_before) = matches
            .iter()
            .rposition(|m| m.page_index < p || (m.page_index == p && m.label_index <= l))
        {
            return Some(last_before as u32);
        }
        return wrap_around.then_some(last);
    }
    Some(last)
}

#[uniffi::export]
pub fn replace_single_search_match(
    text: String,
    utf16_location: u32,
    utf16_length: u32,
    replacement: String,
    query: String,
    ignore_case: bool,
    use_regex: bool,
) -> Option<String> {
    let (byte_start, byte_end) = utf16_range_to_byte_range(&text, utf16_location, utf16_length)?;

    if !use_regex {
        let mut out = String::with_capacity(text.len() - (byte_end - byte_start) + replacement.len());
        out.push_str(&text[..byte_start]);
        out.push_str(&replacement);
        out.push_str(&text[byte_end..]);
        return Some(out);
    }

    let regex = build_search_regex(&query, ignore_case, true).ok()?;
    for caps in regex.captures_iter(&text) {
        if let Some(m) = caps.get(0)
            && m.start() == byte_start
            && m.end() == byte_end
        {
            let mut expanded = String::new();
            expand_replacement_template(&caps, &replacement, &mut expanded);
            let mut out = String::with_capacity(text.len() - (byte_end - byte_start) + expanded.len());
            out.push_str(&text[..byte_start]);
            out.push_str(&expanded);
            out.push_str(&text[byte_end..]);
            return Some(out);
        }
    }

    let mut matched_any = false;
    let replaced_slice = regex.replace_all(&text[byte_start..byte_end], |caps: &Captures| {
        matched_any = true;
        let mut expanded = String::new();
        expand_replacement_template(caps, &replacement, &mut expanded);
        expanded
    });
    if !matched_any {
        return None;
    }
    let mut out = String::with_capacity(text.len() - (byte_end - byte_start) + replaced_slice.len());
    out.push_str(&text[..byte_start]);
    out.push_str(&replaced_slice);
    out.push_str(&text[byte_end..]);
    Some(out)
}

pub(crate) fn build_replace_all_updates_in_snapshot(
    snapshot: &ProjectSnapshot,
    query: &str,
    replacement: &str,
    ignore_case: bool,
    use_regex: bool,
) -> ReplaceAllResult {
    if query.is_empty() {
        return ReplaceAllResult {
            updates: Vec::new(),
            replacement_count: 0,
            regex_error: None,
        };
    }

    let regex = match build_search_regex(query, ignore_case, use_regex) {
        Ok(r) => r,
        Err(err) => {
            return ReplaceAllResult {
                updates: Vec::new(),
                replacement_count: 0,
                regex_error: Some(err),
            };
        }
    };

    let mut updates = Vec::new();
    let mut total_replaced = 0u32;

    for (page_idx, page) in snapshot.pages.iter().enumerate() {
        for (label_idx, label) in page.labels.iter().enumerate() {
            if label.is_deleted || label.effective_text.is_empty() {
                continue;
            }
            let text = &label.effective_text;
            let mut out = String::with_capacity(text.len());
            let mut last_byte = 0usize;
            let mut label_changed_count = 0u32;

            for caps in regex.captures_iter(text) {
                let Some(m) = caps.get(0) else { continue };
                if m.start() == m.end() {
                    continue;
                }
                out.push_str(&text[last_byte..m.start()]);
                let before_len = out.len();
                if use_regex {
                    expand_replacement_template(&caps, replacement, &mut out);
                } else {
                    out.push_str(replacement);
                }
                if &out[before_len..] != m.as_str() {
                    label_changed_count += 1;
                }
                last_byte = m.end();
            }

            if label_changed_count == 0 {
                continue;
            }
            out.push_str(&text[last_byte..]);
            if out != *text {
                total_replaced += label_changed_count;
                updates.push(TranslationUpdate {
                    page_index: page_idx as u32,
                    label_index: label_idx as u32,
                    translation: out,
                });
            }
        }
    }

    ReplaceAllResult {
        updates,
        replacement_count: total_replaced,
        regex_error: None,
    }
}

#[uniffi::export]
pub fn build_replace_all_updates(
    snapshot: ProjectSnapshot,
    query: String,
    replacement: String,
    ignore_case: bool,
    use_regex: bool,
) -> ReplaceAllResult {
    build_replace_all_updates_in_snapshot(&snapshot, &query, &replacement, ignore_case, use_regex)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{DocumentFormat, LabelLayer, LabelSnapshot, PageSnapshot};

    fn make_label(idx: u32, id: u64, text: &str, is_deleted: bool) -> LabelSnapshot {
        LabelSnapshot {
            index: idx,
            runtime_id: id,
            x: 0.2,
            y: 0.3,
            category_index: 0,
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
            is_deleted,
        }
    }

    fn sample_snapshot() -> ProjectSnapshot {
        ProjectSnapshot {
            lp_version_major: 1,
            lp_version_minor: 0,
            comment: String::new(),
            categories: vec![],
            pages: vec![
                PageSnapshot {
                    index: 0,
                    name: "p1.jpg".into(),
                    labels: vec![
                        make_label(0, 1, "😀Hello world, hello!", false),
                        make_label(1, 2, "Deleted hello", true),
                    ],
                },
                PageSnapshot {
                    index: 1,
                    name: "p2.jpg".into(),
                    labels: vec![make_label(0, 3, "Say HELLO again", false)],
                },
            ],
            source_format: DocumentFormat::LpText,
            is_dirty: false,
            can_undo: false,
            can_redo: false,
            undo_description: None,
            redo_description: None,
            revision: 1,
        }
    }

    #[test]
    fn finds_utf16_offsets_and_skips_deleted_labels() {
        let res = find_all_search_matches(sample_snapshot(), "hello".into(), true, false);
        assert!(res.regex_error.is_none());
        assert_eq!(res.matches.len(), 3);
        // "😀" is 2 UTF-16 code units
        assert_eq!(res.matches[0].utf16_location, 2);
        assert_eq!(res.matches[0].utf16_length, 5);
        assert_eq!(res.matches[0].matched_text, "Hello");
        assert_eq!(res.matches[2].page_index, 1);
        assert_eq!(res.matches[2].utf16_location, 4);
    }

    #[test]
    fn replace_single_and_replace_all_support_regex_captures_and_literal_dollars() {
        let single = replace_single_search_match(
            "😀Hello world, hello!".into(),
            2,
            5,
            "[$1]".into(),
            "(hello)".into(),
            true,
            true,
        )
        .unwrap();
        assert_eq!(single, "😀[Hello] world, hello!");

        let all = build_replace_all_updates(
            sample_snapshot(),
            "(hello)!?".into(),
            "[$1]".into(),
            true,
            true,
        );
        assert!(all.regex_error.is_none());
        assert_eq!(all.replacement_count, 3);
        assert_eq!(all.updates.len(), 2);
        assert_eq!(all.updates[0].translation, "😀[Hello] world, [hello]");
        assert_eq!(all.updates[1].translation, "Say [HELLO] again");

        // Literal mode must not interpret `$1`
        let literal = build_replace_all_updates(
            sample_snapshot(),
            "HELLO".into(),
            "$1".into(),
            false,
            false,
        );
        assert_eq!(literal.replacement_count, 1);
        assert_eq!(literal.updates[0].translation, "Say $1 again");
    }

    #[test]
    fn invalid_regex_returns_error_without_panicking() {
        let res = find_all_search_matches(sample_snapshot(), "[unclosed".into(), true, true);
        assert!(res.regex_error.is_some());
        assert!(res.matches.is_empty());
    }

    #[test]
    fn session_search_and_replace_match_snapshot_results_including_multi_match_utf16() {
        let session = crate::session::DocumentSession::with_presets_and_pages(
            vec![],
            vec!["p1.jpg".into()],
            DocumentFormat::LpText,
        )
        .unwrap();
        session
            .add_label(0, 0.2, 0.3, 0, "😀Hello 😀hello!".into())
            .unwrap();

        let res = session.find_all_search_matches("hello".into(), true, false);
        assert!(res.regex_error.is_none());
        assert_eq!(res.matches.len(), 2);
        // "😀" = 2 UTF-16 units; "😀Hello 😀" = 2 + 5 + 1 + 2 = 10 UTF-16 units
        assert_eq!(res.matches[0].utf16_location, 2);
        assert_eq!(res.matches[1].utf16_location, 10);

        let plan = session.build_replace_all_updates("hello".into(), "hi".into(), true, false);
        assert_eq!(plan.replacement_count, 2);
        assert_eq!(plan.updates.len(), 1);
        assert_eq!(plan.updates[0].translation, "😀hi 😀hi!");
    }

    #[test]
    fn icu_compatible_replacement_templates_and_concise_errors() {
        // `$1foo` must expand group 1 followed by literal `foo` (ICU behavior)
        let adjacent = replace_single_search_match(
            "Hello world".into(),
            0,
            5,
            "$1foo".into(),
            "(Hello)".into(),
            false,
            true,
        )
        .unwrap();
        assert_eq!(adjacent, "Hellofoo world");

        // `${1}0`, `\$1`, `$$1`, `\\` and named capture `$word`
        let braced_and_escaped = replace_single_search_match(
            "Hello world".into(),
            0,
            5,
            "${1}0 \\$1 $$2 \\\\ $word ${not valid}".into(),
            "(?P<word>Hello)".into(),
            false,
            true,
        )
        .unwrap();
        assert_eq!(
            braced_and_escaped,
            "Hello0 $1 $2 \\ Hello ${not valid} world"
        );

        // Unsupported look-around & backreference produce single-line concise errors
        let lookaround = find_all_search_matches(sample_snapshot(), "(?=hello)".into(), true, true);
        let look_err = lookaround.regex_error.unwrap();
        assert!(!look_err.contains('\n'));
        assert!(look_err.to_lowercase().contains("look-around"));

        let backref = find_all_search_matches(sample_snapshot(), r"(.)\1".into(), true, true);
        let back_err = backref.regex_error.unwrap();
        assert!(!back_err.contains('\n'));
        assert!(back_err.to_lowercase().contains("backreference"));

        // Stale regex range with zero matches returns None instead of no-op Some(original)
        let stale = replace_single_search_match(
            "Hello world".into(),
            6,
            5,
            "X".into(),
            "missing".into(),
            true,
            true,
        );
        assert_eq!(stale, None);

        // Replace All counts only matches that actually change text
        let noop_all = build_replace_all_updates(
            sample_snapshot(),
            "(Hello|hello)".into(),
            "Hello".into(),
            false,
            true,
        );
        // "Hello" -> "Hello" (no-op), "hello" -> "Hello" (1 actual change)
        assert_eq!(noop_all.replacement_count, 1);
        assert_eq!(noop_all.updates.len(), 1);
    }
}
