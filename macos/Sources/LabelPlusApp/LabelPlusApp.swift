import AppKit
import LabelPlusEngine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure keyboard focus and menu bar work even when launched via `swift run`.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)

        DispatchQueue.main.async { [weak self] in
            self?.localizeMainMenu()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.localizeMainMenu()
        }

        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.localizeMainMenu()
        }
    }

    deinit {
        if let menuObserver {
            NotificationCenter.default.removeObserver(menuObserver)
        }
    }

    private func localizeMainMenu() {
        guard let mainMenu = NSApp.mainMenu else { return }
        for item in mainMenu.items {
            localizeMenuItem(item)
        }
    }

    private func localizeMenuItem(_ item: NSMenuItem) {
        if let mapped = Self.menuTitleMap[item.title] {
            item.title = mapped
        } else if item.title.hasPrefix("About ") {
            item.title = "关于 LabelPlus"
        } else if item.title.hasPrefix("Hide ") && item.title != "Hide Others" {
            item.title = "隐藏 LabelPlus"
        } else if item.title.hasPrefix("Quit ") {
            item.title = "退出 LabelPlus"
        } else if item.title.hasSuffix(" Help") {
            item.title = "LabelPlus 帮助"
        }

        if let submenu = item.submenu {
            if let mapped = Self.menuTitleMap[submenu.title] {
                submenu.title = mapped
            }
            for subItem in submenu.items {
                localizeMenuItem(subItem)
            }
        }
    }

    private static let menuTitleMap: [String: String] = [
        // Top-level menus
        "LabelPlusApp": "LabelPlus",
        "File": "文件",
        "Edit": "编辑",
        "View": "显示",
        "Window": "窗口",
        "Help": "帮助",

        // App menu
        "Settings…": "设置…",
        "Preferences…": "偏好设置…",
        "Services": "服务",
        "Hide Others": "隐藏其他",
        "Show All": "全部显示",

        // File menu
        "Close": "关闭窗口",
        "Close Window": "关闭窗口",
        "Close All": "全部关闭",
        "Revert to Saved": "复原到已存储版本",
        "Page Setup…": "页面设置…",
        "Print…": "打印…",

        // Edit menu
        "Undo": "撤销",
        "Redo": "重做",
        "Cut": "剪切",
        "Copy": "复制",
        "Paste": "粘贴",
        "Paste and Match Style": "粘贴并匹配样式",
        "Delete": "删除",
        "Select All": "全选",
        "Find": "查找",
        "Find…": "查找…",
        "Find and Replace…": "查找和替换…",
        "Find Next": "查找下一个",
        "Find Previous": "查找上一个",
        "Use Selection for Find": "使用所选内容查找",
        "Jump to Selection": "跳到所选内容",
        "Spelling and Grammar": "拼写和语法",
        "Show Spelling and Grammar": "显示拼写和语法",
        "Check Document Now": "立即检查文稿",
        "Check Spelling While Typing": "键入时检查拼写",
        "Check Grammar With Spelling": "检查拼写和语法",
        "Correct Spelling Automatically": "自动纠正拼写",
        "Substitutions": "替换",
        "Show Substitutions": "显示替换",
        "Smart Copy/Paste": "智能拷贝/粘贴",
        "Smart Quotes": "智能引号",
        "Smart Dashes": "智能破折号",
        "Smart Links": "智能链接",
        "Data Detectors": "数据检测器",
        "Text Replacement": "文本替换",
        "Transformations": "转换",
        "Make Upper Case": "变为大写",
        "Make Lower Case": "变为小写",
        "Capitalize": "首字母大写",
        "Speech": "语音",
        "Start Speaking": "开始朗读",
        "Stop Speaking": "停止朗读",
        "Start Dictation…": "开始听写…",
        "AutoFill": "自动填充",
        "Writing Tools": "写作工具",
        "Emoji & Symbols": "表情与符号",

        // View menu
        "Show Toolbar": "显示工具栏",
        "Hide Toolbar": "隐藏工具栏",
        "Customize Toolbar…": "自定工具栏…",
        "Show Sidebar": "显示边栏",
        "Hide Sidebar": "隐藏边栏",
        "Show Tab Bar": "显示标签页栏",
        "Hide Tab Bar": "隐藏标签页栏",
        "Show All Tabs": "显示所有标签页",
        "Enter Full Screen": "进入全屏幕",
        "Exit Full Screen": "退出全屏幕",

        // Window menu
        "Minimize": "最小化",
        "Zoom": "缩放",
        "Fill": "填充",
        "Center": "居中",
        "Move & Resize": "移动与调整大小",
        "Full Screen Tile": "全屏平铺",
        "Move Window to Left Side of Screen": "将窗口移到屏幕左侧",
        "Move Window to Right Side of Screen": "将窗口移到屏幕右侧",
        "Tile Window to Left of Screen": "将窗口拼贴到屏幕左侧",
        "Tile Window to Right of Screen": "将窗口拼贴到屏幕右侧",
        "Replace Tiled Window": "替换平铺窗口",
        "Remove Window from Set": "从组合中移除窗口",
        "Cycle Through Windows": "循环切换窗口",
        "Show Progress Window": "显示进度窗口",
        "Bring All to Front": "前置全部窗口",
    ]
}

