uniffi::setup_scaffolding!();

pub mod command;
pub mod diff;
pub mod error;
pub mod format;
pub mod model;
mod proofread_com;
mod proofread_command;
pub mod proofread_meta;
mod proofread_state;
pub mod reconcile;
pub mod session;

pub use diff::{
    DiffSegment, DiffSegmentKind, LabelDiffEntry, LabelDiffStatus, PageDiffSnapshot,
    ProjectDiffSnapshot, diff_projects, diff_single_page,
};
pub use error::EngineError;
pub use model::{
    CategoryPreset, CategorySnapshot, DEFAULT_COLOR_HEX_LIST, DocumentEvent, DocumentFormat,
    LabelLayer, LabelSnapshot, PageRenameEntry, PageSnapshot, ProjectSnapshot,
    ProofreadConfirmedTarget, RestoreLabelInput, SessionEventListener, SessionKind,
    TranslationUpdate,
};
pub use proofread_meta::ProofreadCompanionStatus;
pub use reconcile::{
    ReconcileChangeItem, ReconcileChangeKind, ReconcileReport, ReconcileStatus,
};
pub use session::DocumentSession;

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
