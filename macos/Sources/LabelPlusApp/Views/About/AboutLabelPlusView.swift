import AppKit
import LabelPlusEngine
import SwiftUI

struct AboutLabelPlusView: View {
    @ObservedObject var settingsStore: AppSettingsStore
    @ObservedObject var updateState: UpdateCheckState
    @ObservedObject var auxWindowState: AuxiliaryWindowState
    let checkForUpdates: @MainActor () async -> Void
    var onWindowAttached: (@MainActor (NSWindow) -> Void)? = nil

    @Environment(\.dsAppearance) private var ds
    @Environment(\.openWindow) private var openWindow
    @State private var isShowingThirdPartySheet = false
    @State private var copiedBanner = false

    private var appIconImage: NSImage? {
        if let iconURL = Bundle.module.url(forResource: "AppLogo", withExtension: "png")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: iconURL) {
            return img
        }
        return NSApp?.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top segmented tab switcher
            HStack {
                Picker("", selection: $auxWindowState.selectedAboutTab) {
                    ForEach(AboutWindowTab.allCases) { tab in
                        Text(tab.localizedTitle(for: settingsStore.appLanguage)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }
            .padding(.horizontal, DS.Spacing.lg)
            .padding(.vertical, DS.Spacing.md)
            .frame(maxWidth: .infinity)
            .background(ds.panelBackground)

            DSSeparator(.horizontal, weight: .panel)

            Group {
                switch auxWindowState.selectedAboutTab {
                case .overview:
                    overviewTab
                case .credits:
                    creditsTab
                case .license:
                    licenseTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ds.panelBackground)
        }
        .frame(minWidth: 520, idealWidth: 560, maxWidth: 680, minHeight: 500, idealHeight: 560, maxHeight: 740)
        .background(
            AuxiliaryWindowAttachmentAnchor { window in
                onWindowAttached?(window)
            }
        )
        .sheet(isPresented: $isShowingThirdPartySheet) {
            FullLegalDocumentSheet(
                title: settingsStore.t("about.third_party_sheet_title"),
                text: AppLegalCatalog.loadThirdPartyLicensesText(),
                closeTitle: settingsStore.t("about.close"),
                copyTitle: settingsStore.t("about.copy_text"),
                copiedTitle: settingsStore.t("about.copied")
            )
            .dsAppearanceProvider(
                appearancePreference: settingsStore.appAppearancePreference,
                stageStyle: settingsStore.canvasStageStyle,
                warmPaperEditorEnabled: settingsStore.warmPaperEditorEnabled,
                listDensity: settingsStore.listDensity
            )
        }
    }

    // MARK: - Overview Tab

    private var overviewTab: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.lg) {
                VStack(spacing: DS.Spacing.sm) {
                    if let icon = appIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 84, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: .black.opacity(ds.isDark ? 0.45 : 0.16), radius: 10, y: 4)
                    } else {
                        Image(systemName: "tag.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(DS.Colors.accent)
                    }

                    Text(AppLegalCatalog.appName)
                        .font(DS.Typography.display)
                        .foregroundStyle(DS.Colors.textPrimary)

                    Text(settingsStore.t("about.tagline"))
                        .font(DS.Typography.body)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, DS.Spacing.sm)

                // Version & License metadata pills
                HStack(spacing: DS.Spacing.sm) {
                    metadataPill(
                        icon: "app.badge",
                        label: settingsStore.f("about.version_fmt", UpdateCheckerService.displayVersionString)
                    )
                    metadataPill(
                        icon: "cpu",
                        label: settingsStore.f("about.engine_fmt", engineVersion())
                    )
                    Button {
                        auxWindowState.selectedAboutTab = .license
                    } label: {
                        metadataPill(icon: "doc.plaintext", label: AppLegalCatalog.licenseSPDX, accent: true)
                    }
                    .buttonStyle(.plain)
                }

                // Quick actions card
                VStack(spacing: DS.Spacing.sm) {
                    HStack(spacing: DS.Spacing.sm) {
                        Button {
                            Task {
                                await checkForUpdates()
                            }
                        } label: {
                            Label(
                                updateState.isCheckingUpdates
                                    ? settingsStore.t("settings.general.checking_update")
                                    : settingsStore.t("settings.general.check_update_now"),
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .controlSize(.regular)
                        .disabled(updateState.isCheckingUpdates)

                        Button {
                            auxWindowState.helpSearchQuery = ""
                            openWindow(id: "help-guide")
                        } label: {
                            Label(settingsStore.t("about.open_guide"), systemImage: "book")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.regular)
                    }

                    HStack(spacing: DS.Spacing.sm) {
                        Button {
                            NSWorkspace.shared.open(AppLegalCatalog.repositoryURL)
                        } label: {
                            Label(settingsStore.t("about.github_repo"), systemImage: "chevron.left.forwardslash.chevron.right")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.regular)

                        Button {
                            NSWorkspace.shared.open(AppLegalCatalog.issuesURL)
                        } label: {
                            Label(settingsStore.t("about.report_issue"), systemImage: "exclamationmark.bubble")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.regular)
                    }
                }
                .padding(DS.Spacing.md)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(ds.elevatedBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                )

                // License & copyright footer box
                VStack(spacing: DS.Spacing.xs) {
                    Text(AppLegalCatalog.copyrightNotice)
                        .font(DS.Typography.calloutMedium)
                        .foregroundStyle(DS.Colors.textPrimary)

                    Text(settingsStore.t("about.license_summary_short"))
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: DS.Spacing.md) {
                        Button(settingsStore.t("about.view_credits")) {
                            auxWindowState.selectedAboutTab = .credits
                        }
                        .buttonStyle(.link)
                        .font(DS.Typography.captionMedium)

                        Text("·")
                            .foregroundStyle(DS.Colors.textTertiary)

                        Button(settingsStore.t("about.view_full_license")) {
                            auxWindowState.selectedAboutTab = .license
                        }
                        .buttonStyle(.link)
                        .font(DS.Typography.captionMedium)
                    }
                    .padding(.top, DS.Spacing.xxs)
                }
                .padding(.horizontal, DS.Spacing.md)
            }
            .padding(DS.Spacing.xl)
        }
    }

    // MARK: - Open Source & Credits Tab

    private var creditsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text(settingsStore.t("about.credits.intro"))
                        .font(DS.Typography.callout)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                creditSection(
                    title: settingsStore.t("about.credits.sec_inspiration"),
                    icon: "sparkles",
                    items: AppLegalCatalog.inspirationCredits
                )

                creditSection(
                    title: settingsStore.t("about.credits.sec_libraries"),
                    icon: "shippingbox",
                    items: AppLegalCatalog.coreLibraryCredits
                )

                // Full third-party notices trigger
                HStack(spacing: DS.Spacing.md) {
                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        Text(settingsStore.t("about.credits.full_notice_title"))
                            .font(DS.Typography.calloutMedium)
                            .foregroundStyle(DS.Colors.textPrimary)
                        Text(settingsStore.t("about.credits.full_notice_desc"))
                            .font(DS.Typography.caption)
                            .foregroundStyle(DS.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: DS.Spacing.sm)
                    Button(settingsStore.t("about.credits.view_full_notice")) {
                        isShowingThirdPartySheet = true
                    }
                    .controlSize(.small)
                }
                .padding(DS.Spacing.md)
                .background(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .fill(ds.elevatedBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                        .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
                )
            }
            .padding(DS.Spacing.lg)
        }
    }

    private func creditSection(
        title: String,
        icon: String,
        items: [OpenSourceCreditItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Label(title, systemImage: icon)
                .font(DS.Typography.sectionTitle)
                .foregroundStyle(DS.Colors.textPrimary)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    creditRow(item)
                    if index < items.count - 1 {
                        DSSeparator(.horizontal, weight: .subtle)
                            .padding(.leading, DS.Spacing.md)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(ds.elevatedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .strokeBorder(ds.subtleSeparator, lineWidth: 0.75)
            )
        }
    }

    private func creditRow(_ item: OpenSourceCreditItem) -> some View {
        HStack(alignment: .top, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                HStack(spacing: DS.Spacing.xs) {
                    Text(item.name)
                        .font(DS.Typography.bodyMedium)
                        .foregroundStyle(DS.Colors.textPrimary)

                    Text(item.licenseSPDX)
                        .font(DS.Typography.micro)
                        .foregroundStyle(DS.Colors.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(DS.Colors.accent.opacity(0.12))
                        )
                }

                Text(item.localizedRole(for: settingsStore.appLanguage))
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(item.author)
                    .font(DS.Typography.caption)
                    .foregroundStyle(DS.Colors.textTertiary)
            }

            Spacer(minLength: DS.Spacing.sm)

            Button {
                NSWorkspace.shared.open(item.repositoryURL)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 13))
                    .foregroundStyle(DS.Colors.accent)
            }
            .buttonStyle(.plain)
            .help(item.repositoryURL.absoluteString)
            .padding(.top, 2)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.sm + 2)
    }

    // MARK: - License Tab

    private var licenseTab: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: DS.Spacing.sm) {
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(AppLegalCatalog.licenseFullName)
                        .font(DS.Typography.sectionTitle)
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(settingsStore.t("about.license.mpl_summary"))
                        .font(DS.Typography.caption)
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DS.Spacing.sm)

                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(AppLegalCatalog.loadLicenseText(), forType: .string)
                    copiedBanner = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copiedBanner = false
                    }
                } label: {
                    Label(
                        copiedBanner ? settingsStore.t("about.copied") : settingsStore.t("about.copy_text"),
                        systemImage: copiedBanner ? "checkmark" : "doc.on.doc"
                    )
                }
                .controlSize(.small)
            }
            .padding(DS.Spacing.md)
            .background(ds.elevatedBackground)

            DSSeparator(.horizontal, weight: .subtle)

            ScrollView {
                Text(AppLegalCatalog.loadLicenseText())
                    .font(DS.Typography.codeCaption)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.md)
            }
        }
    }

    private func metadataPill(icon: String, label: String, accent: Bool = false) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
            Text(label)
                .font(DS.Typography.captionMediumDigits)
        }
        .foregroundStyle(accent ? DS.Colors.accent : DS.Colors.textSecondary)
        .padding(.horizontal, DS.Spacing.sm + 2)
        .padding(.vertical, DS.Spacing.xs + 1)
        .background(
            Capsule(style: .continuous)
                .fill(accent ? DS.Colors.accent.opacity(0.12) : ds.elevatedBackground)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(accent ? DS.Colors.accent.opacity(0.35) : ds.subtleSeparator, lineWidth: 0.75)
        )
    }
}

