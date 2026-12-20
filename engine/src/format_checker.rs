use crate::model::{ProjectSnapshot, TranslationUpdate};

#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum FormatIssueKind {
    ExtraBlankLines,
    AsciiDotsEllipsis,
    FullwidthPeriodEllipsis,
}

impl FormatIssueKind {
    fn id_key(self) -> &'static str {
        match self {
            Self::ExtraBlankLines => "extraBlankLines",
            Self::AsciiDotsEllipsis => "asciiDotsEllipsis",
            Self::FullwidthPeriodEllipsis => "fullwidthPeriodEllipsis",
        }
    }

    fn target_char(self) -> char {
        match self {
            Self::ExtraBlankLines => '\n',
            Self::AsciiDotsEllipsis => '.',
            Self::FullwidthPeriodEllipsis => '。',
        }
    }

    fn replacement(self) -> &'static str {
        match self {
            Self::ExtraBlankLines => "\n",
            Self::AsciiDotsEllipsis => "…",
            Self::FullwidthPeriodEllipsis => "…",
        }
    }

    const ALL: [FormatIssueKind; 3] = [
        Self::ExtraBlankLines,
        Self::AsciiDotsEllipsis,
        Self::FullwidthPeriodEllipsis,
    ];
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FormatIssue {
    pub id: String,
    pub page_index: u32,
    pub page_name: String,
    pub label_index: u32,
    pub runtime_id: u64,
    pub kind: FormatIssueKind,
    pub matched_text: String,
    pub full_text: String,
    pub preview_snippet: String,
}

pub(crate) fn normalize_newlines_str(text: &str) -> String {
    text.replace("\r\n", "\n").replace('\r', "\n")
}

fn make_preview_snippet(normalized_text: &str) -> String {
    let single_line = normalized_text.replace('\n', " ↵ ");
    let mut chars = single_line.chars();
    let prefix: String = chars.by_ref().take(48).collect();
    if chars.next().is_some() {
        format!("{prefix}…")
    } else {
        prefix
    }
}

/// Finds all maximal runs of `target` with length >= 2 in `text`.
fn find_char_runs(text: &str, target: char) -> Vec<String> {
    let mut matches = Vec::new();
    let mut run_len = 0usize;
    for ch in text.chars() {
        if ch == target {
            run_len += 1;
        } else {
            if run_len >= 2 {
                matches.push(std::iter::repeat_n(target, run_len).collect());
            }
            run_len = 0;
        }
    }
    if run_len >= 2 {
        matches.push(std::iter::repeat_n(target, run_len).collect());
    }
    matches
}

fn replace_char_runs(text: &str, target: char, replacement: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut run_len = 0usize;
    for ch in text.chars() {
        if ch == target {
            run_len += 1;
        } else {
            if run_len >= 2 {
                out.push_str(replacement);
            } else if run_len == 1 {
                out.push(target);
            }
            run_len = 0;
            out.push(ch);
        }
    }
    if run_len >= 2 {
        out.push_str(replacement);
    } else if run_len == 1 {
        out.push(target);
    }
    out
}

#[uniffi::export]
pub fn normalize_newlines(text: String) -> String {
    normalize_newlines_str(&text)
}

pub(crate) fn scan_format_issues_in_snapshot(
    snapshot: &ProjectSnapshot,
    page_index: Option<u32>,
) -> Vec<FormatIssue> {
    let mut issues = Vec::new();
    for (page_idx, page) in snapshot.pages.iter().enumerate() {
        let page_idx_u32 = page_idx as u32;
        if let Some(target) = page_index
            && page_idx_u32 != target
        {
            continue;
        }
        for (label_idx, label) in page.labels.iter().enumerate() {
            if label.is_deleted || label.effective_text.is_empty() {
                continue;
            }
            let text = normalize_newlines_str(&label.effective_text);
            let preview_snippet = make_preview_snippet(&text);
            let label_idx_u32 = label_idx as u32;

            for kind in FormatIssueKind::ALL {
                let runs = find_char_runs(&text, kind.target_char());
                for (match_idx, matched_text) in runs.into_iter().enumerate() {
                    issues.push(FormatIssue {
                        id: format!(
                            "{page_idx}-{label_idx}-{}-{}-{match_idx}",
                            label.runtime_id,
                            kind.id_key()
                        ),
                        page_index: page_idx_u32,
                        page_name: page.name.clone(),
                        label_index: label_idx_u32,
                        runtime_id: label.runtime_id,
                        kind,
                        matched_text,
                        full_text: text.clone(),
                        preview_snippet: preview_snippet.clone(),
                    });
                }
            }
        }
    }
    issues
}

#[uniffi::export]
pub fn scan_format_issues(
    snapshot: ProjectSnapshot,
    page_index: Option<u32>,
) -> Vec<FormatIssue> {
    scan_format_issues_in_snapshot(&snapshot, page_index)
}

#[uniffi::export]
pub fn auto_fix_format_text(text: String, only_kind: Option<FormatIssueKind>) -> String {
    let mut result = normalize_newlines_str(&text);
    match only_kind {
        Some(kind) => {
            result = replace_char_runs(&result, kind.target_char(), kind.replacement());
        }
        None => {
            for kind in FormatIssueKind::ALL {
                result = replace_char_runs(&result, kind.target_char(), kind.replacement());
            }
        }
    }
    result
}

