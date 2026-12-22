#[derive(Clone, Debug)]
pub(crate) struct SavedLabel {
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub text: String,
    pub confirmed: bool,
}

#[derive(Clone, Debug)]
pub(crate) enum ProofreadCommand {
    SetText {
        page: u32,
        label: u32,
        old_text: String,
        old_confirmed: bool,
        new_text: String,
    },
    SetTextConfirmed {
        page: u32,
        label: u32,
        old_text: String,
        old_confirmed: bool,
        new_text: String,
        new_confirmed: bool,
    },
    SetPosition {
        page: u32,
        label: u32,
        old_x: f64,
        old_y: f64,
        new_x: f64,
        new_y: f64,
    },
    SetCategory {
        page: u32,
        label: u32,
        old_category: u32,
        new_category: u32,
    },
    AddLabel {
        page: u32,
        index: u32,
        label_id: u64,
        x: f64,
        y: f64,
        category: u32,
        text: String,
    },
    RemoveDerived {
        page: u32,
        label: u32,
    },
    RemoveAdded {
        page: u32,
        index: u32,
        label_id: u64,
        saved: SavedLabel,
    },
    RestoreDerived {
        page: u32,
        label: u32,
    },
    SetConfirmed {
        page: u32,
        label: u32,
        old: bool,
        new: bool,
    },
    BatchConfirmed {
        page: u32,
        indices: Vec<u32>,
    },
    BatchConfirmedPages {
        entries: Vec<(u32, Vec<u32>)>,
    },
    MoveLabel {
        page: u32,
        from: u32,
        to: u32,
    },
    BatchReconcile {
        description: String,
        ops: Vec<ProofreadCommand>,
    },
}

impl ProofreadCommand {
    pub(crate) fn description(&self) -> Option<String> {
        match self {
            Self::BatchReconcile { description, .. } => Some(description.clone()),
            Self::BatchConfirmed { .. } => Some("本页全部标记为校对完成".to_string()),
            Self::BatchConfirmedPages { .. } => Some("全部标记为校对完成".to_string()),
            _ => None,
        }
    }

    pub(crate) fn is_project_wide(&self) -> bool {
        matches!(self, Self::BatchReconcile { .. } | Self::BatchConfirmedPages { .. })
    }

    pub(crate) fn page(&self) -> u32 {
        match self {
            Self::SetText { page, .. }
            | Self::SetTextConfirmed { page, .. }
            | Self::SetPosition { page, .. }
            | Self::SetCategory { page, .. }
            | Self::AddLabel { page, .. }
            | Self::RemoveDerived { page, .. }
            | Self::RemoveAdded { page, .. }
            | Self::RestoreDerived { page, .. }
            | Self::SetConfirmed { page, .. }
            | Self::BatchConfirmed { page, .. }
            | Self::MoveLabel { page, .. } => *page,
            Self::BatchConfirmedPages { entries } => entries.first().map(|(p, _)| *p).unwrap_or(0),
            Self::BatchReconcile { ops, .. } => ops.first().map(|op| op.page()).unwrap_or(0),
        }
    }

    pub(crate) fn label(&self) -> Option<u32> {
        match self {
            Self::SetText { label, .. }
            | Self::SetTextConfirmed { label, .. }
            | Self::SetPosition { label, .. }
            | Self::SetCategory { label, .. }
            | Self::RemoveDerived { label, .. }
            | Self::RestoreDerived { label, .. }
            | Self::SetConfirmed { label, .. } => Some(*label),
            _ => None,
        }
    }

    pub(crate) fn is_structural(&self) -> bool {
        matches!(
            self,
            Self::AddLabel { .. }
                | Self::RemoveAdded { .. }
                | Self::BatchConfirmed { .. }
                | Self::BatchConfirmedPages { .. }
                | Self::MoveLabel { .. }
                | Self::BatchReconcile { .. }
        )
    }
}