private struct FullLegalDocumentSheet: View {
    let title: String
    let text: String
    let closeTitle: String
    let copyTitle: String
    let copiedTitle: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dsAppearance) private var ds
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(DS.Typography.sheetTitle)
                    .foregroundStyle(DS.Colors.textPrimary)
                Spacer()
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        copied = false
                    }
                } label: {
                    Label(copied ? copiedTitle : copyTitle, systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small)

                Button(closeTitle) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
            }
            .padding(.horizontal, DS.Spacing.lg)
            .padding(.vertical, DS.Spacing.md)
            .background(ds.elevatedBackground)

            DSSeparator(.horizontal, weight: .panel)

            ScrollView {
                Text(text)
                    .font(DS.Typography.codeCaption)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Spacing.lg)
            }
            .background(ds.panelBackground)
        }
        .frame(minWidth: 600, idealWidth: 660, minHeight: 480, idealHeight: 560)
    }
}

struct AuxiliaryWindowAttachmentAnchor: NSViewRepresentable {
    var onAttached: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onAttached = onAttached
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.onAttached = onAttached
        nsView.notifyIfNeeded()
    }

    final class ObserverNSView: NSView {
        var onAttached: (@MainActor (NSWindow) -> Void)?
        private weak var lastAttachedWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            notifyIfNeeded()
        }

        func notifyIfNeeded() {
            guard let window, window !== lastAttachedWindow else { return }
            lastAttachedWindow = window
            onAttached?(window)
        }
    }
}
