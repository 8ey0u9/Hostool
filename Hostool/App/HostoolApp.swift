import AppKit
import SwiftUI

@main
struct HostoolApp: App {
    @NSApplicationDelegateAdaptor(HostoolAppDelegate.self) private var appDelegate
    @State private var hostsManager = HostsManager()

    var body: some Scene {
        Window("Hostool", id: "main") {
            ContentView()
                .environment(hostsManager)
                .frame(minWidth: 660, minHeight: 500)
                .onAppear {
                    appDelegate.hostsManager = hostsManager
                    appDelegate.attachCloseInterceptorToExistingWindows()
                }
        }
        .defaultSize(width: 780, height: 760)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Hostool") {
                    presentAboutPanel()
                }
            }
        }
    }

    private func presentAboutPanel() {
        let repoURLString = "https://github.com/8ey0u9/Hostool"
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center

        let credits = NSMutableAttributedString(
            string: String(localized: "Open Source: "),
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraphStyle
            ]
        )
        if let repoURL = URL(string: repoURLString) {
            credits.append(NSAttributedString(
                string: repoURLString,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12),
                    .link: repoURL,
                    .paragraphStyle: paragraphStyle
                ]
            ))
        }

        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

@MainActor
final class HostoolAppDelegate: NSObject, NSApplicationDelegate {
    weak var hostsManager: HostsManager?
    private var windowProxies: [ObjectIdentifier: WindowCloseProxy] = [:]
    private var keyWindowObserver: NSObjectProtocol?
    private var isPresentingClosePrompt = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let window = note.object as? NSWindow else { return }
            MainActor.assumeIsolated {
                self?.attachCloseInterceptorIfNeeded(to: window)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                break
            }
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let hostsManager, hostsManager.hasUnsavedChanges else {
            return .terminateNow
        }
        guard !isPresentingClosePrompt else {
            return .terminateCancel
        }

        let targetWindow = sender.keyWindow ?? sender.windows.first(where: { $0.canBecomeMain })
        targetWindow?.makeKeyAndOrderFront(nil)
        sender.activate(ignoringOtherApps: true)

        presentClosePrompt(on: targetWindow) { shouldProceed in
            NSApp.reply(toApplicationShouldTerminate: shouldProceed)
        }
        return .terminateLater
    }

    func attachCloseInterceptorToExistingWindows() {
        for window in NSApp.windows {
            attachCloseInterceptorIfNeeded(to: window)
        }
    }

    private func attachCloseInterceptorIfNeeded(to window: NSWindow) {
        guard window.canBecomeMain else { return }
        if window.delegate is WindowCloseProxy { return }

        let proxy = WindowCloseProxy(originalDelegate: window.delegate) { [weak self, weak window] in
            guard let self, let window else { return true }
            return self.handleWindowShouldClose(window)
        }
        windowProxies[ObjectIdentifier(window)] = proxy
        window.delegate = proxy
    }

    private func handleWindowShouldClose(_ window: NSWindow) -> Bool {
        guard let hostsManager, hostsManager.hasUnsavedChanges else {
            return true
        }
        guard !isPresentingClosePrompt else {
            return false
        }

        presentClosePrompt(on: window) { shouldClose in
            if shouldClose {
                window.close()
            }
        }
        return false
    }

    private func presentClosePrompt(on window: NSWindow?, completion: @escaping (Bool) -> Void) {
        guard let hostsManager else {
            completion(true)
            return
        }

        isPresentingClosePrompt = true

        let nonEmptyInvalidCount = hostsManager.rules.filter {
            !$0.trimmedDomains.isEmpty && !$0.isValid
        }.count

        let alert = NSAlert()
        if nonEmptyInvalidCount > 0 {
            alert.alertStyle = .warning
            alert.messageText = String(localized: "\(nonEmptyInvalidCount) rules have invalid format")
            alert.informativeText = String(localized: "Some rules have invalid IP or domain formats. Return to edit and fix them, or discard changes and close.")
        } else {
            alert.alertStyle = .informational
            alert.messageText = String(localized: "You have unsaved Hosts changes")
            alert.informativeText = String(localized: "Your changes have not been saved yet. Return to edit and save, or discard changes and close.")
        }
        alert.addButton(withTitle: String(localized: "Return to Edit"))
        let discardButton = alert.addButton(withTitle: String(localized: "Discard and Close"))
        discardButton.hasDestructiveAction = true

        showAlert(alert, attachedTo: window) { [weak self] response in
            self?.isPresentingClosePrompt = false
            if response == .alertSecondButtonReturn {
                hostsManager.discardChanges()
                completion(true)
            } else {
                completion(false)
            }
        }
    }

    private func showAlert(
        _ alert: NSAlert,
        attachedTo window: NSWindow?,
        handler: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            alert.beginSheetModal(for: window, completionHandler: handler)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            handler(alert.runModal())
        }
    }
}

/// 代理转发 SwiftUI 原生 WindowDelegate，仅拦截 `windowShouldClose` 校验未保存状态。
private final class WindowCloseProxy: NSObject, NSWindowDelegate {
    private weak var originalDelegate: (any NSWindowDelegate)?
    private let shouldCloseHandler: () -> Bool

    init(originalDelegate: (any NSWindowDelegate)?, shouldCloseHandler: @escaping () -> Bool) {
        self.originalDelegate = originalDelegate
        self.shouldCloseHandler = shouldCloseHandler
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldCloseHandler() else { return false }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
            return true
        }
        return super.responds(to: aSelector) || (originalDelegate?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
            return self
        }
        if originalDelegate?.responds(to: aSelector) == true {
            return originalDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }
}
