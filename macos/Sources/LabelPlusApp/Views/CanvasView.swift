import AppKit
import LabelPlusEngine
import SwiftUI

/// Left main workspace column: GroupBar (top) + Zoomable LabelPane (center) + Scale & Page bar (bottom).
struct CanvasWorkspaceView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var isAddingPage = false
    @State private var newPageName = ""

    var body: some View {
        VStack(spacing: 0) {
            GroupBarView(viewModel: viewModel)
            Divider()
            CanvasView(viewModel: viewModel)
            Divider()
            canvasBottomBar
        }
        .sheet(isPresented: $isAddingPage) {
            VStack(alignment: .leading, spacing: 12) {
                Text("新增图片页面")
                    .font(.headline)
                TextField("例如：002.jpg", text: $newPageName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                HStack {
                    Spacer()
                    Button("取消") {
                        isAddingPage = false
                        newPageName = ""
                    }
                    Button("添加") {
                        let trimmed = newPageName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            viewModel.addPage(name: trimmed)
                        }
                        isAddingPage = false
                        newPageName = ""
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }

    /// Bottom control bar matching legacy CTextSlider (left) + cPicBox page switcher (right).
    private var canvasBottomBar: some View {
        HStack(spacing: 10) {
            // Scale slider + percentage label (CTextSlider)
            HStack(spacing: 6) {
                Slider(value: $viewModel.canvasScale, in: 0.1...4.0)
                    .frame(width: 140)
                Text("\(Int(round(viewModel.canvasScale * 100)))%")
                    .font(.system(size: 12).monospacedDigit())
                    .frame(width: 42, alignment: .leading)
                Button("100%") {
                    viewModel.canvasScale = 1.0
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("重置缩放到 100%")
            }

            Spacer()

            // Image folder picker shortcut
            Button {
                viewModel.chooseImagesFolderPanel()
            } label: {
                Label(
                    viewModel.imagesDirectoryURL?.lastPathComponent ?? "选择图片目录",
                    systemImage: "folder"
                )
                .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("指定当前翻译文件对应的图片文件夹")

            Divider()
                .frame(height: 16)

            // Picture switcher (matching legacy cPicBox: < [page dropdown] >)
            HStack(spacing: 4) {
                Button {
                    viewModel.selectPreviousPage()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.snapshot.pages.count <= 1)
                .help("上一张图片 (⌘←)")

                Picker(
                    "",
                    selection: Binding(
                        get: { viewModel.selectedPageIndex ?? -1 },
                        set: { idx in
                            if idx >= 0 && idx < viewModel.snapshot.pages.count {
                                viewModel.selectedPageIndex = idx
                                viewModel.selectedLabelIndex = viewModel.snapshot.pages[idx].labels.isEmpty ? nil : 0
                            }
                        }
                    )
                ) {
                    if viewModel.snapshot.pages.isEmpty {
                        Text("无图片").tag(-1)
                    } else {
                        ForEach(Array(viewModel.snapshot.pages.enumerated()), id: \.offset) { idx, page in
                            Text("\(page.name) (\(page.labels.count))").tag(idx)
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 180)
                .controlSize(.small)

                Button {
                    viewModel.selectNextPage()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.snapshot.pages.count <= 1)
                .help("下一张图片 (⌘→)")

                Button {
                    isAddingPage = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("新增页面")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct CanvasView: View {
    @ObservedObject var viewModel: WorkspaceViewModel
    @State private var draggingLabelIndex: Int?
    @State private var dragStarted: Bool = false

    var body: some View {
        GeometryReader { outer in
            ScrollView([.horizontal, .vertical]) {
                ZStack {
                    if let page = viewModel.currentPage {
                        let nsImage = viewModel.imageURL(forPageName: page.name)
                            .flatMap { NSImage(contentsOf: $0) }
                        let baseSize = baseCanvasSize(for: nsImage)
                        let scaledSize = CGSize(
                            width: max(baseSize.width * viewModel.canvasScale, 120),
                            height: max(baseSize.height * viewModel.canvasScale, 160)
                        )

                        ZStack(alignment: .topLeading) {
                            if let nsImage {
                                Image(nsImage: nsImage)
                                    .resizable()
                                    .frame(width: scaledSize.width, height: scaledSize.height)
                            } else {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                    .overlay(
                                        VStack(spacing: 8) {
                                            Image(systemName: "photo")
                                                .font(.system(size: 36))
                                                .foregroundStyle(.secondary)
                                            Text(page.name)
                                                .font(.headline)
                                            Text(
                                                viewModel.workMode == .label
                                                    ? "当前为【标号模式】：单击画布添加标号，双指单击/右键标号直接删除\n点击底部「选择图片目录」可加载漫画原图"
                                                    : "当前为【输入模式】：按住 ⌘+点击 或双击画布添加标号\n按 Tab 可随时切换标号/输入模式"
                                            )
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.center)
                                        }
                                        .padding(16)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                                    )
                                    .frame(width: scaledSize.width, height: scaledSize.height)
                            }

                            // Canvas click target:
                            // - LabelMode: single click adds label with active GroupBar category
                            // - InputMode: Cmd+click or double-click adds label
                            Color.clear
                                .contentShape(Rectangle())
                                .frame(width: scaledSize.width, height: scaledSize.height)
                                .onContinuousHover { phase in
                                    switch phase {
                                    case .active(let loc):
                                        let nx = min(max(Double(loc.x / max(scaledSize.width, 1)), 0), 1)
                                        let ny = min(max(Double(loc.y / max(scaledSize.height, 1)), 0), 1)
                                        viewModel.cursorCoords = (nx, ny)
                                    case .ended:
                                        viewModel.cursorCoords = nil
                                    }
                                }
                                .gesture(
                                    SpatialTapGesture(count: 2)
                                        .onEnded { value in
                                            let nx = Double(value.location.x / max(scaledSize.width, 1))
                                            let ny = Double(value.location.y / max(scaledSize.height, 1))
                                            viewModel.addLabel(x: nx, y: ny)
                                        }
                                )
                                .simultaneousGesture(
                                    SpatialTapGesture(count: 1)
                                        .onEnded { value in
                                            let cmdPressed = NSEvent.modifierFlags.contains(.command)
                                            if viewModel.workMode == .label || cmdPressed {
                                                let nx = Double(value.location.x / max(scaledSize.width, 1))
                                                let ny = Double(value.location.y / max(scaledSize.height, 1))
                                                viewModel.addLabel(x: nx, y: ny)
                                            }
                                        }
                                )

                            ForEach(Array(page.labels.enumerated()), id: \.offset) { idx, label in
                                let isSelected = viewModel.selectedLabelIndex == idx
                                let color = viewModel.color(forCategoryIndex: label.categoryIndex)

                                LabelPinView(number: idx + 1, color: color, isSelected: isSelected)
                                    .overlay(
                                        SecondaryClickOverlay(isEnabled: viewModel.workMode == .label) {
                                            viewModel.removeLabel(at: idx)
                                        }
                                    )
                                    .position(
                                        x: CGFloat(label.x) * scaledSize.width,
                                        y: CGFloat(label.y) * scaledSize.height
                                    )
                                    .onTapGesture {
                                        viewModel.selectLabel(idx, focusEditor: viewModel.workMode == .input)
                                    }
                                    .contextMenu {
                                        if viewModel.workMode == .input {
                                            Menu("移动到分组") {
                                                ForEach(viewModel.snapshot.categories, id: \.index) { cat in
                                                    Button(cat.name) {
                                                        viewModel.updateLabelCategory(
                                                            labelIndex: idx,
                                                            categoryIndex: cat.index
                                                        )
                                                    }
                                                }
                                            }
                                            Divider()
                                            Button("删除标号 #\(idx + 1)", role: .destructive) {
                                                viewModel.removeLabel(at: idx)
                                            }
                                        }
                                    }
                                    .gesture(
                                        DragGesture(minimumDistance: 2)
                                            .onChanged { value in
                                                viewModel.selectedLabelIndex = idx
                                                let nx = Double(value.location.x / max(scaledSize.width, 1))
                                                let ny = Double(value.location.y / max(scaledSize.height, 1))
                                                let shouldCoalesce = (draggingLabelIndex == idx && dragStarted)
                                                draggingLabelIndex = idx
                                                dragStarted = true
                                                viewModel.moveLabel(
                                                    labelIndex: idx,
                                                    x: nx,
                                                    y: ny,
                                                    coalesce: shouldCoalesce
                                                )
                                            }
                                            .onEnded { _ in
                                                draggingLabelIndex = nil
                                                dragStarted = false
                                            }
                                    )
                            }
                        }
                        .frame(width: scaledSize.width, height: scaledSize.height)
                        .shadow(color: .black.opacity(0.18), radius: 8)
                        .padding(24)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 32))
                                .foregroundStyle(.secondary)
                            Text("尚未打开或创建页面")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(
                    minWidth: outer.size.width,
                    minHeight: outer.size.height
                )
            }
            .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    private func baseCanvasSize(for image: NSImage?) -> CGSize {
        if let img = image, img.size.width > 0, img.size.height > 0 {
            return img.size
        }
        return CGSize(width: 720, height: 1000)
    }
}

private struct LabelPinView: View {
    let number: Int
    let color: Color
    let isSelected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.9))
                .frame(width: isSelected ? 28 : 24, height: isSelected ? 28 : 24)
            Circle()
                .strokeBorder(
                    isSelected ? Color.white : Color.black.opacity(0.45),
                    lineWidth: isSelected ? 2.5 : 1
                )
                .frame(width: isSelected ? 28 : 24, height: isSelected ? 28 : 24)
            Text("\(number)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(0.32), radius: isSelected ? 4 : 2)
    }
}

/// Captures macOS secondary clicks (two-finger trackpad tap/click or mouse right-click)
/// without interfering with SwiftUI left-click or drag gestures.
private struct SecondaryClickOverlay: NSViewRepresentable {
    var isEnabled: Bool
    var onSecondaryClick: () -> Void

    func makeNSView(context: Context) -> SecondaryClickNSView {
        let view = SecondaryClickNSView()
        view.isEnabled = isEnabled
        view.onSecondaryClick = onSecondaryClick
        return view
    }

    func updateNSView(_ nsView: SecondaryClickNSView, context: Context) {
        nsView.isEnabled = isEnabled
        nsView.onSecondaryClick = onSecondaryClick
    }
}

private final class SecondaryClickNSView: NSView {
    var isEnabled: Bool = false
    var onSecondaryClick: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled else { return nil }
        guard let event = NSApp.currentEvent else { return nil }
        let isSecondary = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isSecondary else { return nil }
        let localPoint = convert(point, from: superview)
        return bounds.contains(localPoint) ? self : nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if isEnabled {
            onSecondaryClick?()
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isEnabled && event.modifierFlags.contains(.control) {
            onSecondaryClick?()
        } else {
            super.mouseDown(with: event)
        }
    }
}
