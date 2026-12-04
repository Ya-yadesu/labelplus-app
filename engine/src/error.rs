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