@main
struct LabelPlusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = WorkspaceViewModel()
    @State private var isEditingComment = false

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel, isEditingComment: $isEditingComment)
                .frame(minWidth: 880, minHeight: 580)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            // 文件菜单（对齐旧版 LabelPlusFX）
            CommandGroup(replacing: .newItem) {
                Button("新建翻译") {
                    viewModel.newDocument()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("打开翻译…") {
                    viewModel.openDocumentPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("选择图片文件夹…") {
                    viewModel.chooseImagesFolderPanel()
                }

                Divider()

                Button("保存") {
                    viewModel.saveDocument()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("另存为 LP 文件…") {
                    viewModel.saveDocumentAs(format: .lpText)
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            // 编辑菜单
            CommandGroup(replacing: .undoRedo) {
                Button(viewModel.localizedUndoDescription.map { "撤销（\($0)）" } ?? "撤销") {
                    viewModel.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!viewModel.snapshot.canUndo)

                Button(viewModel.localizedRedoDescription.map { "重做（\($0)）" } ?? "重做") {
                    viewModel.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!viewModel.snapshot.canRedo)

                Divider()

                Button("编辑注释…") {
                    isEditingComment = true
                }

                Button("删除当前标号") {
                    viewModel.removeSelectedLabel()
                }
                .disabled(viewModel.currentLabel == nil)

                Button("移除当前页面") {
                    viewModel.removeSelectedPage()
                }
                .disabled(viewModel.currentPage == nil)
            }

            // 导出菜单
            CommandMenu("导出") {
                Button("导出为 LP 文件 (.txt)…") {
                    viewModel.saveDocumentAs(format: .lpText)
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("导出为 MEO 文件 (.json)…") {
                    viewModel.saveDocumentAs(format: .meoJson)
                }

                Button("导出为 SDK JSON (.json)…") {
                    viewModel.saveDocumentAs(format: .sdkJson)
                }
            }

            // 导航与工具菜单（对齐旧版快捷键）
            CommandMenu("工具") {
                Button("切换工作模式（当前：\(viewModel.workMode.rawValue)）") {
                    viewModel.toggleWorkMode()
                }
                .keyboardShortcut(.tab, modifiers: [])

                Button("切换浏览模式（当前：\(viewModel.viewMode.rawValue)）") {
                    viewModel.toggleViewMode()
                }

                Divider()

                Button("上一条标号") {
                    viewModel.selectPreviousLabel(crossPage: false)
                }
                .keyboardShortcut(.upArrow, modifiers: .command)

                Button("下一条标号") {
                    viewModel.selectNextLabel(crossPage: false)
                }
                .keyboardShortcut(.downArrow, modifiers: .command)

                Button("跨页下一条标号") {
                    viewModel.selectNextLabel(crossPage: true)
                }
                .keyboardShortcut(.return, modifiers: .command)

                Button("跨页上一条标号") {
                    viewModel.selectPreviousLabel(crossPage: true)
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])

                Divider()

                Button("上一张图片") {
                    viewModel.selectPreviousPage()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)

                Button("下一张图片") {
                    viewModel.selectNextPage()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)

                Divider()

                Toggle("显示状态栏", isOn: $viewModel.showStatsBar)
            }
        }
    }
}
