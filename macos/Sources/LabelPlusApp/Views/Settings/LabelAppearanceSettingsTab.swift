import AppKit
import SwiftUI

struct LabelAppearanceSettingsTab: View {
    private enum NumericField: Hashable {
        case radius
        case alpha
    }

    @ObservedObject var settingsStore: AppSettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var pinPosition = CGPoint(x: 140, y: 86)
    @State private var radiusText: String = ""
    @State private var hexAlphaText: String = ""
    @State private var rippleReplayTrigger: Int = 0
    @FocusState private var focusedField: NumericField?

    private let previewWidth: CGFloat = 280
    private let previewHeight: CGFloat = 172

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    ZStack {
                        SampleMangaBackdropView(
                            line1: settingsStore.t("settings.label.sample_line1"),
                            line2: settingsStore.t("settings.label.sample_line2")
                        )
                        .frame(width: previewWidth, height: previewHeight)

                        let dimOpacity = AppSettingsStore.effectiveCanvasDimOpacity(
                            isDarkMode: colorScheme == .dark,
                            isEnabled: settingsStore.darkModeCanvasDimEnabled,
                            intensity: settingsStore.darkModeCanvasDimOpacity
                        )
                        if dimOpacity > 0 {
                            Rectangle()
                                .fill(Color.black.opacity(dimOpacity))
                                .frame(width: previewWidth, height: previewHeight)
                                .allowsHitTesting(false)
                        }

                        LabelPinView(
                            number: 8,
                            color: .red,
                            isSelected: true,
                            displayRadius: CGFloat(settingsStore.labelRadius),
                            colorOpacity: settingsStore.labelColorOpacity,
                            textOpaque: settingsStore.labelTextOpaque,
                            selectedHighlightStyle: settingsStore.labelSelectedHighlightStyle,
                            rippleReplayTrigger: rippleReplayTrigger
                        )
                        .position(pinPosition)
                        .onTapGesture {
                            if settingsStore.labelSelectedHighlightStyle == .ripple {
                                rippleReplayTrigger += 1
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    let r = CGFloat(settingsStore.labelRadius) + 4
                                    pinPosition = CGPoint(
                                        x: min(max(value.location.x, r), previewWidth - r),
                                        y: min(max(value.location.y, r), previewHeight - r)
                                    )
                                }
                        )
                    }
                    .frame(width: previewWidth, height: previewHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1.25)
                    )

                    Text(settingsStore.t("settings.label.preview_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settingsStore.t("settings.label.radius"))
                        Spacer()
                        TextField("", text: $radiusText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospacedDigit())
                            .frame(width: 68)
                            .focused($focusedField, equals: .radius)
                            .onSubmit {
                                commitRadiusText()
                            }
                    }
                    Slider(value: $settingsStore.labelRadius, in: 8...48, step: 1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(settingsStore.t("settings.label.alpha"))
                        Spacer()
                        TextField("", text: $hexAlphaText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .frame(width: 68)
                            .focused($focusedField, equals: .alpha)
                            .onSubmit {
                                commitAlphaHexText()
                            }
                    }
                    Slider(value: $settingsStore.labelColorOpacity, in: 0.05...1.0)
                }

                Toggle(settingsStore.t("settings.label.text_opaque"), isOn: $settingsStore.labelTextOpaque)

                VStack(alignment: .leading, spacing: 6) {
                    Text(settingsStore.t("settings.label.selected_highlight"))
                    Picker("", selection: $settingsStore.labelSelectedHighlightStyle) {
                        ForEach(LabelSelectedHighlightStyle.allCases) { style in
                            Text(style.localizedName(for: settingsStore.appLanguage))
                                .tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    Text(settingsStore.t("settings.label.selected_highlight_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Spacer()
                    Button(settingsStore.t("settings.label.reset_appearance")) {
                        focusedField = nil
                        settingsStore.labelRadius = 24.0
                        settingsStore.labelColorOpacity = Double(0x80) / 255.0
                        settingsStore.labelTextOpaque = false
                        settingsStore.labelSelectedHighlightStyle = .ripple
                        rippleReplayTrigger += 1
                        syncTextFields()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            syncTextFields()
        }
        .onChange(of: focusedField) { newFocus in
            if newFocus != .radius {
                commitRadiusText()
            }
            if newFocus != .alpha {
                commitAlphaHexText()
            }
        }
        .onDisappear {
            commitRadiusText()
            commitAlphaHexText()
        }
        .onChange(of: settingsStore.labelRadius) { newVal in
            radiusText = String(format: "%.1f", newVal)
            let r = CGFloat(newVal) + 4
            pinPosition = CGPoint(
                x: min(max(pinPosition.x, r), previewWidth - r),
                y: min(max(pinPosition.y, r), previewHeight - r)
            )
        }
        .onChange(of: settingsStore.labelColorOpacity) { newVal in
            let byte = Int(round(newVal * 255.0))
            hexAlphaText = String(format: "0x%02X", min(max(byte, 0), 255))
        }
        .onChange(of: settingsStore.labelSelectedHighlightStyle) { newStyle in
            if newStyle == .ripple {
                rippleReplayTrigger += 1
            }
        }
    }

    private func syncTextFields() {
        radiusText = String(format: "%.1f", settingsStore.labelRadius)
        let byte = Int(round(settingsStore.labelColorOpacity * 255.0))
        hexAlphaText = String(format: "0x%02X", min(max(byte, 0), 255))
    }

    private func commitRadiusText() {
        if let val = Double(radiusText.trimmingCharacters(in: .whitespaces)) {
            settingsStore.labelRadius = min(max(val, 8.0), 48.0)
        }
        syncTextFields()
    }

    private func commitAlphaHexText() {
        let cleaned = hexAlphaText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        if let intVal = Int(cleaned, radix: 16) {
            settingsStore.labelColorOpacity = min(max(Double(intVal) / 255.0, 0.05), 1.0)
        }
        syncTextFields()
    }
}

/// Crisp vector manga speech-bubble & screentone sample backdrop for testing pin legibility.
private struct SampleMangaBackdropView: View {
    let line1: String
    let line2: String

    var body: some View {
        Canvas { context, size in
            // Paper background
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))

            // Screentone diagonal half-dark area
            var darkPanel = Path()
            darkPanel.move(to: CGPoint(x: 0, y: size.height * 0.55))
            darkPanel.addLine(to: CGPoint(x: size.width, y: size.height * 0.35))
            darkPanel.addLine(to: CGPoint(x: size.width, y: size.height))
            darkPanel.addLine(to: CGPoint(x: 0, y: size.height))
            darkPanel.closeSubpath()
            context.fill(darkPanel, with: .color(Color(white: 0.22)))

            // Halftone dots in top-left
            for row in stride(from: 12.0, to: size.height * 0.5, by: 10.0) {
                for col in stride(from: 12.0, to: size.width * 0.5, by: 10.0) {
                    let dot = CGRect(x: col, y: row, width: 2.5, height: 2.5)
                    context.fill(Path(ellipseIn: dot), with: .color(Color(white: 0.72)))
                }
            }

            // Manga panel divider line
            var divider = Path()
            divider.move(to: CGPoint(x: 0, y: size.height * 0.55))
            divider.addLine(to: CGPoint(x: size.width, y: size.height * 0.35))
            context.stroke(divider, with: .color(.black), lineWidth: 3)

            // Speech bubble centered proportionally inside preview frame
            let bubbleW = size.width * 0.44
            let bubbleH = size.height * 0.72
            let bubbleRect = CGRect(
                x: (size.width - bubbleW) * 0.5,
                y: (size.height - bubbleH) * 0.5,
                width: bubbleW,
                height: bubbleH
            )
            let bubblePath = Path(ellipseIn: bubbleRect)
            context.fill(bubblePath, with: .color(.white))
            context.stroke(bubblePath, with: .color(.black), lineWidth: 2.0)

            // Sample dialogue lines inside speech bubble
            context.draw(
                Text(line1)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black.opacity(0.8)),
                at: CGPoint(x: bubbleRect.midX, y: bubbleRect.minY + bubbleRect.height * 0.30)
            )
            context.draw(
                Text(line2)
                    .font(.system(size: 11))
                    .foregroundColor(.black.opacity(0.65)),
                at: CGPoint(x: bubbleRect.midX, y: bubbleRect.minY + bubbleRect.height * 0.72)
            )
        }
    }
}

// MARK: - 9. Tool Tab (Script Conversion & Keychain Credentials)

