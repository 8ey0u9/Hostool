import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(HostsManager.self) private var hostsManager

    @State private var editorMode: EditorMode = .list
    @State private var focusedRuleID: UUID?
    @State private var showMorePopover = false

    @State private var toastMessage: String?
    @State private var toastIsError = false
    @State private var toastTask: Task<Void, Never>?

    @State private var errorMessage: String?
    @State private var showReloadConfirmation = false
    @State private var showDiscardConfirmation = false
    @State private var showDiscardEmptyRulesAlert = false

    var body: some View {
        VStack(spacing: 12) {
            headerCard
            actionToolbar

            Group {
                switch editorMode {
                case .list:
                    RuleListView(focusedRuleID: $focusedRuleID, onAddRule: addNewRule)
                case .text:
                    TextEditorView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            statusBar
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            if hostsManager.lastLoadedAt == nil {
                reload(showsToast: false)
            }
        }
        .alert("Operation Failed", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
        .confirmationDialog("Reload system configuration?", isPresented: $showReloadConfirmation, titleVisibility: .visible) {
            Button("Reload (Discard Unsaved Changes)", role: .destructive) {
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("There are unsaved edits. Reloading will overwrite these changes.")
        }
        .confirmationDialog("Discard all unsaved changes?", isPresented: $showDiscardConfirmation, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) {
                hostsManager.discardChanges()
                showToast(String(localized: "Reverted to current system configuration"))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will revert to the last loaded or saved version.")
        }
        .alert("Empty Rules Detected", isPresented: $showDiscardEmptyRulesAlert) {
            Button("Discard and Save", role: .destructive) {
                let discarded = hostsManager.discardEmptyRules()
                if hostsManager.hasUnsavedChanges {
                    performSave(discardedEmptyCount: discarded)
                } else {
                    showToast(String(localized: "Discarded \(discarded) empty rules"))
                }
            }
            Button("Return to Edit", role: .cancel) {}
        } message: {
            Text("\(hostsManager.emptyDomainRuleCount) rules have no domain entered. Writing empty rules will cause system hosts errors. Discard these empty rules and save?")
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        HStack(spacing: 14) {
            appIcon

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Hostool")
                        .font(.headline)
                    if hostsManager.hasUnsavedChanges {
                        Text("Unsaved")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                            .foregroundStyle(.orange)
                    }
                }
                Text("Visually manage local Host mapping rules")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                FinderActionButton(title: "Paste", systemImage: "doc.on.clipboard", action: pasteRulesFromClipboard)
                    .help("Read and parse Host rules from clipboard")

                FinderActionButton(title: "Add", systemImage: "plus", action: addNewRule)
                    .help("Add Host rule (⌘N)")
                    .keyboardShortcut("n", modifiers: .command)

                FinderActionButton(title: "More", systemImage: "ellipsis.circle") {
                    showMorePopover.toggle()
                }
                .popover(isPresented: $showMorePopover, arrowEdge: .bottom) {
                    morePopoverContent
                }
                .help("Backups, restore and more")

                FinderActionButton(
                    title: "Save",
                    systemImage: "checkmark.circle",
                    isProminent: hostsManager.hasUnsavedChanges,
                    action: saveHosts
                )
                .disabled(!hostsManager.hasUnsavedChanges)
                .help("Authorize and write /etc/hosts (⌘S)")
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(14)
        .hostoolCardSurface()
    }

    private var appIcon: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: 54, height: 54)
            .frame(width: 44, height: 44)
    }

    // MARK: - 模式与操作栏

    private var actionToolbar: some View {
        HStack(spacing: 10) {
            Picker("Editor Mode", selection: $editorMode) {
                ForEach(EditorMode.allCases) { mode in
                    Text(verbatim: mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 152)

            Spacer()

            if editorMode == .text {
                Text("Live synced to View mode")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                if hostsManager.hasUnsavedChanges {
                    showReloadConfirmation = true
                } else {
                    reload()
                }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .help("Reload /etc/hosts from disk (⌘R)")
            .keyboardShortcut("r", modifiers: .command)
        }
        .frame(height: 32)
    }

    // MARK: - 更多菜单

    private var morePopoverContent: some View {
        VStack(alignment: .leading, spacing: 2) {
            PopoverMenuButton(title: Text("Back Up Current Config"), systemImage: "square.and.arrow.down") {
                showMorePopover = false
                createBackup()
            }

            PopoverMenuButton(title: Text("Reveal Backups in Finder"), systemImage: "folder") {
                showMorePopover = false
                hostsManager.revealBackupsInFinder()
            }

            Divider()
                .padding(.vertical, 4)

            Text("Restore from Backup")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)

            if hostsManager.backups.isEmpty {
                Text("No backup history")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(hostsManager.backups) { backup in
                            PopoverMenuButton(title: Text(verbatim: backupMenuTitle(for: backup)), systemImage: "clock.arrow.circlepath") {
                                showMorePopover = false
                                restoreBackup(backup)
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
            }

            Divider()
                .padding(.vertical, 4)

            PopoverMenuButton(title: Text("Discard Unsaved Changes"), systemImage: "arrow.uturn.backward", isDestructive: true) {
                showMorePopover = false
                showDiscardConfirmation = true
            }
            .disabled(!hostsManager.hasUnsavedChanges)
        }
        .padding(8)
        .frame(width: 240)
    }

    // MARK: - 状态栏

    private var statusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(hostsManager.hasUnsavedChanges ? Color.orange : Color.green)
                    .frame(width: 7, height: 7)
                Text(hostsManager.hasUnsavedChanges ? LocalizedStringKey("Unsaved changes") : LocalizedStringKey("Synced"))
                    .fontWeight(.medium)
            }

            Text(verbatim: "·")
                .foregroundStyle(.tertiary)

            Text("\(hostsManager.rules.count) rules (\(hostsManager.activeRuleCount) enabled / \(hostsManager.disabledRuleCount) disabled)")
                .foregroundStyle(.secondary)

            if hostsManager.invalidRuleCount > 0 {
                Label("\(hostsManager.invalidRuleCount) invalid", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }

            Spacer()

            if let toastMessage {
                Text(verbatim: toastMessage)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(toastIsError ? Color.red.opacity(0.16) : Color.accentColor.opacity(0.14)))
                    .foregroundStyle(toastIsError ? Color.red : Color.primary)
                    .transition(.opacity)
            } else if let loadedAt = hostsManager.lastLoadedAt {
                Text("Synced at \(loadedAt.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.caption)
        .frame(height: 22)
        .padding(.horizontal, 4)
    }

    // MARK: - 操作

    private func reload(showsToast: Bool = true) {
        do {
            try hostsManager.loadHostsFile()
            if showsToast {
                showToast(String(localized: "Reloaded current configuration"))
            }
        } catch {
            errorMessage = String(localized: "Failed to read system hosts: \(error.localizedDescription)")
        }
    }

    private func addNewRule() {
        editorMode = .list
        focusedRuleID = hostsManager.addRule()
    }

    private func pasteRulesFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            showToast(String(localized: "Clipboard is empty. Copy Host rules first."), isError: true)
            return
        }

        let result = hostsManager.importRules(from: text)
        if result.added > 0 {
            editorMode = .list
            focusedRuleID = result.firstAddedID
            if result.skippedDuplicates > 0 {
                showToast(String(localized: "✓ Imported \(result.added) rules (\(result.skippedDuplicates) duplicates skipped)"))
            } else {
                showToast(String(localized: "✓ Imported \(result.added) rules from clipboard"))
            }
        } else if result.skippedDuplicates > 0 {
            showToast(String(localized: "All \(result.skippedDuplicates) rules from clipboard already exist"), isError: true)
        } else {
            showToast(String(localized: "No valid rules found (example: 127.0.0.1 example.com)"), isError: true)
        }
    }

    private func saveHosts() {
        if editorMode == .list && hostsManager.emptyDomainRuleCount > 0 {
            showDiscardEmptyRulesAlert = true
        } else {
            performSave(discardedEmptyCount: 0)
        }
    }

    private func performSave(discardedEmptyCount: Int) {
        do {
            try hostsManager.saveHostsFile(validateRules: editorMode == .list)
            if discardedEmptyCount > 0 {
                showToast(String(localized: "✓ Discarded \(discardedEmptyCount) empty rules and saved"))
            } else {
                showToast(String(localized: "✓ Saved and applied"))
            }
        } catch HostsError.cancelled {
            showToast(String(localized: "Administrator authorization was cancelled"), isError: true)
        } catch {
            errorMessage = String(localized: "Save failed: \(error.localizedDescription)")
        }
    }

    private func createBackup() {
        do {
            let name = try hostsManager.createManualBackup()
            showToast(String(localized: "✓ Backed up \(name)"))
        } catch {
            errorMessage = String(localized: "Failed to create backup: \(error.localizedDescription)")
        }
    }

    private func restoreBackup(_ backup: HostBackup) {
        do {
            try hostsManager.restoreBackupIntoEditor(backup)
            showToast(String(localized: "Backup loaded. Click \"Save\" to apply."))
        } catch {
            errorMessage = String(localized: "Failed to read backup: \(error.localizedDescription)")
        }
    }

    private func backupMenuTitle(for backup: HostBackup) -> String {
        let tag = backup.isAutomatic ? String(localized: "Auto") : String(localized: "Manual")
        return "[\(tag)] \(backup.createdAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private func showToast(_ message: String, isError: Bool = false) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = message
            toastIsError = isError
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                toastMessage = nil
            }
        }
    }
}
