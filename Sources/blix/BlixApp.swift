import SwiftUI
import AppKit

enum BlixWindowID {
    static let settings = "settings"
    static let about = "about"
}

extension Notification.Name {
    static let blixOpenSettingsWindow = Notification.Name("com.blix.openSettingsWindow")
    static let blixOpenAboutWindow = Notification.Name("com.blix.openAboutWindow")
}

enum AppResources {
    static let bundle: Bundle? = {
        let bundleName = "blix_blix.bundle"
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(bundleName),
            Bundle.main.bundleURL.appendingPathComponent(bundleName),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(bundleName)
        ]
        for case let url? in candidates {
            if let b = Bundle(url: url) {
                return b
            }
        }
        return Bundle.module
    }()

    static func appIconImage() -> NSImage? {
        if let url = bundle?.url(forResource: "AppIcon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }
}

final class BlixAppDelegate: NSObject, NSApplicationDelegate {
    private func applyDockIcon() {
        if let iconImage = AppResources.appIconImage() {
            NSApplication.shared.applicationIconImage = iconImage
            NSApplication.shared.dockTile.display()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        applyDockIcon()
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            self.applyDockIcon()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct BlixApp: App {
    @NSApplicationDelegateAdaptor(BlixAppDelegate.self) var appDelegate
    @StateObject private var settings: AppSettings
    @StateObject private var viewModel: EditorViewModel
    @Environment(\.openWindow) private var openWindow

    init() {
        let appSettings = AppSettings()
        _settings = StateObject(wrappedValue: appSettings)
        _viewModel = StateObject(wrappedValue: EditorViewModel(settings: appSettings))
    }

    var body: some Scene {
        WindowGroup("Blix") {
            MainView(viewModel: viewModel, settings: settings)
                .preferredColorScheme(.dark)
                .onAppear {
                    viewModel.openSettingsHandler = {
                        openWindow(id: BlixWindowID.settings)
                    }
                    viewModel.openAboutHandler = {
                        openWindow(id: BlixWindowID.about)
                    }
                    let args = CommandLine.arguments.dropFirst()
                    if let path = args.first(where: { !$0.hasPrefix("-") }) {
                        viewModel.handleCLIArgument(path: path)
                    } else {
                        viewModel.restoreLastSessionIfNeeded()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .blixOpenSettingsWindow)) { _ in
                    openWindow(id: BlixWindowID.settings)
                }
                .onReceive(NotificationCenter.default.publisher(for: .blixOpenAboutWindow)) { _ in
                    openWindow(id: BlixWindowID.about)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(settings.t(.aboutTitle)) {
                    openWindow(id: BlixWindowID.about)
                }
            }

            CommandGroup(replacing: .newItem) {
                Button(settings.t(.openRAW)) {
                    viewModel.openRAWFilesDialog()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(settings.t(.openFolder)) {
                    viewModel.openFolderDialog()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Divider()

                Button(settings.t(.printExport)) {
                    viewModel.showExportSheet = true
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(viewModel.metadata == nil)
            }

            CommandGroup(replacing: .appSettings) {
                Button(settings.t(.settings)) {
                    openWindow(id: BlixWindowID.settings)
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .undoRedo) {
                Button(settings.t(.undoAction)) {
                    performUndoCommand()
                }
                .keyboardShortcut("z", modifiers: .command)

                Button(settings.t(.redoAction)) {
                    performRedoCommand()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            CommandMenu(settings.t(.menuWorkspace)) {
                Button(settings.t(.contactSheet)) {
                    viewModel.workspaceMode = .contactSheet
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(viewModel.libraryItems.isEmpty)

                Button(settings.t(.darkroom)) {
                    viewModel.enterDarkroom()
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(viewModel.darkroomItems.isEmpty)

                Divider()

                Button(settings.t(.toolbarSearchToggle)) {
                    viewModel.openLightTableSearch()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!viewModel.canUseLightTableSearch)

                Button(settings.t(.shortcutsOverlayTitle)) {
                    viewModel.showShortcutsPopover.toggle()
                }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(viewModel.libraryItems.isEmpty)
            }

            CommandMenu(settings.t(.menuDarkroom)) {
                Button(settings.t(.reset)) {
                    viewModel.resetAll()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.metadata == nil)

                Button("\(settings.t(.before)) / \(settings.t(.after))") {
                    viewModel.handleToggleBeforeShortcut()
                }
                .keyboardShortcut("\\", modifiers: [])
                .disabled(viewModel.metadata == nil || viewModel.isSearchInputFocused || viewModel.showShortcutsPopover)

                Divider()

                Button(settings.t(.zoomIn)) {
                    viewModel.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(!viewModel.canUseZoomMenuCommands)

                Button(settings.t(.zoomOut)) {
                    viewModel.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!viewModel.canUseZoomMenuCommands)

                Button(settings.t(.zoomReset)) {
                    viewModel.resetZoom()
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(!viewModel.canUseZoomMenuCommands)

                Button(settings.t(.toggleLoupeZoom)) {
                    viewModel.handleToggleLoupeShortcut()
                }
                .keyboardShortcut("z", modifiers: [])
                .disabled(
                    (viewModel.metadata == nil && !(viewModel.workspaceMode == .contactSheet && (viewModel.isLoupeMode || viewModel.isFocusCullingMode || viewModel.isCompareMode)))
                    || viewModel.isSearchInputFocused
                    || viewModel.showShortcutsPopover
                )

                Button(settings.t(.toggleClippingWarnings)) {
                    viewModel.toggleClippingWarnings()
                }
                .keyboardShortcut("j", modifiers: [])
                .disabled(
                    viewModel.workspaceMode != .darkroom
                    || viewModel.metadata == nil
                    || viewModel.isCropping
                    || viewModel.isSearchInputFocused
                    || viewModel.showShortcutsPopover
                )

                Divider()

                Button(settings.t(.pickAction)) {
                    viewModel.handlePickShortcut()
                }
                .keyboardShortcut("p", modifiers: [])
                .disabled(viewModel.selectedItemURL == nil || viewModel.isSearchInputFocused || viewModel.showShortcutsPopover || viewModel.isCullingSummaryVisible)

                Button(settings.t(.rejectAction)) {
                    viewModel.handleRejectShortcut()
                }
                .keyboardShortcut("x", modifiers: [])
                .disabled(viewModel.selectedItemURL == nil || viewModel.isSearchInputFocused || viewModel.showShortcutsPopover || viewModel.isCullingSummaryVisible)

                Button(settings.t(.unflagAction)) {
                    viewModel.handleUnflagShortcut()
                }
                .keyboardShortcut("u", modifiers: [])
                .disabled(viewModel.selectedItemURL == nil || viewModel.isSearchInputFocused || viewModel.showShortcutsPopover || viewModel.isCullingSummaryVisible)
            }
        }

        Window(settings.t(.settingsTitle), id: BlixWindowID.settings) {
            SettingsView(settings: settings, viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window(settings.t(.aboutTitle), id: BlixWindowID.about) {
            AboutView(settings: settings)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }

    @MainActor
    private var isKeyWindowAuxiliaryOrSheet: Bool {
        guard let keyWindow = NSApp.keyWindow else { return false }
        if keyWindow.sheetParent != nil || keyWindow.attachedSheet != nil {
            return true
        }
        let identifier = keyWindow.identifier?.rawValue ?? ""
        return identifier.hasPrefix(BlixWindowID.settings) || identifier.hasPrefix(BlixWindowID.about)
    }

    @MainActor
    private func performUndoCommand() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            if !NSApp.sendAction(Selector(("undo:")), to: nil, from: nil) {
                textView.undoManager?.undo()
            }
            return
        }
        guard !isKeyWindowAuxiliaryOrSheet,
              !viewModel.showExportSheet,
              !viewModel.showRejectReviewSheet,
              !viewModel.showShortcutsPopover else {
            NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            return
        }
        if viewModel.workspaceMode == .darkroom,
           viewModel.canUndoDarkroomEdit {
            viewModel.undoDarkroomEdit()
            return
        }
        if viewModel.workspaceMode == .contactSheet,
           (viewModel.isFocusCullingMode || viewModel.isCompareMode) {
            if viewModel.canUndoCull {
                viewModel.undoLastCull()
            }
            return
        }
        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
    }

    @MainActor
    private func performRedoCommand() {
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView {
            if !NSApp.sendAction(Selector(("redo:")), to: nil, from: nil) {
                textView.undoManager?.redo()
            }
            return
        }
        guard !isKeyWindowAuxiliaryOrSheet,
              !viewModel.showExportSheet,
              !viewModel.showRejectReviewSheet,
              !viewModel.showShortcutsPopover else {
            NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            return
        }
        if viewModel.workspaceMode == .darkroom,
           viewModel.canRedoDarkroomEdit {
            viewModel.redoDarkroomEdit()
            return
        }
        if viewModel.workspaceMode == .contactSheet,
           (viewModel.isFocusCullingMode || viewModel.isCompareMode) {
            if viewModel.canRedoCull {
                viewModel.redoLastCull()
            }
            return
        }
        NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
    }
}
