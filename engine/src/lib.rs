uniffi::setup_scaffolding!();

pub mod command;
pub mod error;
pub mod format;
pub mod model;
pub mod session;

pub use error::EngineError;
pub use model::{
    CategorySnapshot, DEFAULT_COLOR_HEX_LIST, DocumentEvent, DocumentFormat, LabelSnapshot,
    PageSnapshot, ProjectSnapshot, SessionEventListener,
};
pub use session::DocumentSession;

#[uniffi::export]
pub fn engine_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[cfg(test)]
mod tests {
    use std::sync::{Arc, Mutex};

    use super::*;

    struct RecordingListener {
        session: Arc<DocumentSession>,
        events: Arc<Mutex<Vec<DocumentEvent>>>,
    }

    impl SessionEventListener for RecordingListener {
        fn on_event(&self, event: DocumentEvent) {
            // Re-entrancy check: reading snapshot inside listener must not deadlock.
            let _ = self.session.snapshot();
            self.events.lock().unwrap().push(event);
        }
    }

    #[test]
    fn lp_text_roundtrip_and_undo_redo_with_dirty_tracking() {
        let sample = "\u{FEFF}1,0\n-\n框内\n框外\n-\n测试备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句台词\n\n";
        let session = DocumentSession::from_lp_text(sample.to_string()).unwrap();

        let snap = session.snapshot();
        assert_eq!(snap.categories.len(), 2);
        assert_eq!(snap.categories[0].color_hex, "FF0000");
        assert_eq!(snap.categories[1].color_hex, "0000FF");
        assert_eq!(snap.pages.len(), 1);
        assert_eq!(snap.pages[0].name, "001.jpg");
        assert_eq!(snap.pages[0].labels.len(), 1);
        assert!(!snap.is_dirty);
        assert!(!snap.can_undo);

        // Edit translation & verify dirty + undo/redo
        session
            .set_label_translation(0, 0, "修改后的台词".into(), false)
            .unwrap();
        assert!(session.is_dirty());
        assert!(session.can_undo());
        assert_eq!(
            session.snapshot().pages[0].labels[0].effective_text,
            "修改后的台词"
        );

        // Undo returns to exact saved state -> dirty becomes false again!
        session.undo().unwrap();
        assert!(!session.is_dirty());
        assert!(session.can_redo());
        assert_eq!(
            session.snapshot().pages[0].labels[0].effective_text,
            "第一句台词"
        );

        // Redo restores edit -> dirty becomes true again
        session.redo().unwrap();
        assert!(session.is_dirty());
        assert_eq!(
            session.snapshot().pages[0].labels[0].effective_text,
            "修改后的台词"
        );

        // Export LP text and re-import to verify lossless roundtrip
        let exported = session.export_lp_text();
        let reloaded = DocumentSession::from_lp_text(exported).unwrap();
        assert_eq!(
            reloaded.snapshot().pages[0].labels[0].translation,
            "修改后的台词"
        );
    }

    #[test]
    fn strict_sdk_json_rejects_meo_json_and_meo_loader_preserves_colors() {
        let meo = r#"{
            "version": [1, 0],
            "comment": "Meo 项目",
            "groupList": [
                { "name": "框内", "color": "12AB34" },
                { "name": "拟声词", "color": "FF8800" }
            ],
            "transMap": {
                "page01.png": [
                    { "index": 2, "groupId": 1, "x": 0.6, "y": 0.7, "text": "轰！" },
                    { "index": 1, "groupId": 0, "x": 0.1, "y": 0.2, "text": "你好" }
                ]
            }
        }"#;

        // SDK JSON loader MUST reject Meo JSON rather than returning an empty project!
        assert!(DocumentSession::from_sdk_json(meo.to_string()).is_err());

        // Meo JSON loader preserves custom colors and sorts labels by index
        let session = DocumentSession::from_meo_json(meo.to_string()).unwrap();
        let snap = session.snapshot();
        assert_eq!(snap.source_format, DocumentFormat::MeoJson);
        assert_eq!(snap.comment, "Meo 项目");
        assert_eq!(snap.categories[0].color_hex, "12AB34");
        assert_eq!(snap.categories[1].name, "拟声词");
        assert_eq!(snap.categories[1].color_hex, "FF8800");
        assert_eq!(snap.pages[0].labels[0].translation, "你好");
        assert_eq!(snap.pages[0].labels[1].translation, "轰！");

        // Export back to Meo JSON and reload
        let re_exported = session.export_meo_json().unwrap();
        let reloaded = DocumentSession::from_meo_json(re_exported).unwrap();
        assert_eq!(reloaded.snapshot().categories[1].color_hex, "FF8800");
        assert_eq!(reloaded.snapshot().pages[0].labels[1].translation, "轰！");
    }

    #[test]
    fn event_listener_receives_events_without_deadlock_and_coalesces_drag() {
        let session = DocumentSession::new();
        let events = Arc::new(Mutex::new(Vec::new()));
        let token = session.add_listener(Box::new(RecordingListener {
            session: Arc::clone(&session),
            events: Arc::clone(&events),
        }));

        let page_idx = session.add_page("01.jpg".into()).unwrap();
        let label_idx = session
            .add_label(page_idx, 0.1, 0.1, 0, "drag me".into())
            .unwrap();

        // Simulate rapid drag updates coalesced into one undo command
        session
            .move_label_position(page_idx, label_idx, 0.2, 0.2, true)
            .unwrap();
        session
            .move_label_position(page_idx, label_idx, 0.5, 0.6, true)
            .unwrap();

        let snap = session.snapshot();
        assert!((snap.pages[0].labels[0].x - 0.5).abs() < 1e-6);
        assert!((snap.pages[0].labels[0].y - 0.6).abs() < 1e-6);

        // Single undo reverts entire coalesced drag back to (0.1, 0.1)
        session.undo().unwrap();
        let snap = session.snapshot();
        assert!((snap.pages[0].labels[0].x - 0.1).abs() < 1e-6);
        assert!((snap.pages[0].labels[0].y - 0.1).abs() < 1e-6);

        assert!(events.lock().unwrap().len() >= 5);
        session.remove_listener(token);
    }

    #[test]
    fn category_removal_protection_and_index_reindexing_is_reversible() {
        let session = DocumentSession::new();
        let cat2 = session
            .add_category("旁白".into(), Some("#33CC99".into()))
            .unwrap();
        assert_eq!(cat2, 2);

        let page = session.add_page("01.jpg".into()).unwrap();
        session.add_label(page, 0.5, 0.5, 2, "旁白文本".into()).unwrap();

        // Removing category 2 while used must fail
        assert!(matches!(
            session.remove_category(2),
            Err(EngineError::CategoryInUse { .. })
        ));

        // Removing unused category 1 shifts label's category_index from 2 -> 1
        session.remove_category(1).unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].category_index, 1);

        // Undo restores category 1 and shifts label's category_index back 1 -> 2
        session.undo().unwrap();
        assert_eq!(session.snapshot().categories[1].name, "框外");
        assert_eq!(session.snapshot().pages[0].labels[0].category_index, 2);
    }

    #[test]
    fn empty_undo_and_redo_return_errors_cleanly() {
        let session = DocumentSession::new();
        assert!(matches!(session.undo(), Err(EngineError::NothingToUndo)));
        assert!(matches!(session.redo(), Err(EngineError::NothingToRedo)));
    }
}
