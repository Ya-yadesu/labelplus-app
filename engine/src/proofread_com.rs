use labelplus_sdk::string::LpStrSlice;
use labelplus_sdk::proofread::{
    ILpProofreadLabel, ILpProofreadPage, ILpProofreadProject, ILpTranslationLabel,
};
use windows_core::HRESULT;

use crate::error::EngineError;

/// The SDK's COM-style interface pointers are not Send/Sync because they hold a raw
/// pointer. The objects themselves are plain Rust #[implement] types with atomic reference
/// counts and RwLock-protected data, so holding the handle behind the session mutex is safe.
pub(crate) struct ProjectHandle(ILpProofreadProject);

unsafe impl Send for ProjectHandle {}

impl ProjectHandle {
    pub(crate) fn from_sdk(project: ILpProofreadProject) -> Self {
        Self(project)
    }

    fn as_sdk(&self) -> &ILpProofreadProject {
        &self.0
    }
}

#[derive(Clone, Debug)]
pub(crate) struct TranslationLabelView {
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub text: String,
}

#[derive(Clone, Debug)]
pub(crate) struct ProofreadLabelView {
    pub x: f64,
    pub y: f64,
    pub category_index: u32,
    pub text: String,
    pub confirmed: bool,
    pub deleted: bool,
}

pub(crate) fn check(hr: HRESULT) -> Result<(), EngineError> {
    if hr.is_ok() {
        Ok(())
    } else {
        Err(EngineError::from(hr))
    }
}

pub(crate) fn is_proofread_mode(project: &ProjectHandle) -> bool {
    unsafe { project.as_sdk().is_proofread_mode() }
}

pub(crate) fn page_count(project: &ProjectHandle) -> u32 {
    unsafe { project.as_sdk().page_count() }
}

pub(crate) fn category_count(project: &ProjectHandle) -> u32 {
    unsafe { project.as_sdk().category_count() }
}

pub(crate) fn comment(project: &ProjectHandle) -> String {
    let mut out = None;
    let _ = unsafe { project.as_sdk().get_comment(&mut out) };
    out.map(|s| s.to_rust_string()).unwrap_or_default()
}

pub(crate) fn category_name(project: &ProjectHandle, index: u32) -> Option<String> {
    let mut out = None;
    if unsafe { project.as_sdk().get_category(index, &mut out) }.is_err() {
        return None;
    }
    out.map(|s| s.to_rust_string())
}

pub(crate) fn page_name(project: &ProjectHandle, page_index: u32) -> Result<String, EngineError> {
    let page = page(project, page_index)?;
    let mut out = None;
    check(unsafe { page.get_name(&mut out) })?;
    Ok(out.map(|s| s.to_rust_string()).unwrap_or_default())
}

pub(crate) fn translation_count(
    project: &ProjectHandle,
    page_index: u32,
) -> Result<u32, EngineError> {
    let page = page(project, page_index)?;
    Ok(unsafe { page.translation_label_count() })
}

pub(crate) fn proofread_count(
    project: &ProjectHandle,
    page_index: u32,
) -> Result<u32, EngineError> {
    let page = page(project, page_index)?;
    Ok(unsafe { page.proofread_label_count() })
}

pub(crate) fn translation_label(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
) -> Result<TranslationLabelView, EngineError> {
    let page = page(project, page_index)?;
    let label = translation_label_of(&page, label_index)?;
    Ok(TranslationLabelView {
        x: unsafe { label.get_x() },
        y: unsafe { label.get_y() },
        category_index: unsafe { label.get_category_index() },
        text: text_of_translation(&label),
    })
}

pub(crate) fn proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
) -> Result<ProofreadLabelView, EngineError> {
    let page = page(project, page_index)?;
    let label = proofread_label_of(&page, label_index)?;
    Ok(ProofreadLabelView {
        x: unsafe { label.get_x() },
        y: unsafe { label.get_y() },
        category_index: unsafe { label.get_category_index() },
        text: text_of_proofread(&label),
        confirmed: unsafe { label.is_proofread_confirmed() },
        deleted: unsafe { label.is_deleted() },
    })
}

pub(crate) fn enable_proofread_mode(project: &ProjectHandle) -> Result<(), EngineError> {
    check(unsafe { project.as_sdk().enable_proofread_mode() })
}

