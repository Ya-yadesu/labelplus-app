use std::sync::Arc;

use labelplus_engine::*;

const UTF8_BOM: &[u8] = &[0xEF, 0xBB, 0xBF];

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
    assert_eq!(&bytes[..3], UTF8_BOM);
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
