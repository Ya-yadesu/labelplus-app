import AppKit
import ImageIO
import SwiftUI

struct PendingImageConflict: Identifiable, Equatable {
    let id = UUID()
    let filename: String
    let existingURL: URL
    let incomingURL: URL
    let destinationDirectory: URL
}

enum ImageConflictChoice {
    case keepExisting
    case replaceWithIncoming
    case autoRenameIncoming
    case skip
}

/// Visual side-by-side thumbnail comparison sheet when importing an external image whose filename
/// collides with an image already inside the project folder.
struct ImageConflictResolutionSheet: View {
    enum SelectionSide {
        case existing
        case incoming
    }

    let conflict: PendingImageConflict
    let remainingCount: Int
    let onResolve: (ImageConflictChoice) -> Void

    @Environment(\.dsAppearance) private var ds
    @State private var selectedSide: SelectionSide = .existing
    @State private var existingPreview: ImagePreviewInfo?
    @State private var incomingPreview: ImagePreviewInfo?

    var body: some View {
        DSSheetLayout(
            title: "检测到同名图片冲突：\(conflict.filename)",
            subtitle: remainingCount > 1
                ? "请点击选择要保留的图片后点「确认」，或点击「自动重命名」保留共存（还有 \(remainingCount) 项冲突）。"
                : "请点击选择要保留的图片后点「确认」，或点击「自动重命名」保留两张图片共存。",
            widthTier: .custom(600)
        ) {
            HStack(spacing: DS.Spacing.lg) {
                previewCard(
                    title: "项目目录中已有图片",
                    url: conflict.existingURL,
                    info: existingPreview,
                    isSelected: selectedSide == .existing
                ) {
                    selectedSide = .existing
                }

                previewCard(
                    title: "即将导入的外部图片",
                    url: conflict.incomingURL,
                    info: incomingPreview,
                    isSelected: selectedSide == .incoming
                ) {
                    selectedSide = .incoming
                }
            }
            .frame(height: 280)
        } footer: {
            Button("跳过") {
                onResolve(.skip)
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button("自动重命名") {
                onResolve(.autoRenameIncoming)
            }
            .buttonStyle(.bordered)
            .help("自动将新图片重命名后导入，保留两张图片共存")

            Button(selectedSide == .existing ? "确认（保留已有）" : "确认（替换原图）") {
                onResolve(selectedSide == .existing ? .keepExisting : .replaceWithIncoming)
            }
            .buttonStyle(.borderedProminent)
            .tint(selectedSide == .existing ? DS.Colors.accent : DS.Colors.warning)
            .keyboardShortcut(.defaultAction)
            .help(selectedSide == .existing ? "保留目录中的已有图片" : "使用新导入的图片替换目录中的同名文件（不可撤销）")
        }
        .task(id: conflict.id) {
            existingPreview = nil
            incomingPreview = nil
            selectedSide = .existing
            async let left = ImagePreviewInfo.load(url: conflict.existingURL, maxPixelSize: 360)
            async let right = ImagePreviewInfo.load(url: conflict.incomingURL, maxPixelSize: 360)
            existingPreview = await left
            incomingPreview = await right
        }
    }

    private func previewCard(
        title: String,
        url: URL,
        info: ImagePreviewInfo?,
        isSelected: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .underPageBackgroundColor))
                if let img = info?.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(6)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if let info {
                    Text("\(info.pixelWidth)×\(info.pixelHeight) · \(info.formattedByteSize)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(info.formattedModDate)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("正在读取图片信息…")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

struct ImagePreviewInfo: @unchecked Sendable {
    let thumbnail: NSImage?
    let pixelWidth: Int
    let pixelHeight: Int
    let byteSize: Int64
    let modDate: Date?

    var formattedByteSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }

    var formattedModDate: String {
        guard let modDate else { return "" }
        let fmt = DateFormatter()
        fmt.dateStyle = .short
        fmt.timeStyle = .short
        return fmt.string(from: modDate)
    }

    static func load(url: URL, maxPixelSize: Int = 240) async -> ImagePreviewInfo {
        await Task.detached(priority: .userInitiated) {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let byteSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let modDate = attrs?[.modificationDate] as? Date

            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return ImagePreviewInfo(
                    thumbnail: nil,
                    pixelWidth: 0,
                    pixelHeight: 0,
                    byteSize: byteSize,
                    modDate: modDate
                )
            }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let pw = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let ph = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0

            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            let nsThumb: NSImage? = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary).map {
                NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
            }
            return ImagePreviewInfo(
                thumbnail: nsThumb,
                pixelWidth: pw,
                pixelHeight: ph,
                byteSize: byteSize,
                modDate: modDate
            )
        }.value
    }
}
