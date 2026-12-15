import LabelPlusEngine
import SwiftUI

enum ProjectPicturesSheetMode: Identifiable, Equatable {
    case newProject(
        directory: URL,
        targetFileURL: URL,
        targetFormat: DocumentFormat,
        availableImages: [String]
    )
    case editExisting(directory: URL, availableImages: [String])

    var id: String {
        switch self {
        case .newProject(let dir, let targetURL, _, _): return "new-\(dir.path)-\(targetURL.path)"
        case .editExisting(let dir, _): return "edit-\(dir.path)"
        }
    }

    var directory: URL {
        switch self {
        case .newProject(let dir, _, _, _), .editExisting(let dir, _):
            return dir
        }
    }

    var availableImages: [String] {
        switch self {
        case .newProject(_, _, _, let imgs), .editExisting(_, let imgs):
            return imgs
        }
    }

    var targetFileName: String? {
        if case .newProject(_, let url, _, _) = self {
            return url.lastPathComponent
        }
        return nil
    }

    var isNewProject: Bool {
        if case .newProject = self { return true }
        return false
    }
}

/// Pure value model driving the dual-pane picture shuttle so selection, filtering,
/// single/multi transfers, double-click moves, and right-pane reordering are deterministic and testable.
struct ProjectPicturesShuttleState: Equatable {
    var unselectedImages: [String] = []
    var selectedImages: [String] = []
    var leftSelection: Set<String> = []
    var rightSelection: Set<String> = []
    var filterText: String = ""

    var filteredLeft: [String] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return unselectedImages }
        return unselectedImages.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var hasVisibleLeftSelection: Bool {
        filteredLeft.contains { leftSelection.contains($0) }
    }

    mutating func moveItemsToRight(_ items: Set<String>) {
        let toMove = filteredLeft.filter { items.contains($0) }
        guard !toMove.isEmpty else { return }
        let moveSet = Set(toMove)
        unselectedImages.removeAll { moveSet.contains($0) }
        for name in toMove where !selectedImages.contains(name) {
            selectedImages.append(name)
        }
        leftSelection.subtract(moveSet)
    }

    mutating func moveSelectedLeftToRight() {
        moveItemsToRight(leftSelection)
    }

    mutating func moveAllLeftToRight() {
        moveItemsToRight(Set(filteredLeft))
    }

    mutating func moveItemsToLeft(_ items: Set<String>, existsOnDisk: (String) -> Bool) {
        let toMove = selectedImages.filter { items.contains($0) }
        guard !toMove.isEmpty else { return }
        let moveSet = Set(toMove)
        selectedImages.removeAll { moveSet.contains($0) }
        let returnedToDisk = toMove.filter(existsOnDisk)
        if !returnedToDisk.isEmpty {
            unselectedImages = ProjectImageScanner.naturalSort(Array(Set(unselectedImages + returnedToDisk)))
        }
        rightSelection.subtract(moveSet)
    }

    mutating func moveSelectedRightToLeft(existsOnDisk: (String) -> Bool) {
        moveItemsToLeft(rightSelection, existsOnDisk: existsOnDisk)
    }

    mutating func moveAllRightToLeft(existsOnDisk: (String) -> Bool) {
        moveItemsToLeft(Set(selectedImages), existsOnDisk: existsOnDisk)
    }

    func canMoveRightSelection(delta: Int) -> Bool {
        guard rightSelection.count == 1,
              let only = rightSelection.first,
              let idx = selectedImages.firstIndex(of: only) else {
            return false
        }
        let target = idx + delta
        return target >= 0 && target < selectedImages.count
    }

    mutating func moveRightSelection(delta: Int) {
        guard rightSelection.count == 1,
              let only = rightSelection.first,
              let idx = selectedImages.firstIndex(of: only) else {
            return
        }
        let target = idx + delta
        guard target >= 0, target < selectedImages.count else { return }
        selectedImages.swapAt(idx, target)
    }
}

/// Classic dual-pane shuttle picture selector:
/// - Left list: unselected images in the current project directory (natural numeric sort)
/// - Center: `>` / `>>` / `<` / `<<` shuttle buttons
/// - Right list: selected project pages (with reorder controls, label counts, and missing-on-disk indicators)
struct ProjectPicturesSheet: View {
    let mode: ProjectPicturesSheetMode
    @ObservedObject var viewModel: WorkspaceViewModel

    @State private var shuttle = ProjectPicturesShuttleState()
    @State private var confirmDestructiveRemoval = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds

