import AppKit
import LabelPlusEngine
import SwiftUI

extension LabelTreePanelView {
    // MARK: - Lower Collapsible Editor Section (TitledPane + CLigatureArea)

    var editorSection: some View {
        let p = palette
        return VStack(spacing: 0) {
            p.horizontalHairline

            // TitledPane-style header showing selected label index, collapse toggle, and shortcut info button
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.isEditorExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.isEditorExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.secondary)

                        if let label = viewModel.currentLabel, let idx = viewModel.selectedLabelIndex {
                            let catColor = viewModel.color(forCategoryIndex: label.categoryIndex)
                            if label.isDeleted {
                                Image(systemName: "trash.slash")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.red)
                                Text("原 #\(Int(label.originIndex ?? UInt32(idx)) + 1)（已删除）")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.red)
                                Spacer()
                            } else {
                                let displayNum = viewModel.displayNumber(forRawLabelIndex: idx) ?? (idx + 1)
                                Circle()
                                    .fill(catColor)
                                    .frame(width: 8.5, height: 8.5)
                                Text(settingsStore.f("panel.editor.label_title", displayNum))
                                    .font(.system(size: 12, weight: .semibold))
                                if viewModel.reviewMode == .proofreadDual,
                                   let origIdx = label.originIndex,
                                   Int(origIdx) + 1 != displayNum {
                                    Text("原 #\(Int(origIdx) + 1)")
                                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(p.controlTrayFill))
                                }
                                Text(viewModel.categoryName(forIndex: label.categoryIndex))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(catColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(catColor.opacity(p.isDark ? 0.20 : 0.12)))
                                Spacer()
                                Text(String(format: "%.3f, %.3f", label.x, label.y))
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(Color.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(p.controlTrayFill))
                            }
                        } else if let deleted = viewModel.selectedDeletedReferenceEntry {
                            Image(systemName: "trash.slash")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.red)
                            Text("原 #\(Int(deleted.referenceIndex ?? 0) + 1)（已删除）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.red)
                            Spacer()
                        } else {
                            Text(settingsStore.t("panel.editor.empty_header"))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondary)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                ShortcutHelpInfoButton(
                    settingsStore: settingsStore,
                    isProofreadMode: viewModel.reviewMode.isInProofreadSession,
                    palette: p
                )
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(p.toolbarSurface)

            if viewModel.isEditorExpanded {
                p.horizontalHairline
                if viewModel.reviewMode == .proofreadDual,
                   let deletedEntry = viewModel.selectedDeletedReferenceEntry {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "trash.slash")
                                .foregroundStyle(.red)
                            Text("原翻译稿中被删除的标号（原 #\(Int(deletedEntry.referenceIndex ?? 0) + 1)）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("从原翻译稿恢复此标号") {
                                viewModel.restoreDeletedReferenceLabel(deletedEntry)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        if let cat = deletedEntry.referenceCategoryName,
                           let rx = deletedEntry.referenceX,
                           let ry = deletedEntry.referenceY {
                            Text("原分组：\(cat)  ·  原坐标：\(String(format: "%.3f, %.3f", rx, ry))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ScrollView {
                            Text(deletedEntry.referenceText.isEmpty ? "（空文本）" : deletedEntry.referenceText)
                                .font(.system(size: CGFloat(settingsStore.editorFontSize)))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(p.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                .strokeBorder(p.hairline, lineWidth: 0.75)
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(p.panelBackground)
                } else if let label = viewModel.currentLabel, label.isDeleted, let idx = viewModel.selectedLabelIndex {
                    let origNum = Int(label.originIndex ?? UInt32(idx)) + 1
                    let origText = label.originText ?? label.effectiveText
                    let origCat = viewModel.categoryName(forIndex: label.originCategoryIndex ?? label.categoryIndex)
                    let origX = label.originX ?? label.x
                    let origY = label.originY ?? label.y
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "trash.slash")
                                .foregroundStyle(.red)
                            Text("原翻译稿中被删除的标号（原 #\(origNum)）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button(settingsStore.t("proofread.restore_label")) {
                                viewModel.restoreLabel(at: idx)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        Text("原分组：\(origCat)  ·  原坐标：\(String(format: "%.3f, %.3f", origX, origY))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(origText.isEmpty ? "（空文本）" : origText)
                                .font(.system(size: CGFloat(settingsStore.editorFontSize)))
                                .strikethrough()
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(p.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: p.rowCornerRadius, style: .continuous)
                                .strokeBorder(p.hairline, lineWidth: 0.75)
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(p.panelBackground)
                } else if let currentLabel = viewModel.currentLabel {
                    VStack(spacing: 0) {
                        if viewModel.reviewMode == .proofreadDual {
                            ReviewReferenceDiffPane(
                                entry: viewModel.currentSelectedDiffEntry,
                                palette: p,
                                onRevertToReference: {
                                    viewModel.revertSelectedLabelToReference()
                                }
                            )
                            p.horizontalHairline
                        }

                        let editorTargetID = "\(viewModel.sessionGeneration)-\(currentLabel.runtimeId)"
                        MacTextEditor(
                            text: Binding(
                                get: { viewModel.currentLabel?.effectiveText ?? "" },
                                set: { viewModel.updateSelectedTranslation($0) }
                            ),
                            targetID: editorTargetID,
                            isEditable: true,
                            focusTrigger: viewModel.focusEditorTrigger,
                            selectionRequest: viewModel.editorSelectionRequest,
                            fontSize: settingsStore.editorFontSize,
                            backgroundColor: p.editorBackgroundNSColor,
                            textColor: p.editorTextNSColor,
                            textInset: p.editorInset,
                            lineSpacing: p.editorLineSpacing,
                            ligatureRules: settingsStore.ligatureRules,
                            quickInputItems: settingsStore.quickInputItems,
                            onAdjustFontSize: { delta in
                                settingsStore.adjustEditorFontSize(delta: delta)
                            }
                        )

                        if viewModel.reviewMode == .proofreadDual {
                            p.horizontalHairline
                            let isDone = viewModel.isLabelReviewCompleted(runtimeID: currentLabel.runtimeId)
                            HStack(spacing: 6) {
                                Button {
                                    viewModel.confirmAndJumpToNextUnreviewed()
                                } label: {
                                    Label(settingsStore.t("panel.editor.confirm_next"), systemImage: "checkmark.circle.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.confirm_next_help"))

                                Button(isDone ? settingsStore.t("panel.editor.unmark_done") : settingsStore.t("panel.editor.mark_done")) {
                                    viewModel.toggleReviewCompletedOnSelectedLabel()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.toggle_done_help"))

                                Spacer()

                                Button {
                                    viewModel.jumpToPreviousDiffEntry()
                                } label: {
                                    Image(systemName: "chevron.up")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.prev_diff_help"))

                                Button {
                                    viewModel.jumpToNextDiffEntry()
                                } label: {
                                    Image(systemName: "chevron.down")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(settingsStore.t("panel.editor.next_diff_help"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(p.toolbarSurface)
                        }
                    }
                } else {
                    VStack {
                        Spacer()
                        Text(settingsStore.t("panel.editor.empty_body"))
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: p.editorBackgroundNSColor))
                }
            }
        }
    }
}