pub(crate) fn build_format_fix_updates_in_snapshot(
    snapshot: &ProjectSnapshot,
    page_index: Option<u32>,
) -> Vec<TranslationUpdate> {
    let mut updates = Vec::new();
    for (page_idx, page) in snapshot.pages.iter().enumerate() {
        let page_idx_u32 = page_idx as u32;
        if let Some(target) = page_index
            && page_idx_u32 != target
        {
            continue;
        }
        for (label_idx, label) in page.labels.iter().enumerate() {
            if label.is_deleted {
                continue;
            }
            let normalized = normalize_newlines_str(&label.effective_text);
            let fixed = auto_fix_format_text(normalized.clone(), None);
            if fixed != normalized {
                updates.push(TranslationUpdate {
                    page_index: page_idx_u32,
                    label_index: label_idx as u32,
                    translation: fixed,
                });
            }
        }
    }
    updates
}

#[uniffi::export]
pub fn build_format_fix_updates(
    snapshot: ProjectSnapshot,
    page_index: Option<u32>,
) -> Vec<TranslationUpdate> {
    build_format_fix_updates_in_snapshot(&snapshot, page_index)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{DocumentFormat, LabelLayer, LabelSnapshot, PageSnapshot};

    fn sample_snapshot() -> ProjectSnapshot {
        ProjectSnapshot {
            lp_version_major: 1,
            lp_version_minor: 0,
            comment: String::new(),
            categories: vec![],
            pages: vec![PageSnapshot {
                index: 0,
                name: "001.jpg".into(),
                labels: vec![
                    LabelSnapshot {
                        index: 0,
                        runtime_id: 101,
                        x: 0.2,
                        y: 0.3,
                        category_index: 0,
                        translation: "你好...\r\n\r\n世界。。".into(),
                        proofread_text: String::new(),
                        proofread_confirmed: false,
                        effective_text: "你好...\r\n\r\n世界。。".into(),
                        layer: LabelLayer::Translation,
                        origin_index: None,
                        origin_x: None,
                        origin_y: None,
                        origin_category_index: None,
                        origin_text: None,
                        is_deleted: false,
                    },
                    LabelSnapshot {
                        index: 1,
                        runtime_id: 102,
                        x: 0.5,
                        y: 0.5,
                        category_index: 0,
                        translation: "已删...".into(),
                        proofread_text: String::new(),
                        proofread_confirmed: false,
                        effective_text: "已删...".into(),
                        layer: LabelLayer::Proofread,
                        origin_index: Some(1),
                        origin_x: Some(0.5),
                        origin_y: Some(0.5),
                        origin_category_index: Some(0),
                        origin_text: Some("已删...".into()),
                        is_deleted: true,
                    },
                ],
            }],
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
    fn scans_all_three_issue_kinds_and_skips_deleted_labels() {
        let issues = scan_format_issues(sample_snapshot(), None);
        assert_eq!(issues.len(), 3);
        assert_eq!(issues[0].kind, FormatIssueKind::ExtraBlankLines);
        assert_eq!(issues[0].matched_text, "\n\n");
        assert_eq!(issues[1].kind, FormatIssueKind::AsciiDotsEllipsis);
        assert_eq!(issues[1].matched_text, "...");
        assert_eq!(issues[2].kind, FormatIssueKind::FullwidthPeriodEllipsis);
        assert_eq!(issues[2].matched_text, "。。");
        assert_eq!(issues[0].id, "0-0-101-extraBlankLines-0");
    }

    #[test]
    fn auto_fix_respects_only_kind_and_preserves_single_punctuation() {
        let input = "第一行.\n\n\n第二行...第三行。第四行。。。".to_string();
        let dots_only = auto_fix_format_text(input.clone(), Some(FormatIssueKind::AsciiDotsEllipsis));
        assert_eq!(dots_only, "第一行.\n\n\n第二行…第三行。第四行。。。");

        let all_fixed = auto_fix_format_text(input, None);
        assert_eq!(all_fixed, "第一行.\n第二行…第三行。第四行…");
    }

    #[test]
    fn build_updates_skips_deleted_and_unchanged_labels() {
        let updates = build_format_fix_updates(sample_snapshot(), None);
        assert_eq!(updates.len(), 1);
        assert_eq!(updates[0].page_index, 0);
        assert_eq!(updates[0].label_index, 0);
        assert_eq!(updates[0].translation, "你好…\n世界…");
    }

    #[test]
    fn session_format_scan_and_fix_updates_work_in_process() {
        let session = crate::session::DocumentSession::with_presets_and_pages(
            vec![],
            vec!["001.jpg".into()],
            DocumentFormat::LpText,
        )
        .unwrap();
        session
            .add_label(0, 0.2, 0.3, 0, "你好...\n\n世界。。".into())
            .unwrap();

        let issues = session.scan_format_issues(None);
        assert_eq!(issues.len(), 3);
        let updates = session.build_format_fix_updates(Some(0));
        assert_eq!(updates.len(), 1);
        assert_eq!(updates[0].translation, "你好…\n世界…");
    }
}
