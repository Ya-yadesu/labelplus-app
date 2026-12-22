import AppKit
import LabelPlusEngine
import SwiftUI

private extension View {
    @ViewBuilder
    func configuredShortcut(_ binding: KeyBinding) -> some View {
        let pair = binding.swiftUIShortcut
        self.keyboardShortcut(pair.key, modifiers: pair.modifiers)
    }
}

struct AppMenuCommands: Commands {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var historyStore: WorkspaceHistoryStore
    @ObservedObject var viewModel: WorkspaceViewModel
    @ObservedObject var layoutState: WorkspaceLayoutState
    @ObservedObject var searchState: SearchReplaceState
    @ObservedObject var auxWindowState: AuxiliaryWindowState
    @Binding var isEditingComment: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // 应用菜单「关于 LabelPlus」
        CommandGroup(replacing: .appInfo) {
            Button(settingsStore.t("menu.about")) {
                auxWindowState.selectedAboutTab = .overview
                openWindow(id: "about-labelplus")
            }
        }

        // 应用菜单「检查更新…」
        CommandGroup(after: .appInfo) {
            CheckForUpdatesMenuButton(
                settingsStore: settingsStore,
                updateState: viewModel.updateState
            ) {
                await viewModel.checkForUpdates(userInitiated: true)
            }
        }

