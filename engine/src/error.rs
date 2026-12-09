use thiserror::Error;

#[derive(Debug, Error, uniffi::Error)]
pub enum EngineError {
    #[error("I/O error: {message}")]
    Io { message: String },
    #[error("Invalid format: {message}")]
    InvalidFormat { message: String },
    #[error("Invalid argument: {message}")]
    InvalidArgument { message: String },
    #[error("Index out of bounds: {message}")]
    OutOfBounds { message: String },
    #[error("Not found: {message}")]
    NotFound { message: String },
    #[error("Category '{name}' is still used by labels")]
    CategoryInUse { name: String },
    #[error("Duplicate category name: '{name}'")]
    DuplicateCategory { name: String },
    #[error("Duplicate page name: '{name}'")]
    DuplicatePage { name: String },
    #[error("Nothing to undo")]
    NothingToUndo,
    #[error("Nothing to redo")]
    NothingToRedo,
    #[error("Already exists: {path}")]
    AlreadyExists { path: String },
}

impl From<std::io::Error> for EngineError {
    fn from(value: std::io::Error) -> Self {
        Self::Io {
            message: value.to_string(),
        }
    }
}

impl From<labelplus_sdk::LpFormatError> for EngineError {
    fn from(value: labelplus_sdk::LpFormatError) -> Self {
        Self::InvalidFormat {
            message: value.to_string(),
        }
    }
}

impl From<windows_core::HRESULT> for EngineError {
    fn from(hr: windows_core::HRESULT) -> Self {
        use labelplus_sdk::{
            E_BOUNDS, E_INVALIDARG, LP_E_PROOFREAD_MODE_ACTIVE, LP_E_PROOFREAD_MODE_INACTIVE,
        };
        if hr == E_BOUNDS {
            Self::OutOfBounds {
                message: "sdk index out of bounds".into(),
            }
        } else if hr == E_INVALIDARG
            || hr == LP_E_PROOFREAD_MODE_ACTIVE
            || hr == LP_E_PROOFREAD_MODE_INACTIVE
        {
            Self::InvalidArgument {
                message: format!("sdk rejected the operation (HRESULT 0x{:08X})", hr.0),
            }
        } else {
            Self::InvalidFormat {
                message: format!("sdk call failed (HRESULT 0x{:08X})", hr.0),
            }
        }
    }
}
