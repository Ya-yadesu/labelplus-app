uniffi::setup_scaffolding!();

pub mod backup;
pub mod command;
pub mod diff;
pub mod error;
pub mod format;
pub mod format_checker;
pub mod model;
pub mod multi_merge;
pub mod picture_match;
mod proofread_com;
mod proofread_command;
pub mod proofread_meta;
mod proofread_state;
pub mod reconcile;
pub mod search_replace;
pub mod session;
pub mod text_tools;

pub use backup::{
    ProofreadBackupPairInfo, backup_directory, backup_root_directory, backup_source_bucket_name,
    create_proofread_backup_pair, create_standard_backup, find_newer_different_backup,
    find_newer_different_proofread_backup, inferred_project_directory_for_backup,
    inferred_source_filename_for_backup, inferred_source_format_for_backup,
    is_proofread_backup_path, prune_old_backups, prune_old_proofread_backups,
};
pub use diff::{
    DiffSegment, DiffSegmentKind, LabelDiffEntry, LabelDiffStatus, PageDiffSnapshot,
    ProjectDiffSnapshot, compute_inline_text_diff, diff_projects, diff_single_page,
    diff_v2_proofread_page, diff_v2_proofread_project,
};
pub use error::EngineError;
pub use format_checker::{
    FormatIssue, FormatIssueKind, auto_fix_format_text, build_format_fix_updates,
    normalize_newlines, scan_format_issues,
};
pub use model::{
    CategoryPreset, CategorySnapshot, DEFAULT_COLOR_HEX_LIST, DocumentEvent, DocumentFormat,
    LabelLayer, LabelSnapshot, PageRenameEntry, PageSnapshot, ProjectSnapshot,
    ProofreadConfirmedTarget, RestoreLabelInput, SessionEventListener, SessionKind,
    TranslationUpdate,
};
pub use multi_merge::{
    MergeCandidateRef, MergeImageSlot, MergeSlotSelection, MergeSourceInput, MergeTargetSlot,
    MergeTranslationCandidate, MultiMergePlanResult, build_merged_document_session,
    build_multi_merge_plan, normalize_merge_basename, normalize_merge_relative_path,
};
pub use picture_match::{
    PictureRemapConfidence, PictureRemapSuggestion, extract_numeric_signature, natural_compare,
    natural_sort_strings, plan_safe_rename_steps, suggest_picture_remaps,
};
pub use proofread_meta::{ProofreadCompanionStatus, detect_companion_proofread_project};
pub use reconcile::{
    ReconcileChangeItem, ReconcileChangeKind, ReconcileReport, ReconcileStatus,
};
pub use search_replace::{
    ReplaceAllResult, SearchMatch, SearchMatchesResult, build_replace_all_updates,
    find_all_search_matches, next_search_match_index, previous_search_match_index,
    replace_single_search_match,
};
pub use session::DocumentSession;
pub use text_tools::{
    DEFAULT_EXPORT_TEMPLATE, LigatureMatch, LigatureRule, LigatureShadowWarning,
    detect_ligature_duplicate_triggers, detect_ligature_prefix_shadowing,
    match_ligature_replacement, resolve_export_base_name, sanitize_export_template,
};

#[uniffi::export]
pub fn engine_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[uniffi::export]
pub fn is_proofread_project_file(path: String) -> bool {
    std::fs::read_to_string(path)
        .map(|content| crate::format::is_proofread_json(&content))
        .unwrap_or(false)
}