        // 文件菜单（以图片目录与翻译文件为核心，自动按文件所在目录加载图片）
        CommandGroup(replacing: .newItem) {
            Button(settingsStore.t("menu.new")) {
                viewModel.presentNewTranslationPanel()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(settingsStore.t("menu.open")) {
                viewModel.openDocumentPanel()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button(settingsStore.t("menu.open_multiple")) {
                viewModel.openMultipleTranslationFilesPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Menu(settingsStore.t("menu.recent")) {
                if historyStore.recentFiles.isEmpty {
                    Button(settingsStore.t("menu.recent.empty")) {}
                        .disabled(true)
                } else {
                    ForEach(historyStore.recentFiles) { entry in
                        Button(entry.displayName) {
                            viewModel.openRecentFile(entry)
                        }
                    }
                    Divider()
                    Button(settingsStore.t("menu.recent.clear")) {
                        historyStore.clearRecentFiles()
                    }
                }
            }

            Divider()

            Button(settingsStore.t("menu.save")) {
                viewModel.saveDocument()
            }
            .keyboardShortcut("s", modifiers: .command)

            Button(settingsStore.t("menu.save_as")) {
                viewModel.saveDocumentAs(
                    format: viewModel.currentFileURL != nil
                        ? viewModel.snapshot.sourceFormat
                        : settingsStore.defaultSaveFormat.engineFormat,
                    useExportTemplate: false
                )
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!viewModel.capabilities.canSaveAs)

            Divider()

            Button(settingsStore.t("menu.recover_backup")) {
                viewModel.recoverFromBackupPanel()
            }
        }

        // 编辑菜单
        CommandGroup(replacing: .undoRedo) {
            let caps = viewModel.capabilities
            Button(
                viewModel.localizedUndoDescription.map {
                    L10n.formatParen(
                        settingsStore.t("menu.edit.undo"),
                        detail: $0,
                        language: settingsStore.appLanguage
                    )
                } ?? settingsStore.t("menu.edit.undo")
            ) {
                viewModel.undo()
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!viewModel.snapshot.canUndo)

            Button(
                viewModel.localizedRedoDescription.map {
                    L10n.formatParen(
                        settingsStore.t("menu.edit.redo"),
                        detail: $0,
                        language: settingsStore.appLanguage
                    )
                } ?? settingsStore.t("menu.edit.redo")
            ) {
                viewModel.redo()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!viewModel.snapshot.canRedo)

            Divider()

            Button(settingsStore.t("menu.edit.project_pics")) {
                viewModel.presentEditProjectPicturesPanel()
            }
            .disabled(!caps.canEditProjectPictures)

            Button(settingsStore.t("menu.edit.add_external_pics")) {
                viewModel.addExternalPicturesPanel()
            }
            .disabled(!caps.canAddExternalPictures)

            Button(settingsStore.t("menu.edit.remap_pics")) {
                viewModel.presentPictureRemapSheet()
            }
            .disabled(!caps.canRemapPictures)

            Button(settingsStore.t("menu.edit.comment")) {
                isEditingComment = true
            }
            .disabled(!caps.canEditComment)

            Button(settingsStore.t("menu.edit.toggle_mark")) {
                viewModel.toggleMarkOnSelectedLabel()
            }
            .configuredShortcut(settingsStore.binding(for: .labelMarkToggle))
            .disabled(!caps.canEditSelectedLabel)

            Divider()

            Button(settingsStore.t("menu.edit.move_index_prev")) {
                viewModel.moveSelectedLabelIndex(delta: -1)
            }
            .configuredShortcut(settingsStore.binding(for: .labelIndexPrev))
            .disabled(!caps.canMoveSelectedLabelUp)

            Button(settingsStore.t("menu.edit.move_index_next")) {
                viewModel.moveSelectedLabelIndex(delta: 1)
            }
            .configuredShortcut(settingsStore.binding(for: .labelIndexNext))
            .disabled(!caps.canMoveSelectedLabelDown)

            Button(settingsStore.t("menu.edit.cycle_group_prev")) {
                viewModel.cycleSelectedLabelCategory(delta: -1)
            }
            .configuredShortcut(settingsStore.binding(for: .labelGroupPrev))
            .disabled(!caps.canCycleSelectedLabelCategory)

            Button(settingsStore.t("menu.edit.cycle_group_next")) {
                viewModel.cycleSelectedLabelCategory(delta: 1)
            }
            .configuredShortcut(settingsStore.binding(for: .labelGroupNext))
            .disabled(!caps.canCycleSelectedLabelCategory)

            Divider()

            Button(settingsStore.t("menu.edit.delete_label")) {
                viewModel.removeSelectedLabel()
            }
            .disabled(!caps.canDeleteSelectedLabel)

            Button(settingsStore.t("menu.edit.remove_page")) {
                viewModel.removeSelectedPage()
            }
            .disabled(!caps.canRemovePage)
        }

        // 替换系统默认查找子菜单，使 ⌘F 直接唤起或收起全项目查找与替换栏（若宿主面板折叠则优先展开聚焦）
        CommandGroup(replacing: .textEditing) {
            Button(settingsStore.t("menu.edit.find_replace")) {
                let isHostVisible = viewModel.isFocusProofreadActive
                    ? layoutState.isFocusRightDrawerVisible
                    : (layoutState.isRightPanelVisible && viewModel.isEditorExpanded)
                viewModel.toggleSearchReplaceBar(isHostVisible: isHostVisible)
            }
            .keyboardShortcut("f", modifiers: .command)

            Button(settingsStore.t("snr.find_next")) {
                viewModel.findNextSearchMatch()
            }
            .keyboardShortcut("g", modifiers: .command)
            .disabled(searchState.matches.isEmpty)

            Button(settingsStore.t("snr.find_prev")) {
                viewModel.findPreviousSearchMatch()
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(searchState.matches.isEmpty)
        }

        // 原生「显示 (View)」菜单：侧栏、右侧工作区、密度、画布舞台、缩放与状态栏
        CommandGroup(replacing: .sidebar) {
            let isFocusMode = viewModel.isFocusProofreadActive
            Button(
                layoutState.isLeftPanelVisible(isFocusMode: isFocusMode)
                    ? settingsStore.t("menu.view.hide_thumbnails")
                    : settingsStore.t("menu.view.toggle_thumbnails")
            ) {
                layoutState.toggleLeftPanel(isFocusMode: isFocusMode)
            }
            .configuredShortcut(settingsStore.binding(for: .toggleLeftSidebar))

            Button(
                layoutState.isRightPanelVisible(isFocusMode: isFocusMode)
                    ? settingsStore.t("menu.view.hide_inspector")
                    : settingsStore.t("menu.view.toggle_inspector")
            ) {
                layoutState.toggleRightPanel(isFocusMode: isFocusMode)
            }
            .configuredShortcut(settingsStore.binding(for: .toggleRightPanel))

            Button(settingsStore.t("menu.view.reset_layout")) {
                layoutState.resetToDefaultLayout()
            }

            Divider()

            Picker(settingsStore.t("menu.view.list_density"), selection: $settingsStore.listDensity) {
                ForEach(DSListDensity.allCases) { density in
                    Text(density.localizedName(for: settingsStore.appLanguage)).tag(density)
                }
            }

            Picker(settingsStore.t("ds.label_list_style.label"), selection: $settingsStore.labelListStyle) {
                ForEach(DSLabelListStyle.allCases) { style in
                    Text(style.localizedName(for: settingsStore.appLanguage)).tag(style)
                }
            }

            Picker(settingsStore.t("menu.view.canvas_stage"), selection: $settingsStore.canvasStageStyle) {
                ForEach(DSCanvasStageStyle.allCases) { style in
                    Text(style.localizedName(for: settingsStore.appLanguage)).tag(style)
                }
            }

            Divider()

            Button(settingsStore.t("menu.view.zoom_100")) {
                viewModel.canvasScale = 1.0
            }
            .configuredShortcut(settingsStore.binding(for: .canvasZoom100))
            .disabled(viewModel.currentPage == nil)

            Button(settingsStore.t("menu.view.zoom_fit")) {
                viewModel.fitCurrentPageToWindow()
            }
            .configuredShortcut(settingsStore.binding(for: .canvasZoomFit))
            .disabled(viewModel.currentPage == nil)

            Divider()

            Toggle(settingsStore.t("menu.tools.stats_bar"), isOn: $settingsStore.showStatsBar)
        }

        // 导出菜单
        CommandMenu(settingsStore.t("menu.export")) {
            let caps = viewModel.capabilities
            Button(settingsStore.t("menu.export.lp")) {
                viewModel.saveDocumentAs(format: .lpText)
            }
            .keyboardShortcut("e", modifiers: .command)

            if viewModel.isProofreadSession {
                Button(settingsStore.t("menu.export.retarget_proofread_lp")) {
                    viewModel.presentRetargetProofreadCompanionLPPanel()
                }
            }

            Button(settingsStore.t("menu.export.lp_page")) {
                viewModel.exportCurrentPageAsLP()
            }
            .configuredShortcut(settingsStore.binding(for: .exportCurrentPageLP))
            .disabled(!caps.canExportSinglePage)

            Divider()

            Button(settingsStore.t("menu.export.meo")) {
                viewModel.saveDocumentAs(format: .meoJson)
            }
            .disabled(!caps.canSaveAs)
        }

        // 导航与工具菜单（对齐旧版快捷键）
        CommandMenu(settingsStore.t("menu.tools")) {
            let caps = viewModel.capabilities
            let workModeTitle = L10n.formatParen(
                settingsStore.t("menu.tools.toggle_work_mode"),
                detail: viewModel.workMode.localizedName(for: settingsStore.appLanguage),
                language: settingsStore.appLanguage
            )
            let viewModeTitle = L10n.formatParen(
                settingsStore.t("menu.tools.toggle_view_mode"),
                detail: viewModel.viewMode.localizedName(for: settingsStore.appLanguage),
                language: settingsStore.appLanguage
            )

            if settingsStore.binding(for: .modeToggle).isSafeForGlobalMenu {
                Button(workModeTitle) {
                    viewModel.toggleWorkMode()
                }
                .configuredShortcut(settingsStore.binding(for: .modeToggle))
                .disabled(viewModel.isFocusProofreadActive)
            } else {
                Button(workModeTitle) {
                    viewModel.toggleWorkMode()
                }
                .configuredShortcut(ShortcutActionID.modeToggleFallbackBinding)
                .disabled(viewModel.isFocusProofreadActive)
            }

            Button(viewModeTitle) {
                viewModel.toggleViewMode()
            }

            Divider()

            Button(settingsStore.t("menu.tools.cht2zh")) {
                Task {
                    await viewModel.convertAllTranslations(direction: .toSimplified)
                }
            }
            .disabled(!caps.canConvertScript)

            Button(settingsStore.t("menu.tools.zh2cht")) {
                Task {
                    await viewModel.convertAllTranslations(direction: .toTraditional)
                }
            }
            .disabled(!caps.canConvertScript)

            Button(settingsStore.t("menu.tools.format_check")) {
                viewModel.runManualFormatCheck()
            }
            .disabled(viewModel.snapshot.pages.isEmpty)

            Divider()

            // 双文件审阅校对操作与高频快捷键
            if viewModel.reviewMode == .translation {
                Button(settingsStore.t("menu.review.enter")) {
                    viewModel.isShowingEnterProofreadSheet = true
                }
            } else {
                if viewModel.reviewMode == .proofreadDual {
                    Button(settingsStore.t("menu.review.hide_ref")) {
                        viewModel.switchProofreadViewToSingleColumn()
                    }
                } else {
                    Button(settingsStore.t("menu.review.resume_dual")) {
                        viewModel.resumeDualProofreadMode()
                    }
                }

                Button(
                    viewModel.isFocusProofreadActive
                        ? settingsStore.t("focus.toolbar.switch_classic")
                        : settingsStore.t("focus.toolbar.switch_focus")
                ) {
                    viewModel.toggleProofreadPresentation()
                }
                .configuredShortcut(settingsStore.binding(for: .proofreadTogglePresentation))

                Button(settingsStore.t("shortcut.action.focus_mirror_card")) {
                    layoutState.toggleFocusCardSide(
                        viewportSize: viewModel.canvasViewportSize,
                        anchor: settingsStore.focusCanvasAnchor
                    )
                }
                .configuredShortcut(settingsStore.binding(for: .focusMirrorCard))
                .disabled(!viewModel.isFocusProofreadActive)

                Button(settingsStore.t("menu.review.toggle_done")) {
                    viewModel.toggleReviewCompletedOnSelectedLabel()
                }
                .configuredShortcut(settingsStore.binding(for: .proofreadToggleDone))
                .disabled(!caps.canToggleSelectedLabelReviewDone)

                Button(settingsStore.t("menu.review.prev_diff")) {
                    viewModel.jumpToPreviousDiffEntry()
                }
                .configuredShortcut(settingsStore.binding(for: .proofreadPrevDiff))
                .disabled(!caps.canJumpDiff)

                Button(settingsStore.t("menu.review.next_diff")) {
                    viewModel.jumpToNextDiffEntry()
                }
                .configuredShortcut(settingsStore.binding(for: .proofreadNextDiff))
                .disabled(!caps.canJumpDiff)

                Button(settingsStore.t("menu.review.revert_ref")) {
                    viewModel.revertSelectedLabelToReference()
                }
                .configuredShortcut(settingsStore.binding(for: .proofreadRevertRef))
                .disabled(!caps.canRevertSelectedLabel)
            }

            Divider()

            Button(settingsStore.t("menu.tools.prev_label")) {
                viewModel.selectPreviousLabel(crossPage: true)
            }
            .configuredShortcut(settingsStore.binding(for: .labelPrev))

            Button(settingsStore.t("menu.tools.next_label")) {
                viewModel.selectNextLabel(crossPage: true)
            }
            .configuredShortcut(settingsStore.binding(for: .labelNext))

            Button(
                (viewModel.reviewMode == .proofreadDual || viewModel.isFocusProofreadActive)
                    ? (settingsStore.focusAutoConfirmOnNext
                        ? settingsStore.t("menu.review.confirm_next")
                        : settingsStore.t("menu.tools.next_label_cross"))
                    : settingsStore.t("menu.tools.next_label_cross")
            ) {
                if viewModel.reviewMode == .proofreadDual || viewModel.isFocusProofreadActive {
                    viewModel.confirmAndJumpToNextUnreviewed()
                } else {
                    viewModel.selectNextLabel(crossPage: true)
                }
            }
            .configuredShortcut(settingsStore.binding(for: .labelNextCross))

            Button(settingsStore.t("menu.tools.prev_label_cross")) {
                viewModel.selectPreviousLabel(crossPage: true)
            }
            .configuredShortcut(settingsStore.binding(for: .labelPrevCross))

            Divider()

            Button(settingsStore.t("menu.tools.prev_pic")) {
                viewModel.selectPreviousPage()
            }
            .configuredShortcut(settingsStore.binding(for: .picPrevArrow))

            Button(settingsStore.t("menu.tools.next_pic")) {
                viewModel.selectNextPage()
            }
            .configuredShortcut(settingsStore.binding(for: .picNextArrow))

            Divider()

            Toggle(settingsStore.t("menu.tools.stats_bar"), isOn: $settingsStore.showStatsBar)
        }

        // 原生「帮助 (Help)」菜单
        CommandGroup(replacing: .help) {
            Button(settingsStore.t("menu.help.guide")) {
                auxWindowState.helpSearchQuery = ""
                openWindow(id: "help-guide")
            }
            .keyboardShortcut("?", modifiers: .command)

            Button(settingsStore.t("menu.help.shortcuts")) {
                auxWindowState.helpSearchQuery = ""
                auxWindowState.selectedHelpChapterID = .shortcuts
                openWindow(id: "help-guide")
            }

            Divider()

            Button(settingsStore.t("menu.help.licenses")) {
                auxWindowState.selectedAboutTab = .credits
                openWindow(id: "about-labelplus")
            }

            Divider()

            Button(settingsStore.t("menu.help.github")) {
                NSWorkspace.shared.open(AppLegalCatalog.repositoryURL)
            }

            Button(settingsStore.t("menu.help.report_issue")) {
                NSWorkspace.shared.open(AppLegalCatalog.issuesURL)
            }

            Button(settingsStore.t("menu.help.releases")) {
                NSWorkspace.shared.open(AppLegalCatalog.releasesURL)
            }
        }
    }
}

private struct CheckForUpdatesMenuButton: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var updateState: UpdateCheckState
    let action: @MainActor () async -> Void

    var body: some View {
        Button(settingsStore.t("menu.check_update")) {
            Task {
                await action()
            }
        }
        .disabled(updateState.isCheckingUpdates)
    }
}