pub(crate) fn set_text(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
    text: &str,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    let label = proofread_label_of(&page, label_index)?;
    check(unsafe { label.set_text(LpStrSlice::from_str(text)) })
}

pub(crate) fn set_position(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
    x: f64,
    y: f64,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    let label = proofread_label_of(&page, label_index)?;
    check(unsafe { label.set_position(x, y) })
}

pub(crate) fn set_category(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
    category_index: u32,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    let label = proofread_label_of(&page, label_index)?;
    check(unsafe { label.set_category_index(category_index) })
}

pub(crate) fn set_confirmed(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
    confirmed: bool,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    let label = proofread_label_of(&page, label_index)?;
    check(unsafe { label.set_proofread_confirmed(confirmed) })
}

pub(crate) fn add_proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    x: f64,
    y: f64,
    category_index: u32,
    text: &str,
) -> Result<u32, EngineError> {
    let page = page(project, page_index)?;
    let index = unsafe { page.proofread_label_count() };
    check(unsafe {
        page.add_proofread_label(
            x,
            y,
            category_index,
            LpStrSlice::from_str(text),
            std::ptr::null_mut(),
        )
    })?;
    Ok(index)
}

pub(crate) fn insert_proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
    x: f64,
    y: f64,
    category_index: u32,
    text: &str,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    check(unsafe {
        page.insert_proofread_label(
            label_index,
            x,
            y,
            category_index,
            LpStrSlice::from_str(text),
            std::ptr::null_mut(),
        )
    })
}

pub(crate) fn remove_proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    check(unsafe { page.remove_proofread_label(label_index) })
}

pub(crate) fn restore_proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    label_index: u32,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    check(unsafe { page.restore_proofread_label(label_index) })
}

pub(crate) fn move_proofread_label(
    project: &ProjectHandle,
    page_index: u32,
    from_index: u32,
    to_index: u32,
) -> Result<(), EngineError> {
    let page = page(project, page_index)?;
    check(unsafe { page.move_proofread_label(from_index, to_index) })
}

pub(crate) fn export_json(project: &ProjectHandle) -> Result<String, EngineError> {
    let mut out = None;
    check(unsafe { project.as_sdk().export_json(&mut out) })?;
    Ok(out.map(|s| s.to_rust_string()).unwrap_or_default())
}

pub(crate) fn export_lp_text(project: &ProjectHandle) -> Result<String, EngineError> {
    let mut out = None;
    check(unsafe { project.as_sdk().export_lp_text(&mut out) })?;
    Ok(out.map(|s| s.to_rust_string()).unwrap_or_default())
}

fn page(project: &ProjectHandle, index: u32) -> Result<ILpProofreadPage, EngineError> {
    let mut out = None;
    check(unsafe { project.as_sdk().get_page(index, &mut out) })?;
    out.ok_or_else(|| EngineError::OutOfBounds {
        message: format!("page index {index} out of bounds"),
    })
}

fn translation_label_of(
    page: &ILpProofreadPage,
    index: u32,
) -> Result<ILpTranslationLabel, EngineError> {
    let mut out = None;
    check(unsafe { page.get_translation_label(index, &mut out) })?;
    out.ok_or_else(|| EngineError::OutOfBounds {
        message: format!("translation label index {index} out of bounds"),
    })
}

fn proofread_label_of(
    page: &ILpProofreadPage,
    index: u32,
) -> Result<ILpProofreadLabel, EngineError> {
    let mut out = None;
    check(unsafe { page.get_proofread_label(index, &mut out) })?;
    out.ok_or_else(|| EngineError::OutOfBounds {
        message: format!("proofread label index {index} out of bounds"),
    })
}

fn text_of_translation(label: &ILpTranslationLabel) -> String {
    let mut out = None;
    let _ = unsafe { label.get_text(&mut out) };
    out.map(|s| s.to_rust_string()).unwrap_or_default()
}

fn text_of_proofread(label: &ILpProofreadLabel) -> String {
    let mut out = None;
    let _ = unsafe { label.get_text(&mut out) };
    out.map(|s| s.to_rust_string()).unwrap_or_default()
}