    private func existsOnDisk(_ name: String) -> Bool {
        WorkspaceViewModel.safeImageURL(in: mode.directory, pageName: name) != nil
    }

    private func diskResolvedPath(_ name: String) -> String? {
        WorkspaceViewModel.safeImageURL(in: mode.directory, pageName: name)?.path
    }

    private var existingLabelCountByPage: [String: Int] {
        guard !mode.isNewProject else { return [:] }
        var map: [String: Int] = [:]
        for page in viewModel.snapshot.pages {
            map[page.name] = page.labels.count
        }
        return map
    }

    private var removedPagesWithLabels: [(name: String, count: Int)] {
        guard !mode.isNewProject else { return [] }
        let kept = Set(shuttle.selectedImages)
        return viewModel.snapshot.pages.compactMap { page in
            if !kept.contains(page.name) && !page.labels.isEmpty {
                return (page.name, page.labels.count)
            }
            return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            // Header
            HStack(alignment: .top, spacing: DS.Spacing.md) {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text(mode.isNewProject ? "选择要纳入新翻译的图片" : "管理项目图片")
                        .font(DS.Typography.sheetTitle)
                    Text(
                        mode.targetFileName.map { "将创建：\($0) · 图片目录：\(mode.directory.path)" }
                            ?? "图片目录：\(mode.directory.path)"
                    )
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(2)
                }
                Spacer(minLength: DS.Spacing.sm)
                TextField("筛选未选图片…", text: $shuttle.filterText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }

            DSSeparator(.horizontal, weight: .subtle)

            // Dual-pane shuttle area
            HStack(spacing: 12) {
                // Left pane: Unselected images
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("未选中图片（\(shuttle.filteredLeft.count)）")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("双击可快速移入")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    if shuttle.filteredLeft.isEmpty {
                        emptyBox(
                            text: shuttle.unselectedImages.isEmpty
                                ? (mode.availableImages.isEmpty ? "目录中未检测到受支持的图片文件" : "全部图片已移至右侧")
                                : "无匹配筛选条件的图片"
                        )
                    } else {
                        List(selection: $shuttle.leftSelection) {
                            ForEach(shuttle.filteredLeft, id: \.self) { name in
                                HStack(spacing: 6) {
                                    Image(systemName: "photo")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(name)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .tag(name)
                            }
                        }
                        .listStyle(.inset)
                        .contextMenu(forSelectionType: String.self) { items in
                            if !items.isEmpty {
                                Button("移入右侧（已选中）") {
                                    shuttle.moveItemsToRight(items)
                                }
                            }
                        } primaryAction: { items in
                            shuttle.moveItemsToRight(items)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                                .allowsHitTesting(false)
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Center shuttle controls: >, >>, <, <<
                VStack(spacing: 10) {
                    Spacer()

                    Button {
                        shuttle.moveSelectedLeftToRight()
                    } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 28, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!shuttle.hasVisibleLeftSelection)
                    .help("将左侧选中的图片移入右侧（已选中）")

                    Button {
                        shuttle.moveAllLeftToRight()
                    } label: {
                        Image(systemName: "chevron.right.2")
                            .frame(width: 28, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(shuttle.filteredLeft.isEmpty)
                    .help("将左侧全部图片移入右侧（已选中）")

                    Divider()
                        .frame(width: 28)

                    Button {
                        shuttle.moveSelectedRightToLeft(existsOnDisk: existsOnDisk)
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 28, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(shuttle.rightSelection.isEmpty)
                    .help("将右侧选中的图片移回左侧（未选中）")

                    Button {
                        shuttle.moveAllRightToLeft(existsOnDisk: existsOnDisk)
                    } label: {
                        Image(systemName: "chevron.left.2")
                            .frame(width: 28, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .disabled(shuttle.selectedImages.isEmpty)
                    .help("将右侧全部图片移回左侧（未选中）")

                    Spacer()
                }
                .frame(width: 48)

                // Right pane: Selected project pictures
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("已选中图片（\(shuttle.selectedImages.count)）")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        HStack(spacing: 4) {
                            Button {
                                shuttle.moveRightSelection(delta: -1)
                            } label: {
                                Image(systemName: "arrow.up")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(!shuttle.canMoveRightSelection(delta: -1))
                            .help("上移选中页面顺序")

                            Button {
                                shuttle.moveRightSelection(delta: 1)
                            } label: {
                                Image(systemName: "arrow.down")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(!shuttle.canMoveRightSelection(delta: 1))
                            .help("下移选中页面顺序")
                        }
                    }

                    if shuttle.selectedImages.isEmpty {
                        emptyBox(text: "请从左侧选择图片并点击 > 或 >> 添加")
                    } else {
                        let pageNumberByName = Dictionary(
                            shuttle.selectedImages.enumerated().map { ($1, $0 + 1) },
                            uniquingKeysWith: { first, _ in first }
                        )
                        List(selection: $shuttle.rightSelection) {
                            ForEach(shuttle.selectedImages, id: \.self) { name in
                                let onDisk = existsOnDisk(name)
                                let labelCount = existingLabelCountByPage[name]
                                let pageNum = pageNumberByName[name] ?? 1

                                HStack(spacing: 6) {
                                    Text("\(pageNum)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, alignment: .trailing)

                                    Image(systemName: onDisk ? "photo.fill" : "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(onDisk ? Color.accentColor : Color.orange)

                                    Text(name)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)

                                    Spacer()

                                    if let labelCount, labelCount > 0 {
                                        Text("\(labelCount) 条")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    if !onDisk {
                                        Text("缺失")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .tag(name)
                            }
                        }
                        .listStyle(.inset)
                        .contextMenu(forSelectionType: String.self) { items in
                            if !items.isEmpty {
                                Button("移回左侧（未选中）") {
                                    shuttle.moveItemsToLeft(items, existsOnDisk: existsOnDisk)
                                }
                            }
                        } primaryAction: { items in
                            shuttle.moveItemsToLeft(items, existsOnDisk: existsOnDisk)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1)
                                .allowsHitTesting(false)
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minHeight: 300)

            if !removedPagesWithLabels.isEmpty {
                let totalLabels = removedPagesWithLabels.reduce(0) { $0 + $1.count }
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("将移除 \(removedPagesWithLabels.count) 个已有页面（共 \(totalLabels) 条标号），确认后仍可通过 ⌘Z 撤销。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            // Footer
            HStack {
                Text("共选中 \(shuttle.selectedImages.count) 张图片")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(mode.isNewProject ? "创建并开始翻译" : "应用更改") {
                    if !removedPagesWithLabels.isEmpty {
                        confirmDestructiveRemoval = true
                    } else {
                        commitAndDismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(shuttle.selectedImages.isEmpty)
            }
        }
        .padding(DS.Spacing.xl)
        .frame(width: DS.Metrics.SheetWidth.wide, height: 480)
        .background(ds.panelBackground)
        .onAppear {
            initializeLists()
        }
        .alert("确认移除包含标号的页面？", isPresented: $confirmDestructiveRemoval) {
            Button("取消", role: .cancel) {}
            Button("确认移除", role: .destructive) {
                commitAndDismiss()
            }
        } message: {
            let names = removedPagesWithLabels.prefix(5).map(\.name).joined(separator: "、")
            let suffix = removedPagesWithLabels.count > 5 ? " 等 \(removedPagesWithLabels.count) 页" : ""
            Text("页面 \(names)\(suffix) 包含已有译文标号，确定从当前项目中移除？")
        }
    }

    private func emptyBox(text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1)
        )
    }

    private func initializeLists() {
        let sortedDisk = ProjectImageScanner.naturalSort(mode.availableImages)
        if mode.isNewProject {
            shuttle.unselectedImages = sortedDisk
            shuttle.selectedImages = []
        } else {
            let existing = viewModel.snapshot.pages.map(\.name)
            let existingSet = Set(existing)
            let existingResolvedPaths = Set(existing.compactMap { diskResolvedPath($0) })
            shuttle.selectedImages = existing
            shuttle.unselectedImages = sortedDisk.filter { diskName in
                if existingSet.contains(diskName) { return false }
                if let p = diskResolvedPath(diskName), existingResolvedPaths.contains(p) {
                    return false
                }
                return true
            }
        }
        shuttle.leftSelection = []
        shuttle.rightSelection = []
    }

    private func commitAndDismiss() {
        switch mode {
        case .newProject(let dir, let targetURL, let targetFormat, _):
            if viewModel.finalizeNewTranslationFile(
                at: targetURL,
                format: targetFormat,
                directoryURL: dir,
                selectedImageNames: shuttle.selectedImages
            ) {
                dismiss()
            }
        case .editExisting(let dir, _):
            viewModel.applyProjectPictureSelection(
                directoryURL: dir,
                selectedImageNames: shuttle.selectedImages
            )
            dismiss()
        }
    }
}
