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
    fn meo_loader_preserves_colors_and_sorts_labels_by_index() {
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

    #[test]
    fn meo_json_preserves_page_order_and_move_page_results() {
        let meo = r#"{
            "version": [1, 0],
            "comment": "",
            "groupList": [
                { "name": "框内", "color": "FF0000FF" }
            ],
            "transMap": {
                "2.jpg": [
                    { "index": 1, "groupId": 0, "x": 0.1, "y": 0.1, "text": "第二页" }
                ],
                "10.jpg": [
                    { "index": 1, "groupId": 0, "x": 0.2, "y": 0.2, "text": "第十页" }
                ],
                "1.jpg": [
                    { "index": 1, "groupId": 0, "x": 0.3, "y": 0.3, "text": "第一页" }
                ]
            }
        }"#;

        let session = DocumentSession::from_meo_json(meo.to_string()).unwrap();
        let page_names: Vec<String> = session
            .snapshot()
            .pages
            .into_iter()
            .map(|p| p.name)
            .collect();
        assert_eq!(page_names, vec!["2.jpg", "10.jpg", "1.jpg"]);
        assert_eq!(session.snapshot().categories[0].color_hex, "FF0000FF");

        // Move "1.jpg" to index 0 and ensure export -> reload keeps the moved order
        session.move_page(2, 0).unwrap();
        let exported = session.export_meo_json().unwrap();
        let reloaded = DocumentSession::from_meo_json(exported).unwrap();
        let reordered_names: Vec<String> = reloaded
            .snapshot()
            .pages
            .into_iter()
            .map(|p| p.name)
            .collect();
        assert_eq!(reordered_names, vec!["1.jpg", "2.jpg", "10.jpg"]);
    }

    #[test]
    fn loaders_and_editors_enforce_invariants_and_legacy_group_rules() {
        // Empty categories rejected across LP and Meo JSON
        let empty_cat_lp = "1,0\n-\n-\n\n";
        assert!(DocumentSession::from_lp_text(empty_cat_lp.into()).is_err());

        let empty_cat_meo = r#"{"version":[1,0],"groupList":[],"transMap":{}}"#;
        assert!(DocumentSession::from_meo_json(empty_cat_meo.into()).is_err());

        // Out-of-bounds category_index / groupId rejected
        let oob_lp = "1,0\n-\n框内\n-\n\n>>>>>>>>[01.jpg]<<<<<<<<\n----------------[1]----------------[0.5,0.5,3]\nhi\n";
        assert!(DocumentSession::from_lp_text(oob_lp.into()).is_err());

        let oob_meo = r#"{"version":[1,0],"groupList":[{"name":"框内","color":"FF0000"}],"transMap":{"01.jpg":[{"index":1,"groupId":5,"x":0.5,"y":0.5,"text":"hi"}]}}"#;
        assert!(DocumentSession::from_meo_json(oob_meo.into()).is_err());

        // Duplicate categories & duplicate pages rejected
        let dup_cat_meo = r#"{"version":[1,0],"groupList":[{"name":"框内","color":"FF0000"},{"name":"框内","color":"00FF00"}],"transMap":{}}"#;
        assert!(DocumentSession::from_meo_json(dup_cat_meo.into()).is_err());

        let dup_page_lp = "1,0\n-\n框内\n-\n\n>>>>>>>>[01.jpg]<<<<<<<<\n----------------[1]----------------[0.1,0.1,1]\na\n\n>>>>>>>>[01.jpg]<<<<<<<<\n----------------[1]----------------[0.2,0.2,1]\nb\n";
        assert!(DocumentSession::from_lp_text(dup_page_lp.into()).is_err());

        // Legacy TransGroup constraint: no whitespace or '|' in category names
        let session = DocumentSession::new();
        assert!(session.add_category("bad name".into(), None).is_err());
        assert!(session.add_category("bad|name".into(), None).is_err());
        assert!(
            session
                .update_category(0, "a b".into(), "FF0000".into())
                .is_err()
        );
        assert!(
            session
                .update_category(0, "a|b".into(), "FF0000".into())
                .is_err()
        );
    }

    #[test]
    fn coalescing_pops_noop_and_breaks_across_undo_redo() {
        let session = DocumentSession::new();
        let page = session.add_page("01.jpg".into()).unwrap();
        let label = session
            .add_label(page, 0.2, 0.3, 0, "原稿".into())
            .unwrap();
        session.mark_saved();
        assert!(!session.is_dirty());

        // Type then backspace back to original value -> coalesced no-op popped -> clean again!
        session
            .set_label_translation(page, label, "原稿A".into(), false)
            .unwrap();
        assert!(session.is_dirty());
        session
            .set_label_translation(page, label, "原稿".into(), true)
            .unwrap();
        assert!(!session.is_dirty());

        // Drag out then back to original coords -> coalesced no-op popped -> clean again!
        session
            .move_label_position(page, label, 0.6, 0.7, false)
            .unwrap();
        assert!(session.is_dirty());
        session
            .move_label_position(page, label, 0.2, 0.3, true)
            .unwrap();
        assert!(!session.is_dirty());

        // Undo breaks coalescing so a later `coalesce: true` edit doesn't merge into prior entry
        session
            .set_label_translation(page, label, "第一次".into(), false)
            .unwrap();
        session
            .move_label_position(page, label, 0.5, 0.5, false)
            .unwrap();
        session.undo().unwrap(); // reverts move; top of undo stack is "第一次"
        session
            .set_label_translation(page, label, "第二次".into(), true)
            .unwrap();
        session.undo().unwrap(); // must revert only to "第一次", not "原稿"!
        assert_eq!(
            session.snapshot().pages[0].labels[0].translation,
            "第一次"
        );
    }

    #[test]
    fn atomic_save_writes_cleanly_without_leaving_temp_files() {
        let tmp_dir = std::env::temp_dir().join(format!(
            "labelplus_atomic_test_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&tmp_dir);
        std::fs::create_dir_all(&tmp_dir).unwrap();

        let session = DocumentSession::new();
        session
            .update_category(0, "框内".into(), "ABCDEF".into())
            .unwrap();
        let page = session.add_page("001.jpg".into()).unwrap();
        session
            .add_label(page, 0.5, 0.5, 0, "测试原子写入".into())
            .unwrap();

        let file_path = tmp_dir.join("project.json");
        session
            .save_to_file(file_path.to_string_lossy().into(), DocumentFormat::MeoJson)
            .unwrap();
        // Overwrite same path a second time
        session
            .set_label_translation(page, 0, "第二次原子写入".into(), false)
            .unwrap();
        session
            .save_to_file(file_path.to_string_lossy().into(), DocumentFormat::MeoJson)
            .unwrap();

        let reloaded = DocumentSession::from_file(file_path.to_string_lossy().into()).unwrap();
        assert_eq!(
            reloaded.snapshot().pages[0].labels[0].translation,
            "第二次原子写入"
        );
        assert_eq!(reloaded.snapshot().categories[0].color_hex, "ABCDEF");

        // Ensure no leftover temporary files in directory
        let entries: Vec<_> = std::fs::read_dir(&tmp_dir)
            .unwrap()
            .filter_map(Result::ok)
            .collect();
        assert_eq!(entries.len(), 1);
        let _ = std::fs::remove_dir_all(&tmp_dir);
    }

    #[test]
    fn presets_and_single_page_export_keep_undo_and_dirty_clean() {
        let presets = vec![
            CategoryPreset {
                name: "台词".into(),
                color_hex: "#112233".into(),
            },
            CategoryPreset {
                name: "拟声".into(),
                color_hex: "#445566".into(),
            },
        ];
        let session =
            DocumentSession::with_presets_and_pages(
                presets.clone(),
                vec!["01.jpg".into(), "02.jpg".into()],
                DocumentFormat::MeoJson,
            )
            .unwrap();
        let snap = session.snapshot();
        assert!(!snap.is_dirty);
        assert!(!snap.can_undo);
        assert_eq!(snap.source_format, DocumentFormat::MeoJson);
        assert_eq!(snap.categories.len(), 2);
        assert_eq!(snap.categories[0].name, "台词");
        assert_eq!(snap.categories[0].color_hex, "112233");
        assert_eq!(snap.pages.len(), 2);
        assert_eq!(snap.pages[0].name, "01.jpg");
        assert_eq!(snap.pages[1].name, "02.jpg");

        // Applying preset colors to LP text does not mark session dirty
        let lp = "1,0\n-\n台词\n其他\n-\n备注\n\n\n>>>>>>>>[01.jpg]<<<<<<<<\n----------------[1]----------------[0.2000,0.3000,1]\n第一页\n\n>>>>>>>>[02.jpg]<<<<<<<<\n----------------[1]----------------[0.4000,0.5000,2]\n第二页\n\n";
        let lp_session = DocumentSession::from_lp_text(lp.into()).unwrap();
        lp_session.apply_preset_colors(presets);
        assert!(!lp_session.is_dirty());
        assert!(!lp_session.can_undo());
        assert_eq!(lp_session.snapshot().categories[0].color_hex, "112233");

        // Single-page LP export contains only requested page
        let single_page = lp_session.export_page_lp_text(1).unwrap();
        let parsed_single = DocumentSession::from_lp_text(single_page).unwrap();
        let single_snap = parsed_single.snapshot();
        assert_eq!(single_snap.pages.len(), 1);
        assert_eq!(single_snap.pages[0].name, "02.jpg");
        assert_eq!(single_snap.pages[0].labels[0].translation, "第二页");
    }

    #[test]
    fn label_runtime_ids_stay_stable_across_reorder_delete_and_undo_redo() {
        let session = DocumentSession::new();
        let p0 = session.add_page("01.jpg".into()).unwrap();
        session.add_label(p0, 0.1, 0.1, 0, "A".into()).unwrap();
        session.add_label(p0, 0.2, 0.2, 0, "B".into()).unwrap();
        session.add_label(p0, 0.3, 0.3, 0, "C".into()).unwrap();

        let snap0 = session.snapshot();
        let id_a = snap0.pages[0].labels[0].runtime_id;
        let id_b = snap0.pages[0].labels[1].runtime_id;
        let id_c = snap0.pages[0].labels[2].runtime_id;
        assert!(id_a > 0 && id_b > id_a && id_c > id_b);

        // Delete A -> B becomes index 0 with id_b
        session.remove_label(p0, 0).unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].runtime_id, id_b);

        // Undo delete A -> A returns at index 0 with id_a, B returns at index 1 with id_b
        session.undo().unwrap();
        let after_undo = session.snapshot();
        assert_eq!(after_undo.pages[0].labels[0].runtime_id, id_a);
        assert_eq!(after_undo.pages[0].labels[1].runtime_id, id_b);

        // Reorder C to index 0, then undo and redo
        session.reorder_label(p0, 2, 0).unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].runtime_id, id_c);
        session.undo().unwrap();
        assert_eq!(session.snapshot().pages[0].labels[2].runtime_id, id_c);
        session.redo().unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].runtime_id, id_c);

        // Remove entire page and undo -> all runtime_ids preserved
        session.remove_page(p0).unwrap();
        session.undo().unwrap();
        let ids: Vec<u64> = session.snapshot().pages[0]
            .labels
            .iter()
            .map(|l| l.runtime_id)
            .collect();
        assert_eq!(ids, vec![id_c, id_a, id_b]);
    }

    #[test]
    fn batch_translations_single_undo_and_backup_preserves_dirty_state() {
        let session = DocumentSession::new();
        let p0 = session.add_page("01.jpg".into()).unwrap();
        session.add_label(p0, 0.1, 0.1, 0, "繁體字...".into()).unwrap();
        session.add_label(p0, 0.2, 0.2, 0, "測試。。".into()).unwrap();
        session.mark_saved();
        assert!(!session.is_dirty());

        let changed = session
            .batch_set_translations(
                vec![
                    TranslationUpdate {
                        page_index: 0,
                        label_index: 0,
                        translation: "繁体字…".into(),
                    },
                    TranslationUpdate {
                        page_index: 0,
                        label_index: 1,
                        translation: "测试…".into(),
                    },
                ],
                "Batch Convert".into(),
            )
            .unwrap();
        assert_eq!(changed, 2);
        assert!(session.is_dirty());
        assert_eq!(session.snapshot().pages[0].labels[0].translation, "繁体字…");
        assert_eq!(session.snapshot().pages[0].labels[1].translation, "测试…");

        // Writing backup does NOT clear dirty flag
        let tmp_bak = std::env::temp_dir().join(format!(
            "labelplus_bak_test_{}.bak",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&tmp_bak);
        session
            .write_backup_file(tmp_bak.to_string_lossy().into())
            .unwrap();
        assert!(session.is_dirty());
        let loaded_bak = DocumentSession::from_file(tmp_bak.to_string_lossy().into()).unwrap();
        assert_eq!(loaded_bak.snapshot().pages[0].labels[0].translation, "繁体字…");
        assert!(!loaded_bak.is_dirty());
        assert_eq!(loaded_bak.snapshot().source_format, DocumentFormat::MeoJson);

        // mark_recovered restores target format (LpText) and forces is_dirty == true until saved
        loaded_bak.mark_recovered(DocumentFormat::LpText);
        assert!(loaded_bak.is_dirty());
        assert_eq!(loaded_bak.snapshot().source_format, DocumentFormat::LpText);
        let _ = std::fs::remove_file(&tmp_bak);

        // Single undo reverts all batch edits and restores clean state
        session.undo().unwrap();
        assert!(!session.is_dirty());
        assert_eq!(session.snapshot().pages[0].labels[0].translation, "繁體字...");
        assert_eq!(session.snapshot().pages[0].labels[1].translation, "測試。。");
    }

    #[test]
    fn diff_projects_handles_mid_page_deletion_addition_movement_and_cjk_char_diff() {
        let ref_session = DocumentSession::new();
        let p0 = ref_session.add_page("001.jpg".into()).unwrap();
        ref_session.add_label(p0, 0.15, 0.20, 0, "你好世界".into()).unwrap(); // #1 -> modified text
        ref_session.add_label(p0, 0.50, 0.25, 0, "将被删除的台词".into()).unwrap(); // #2 -> deleted!
        ref_session.add_label(p0, 0.30, 0.60, 0, "后面原本第三条".into()).unwrap(); // #3 -> stays aligned despite #2 deletion!
        ref_session.add_label(p0, 0.70, 0.75, 1, "远处移动的拟声词".into()).unwrap(); // #4 -> moved far, matched by text!

        let cand_session = DocumentSession::new();
        let cp0 = cand_session.add_page("001.jpg".into()).unwrap();
        cand_session.add_label(cp0, 0.15, 0.20, 0, "你好，新世界".into()).unwrap(); // candidate #0 -> matches ref #0
        cand_session.add_label(cp0, 0.30, 0.60, 0, "后面原本第三条".into()).unwrap(); // candidate #1 -> matches ref #2 (unchanged!)
        cand_session.add_label(cp0, 0.88, 0.85, 1, "远处移动的拟声词".into()).unwrap(); // candidate #2 -> matches ref #3 (moved!)
        cand_session.add_label(cp0, 0.20, 0.85, 0, "校对全新补上的台词".into()).unwrap(); // candidate #3 -> Added!

        let diff = diff_projects(ref_session.snapshot(), cand_session.snapshot());
        assert_eq!(diff.pages.len(), 1);
        assert_eq!(diff.total_unchanged, 1);
        assert_eq!(diff.total_modified, 2);
        assert_eq!(diff.total_added, 1);
        assert_eq!(diff.total_deleted, 1);

        let entries = &diff.pages[0].entries;
        // Ref #0 <-> Cand #0: text modified with inline CJK diff
        let e0 = entries
            .iter()
            .find(|e| e.candidate_index == Some(0))
            .unwrap();
        assert_eq!(e0.status, LabelDiffStatus::Modified);
        assert_eq!(e0.reference_index, Some(0));
        assert!(e0.text_changed);
        assert!(!e0.position_changed);
        assert!(e0.text_diff.iter().any(|s| s.kind == DiffSegmentKind::Insert && s.text.contains("，新")));

        // Ref #2 <-> Cand #1: stayed aligned & unchanged even though ref #1 was deleted!
        let e1 = entries
            .iter()
            .find(|e| e.candidate_index == Some(1))
            .unwrap();
        assert_eq!(e1.status, LabelDiffStatus::Unchanged);
        assert_eq!(e1.reference_index, Some(2));

        // Ref #3 <-> Cand #2: moved beyond 0.12 distance, still matched by text similarity!
        let e2 = entries
            .iter()
            .find(|e| e.candidate_index == Some(2))
            .unwrap();
        assert_eq!(e2.status, LabelDiffStatus::Modified);
        assert_eq!(e2.reference_index, Some(3));
        assert!(e2.position_changed);
        assert!(!e2.text_changed);

        // Cand #3: Added
        let e3 = entries
            .iter()
            .find(|e| e.candidate_index == Some(3))
            .unwrap();
        assert_eq!(e3.status, LabelDiffStatus::Added);
        assert_eq!(e3.reference_index, None);

        // Ref #1: Deleted
        let del = entries
            .iter()
            .find(|e| e.status == LabelDiffStatus::Deleted)
            .unwrap();
        assert_eq!(del.reference_index, Some(1));
        assert_eq!(del.candidate_index, None);
        assert_eq!(del.reference_text, "将被删除的台词");
    }

    #[test]
    fn diff_does_not_pair_distant_empty_labels_and_editing_clears_proofread_confirmed() {
        // 1. Deleting an empty label at (0.1, 0.1) and adding an empty label at (0.8, 0.8)
        // must produce 1 Deleted + 1 Added (NOT a cross-page Modified position_changed!)
        let ref_s = DocumentSession::new();
        let rp = ref_s.add_page("01.jpg".into()).unwrap();
        ref_s.add_label(rp, 0.1, 0.1, 0, "".into()).unwrap();

        let cand_s = DocumentSession::new();
        let cp = cand_s.add_page("01.jpg".into()).unwrap();
        cand_s.add_label(cp, 0.8, 0.8, 0, "   ".into()).unwrap();

        let page_diff = diff_single_page(
            "01.jpg".into(),
            ref_s.snapshot().categories,
            cand_s.snapshot().categories,
            ref_s.snapshot().pages[0].labels.clone(),
            cand_s.snapshot().pages[0].labels.clone(),
        );
        assert_eq!(page_diff.modified_count, 0);
        assert_eq!(page_diff.deleted_count, 1);
        assert_eq!(page_diff.added_count, 1);

        // 2. Editing translation on a label with proofread_confirmed = true clears
        // proofread_confirmed so effective_text updates immediately, and undo restores it!
        let session = DocumentSession::new();
        let page = session.add_page("01.jpg".into()).unwrap();
        session
            .add_label(page, 0.5, 0.5, 0, "旧初翻".into())
            .unwrap();
        session
            .set_label_proofread(page, 0, "外部已确认校对".into(), true)
            .unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].effective_text, "外部已确认校对");

        session
            .set_label_translation(0, 0, "最新编辑文本".into(), false)
            .unwrap();
        let edited = &session.snapshot().pages[0].labels[0];
        assert!(!edited.proofread_confirmed);
        assert_eq!(edited.effective_text, "最新编辑文本");

        session.undo().unwrap();
        let reverted = &session.snapshot().pages[0].labels[0];
        assert!(reverted.proofread_confirmed);
        assert_eq!(reverted.effective_text, "外部已确认校对");
    }

    #[test]
    fn atomic_page_transactions_support_single_step_undo_and_swap_renames() {
        let session = DocumentSession::new();
        let p0 = session.add_page("001.jpg".into()).unwrap();
        let p1 = session.add_page("002.jpg".into()).unwrap();
        session.add_label(p0, 0.2, 0.2, 0, "页1台词".into()).unwrap();
        session.add_label(p1, 0.5, 0.5, 0, "页2台词".into()).unwrap();
        let id1 = session.snapshot().pages[0].labels[0].runtime_id;
        let id2 = session.snapshot().pages[1].labels[0].runtime_id;

        // 1. Atomic sync_pages: drop 002.jpg, add 003.jpg, reorder to ["003.jpg", "001.jpg"] in ONE step
        session
            .sync_pages(vec!["003.jpg".into(), "001.jpg".into()], "管理项目图片".into())
            .unwrap();
        let synced = session.snapshot();
        assert_eq!(
            synced.pages.iter().map(|p| p.name.as_str()).collect::<Vec<_>>(),
            vec!["003.jpg", "001.jpg"]
        );
        assert_eq!(synced.pages[1].labels[0].runtime_id, id1);

        // Single undo restores 002.jpg + original order + exact runtime_ids!
        session.undo().unwrap();
        let after_undo = session.snapshot();
        assert_eq!(
            after_undo.pages.iter().map(|p| p.name.as_str()).collect::<Vec<_>>(),
            vec!["001.jpg", "002.jpg"]
        );
        assert_eq!(after_undo.pages[0].labels[0].runtime_id, id1);
        assert_eq!(after_undo.pages[1].labels[0].runtime_id, id2);

        // 2. Atomic batch_rename_pages handles direct swap 001.jpg <-> 002.jpg with ONE undo step (no temp names!)
        let renamed = session
            .batch_rename_pages(
                vec![
                    PageRenameEntry {
                        page_index: 0,
                        new_name: "002.jpg".into(),
                    },
                    PageRenameEntry {
                        page_index: 1,
                        new_name: "001.jpg".into(),
                    },
                ],
                "匹配图片文件名".into(),
            )
            .unwrap();
        assert_eq!(renamed, 2);
        assert_eq!(
            session.snapshot().pages.iter().map(|p| p.name.as_str()).collect::<Vec<_>>(),
            vec!["002.jpg", "001.jpg"]
        );
        session.undo().unwrap();
        assert_eq!(
            session.snapshot().pages.iter().map(|p| p.name.as_str()).collect::<Vec<_>>(),
            vec!["001.jpg", "002.jpg"]
        );

        // 3. Atomic restore_page_with_labels adds page + labels in ONE undo step
        let restored_idx = session
            .restore_page_with_labels(
                "003.jpg".into(),
                vec![RestoreLabelInput {
                    x: 0.3,
                    y: 0.4,
                    category_index: 0,
                    translation: "恢复页台词".into(),
                }],
                "恢复缺失页面".into(),
            )
            .unwrap();
        assert_eq!(restored_idx, 2);
        assert_eq!(session.snapshot().pages[2].labels[0].translation, "恢复页台词");
        session.undo().unwrap();
        assert_eq!(session.snapshot().pages.len(), 2);
    }

    #[test]
    fn lp_delimiter_guards_reject_malformed_page_names_and_forged_comment_headers() {
        let session = DocumentSession::new();
        // Reject newlines and LP page header delimiters in page names
        assert!(session.add_page("01.jpg\n02.jpg".into()).is_err());
        assert!(session.add_page("01.jpg]<<<<<<<<".into()).is_err());
        assert!(session.add_page(">>>>>>>>[01.jpg".into()).is_err());

        let p0 = session.add_page("01.jpg".into()).unwrap();
        assert!(session.rename_page(p0, "bad\rname.jpg".into()).is_err());
        assert!(session.rename_page(p0, "bad]<<<<<<<<.jpg".into()).is_err());

        // Reject forged LP page header line inside project comment, allow normal multiline comments
        assert!(
            session
                .set_comment("正常备注\n>>>>>>>>[fake.jpg]<<<<<<<<\n续行".into())
                .is_err()
        );
        assert!(session.set_comment("第一行备注\n第二行备注".into()).is_ok());
    }

    #[test]
    fn format_loader_clamps_out_of_range_coords_and_atomic_write_preserves_symlinks() {
        // 1. Out-of-range coordinates in legacy/external files are clamped to [0.0, 1.0]
        let meo = r#"{
            "version": [1, 0],
            "comment": "",
            "groupList": [{ "name": "框内", "color": "FF0000" }],
            "transMap": {
                "01.jpg": [{ "index": 1, "groupId": 0, "x": -0.25, "y": 1.45, "text": "越界点" }]
            }
        }"#;
        let session = DocumentSession::from_meo_json(meo.into()).unwrap();
        let lbl = &session.snapshot().pages[0].labels[0];
        assert!((lbl.x - 0.0).abs() < 1e-9);
        assert!((lbl.y - 1.0).abs() < 1e-9);

        // 2. Atomic write through a symlink updates target in-place and preserves the symlink
        #[cfg(unix)]
        {
            use std::os::unix::fs::symlink;
            let base = std::env::temp_dir().join(format!(
                "lp-symlink-test-{}-{}",
                std::process::id(),
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap()
                    .as_nanos()
            ));
            let real_dir = base.join("real");
            let link_dir = base.join("link");
            std::fs::create_dir_all(&real_dir).unwrap();
            std::fs::create_dir_all(&link_dir).unwrap();

            let target_file = real_dir.join("chapter.txt");
            let link_file = link_dir.join("chapter.txt");
            session
                .save_to_file(target_file.to_string_lossy().into_owned(), DocumentFormat::LpText)
                .unwrap();
            symlink(&target_file, &link_file).unwrap();

            session
                .set_label_translation(0, 0, "经软链更新".into(), false)
                .unwrap();
            session
                .save_to_file(link_file.to_string_lossy().into_owned(), DocumentFormat::LpText)
                .unwrap();

            assert!(
                std::fs::symlink_metadata(&link_file)
                    .unwrap()
                    .file_type()
                    .is_symlink(),
                "symlink should be preserved after atomic save"
            );
            let reloaded =
                DocumentSession::from_file(target_file.to_string_lossy().into_owned()).unwrap();
            assert_eq!(reloaded.snapshot().pages[0].labels[0].translation, "经软链更新");

            let _ = std::fs::remove_dir_all(&base);
        }
    }

    #[test]
    fn lp_export_and_disk_save_share_identical_single_utf8_bom_contract() {
        let session = DocumentSession::new();
        let p0 = session.add_page("01.jpg".into()).unwrap();
        let p1 = session.add_page("02.jpg".into()).unwrap();
        session.add_label(p0, 0.25, 0.5, 0, "第一页".into()).unwrap();
        session.add_label(p1, 0.75, 0.5, 1, "第二页".into()).unwrap();

        // String exports are canonical BOM-free UTF-8 (matching Swift UniFFI `String` lift)
        let exported = session.export_lp_text();
        assert!(!exported.starts_with('\u{FEFF}'), "export_lp_text must be BOM-free");

        let single_exported = session.export_page_lp_text(1).unwrap();
        assert!(!single_exported.starts_with('\u{FEFF}'), "export_page_lp_text must be BOM-free");

        let base = std::env::temp_dir().join(format!(
            "lp-bom-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&base).unwrap();
        let full_path = base.join("full.txt");
        let page_path = base.join("page2.txt");

        session
            .save_to_file(full_path.to_string_lossy().into_owned(), DocumentFormat::LpText)
            .unwrap();
        session
            .save_page_lp_text(1, page_path.to_string_lossy().into_owned())
            .unwrap();

        // Disk saves consistently prepend a single UTF-8 BOM to the exact bytes of `export_lp_text`
        let full_bytes = std::fs::read(&full_path).unwrap();
        let page_bytes = std::fs::read(&page_path).unwrap();
        let expected_full: Vec<u8> = [format::UTF8_BOM, exported.as_bytes()].concat();
        let expected_page: Vec<u8> = [format::UTF8_BOM, single_exported.as_bytes()].concat();
        assert_eq!(full_bytes, expected_full);
        assert_eq!(page_bytes, expected_page);

        // Reloading both BOM-prefixed disk files and BOM-free strings works identically
        assert_eq!(
            DocumentSession::from_file(full_path.to_string_lossy().into_owned())
                .unwrap()
                .export_lp_text(),
            exported
        );
        assert_eq!(
            DocumentSession::from_lp_text(exported.clone())
                .unwrap()
                .export_lp_text(),
            exported
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    const PROOFREAD_V2: &str = r#"{
        "schema_version": 2, "lp_version": [1, 0],
        "categories": ["框内", "框外"], "comment": "备注", "proofread_mode": true,
        "pages": [{
            "name": "001.jpg", "proofread_initialized": true,
            "translation_labels": [
                { "x": 0.25, "y": 0.5, "category_index": 1, "text": "原文一" },
                { "x": 0.6, "y": 0.7, "category_index": 0, "text": "原文二" }
            ],
            "proofread_labels": [
                { "x": 0.25, "y": 0.5, "category_index": 1, "text": "校对后一", "proofread_confirmed": true, "deleted": false, "origin_translation_index": 0 },
                { "x": 0.6, "y": 0.7, "category_index": 0, "text": "原文二", "proofread_confirmed": false, "deleted": true, "origin_translation_index": 1 },
                { "x": 0.3, "y": 0.4, "category_index": 0, "text": "新增", "proofread_confirmed": false, "deleted": false, "origin_translation_index": null }
            ]
        }]
    }"#;

    fn proofread_session() -> Arc<DocumentSession> {
        DocumentSession::from_proofread_json(PROOFREAD_V2.to_string()).unwrap()
    }

    #[test]
    fn proofread_project_loads_both_layers() {
        let session = proofread_session();
        assert_eq!(session.session_kind(), SessionKind::Proofread);
        assert!(!session.is_dirty());
        let snapshot = session.snapshot();
        assert_eq!(snapshot.pages.len(), 1);
        assert_eq!(snapshot.pages[0].name, "001.jpg");
        assert_eq!(snapshot.pages[0].labels.len(), 3);
        let first = &snapshot.pages[0].labels[0];
        assert_eq!(first.layer, LabelLayer::Proofread);
        assert_eq!(first.translation, "校对后一");
        assert_eq!(first.effective_text, "校对后一");
        assert!(first.proofread_confirmed);
        assert!(!first.is_deleted);
    }

    #[test]
    fn proofread_origins_bind_back_to_translation_layer() {
        let snapshot = proofread_session().snapshot();
        let derived = &snapshot.pages[0].labels[0];
        assert_eq!(derived.origin_index, Some(0));
        assert_eq!(derived.origin_text.as_deref(), Some("原文一"));
        assert_eq!(derived.origin_x, Some(0.25));
        assert_eq!(derived.origin_category_index, Some(1));

        let added = &snapshot.pages[0].labels[2];
        assert_eq!(added.origin_index, None);
        assert_eq!(added.origin_text, None);
    }

    #[test]
    fn proofread_deleted_and_added_flags_survive_load() {
        let snapshot = proofread_session().snapshot();
        assert!(snapshot.pages[0].labels[1].is_deleted);
        assert!(!snapshot.pages[0].labels[2].is_deleted);
        assert_eq!(snapshot.pages[0].labels[2].translation, "新增");
    }

    #[test]
    fn proofread_project_rejects_mode_false_and_out_of_range_category() {
        let mode_off = PROOFREAD_V2.replace("\"proofread_mode\": true", "\"proofread_mode\": false");
        assert!(matches!(
            DocumentSession::from_proofread_json(mode_off),
            Err(EngineError::InvalidFormat { .. })
        ));

        let bad_category = PROOFREAD_V2.replace(
            "{ \"x\": 0.3, \"y\": 0.4, \"category_index\": 0, \"text\": \"新增\"",
            "{ \"x\": 0.3, \"y\": 0.4, \"category_index\": 9, \"text\": \"新增\"",
        );
        assert!(matches!(
            DocumentSession::from_proofread_json(bad_category),
            Err(EngineError::InvalidFormat { .. })
        ));
    }

    fn proofread_temp_dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn proofread_save_writes_both_files_and_reloads_identically() {
        let dir = proofread_temp_dir("lp-proofread-save");
        let project_path = dir.join("001_校对.proofread.json");
        std::fs::write(&project_path, PROOFREAD_V2).unwrap();
        let path = project_path.to_string_lossy().into_owned();

        let session = DocumentSession::from_proofread_file(path.clone()).unwrap();
        session.save_proofread().unwrap();
        assert!(!session.is_dirty());

        let reloaded = DocumentSession::from_proofread_file(path).unwrap();
        let before = session.snapshot();
        let after = reloaded.snapshot();
        assert_eq!(before.pages, after.pages);
        assert_eq!(before.categories, after.categories);
        assert_eq!(after.pages[0].labels[0].origin_text.as_deref(), Some("原文一"));
        assert!(after.pages[0].labels[1].is_deleted);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_save_writes_bom_prefixed_lp_with_four_decimals() {
        let dir = proofread_temp_dir("lp-proofread-lp");
        let project_path = dir.join("001_校对.proofread.json");
        std::fs::write(&project_path, PROOFREAD_V2).unwrap();
        let path = project_path.to_string_lossy().into_owned();

        let session = DocumentSession::from_proofread_file(path).unwrap();
        session.save_proofread().unwrap();

        let bytes = std::fs::read(dir.join("001_校对.txt")).unwrap();
        assert_eq!(&bytes[..3], crate::format::UTF8_BOM);
        let lp = String::from_utf8(bytes[3..].to_vec()).unwrap();
        assert!(lp.contains("0.2500,0.5000"));
        assert!(lp.contains("校对后一"));
        assert!(!lp.contains("原文二"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_exports_json_and_flattened_lp_in_memory() {
        let session = proofread_session();
        let json = session.export_proofread_json().unwrap();
        assert!(json.contains("\"schema_version\": 2"));
        assert!(json.contains("\"origin_translation_index\": 0"));
        let lp = session.export_lp_text();
        assert!(lp.contains("校对后一"));
        assert!(lp.contains("新增"));
        assert!(!lp.contains("原文二"));
    }

    #[test]
    fn proofread_text_edit_clears_confirmation_and_undoes() {
        let session = proofread_session();
        assert!(!session.is_dirty());
        session
            .set_label_translation(0, 0, "改后".into(), false)
            .unwrap();
        assert!(session.is_dirty());
        let edited = &session.snapshot().pages[0].labels[0];
        assert_eq!(edited.translation, "改后");
        assert!(!edited.proofread_confirmed);
        assert_eq!(edited.origin_text.as_deref(), Some("原文一"));

        session.undo().unwrap();
        let reverted = &session.snapshot().pages[0].labels[0];
        assert_eq!(reverted.translation, "校对后一");
        assert!(reverted.proofread_confirmed);
        assert!(!session.is_dirty());

        session.redo().unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].translation, "改后");
    }

    #[test]
    fn proofread_position_and_category_edits_are_undoable() {
        let session = proofread_session();
        session.move_label_position(0, 0, 0.4, 0.5, false).unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].x, 0.4);
        session.undo().unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].x, 0.25);

        session.set_label_category(0, 0, 0).unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].category_index, 0);
        session.undo().unwrap();
        assert_eq!(session.snapshot().pages[0].labels[0].category_index, 1);
    }

    #[test]
    fn proofread_removes_added_physically_and_derived_softly() {
        let session = proofread_session();
        // The third label is an added one: remove is physical.
        let added_id = session.snapshot().pages[0].labels[2].runtime_id;
        session.remove_label(0, 2).unwrap();
        assert_eq!(session.snapshot().pages[0].labels.len(), 2);
        session.undo().unwrap();
        let restored = &session.snapshot().pages[0].labels[2];
        assert_eq!(restored.runtime_id, added_id);
        assert_eq!(restored.translation, "新增");

        // The first label is derived from the translation layer: remove soft-deletes it.
        session.remove_label(0, 0).unwrap();
        let soft = &session.snapshot().pages[0].labels[0];
        assert_eq!(session.snapshot().pages[0].labels.len(), 3);
        assert!(soft.is_deleted);
        session.restore_label(0, 0).unwrap();
        assert!(!session.snapshot().pages[0].labels[0].is_deleted);
        assert!(matches!(
            session.restore_label(0, 2),
            Err(EngineError::InvalidArgument { .. })
        ));
    }

    #[test]
    fn proofread_confirm_all_marks_visible_labels() {
        let session = proofread_session();
        session.set_proofread_confirmed(0, 0, false).unwrap();
        session.confirm_all(0).unwrap();
        let labels = &session.snapshot().pages[0].labels;
        assert!(labels[0].proofread_confirmed);
        assert!(labels[2].proofread_confirmed);
        assert!(!labels[1].proofread_confirmed); // soft-deleted labels are skipped
        session.undo().unwrap();
        assert!(!session.snapshot().pages[0].labels[2].proofread_confirmed);
    }

    #[test]
    fn proofread_rejects_structural_and_translation_only_ops() {
        let session = proofread_session();
        assert!(matches!(
            session.add_page("002.jpg".into()),
            Err(EngineError::InvalidArgument { .. })
        ));
        assert!(matches!(
            session.remove_page(0),
            Err(EngineError::InvalidArgument { .. })
        ));
        assert!(matches!(
            session.add_category("旁白".into(), None),
            Err(EngineError::InvalidArgument { .. })
        ));
        assert!(matches!(
            session.set_comment("备注".into()),
            Err(EngineError::InvalidArgument { .. })
        ));
    }

    const PROOFREAD_LP: &str = "1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,0]\n第二句\n\n";

    #[test]
    fn proofread_undo_then_diverge_invalidates_saved_branch() {
        let session = proofread_session();
        session.set_label_translation(0, 0, "A".into(), false).unwrap();
        session.mark_saved();
        session.undo().unwrap();
        session.set_label_translation(0, 0, "B".into(), false).unwrap();
        assert!(session.is_dirty());
        assert!(!session.snapshot().can_redo);
        session.undo().unwrap();
        session.redo().unwrap();
        assert!(session.is_dirty());
    }

    #[test]
    fn proofread_coalescing_respects_save_and_history_boundaries() {
        let s = proofread_session();
        s.set_label_translation(0, 0, "A".into(), false).unwrap();
        s.mark_saved();
        s.set_label_translation(0, 0, "B".into(), true).unwrap();
        s.set_label_translation(0, 0, "C".into(), true).unwrap();
        assert!(s.is_dirty());
        s.undo().unwrap();
        assert!(!s.is_dirty());
        assert_eq!(s.snapshot().pages[0].labels[0].translation, "A");
        s.set_label_translation(0, 0, "D".into(), true).unwrap();
        assert!(!s.snapshot().can_redo);
        s.move_label_position(0, 0, 0.3, 0.4, false).unwrap();
        s.mark_saved();
        s.move_label_position(0, 0, 0.6, 0.8, true).unwrap();
        s.undo().unwrap();
        assert_eq!(s.snapshot().pages[0].labels[0].x, 0.3);
        assert!(!s.is_dirty());
        s.redo().unwrap();
        s.move_label_position(0, 0, 0.1, 0.2, true).unwrap();
        s.undo().unwrap();
        assert_eq!(s.snapshot().pages[0].labels[0].x, 0.6);
    }

    #[test]
    fn proofread_creation_protects_existing_lp_without_json() {
        let dir = proofread_temp_dir("lp-protected");
        let lp = dir.join("original.txt");
        std::fs::write(&lp, "manual edits").unwrap();
        assert!(matches!(DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.into(), lp.to_string_lossy().into_owned(), vec![], false
        ), Err(EngineError::AlreadyExists { .. })));
        assert!(!dir.join("original.proofread.json").exists());
        assert!(crate::format::write_new_atomic(&lp, b"replacement").is_err());
        assert_eq!(std::fs::read_to_string(lp).unwrap(), "manual edits");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn proofread_companion_cannot_redirect_save_to_source() {
        let dir = proofread_temp_dir("lp-link");
        let source = dir.join("source.txt");
        let project = dir.join("review.proofread.json");
        std::fs::write(&project, PROOFREAD_V2).unwrap();
        std::fs::write(&source, "original").unwrap();
        std::os::unix::fs::symlink(&source, dir.join("review.txt")).unwrap();
        let s = DocumentSession::from_proofread_file(project.to_string_lossy().into_owned()).unwrap();
        s.remove_label(0, 0).unwrap();
        assert!(s.save_proofread().is_err());
        assert!(s.export_proofread_lp_copy(source.to_string_lossy().into_owned()).is_err());
        assert_eq!(std::fs::read_to_string(source).unwrap(), "original");
        assert_eq!(std::fs::read_to_string(project).unwrap(), PROOFREAD_V2);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn proofread_noncanonical_name_has_no_implicit_lp_target() {
        let dir = proofread_temp_dir("lp-ambiguous");
        let path = dir.join("chapter.json");
        let lp = dir.join("chapter.txt");
        std::fs::write(&path, PROOFREAD_V2).unwrap();
        std::fs::write(&lp, "unrelated").unwrap();
        let s = DocumentSession::from_any_file(path.to_string_lossy().into_owned()).unwrap();
        s.remove_label(0, 0).unwrap();
        assert!(s.save_proofread().is_err());
        assert!(s.is_dirty());
        assert_eq!(std::fs::read_to_string(lp).unwrap(), "unrelated");
        assert_eq!(std::fs::read_to_string(path).unwrap(), PROOFREAD_V2);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn proofread_partial_save_invalidates_checkpoint_until_retry() {
        let dir = proofread_temp_dir("lp-partial");
        let path = dir.join("chapter.proofread.json");
        let lp = dir.join("chapter.txt");
        std::fs::write(&path, PROOFREAD_V2).unwrap();
        std::fs::create_dir(&lp).unwrap();
        let s = DocumentSession::from_proofread_file(path.to_string_lossy().into_owned()).unwrap();
        s.set_label_translation(0, 0, "edited".into(), false).unwrap();
        assert!(s.save_proofread().is_err());
        assert!(s.is_dirty());
        assert!(std::fs::read_to_string(path).unwrap().contains("edited"));
        s.undo().unwrap();
        assert!(s.is_dirty());
        std::fs::remove_dir(&lp).unwrap();
        s.save_proofread().unwrap();
        assert!(!s.is_dirty());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn proofread_move_delete_history_preserves_origin_and_identity() {
        let s = proofread_session();
        let before = s.snapshot().pages[0].labels.clone();
        s.reorder_label(0, 2, 0).unwrap();
        s.remove_label(0, 1).unwrap();
        assert!(s.set_label_translation(0, 1, "invalid".into(), false).is_err());
        assert!(s.remove_label(0, 1).is_err());
        s.undo().unwrap();
        s.undo().unwrap();
        assert_eq!(s.snapshot().pages[0].labels, before);
        s.redo().unwrap();
        s.redo().unwrap();
        let after = &s.snapshot().pages[0].labels;
        assert_eq!(after[0].runtime_id, before[2].runtime_id);
        assert_eq!(after[1].origin_index, Some(0));
        assert!(after[1].is_deleted);
        s.restore_label(0, 1).unwrap();
        s.set_proofread_confirmed(0, 1, true).unwrap();
        let reopened = DocumentSession::from_proofread_json(s.export_proofread_json().unwrap()).unwrap();
        let labels = &reopened.snapshot().pages[0].labels;
        assert!(labels[1].proofread_confirmed);
        assert!(labels[2].is_deleted);
        assert_eq!(labels[1].origin_text.as_deref(), Some("原文一"));
    }

    #[test]
    fn create_proofread_project_writes_json_and_lp() {
        let dir = proofread_temp_dir("lp-proofread-create");
        let lp_path = dir.join("001_校对.txt");
        let project_path = dir.join("001_校对.proofread.json");
        let presets = vec![
            CategoryPreset {
                name: "框内".into(),
                color_hex: "#112233".into(),
            },
            CategoryPreset {
                name: "框外".into(),
                color_hex: "#445566".into(),
            },
        ];
        let session = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            lp_path.to_string_lossy().into_owned(),
            presets,
            false,
        )
        .unwrap();

        assert_eq!(session.session_kind(), SessionKind::Proofread);
        assert!(project_path.exists());
        assert!(lp_path.exists());
        assert!(!session.is_dirty());

        let snapshot = session.snapshot();
        assert_eq!(snapshot.pages[0].labels.len(), 2);
        assert_eq!(snapshot.pages[0].labels[0].translation, "第一句");
        assert_eq!(snapshot.pages[0].labels[0].origin_index, Some(0));
        assert_eq!(
            snapshot.pages[0].labels[0].origin_text.as_deref(),
            Some("第一句")
        );
        assert_eq!(snapshot.categories[0].color_hex, "112233");

        let reloaded =
            DocumentSession::from_proofread_file(project_path.to_string_lossy().into_owned())
                .unwrap();
        assert_eq!(reloaded.snapshot().pages, snapshot.pages);
        // Colors are app-side only; the project JSON persists category names.
        let reloaded_categories = reloaded.snapshot().categories;
        assert_eq!(reloaded_categories.len(), snapshot.categories.len());
        assert_eq!(reloaded_categories[0].name, "框内");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn create_proofread_project_refuses_to_overwrite() {
        let dir = proofread_temp_dir("lp-proofread-overwrite");
        let lp_path = dir.join("001_校对.txt");
        let path = lp_path.to_string_lossy().into_owned();
        DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            path.clone(),
            Vec::new(),
            false,
        )
        .unwrap();

        assert!(matches!(
            DocumentSession::create_proofread_from_lp_text(
                PROOFREAD_LP.to_string(),
                path.clone(),
                Vec::new(),
                false,
            ),
            Err(EngineError::AlreadyExists { .. })
        ));
        DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            path,
            Vec::new(),
            true,
        )
        .unwrap();

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn from_any_file_dispatches_proofread_meo_and_lp() {
        let dir = proofread_temp_dir("lp-any-file");

        let project_path = dir.join("a.proofread.json");
        std::fs::write(&project_path, PROOFREAD_V2).unwrap();
        let project = DocumentSession::from_any_file(project_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(project.session_kind(), SessionKind::Proofread);

        let lp_path = dir.join("a.txt");
        std::fs::write(&lp_path, PROOFREAD_LP).unwrap();
        let lp = DocumentSession::from_any_file(lp_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(lp.session_kind(), SessionKind::Translation);

        let meo_path = dir.join("b.json");
        std::fs::write(
            &meo_path,
            r#"{"version":[1,0],"groupList":[{"name":"框内","color":"FF0000"}],"transMap":{"001.jpg":[{"index":1,"groupId":0,"x":0.5,"y":0.5,"text":"hi"}]}}"#,
        )
        .unwrap();
        let meo = DocumentSession::from_any_file(meo_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(meo.session_kind(), SessionKind::Translation);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_save_rejects_translation_sessions() {
        let session = DocumentSession::new();
        assert!(matches!(
            session.save_proofread(),
            Err(EngineError::InvalidArgument { .. })
        ));
        assert!(matches!(
            session.export_proofread_json(),
            Err(EngineError::InvalidArgument { .. })
        ));
    }

    #[test]
    fn proofread_custom_paths_paired_backup_and_recovery_rebuild_lp() {
        let dir = proofread_temp_dir("lp-proofread-custom-backup");
        let project_path = dir.join("ch01_审校工程.proofread.json");
        let lp_path = dir.join("第01话 校对最终版.txt");

        let session = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            project_path.to_string_lossy().into_owned(),
            lp_path.to_string_lossy().into_owned(),
            None,
            Vec::new(),
            false,
        )
        .unwrap();
        assert_eq!(
            session.proofread_companion_lp_path().as_deref(),
            Some(lp_path.to_string_lossy().as_ref())
        );
        assert!(project_path.exists());
        assert!(lp_path.exists());

        // Edit and write paired backup without clearing dirty state
        session
            .set_label_translation(0, 0, "备份中的最新校对".into(), false)
            .unwrap();
        assert!(session.is_dirty());
        let bak_json = dir.join("backup.proofread.json.bak");
        let bak_lp = dir.join("backup.txt.bak");
        session
            .write_proofread_backup_pair(
                bak_json.to_string_lossy().into_owned(),
                bak_lp.to_string_lossy().into_owned(),
            )
            .unwrap();
        assert!(session.is_dirty());
        assert!(bak_json.exists());
        assert!(bak_lp.exists());

        // Remove companion LP and recover from backup JSON only -> save rebuilds LP
        std::fs::remove_file(&lp_path).unwrap();
        let recovered =
            DocumentSession::from_proofread_file(bak_json.to_string_lossy().into_owned()).unwrap();
        recovered
            .mark_proofread_recovered(
                project_path.to_string_lossy().into_owned(),
                lp_path.to_string_lossy().into_owned(),
            )
            .unwrap();
        assert!(recovered.is_dirty());
        recovered.save_proofread().unwrap();
        assert!(!recovered.is_dirty());
        let rebuilt_lp = std::fs::read_to_string(&lp_path).unwrap();
        assert!(rebuilt_lp.contains("备份中的最新校对"));

        // Retarget companion LP path and save
        let alt_lp = dir.join("第01话_改名校对稿.txt");
        recovered
            .set_proofread_companion_lp_path(alt_lp.to_string_lossy().into_owned())
            .unwrap();
        recovered.save_proofread().unwrap();
        assert!(alt_lp.exists());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn reconcile_ignores_four_decimal_precision_and_reorders_categories_cleanly() {
        let dir = proofread_temp_dir("lp-reconcile-nodrift");
        let lp_path = dir.join("ch02_校对.txt");
        let session = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            lp_path.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();
        // Put label #2 in category 1 ("框外") so both categories are exercised
        session.set_label_category(0, 1, 1).unwrap();
        // Move to a high-precision coordinate that rounds to the exact same 4-decimal LP value
        session
            .move_label_position(0, 0, 0.2500314, 0.5000123, false)
            .unwrap();
        session.save_proofread().unwrap();

        let report = session.reconcile_companion_lp().unwrap();
        assert_eq!(report.status, ReconcileStatus::NoDrift);
        assert!(report.changes.is_empty());

        // External LP with swapped category order (1-based: 1=框外, 2=框内) -> remaps cleanly to NoDrift
        let swapped = "\u{FEFF}1,0\n-\n框外\n框内\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,2]\n第一句\n\n----------------[2]----------------[0.6000,0.7000,1]\n第二句\n\n";
        let report_swapped = session
            .reconcile_external_lp(swapped.to_string(), None, true)
            .unwrap();
        assert_eq!(report_swapped.status, ReconcileStatus::NoDrift);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn reconcile_auto_applies_small_edits_with_single_step_undo_and_detects_structural_conflicts() {
        let dir = proofread_temp_dir("lp-reconcile-apply");
        let lp_path = dir.join("ch03_校对.txt");
        let session = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            lp_path.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();

        // Soft-delete label #2 in project so flattened LP only has label #1
        session.remove_label(0, 1).unwrap();
        session.save_proofread().unwrap();

        // Pure in-place text edit -> AutoApplicable when 3-way provenance allows auto-apply
        let inplace_external = "\u{FEFF}1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n外部微调第一句\n\n";
        let inplace_report = session
            .reconcile_external_lp(
                inplace_external.to_string(),
                Some(lp_path.to_string_lossy().into_owned()),
                true,
            )
            .unwrap();
        assert_eq!(inplace_report.status, ReconcileStatus::AutoApplicable);

        // External editor modifies label #1 text AND re-adds a label at #2's old spot ->
        // R3: Added/Deleted conservatively requires NeedsReview (never silently auto-applied)
        let external = "\u{FEFF}1,0\n-\n框内\n框外\n-\n\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,0]\n外部修改第一句\n\n----------------[2]----------------[0.6000,0.7000,1]\n第二句\n\n";
        let report = session
            .reconcile_external_lp(
                external.to_string(),
                Some(lp_path.to_string_lossy().into_owned()),
                true,
            )
            .unwrap();
        assert_eq!(report.status, ReconcileStatus::NeedsReview);
        assert_eq!(report.changes.len(), 2);
        assert!(report.changes.iter().any(|c| c.kind == ReconcileChangeKind::TextModified));
        // Re-adding soft-deleted text in external LP must be treated as Added (origin = None)
        assert!(report.changes.iter().any(|c| c.kind == ReconcileChangeKind::Added));

        let applied = session
            .apply_reconcile(report.base_revision, report.changes)
            .unwrap();
        assert_eq!(applied, 2);
        assert!(session.is_dirty());
        let snap = session.snapshot();
        assert_eq!(snap.undo_description.as_deref(), Some("同步外部改动"));
        assert_eq!(snap.pages[0].labels[0].effective_text, "外部修改第一句");
        assert!(snap.pages[0].labels[1].is_deleted);
        assert_eq!(snap.pages[0].labels[2].effective_text, "第二句");
        assert_eq!(snap.pages[0].labels[2].origin_index, None);

        // Single undo reverts ALL reconcile changes atomically
        session.undo().unwrap();
        let reverted = session.snapshot();
        assert!(!reverted.is_dirty);
        assert_eq!(reverted.pages[0].labels.len(), 2);
        assert_eq!(reverted.pages[0].labels[0].effective_text, "第一句");
        assert!(reverted.pages[0].labels[1].is_deleted);

        // Structural conflict: external LP adds an extra page or changes category set
        let structural_page = "\u{FEFF}1,0\n-\n框内\n框外\n-\n\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,0]\n第一句\n\n>>>>>>>>[002.jpg]<<<<<<<<\n";
        let report_struct = session
            .reconcile_external_lp(structural_page.to_string(), None, true)
            .unwrap();
        assert_eq!(report_struct.status, ReconcileStatus::StructuralConflict);
        assert!(!report_struct.structural_reasons.is_empty());

        let structural_cat = "\u{FEFF}1,0\n-\n框内\n新分组\n-\n\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,0]\n第一句\n\n";
        let report_cat = session
            .reconcile_external_lp(structural_cat.to_string(), None, true)
            .unwrap();
        assert_eq!(report_cat.status, ReconcileStatus::StructuralConflict);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn create_proofread_rolls_back_orphan_json_when_lp_write_fails_and_maps_already_exists() {
        let dir = proofread_temp_dir("lp-proofread-rollback");
        let project_path = dir.join("orphan.proofread.json");
        // Point lp_path inside a non-existent directory so the second write fails after project_path succeeds.
        let bad_lp_path = dir.join("missing_subdir").join("orphan.txt");
        let err = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            project_path.to_string_lossy().into_owned(),
            bad_lp_path.to_string_lossy().into_owned(),
            None,
            Vec::new(),
            false,
        );
        assert!(err.is_err());
        // Rollback must remove the newly written .proofread.json so no orphan remains on disk!
        assert!(!project_path.exists());

        // `write_new_atomic` hitting an existing file must map to EngineError::AlreadyExists
        let existing = dir.join("existing.txt");
        std::fs::write(&existing, "already here").unwrap();
        assert!(matches!(
            crate::format::write_new_atomic(&existing, b"new"),
            Err(EngineError::AlreadyExists { .. })
        ));

        // Case-insensitive .TXT extension accepted cleanly
        let upper_lp = dir.join("UPPER_CASE.TXT");
        let created = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            upper_lp.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();
        assert!(upper_lp.exists());
        assert_eq!(created.session_kind(), SessionKind::Proofread);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_confirm_all_pages_is_single_undo_and_partial_save_bumps_revision() {
        let dir = proofread_temp_dir("lp-proofread-confirm-all-pages");
        let multi_page_lp = "1,0\n-\n框内\n框外\n-\n\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.2500,0.5000,1]\n第一页\n\n>>>>>>>>[002.jpg]<<<<<<<<\n----------------[1]----------------[0.4000,0.6000,2]\n第二页\n\n";
        let lp_path = dir.join("multi_校对.txt");
        let session = DocumentSession::create_proofread_from_lp_text(
            multi_page_lp.to_string(),
            lp_path.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();

        session.confirm_all_pages().unwrap();
        let confirmed_snap = session.snapshot();
        assert!(confirmed_snap.pages[0].labels[0].proofread_confirmed);
        assert!(confirmed_snap.pages[1].labels[0].proofread_confirmed);

        // Single undo reverts BOTH pages at once!
        session.undo().unwrap();
        let undone_snap = session.snapshot();
        assert!(!undone_snap.pages[0].labels[0].proofread_confirmed);
        assert!(!undone_snap.pages[1].labels[0].proofread_confirmed);
        assert!(!undone_snap.is_dirty);

        // Partial save failure on a clean session increments revision and notifies listeners
        let rev_before = session.snapshot().revision;
        let blocked_dir = dir.join("blocked_as_dir.txt");
        std::fs::create_dir(&blocked_dir).unwrap();
        session
            .set_proofread_companion_lp_path(blocked_dir.to_string_lossy().into_owned())
            .unwrap();
        assert!(session.save_proofread().is_err());
        let after_fail = session.snapshot();
        assert!(after_fail.is_dirty);
        assert!(after_fail.revision > rev_before);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_lp_path_handles_multibyte_utf8_without_panic_and_fallback_cleans_up_on_error() {
        // R6: Multibyte UTF-8 filenames where `len - suffix.len()` lands inside a UTF-8 char must never panic
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/中文测试文件.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/日本語ファイル.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/.proofread.json")),
            None
        );
        assert_eq!(
            crate::format::proofread_lp_path(std::path::Path::new("/tmp/第01话.PROOFREAD.JSON")),
            Some(std::path::PathBuf::from("/tmp/第01话.txt"))
        );

        // R7: Direct fallback write cleans up newly created target file if write/sync fails mid-way
        let dir = proofread_temp_dir("lp-fallback-cleanup");
        let target = dir.join("partial.txt");
        let err = crate::format::write_new_direct_fallback_with(&target, |file| {
            use std::io::Write;
            file.write_all(b"partial")?;
            Err(std::io::Error::new(
                std::io::ErrorKind::StorageFull,
                "simulated disk full",
            ))
        });
        assert!(err.is_err());
        assert!(!target.exists(), "failed fallback write must not leave a truncated file on disk");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn r1_portable_sidecar_survives_directory_move_and_blocks_ambiguous_reference_overwrite() {
        let root = proofread_temp_dir("lp-r1-portable");
        let dir_a = root.join("vol_a");
        let dir_b = root.join("vol_b");
        std::fs::create_dir_all(&dir_a).unwrap();

        let ref_a = dir_a.join("第01话.txt");
        let proj_a = dir_a.join("第01话.proofread.json");
        let comp_a = dir_a.join("第01话_校对.txt");
        std::fs::write(&ref_a, PROOFREAD_LP).unwrap();

        // Create independent-named project with protected reference path
        let session = DocumentSession::create_proofread_from_lp_text_with_paths(
            PROOFREAD_LP.to_string(),
            proj_a.to_string_lossy().into_owned(),
            comp_a.to_string_lossy().into_owned(),
            Some(ref_a.to_string_lossy().into_owned()),
            Vec::new(),
            false,
        )
        .unwrap();
        // Refuses to retarget companion onto original reference
        assert!(session
            .set_proofread_companion_lp_path(ref_a.to_string_lossy().into_owned())
            .is_err());

        // Move entire directory vol_a -> vol_b (simulating folder move / NAS sync / another Mac)
        std::fs::rename(&dir_a, &dir_b).unwrap();
        let proj_b = dir_b.join("第01话.proofread.json");
        let comp_b = dir_b.join("第01话_校对.txt");
        let ref_b = dir_b.join("第01话.txt");

        let reopened =
            DocumentSession::from_proofread_file(proj_b.to_string_lossy().into_owned()).unwrap();
        assert_eq!(
            reopened.proofread_companion_status(),
            ProofreadCompanionStatus::Bound {
                lp_path: comp_b.to_string_lossy().into_owned(),
            }
        );
        assert_eq!(
            reopened.proofread_reference_lp_path().as_deref(),
            Some(ref_b.to_string_lossy().as_ref())
        );
        // Reference protection still blocks overwriting 第01话.txt even in the moved folder!
        assert!(reopened
            .set_proofread_companion_lp_path(ref_b.to_string_lossy().into_owned())
            .is_err());
        assert!(reopened
            .export_proofread_lp_copy_with_overwrite(ref_b.to_string_lossy().into_owned(), true)
            .is_err());

        // Now remove the sidecar meta (simulating standalone JSON sent without sidecar + wiped UserDefaults)
        crate::proofread_meta::remove_meta(&proj_b);
        let standalone =
            DocumentSession::from_proofread_file(proj_b.to_string_lossy().into_owned()).unwrap();
        // Must detect existing 第01话.txt as ambiguous reference baseline and refuse to auto-bind or overwrite it!
        assert_eq!(
            standalone.proofread_companion_status(),
            ProofreadCompanionStatus::AmbiguousExistingFile {
                candidate_path: ref_b.to_string_lossy().into_owned(),
                matches_reference_baseline: true,
            }
        );
        assert_eq!(standalone.proofread_companion_lp_path(), None);
        assert!(standalone.save_proofread().is_err());
        assert_eq!(std::fs::read_to_string(&ref_b).unwrap(), PROOFREAD_LP);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn r2_r3_r4_stale_lp_never_rolls_back_moved_rewritten_needs_review_and_reconcile_is_transactional() {
        let dir = proofread_temp_dir("lp-r2-r3-r4");
        let lp_path = dir.join("ch09_校对.txt");
        let proj_path = dir.join("ch09_校对.proofread.json");
        let session = DocumentSession::create_proofread_from_lp_text(
            PROOFREAD_LP.to_string(),
            lp_path.to_string_lossy().into_owned(),
            Vec::new(),
            false,
        )
        .unwrap();

        // --- R2: JSON succeeds, LP write fails -> reopen must NOT auto-roll back JSON to stale LP ---
        let old_lp_content = std::fs::read_to_string(&lp_path).unwrap();
        session
            .set_label_translation(0, 0, "最新校对内容B".into(), false)
            .unwrap();
        // Simulate partial save failure by making lp_path read-only / swapping to a directory temporarily
        let lp_backup = dir.join("lp_saved_aside.txt");
        std::fs::rename(&lp_path, &lp_backup).unwrap();
        std::fs::create_dir(&lp_path).unwrap();
        assert!(session.save_proofread().is_err());
        // Restore old LP file A back onto disk (so disk has JSON=B, LP=A, lp_write_pending=true)
        std::fs::remove_dir(&lp_path).unwrap();
        std::fs::rename(&lp_backup, &lp_path).unwrap();
        assert_eq!(std::fs::read_to_string(&lp_path).unwrap(), old_lp_content);

        let reopened =
            DocumentSession::from_proofread_file(proj_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(
            reopened.snapshot().pages[0].labels[0].effective_text,
            "最新校对内容B"
        );
        let stale_report = reopened.reconcile_companion_lp().unwrap();
        assert_eq!(stale_report.status, ReconcileStatus::StaleCompanionLp);
        assert!(stale_report.stale_reason.is_some());

        // Save cleanly so JSON and LP are synced again (B == B)
        reopened.save_proofread().unwrap();
        assert_eq!(
            reopened.reconcile_companion_lp().unwrap().status,
            ReconcileStatus::NoDrift
        );

        // --- R3: Single label severely moved AND completely rewritten (cost >= 0.95 -> Deleted + Added) ---
        let rewritten_moved = "\u{FEFF}1,0\n-\n框内\n框外\n-\n备注\n\n\n>>>>>>>>[001.jpg]<<<<<<<<\n----------------[1]----------------[0.9500,0.9500,2]\n完全不相关的新台词XYZ\n\n----------------[2]----------------[0.6000,0.7000,1]\n第二句\n\n";
        std::fs::write(&lp_path, rewritten_moved).unwrap();
        let moved_report = reopened.reconcile_companion_lp().unwrap();
        assert_eq!(
            moved_report.status,
            ReconcileStatus::NeedsReview,
            "unmatched Deleted+Added from a moved+rewritten label must NEVER auto-apply"
        );

        // --- R4: Invalid second change rolls back / rejects before mutating first change + stale revision rejected ---
        let valid_change = ReconcileChangeItem {
            id: 0,
            page_index: 0,
            page_name: "001.jpg".into(),
            kind: ReconcileChangeKind::TextModified,
            ambiguous: false,
            match_cost: Some(0.1),
            existing_label_index: Some(0),
            existing_display_number: Some(1),
            existing_text: Some("最新校对内容B".into()),
            existing_x: Some(0.25),
            existing_y: Some(0.5),
            existing_category_index: Some(0),
            existing_category_name: Some("框内".into()),
            external_display_number: Some(1),
            external_text: Some("不应生效的第一条".into()),
            external_x: Some(0.25),
            external_y: Some(0.5),
            external_category_index: Some(0),
            external_category_name: Some("框内".into()),
        };
        let invalid_second = ReconcileChangeItem {
            id: 1,
            page_index: 0,
            page_name: "001.jpg".into(),
            kind: ReconcileChangeKind::CategoryChanged,
            ambiguous: false,
            match_cost: Some(0.1),
            existing_label_index: Some(1),
            existing_display_number: Some(2),
            existing_text: Some("第二句".into()),
            existing_x: Some(0.6),
            existing_y: Some(0.7),
            existing_category_index: Some(0),
            existing_category_name: Some("框内".into()),
            external_display_number: Some(2),
            external_text: Some("第二句".into()),
            external_x: Some(0.6),
            external_y: Some(0.7),
            external_category_index: Some(99), // out of bounds!
            external_category_name: None,
        };
        let rev_before = reopened.snapshot().revision;
        assert!(reopened
            .apply_reconcile(rev_before, vec![valid_change.clone(), invalid_second])
            .is_err());
        // First valid change must NOT have been applied!
        assert_eq!(
            reopened.snapshot().pages[0].labels[0].effective_text,
            "最新校对内容B"
        );
        assert!(!reopened.is_dirty());

        // Stale revision guard: mutate document, then attempt to apply report generated at old revision
        reopened
            .set_label_translation(0, 1, "并发修改".into(), false)
            .unwrap();
        assert!(reopened
            .apply_reconcile(rev_before, vec![valid_change])
            .is_err());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn proofread_batch_set_translations_skips_deleted_and_undoes_in_single_step() {
        let dir = std::env::temp_dir().join(format!("lp-proofread-batch-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let lp_path = dir.join("ch01_校对.txt");
        let seed = DocumentSession::new();
        let p0 = seed.add_page("001.jpg".into()).unwrap();
        seed.add_label(p0, 0.2, 0.2, 0, "hello one".into()).unwrap();
        seed.add_label(p0, 0.4, 0.4, 0, "hello deleted".into()).unwrap();
        seed.add_label(p0, 0.6, 0.6, 0, "hello three".into()).unwrap();

        let session = DocumentSession::create_proofread_from_lp_text(
            seed.export_lp_text(),
            lp_path.to_string_lossy().into_owned(),
            vec![],
            true,
        )
        .unwrap();

        // Confirm label 0 and soft-delete label 1
        session.set_proofread_confirmed(0, 0, true).unwrap();
        session.remove_label(0, 1).unwrap();

        // Batch update targeting all 3 slots -> must skip soft-deleted slot 1 cleanly
        let changed = session
            .batch_set_translations(
                vec![
                    TranslationUpdate {
                        page_index: 0,
                        label_index: 0,
                        translation: "HI one".into(),
                    },
                    TranslationUpdate {
                        page_index: 0,
                        label_index: 1,
                        translation: "SHOULD NOT APPLY".into(),
                    },
                    TranslationUpdate {
                        page_index: 0,
                        label_index: 2,
                        translation: "HI three".into(),
                    },
                ],
                "查找并全部替换".into(),
            )
            .unwrap();
        assert_eq!(changed, 2);

        let snap = session.snapshot();
        assert_eq!(snap.pages[0].labels[0].effective_text, "HI one");
        assert!(!snap.pages[0].labels[0].proofread_confirmed);
        assert!(snap.pages[0].labels[1].is_deleted);
        assert_eq!(snap.pages[0].labels[1].effective_text, "hello deleted");
        assert_eq!(snap.pages[0].labels[2].effective_text, "HI three");
        assert_eq!(snap.undo_description.as_deref(), Some("查找并全部替换"));

        // Single undo restores both texts AND label 0's previous confirmed state
        session.undo().unwrap();
        let after_undo = session.snapshot();
        assert_eq!(after_undo.pages[0].labels[0].effective_text, "hello one");
        assert!(after_undo.pages[0].labels[0].proofread_confirmed);
        assert!(after_undo.pages[0].labels[1].is_deleted);
        assert_eq!(after_undo.pages[0].labels[2].effective_text, "hello three");

        // Single redo reapplies both cleanly
        session.redo().unwrap();
        let after_redo = session.snapshot();
        assert_eq!(after_redo.pages[0].labels[0].effective_text, "HI one");
        assert_eq!(after_redo.pages[0].labels[2].effective_text, "HI three");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn migrate_dual_file_to_proofread_project_preserves_edits_deletions_additions_and_confirmed() {
        let dir = std::env::temp_dir().join(format!("lp-proofread-migrate-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let ref_path = dir.join("ch01_翻译.txt");
        let proof_path = dir.join("ch01_校对.txt");
        let proj_path = dir.join("ch01_校对.proofread.json");

        let ref_session = DocumentSession::new();
        let p0 = ref_session.add_page("001.jpg".into()).unwrap();
        ref_session.add_label(p0, 0.2, 0.2, 0, "原句一".into()).unwrap();
        ref_session.add_label(p0, 0.4, 0.4, 0, "原句二（将被删）".into()).unwrap();
        ref_session.add_label(p0, 0.6, 0.6, 0, "原句三".into()).unwrap();
        let ref_lp = ref_session.export_lp_text();
        std::fs::write(&ref_path, &ref_lp).unwrap();

        let cand_session = DocumentSession::new();
        let cp0 = cand_session.add_page("001.jpg".into()).unwrap();
        cand_session.add_label(cp0, 0.2, 0.2, 0, "校对一".into()).unwrap();
        cand_session.add_label(cp0, 0.6, 0.6, 0, "原句三".into()).unwrap();
        cand_session.add_label(cp0, 0.8, 0.8, 1, "校对新增四".into()).unwrap();
        let cand_lp = cand_session.export_lp_text();
        std::fs::write(&proof_path, &cand_lp).unwrap();

        // Mark candidate active indices 0 ("校对一") and 2 ("校对新增四") as confirmed
        let migrated = DocumentSession::migrate_dual_file_to_proofread_project(
            ref_lp,
            cand_lp,
            vec![
                ProofreadConfirmedTarget {
                    page_name: "001.jpg".into(),
                    active_label_index: 0,
                },
                ProofreadConfirmedTarget {
                    page_name: "001.jpg".into(),
                    active_label_index: 2,
                },
            ],
            proj_path.to_string_lossy().into_owned(),
            proof_path.to_string_lossy().into_owned(),
            Some(ref_path.to_string_lossy().into_owned()),
            vec![],
            false,
        )
        .unwrap();

        assert!(proj_path.exists());
        assert!(!migrated.is_dirty());
        assert!(!migrated.can_undo());

        let snap = migrated.snapshot();
        let labels = &snap.pages[0].labels;
        assert_eq!(labels.len(), 4);
        assert_eq!(labels[0].origin_text.as_deref(), Some("原句一"));
        assert_eq!(labels[0].effective_text, "校对一");
        assert!(labels[0].proofread_confirmed);
        assert!(labels[1].is_deleted);
        assert_eq!(labels[1].origin_text.as_deref(), Some("原句二（将被删）"));
        assert_eq!(labels[2].effective_text, "原句三");
        assert!(!labels[2].proofread_confirmed);
        assert!(labels[3].origin_index.is_none());
        assert_eq!(labels[3].effective_text, "校对新增四");
        assert!(labels[3].proofread_confirmed);

        // Re-opening from disk preserves everything cleanly with zero drift
        let reopened = DocumentSession::from_proofread_file(
            proj_path.to_string_lossy().into_owned(),
        )
        .unwrap();
        assert_eq!(reopened.snapshot().pages[0].labels.len(), 4);
        assert!(reopened.snapshot().pages[0].labels[1].is_deleted);
        assert!(reopened.snapshot().pages[0].labels[0].proofread_confirmed);
        assert!(reopened.snapshot().pages[0].labels[3].proofread_confirmed);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
