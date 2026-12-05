import AppKit
import LabelPlusEngine
import SwiftUI

/// Smart filename remapper sheet for reconciling translation files whose recorded page names
/// (e.g. `002.jpg`, `003.png`) do not match the actual filenames in the folder (`02.jpg`, `003.jpg`).
struct PictureRemapSheet: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var availableImages: [String] = []
    @State private var targetByPageIndex: [Int: String] = [:]
    @State private var confidenceByPageIndex: [Int: PictureRemapConfidence] = [:]
    @State private var showAllPages: Bool = false
    @State private var thumbnails: [String: NSImage] = [:]

    private func isPageMissingOnDisk(_ name: String) -> Bool {
        guard let dir = viewModel.imagesDirectoryURL else {
            return !availableImages.contains(name)
        }
        return WorkspaceViewModel.safeImageURL(in: dir, pageName: name) == nil
    }

    private var visiblePageIndices: [Int] {
        viewModel.snapshot.pages.indices.filter { idx in
            if showAllPages { return true }
            return isPageMissingOnDisk(viewModel.snapshot.pages[idx].name)
        }
    }

    private var duplicateTargetNames: Set<String> {
        var finalNames = viewModel.snapshot.pages.map(\.name)
        for (idx, target) in targetByPageIndex where idx < finalNames.count && !target.isEmpty {
            finalNames[idx] = target
        }
        var seen: Set<String> = []
        var dups: Set<String> = []
        for name in finalNames {
            if !seen.insert(name).inserted {
                dups.insert(name)
            }
        }
        return dups
    }

    private var effectiveChangeCount: Int {
        targetByPageIndex.filter { idx, target in
            idx < viewModel.snapshot.pages.count
                && !target.isEmpty
                && viewModel.snapshot.pages[idx].name != target
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("匹配项目图片文件名")
                        .font(.headline)
                    Text("修复翻译文件中记录的图片名与文件夹内实际文件名不一致的问题（如 002.jpg ↔ 02.jpg 或扩展名不同），保留全部标号与译文。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                Button {
                    runSmartAutoMatch()
                } label: {
                    Label("智能自动匹配", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(availableImages.isEmpty)

                Button("清空全部修改") {
                    targetByPageIndex.removeAll()
                    confidenceByPageIndex.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(targetByPageIndex.isEmpty)

                Spacer()

                Toggle("显示全部页面", isOn: $showAllPages)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            }

            if visiblePageIndices.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.green)
                    Text("当前项目中的所有页面图片均已在目录中精准匹配，无需修复。")
                        .font(.subheadline)
                    Spacer()
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                List {
                    ForEach(visiblePageIndices, id: \.self) { idx in
                        let page = viewModel.snapshot.pages[idx]
                        let isMissing = isPageMissingOnDisk(page.name)
                        let chosen = targetByPageIndex[idx] ?? ""
                        let effectiveTarget = chosen.isEmpty ? page.name : chosen
                        let hasDup = duplicateTargetNames.contains(effectiveTarget)

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Image(systemName: isMissing ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(isMissing ? Color.orange : Color.green)
                                    Text(page.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .lineLimit(1)
                                }
                                Text("第 \(idx + 1) 页 · \(page.labels.count) 条标号")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 190, alignment: .leading)

                            Image(systemName: "arrow.right")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Picker(
                                "",
                                selection: Binding(
                                    get: { targetByPageIndex[idx] ?? "" },
                                    set: { newVal in
                                        if newVal.isEmpty || newVal == page.name {
                                            targetByPageIndex.removeValue(forKey: idx)
                                            confidenceByPageIndex.removeValue(forKey: idx)
                                        } else {
                                            targetByPageIndex[idx] = newVal
                                            confidenceByPageIndex.removeValue(forKey: idx)
                                        }
                                    }
                                )
                            ) {
                                Text("（保持不变：\(page.name)）").tag("")
                                ForEach(availableImages, id: \.self) { imgName in
                                    Text(imgName).tag(imgName)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity)

                            if let conf = confidenceByPageIndex[idx] {
                                confidenceBadge(conf)
                            }
                            if hasDup {
                                Text("重复")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                            }

                            // Compact thumbnail preview of target file
                            Group {
                                if let thumb = thumbnails[effectiveTarget] {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                } else {
                                    Image(systemName: "photo")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .frame(width: 34, height: 34)
                            .background(Color(nsColor: .underPageBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .task(id: effectiveTarget) {
                                await loadThumbnailIfNeeded(for: effectiveTarget)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 260)
            }

            if !duplicateTargetNames.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text("存在多个页面映射到同一文件名（\(duplicateTargetNames.sorted().joined(separator: "、"))），请先调整避免重复。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            HStack {
                Text("目录内共 \(availableImages.count) 张图片 · 将更新 \(effectiveChangeCount) 页名称")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("应用匹配") {
                    viewModel.applyPictureRemaps(targetNamesByPageIndex: targetByPageIndex)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(effectiveChangeCount == 0 || !duplicateTargetNames.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 680, height: 470)
        .onAppear {
            if let dir = viewModel.imagesDirectoryURL {
                availableImages = ProjectImageScanner.scanImageFilenames(in: dir)
            } else {
                availableImages = []
            }
            runSmartAutoMatch()
        }
    }

    @ViewBuilder
    private func confidenceBadge(_ conf: PictureRemapConfidence) -> some View {
        let (title, color): (String, Color) = {
            switch conf {
            case .exactStem: return ("同名换后缀", .green)
            case .numericMatch: return ("序号匹配", .blue)
            case .fallbackOrder: return ("顺序推荐", .orange)
            }
        }()
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private func runSmartAutoMatch() {
        let suggestions = PictureMatchingService.suggestRemaps(
            pages: viewModel.snapshot.pages,
            availableImages: availableImages,
            directory: viewModel.imagesDirectoryURL
        )
        var nextTargets: [Int: String] = [:]
        var nextConf: [Int: PictureRemapConfidence] = [:]
        for item in suggestions {
            nextTargets[item.pageIndex] = item.suggestedName
            nextConf[item.pageIndex] = item.confidence
        }
        targetByPageIndex = nextTargets
        confidenceByPageIndex = nextConf
    }

    private func loadThumbnailIfNeeded(for filename: String) async {
        guard thumbnails[filename] == nil,
              let dir = viewModel.imagesDirectoryURL,
              let url = WorkspaceViewModel.safeImageURL(in: dir, pageName: filename) else {
            return
        }
        let info = await ImagePreviewInfo.load(url: url, maxPixelSize: 72)
        if let thumb = info.thumbnail {
            thumbnails[filename] = thumb
        }
    }
}
