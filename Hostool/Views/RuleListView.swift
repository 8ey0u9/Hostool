import AppKit
import SwiftUI

struct RuleListView: View {
    @Environment(HostsManager.self) private var hostsManager

    @Binding var focusedRuleID: UUID?
    let onAddRule: () -> Void

    @FocusState private var focusedField: RuleFocusTarget?
    @State private var pendingDeleteRule: HostRule?
    @State private var hasClearedInitialFocus = false
    @State private var editingCommentLeaderID: UUID?
    @State private var pendingCommentFocusLeaderID: UUID?
    @State private var focusTracker = FocusInteractionTracker()

    private var groups: [HostRuleGroup] {
        hostsManager.groupedRules()
    }

    var body: some View {
        VStack(spacing: 0) {
            if groups.isEmpty {
                emptyStateView
            } else {
                columnHeader
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                                HostRuleGroupCard(
                                    group: group,
                                    comment: commentBinding(for: group),
                                    canMergeWithPrevious: index > 0,
                                    isEditingComment: editingCommentLeaderID == group.leaderID,
                                    focusedField: $focusedField,
                                    ruleBinding: { ruleBinding(for: $0) },
                                    onBeginCommentEditing: {
                                        beginCommentEditing(for: group.leaderID)
                                    },
                                    onEndCommentEditing: endCommentEditing,
                                    onMergeWithPrevious: {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            hostsManager.mergeWithPreviousComment(ruleID: group.leaderID)
                                        }
                                    },
                                    onSplitRule: { id in
                                        hostsManager.splitFromPreviousComment(ruleID: id)
                                        beginCommentEditing(for: id)
                                        DispatchQueue.main.async {
                                            withAnimation(.easeOut(duration: 0.18)) {
                                                proxy.scrollTo(id, anchor: .center)
                                            }
                                        }
                                    },
                                    onDuplicate: { id in
                                        hostsManager.duplicateRule(id: id)
                                    },
                                    onRequestDelete: { rule in
                                        pendingDeleteRule = rule
                                    }
                                )
                            }
                        }
                        .padding(12)
                    }
                    .onAppear {
                        clearInitialDefaultFocusIfNeeded()
                    }
                    .onChange(of: focusedRuleID) { _, newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                        Task { @MainActor in
                            focusedField = .domain(newID)
                            focusedRuleID = nil
                        }
                    }
                }
            }
        }
        .hostoolCardSurface(fillOpacity: 0.55)
        .confirmationDialog(
            "Delete this Host rule?",
            isPresented: Binding(
                get: { pendingDeleteRule != nil },
                set: { if !$0 { pendingDeleteRule = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeleteRule
        ) { rule in
            Button("Delete", role: .destructive) {
                hostsManager.deleteRule(id: rule.id)
                pendingDeleteRule = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteRule = nil
            }
        } message: { rule in
            let summary = [rule.trimmedIP, rule.trimmedDomains]
                .filter { !$0.isEmpty }
                .joined(separator: "  ")
            if summary.isEmpty {
                Text("This rule will be removed from the list.")
            } else {
                Text("Will remove rule: \(summary)")
            }
        }
        .onAppear {
            focusTracker.install { [self] in
                focusedField = nil
                if pendingCommentFocusLeaderID == nil {
                    editingCommentLeaderID = nil
                }
            }
        }
        .onDisappear {
            focusTracker.uninstall()
        }
        .onChange(of: hostsManager.lastLoadedAt) { _, _ in
            clearDefaultFocusSnapshotIfNeeded()
        }
        .onChange(of: focusedField) { _, newValue in
            if case .comment(let id) = newValue {
                editingCommentLeaderID = id
                if pendingCommentFocusLeaderID == id {
                    pendingCommentFocusLeaderID = nil
                }
            } else if newValue != nil {
                pendingCommentFocusLeaderID = nil
                editingCommentLeaderID = nil
            } else if let editingID = editingCommentLeaderID,
                      pendingCommentFocusLeaderID != editingID {
                editingCommentLeaderID = nil
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 10) {
            Text("IP Address")
                .frame(width: RuleLayout.ipWidth, alignment: .leading)
            Text("Domain")
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: RuleLayout.trailingSpacing) {
                Text("Enabled")
                    .frame(width: RuleLayout.toggleWidth, alignment: .center)
                Spacer()
                    .frame(width: RuleLayout.deleteWidth)
            }
        }
        .font(.caption)
        .fontWeight(.medium)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 22)
        .frame(height: 32)
        .background(Color.primary.opacity(0.03))
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No Host Rules", systemImage: "network")
        } description: {
            Text("Click \"Add\" or \"Paste\" to add your first domain mapping.")
        } actions: {
            Button("Add Rule", action: onAddRule)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func commentBinding(for group: HostRuleGroup) -> Binding<String> {
        Binding(
            get: {
                hostsManager.lines.first(where: { $0.rule?.id == group.leaderID })?.rule?.comment ?? group.sharedComment
            },
            set: { newValue in
                hostsManager.updateGroupComment(leaderID: group.leaderID, comment: newValue)
            }
        )
    }

    private func ruleBinding(for rule: HostRule) -> Binding<HostRule> {
        Binding(
            get: {
                hostsManager.lines.first(where: { $0.rule?.id == rule.id })?.rule ?? rule
            },
            set: { updated in
                hostsManager.updateRule(updated)
            }
        )
    }

    private func clearInitialDefaultFocusIfNeeded() {
        guard !hasClearedInitialFocus, focusedRuleID == nil else { return }
        hasClearedInitialFocus = true
        clearDefaultFocusSnapshotIfNeeded()
    }

    private func clearDefaultFocusSnapshotIfNeeded() {
        guard focusedRuleID == nil else { return }
        let snapshot = focusTracker.pointerCount
        focusedField = nil
        Task { @MainActor in
            await Task.yield()
            guard focusedRuleID == nil, focusTracker.pointerCount == snapshot else { return }
            clearActiveTextFocusIfNeeded()

            try? await Task.sleep(for: .milliseconds(60))
            guard focusedRuleID == nil, focusTracker.pointerCount == snapshot else { return }
            clearActiveTextFocusIfNeeded()
        }
    }

    private func clearActiveTextFocusIfNeeded() {
        focusedField = nil
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        if window.firstResponder is NSTextView || window.firstResponder is NSTextField {
            window.makeFirstResponder(nil)
        }
    }

    private func beginCommentEditing(for leaderID: UUID) {
        pendingCommentFocusLeaderID = leaderID
        editingCommentLeaderID = leaderID
    }

    private func endCommentEditing() {
        pendingCommentFocusLeaderID = nil
        editingCommentLeaderID = nil
        if case .comment = focusedField {
            focusedField = nil
        }
    }
}

/// 监听窗口鼠标事件，在输入框外点击并松开时自动收起焦点，避免松手前破坏按钮点击。
@MainActor
private final class FocusInteractionTracker {
    var pointerCount = 0
    private var monitor: Any?
    private weak var activeInputWindow: NSWindow?
    private weak var pendingDismissResponder: NSResponder?

    func install(onDismissFocus: @escaping @MainActor () -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.handleMouseEvent(event, onDismissFocus: onDismissFocus)
            }
            return event
        }
    }

    func uninstall() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        activeInputWindow = nil
        pendingDismissResponder = nil
    }

    private func handleMouseEvent(_ event: NSEvent, onDismissFocus: @escaping @MainActor () -> Void) {
        switch event.type {
        case .leftMouseDown:
            pointerCount += 1
            activeInputWindow = nil
            pendingDismissResponder = nil

            guard let window = event.window,
                  let activeTextContainer = activeTextInputView(in: window)
            else { return }

            let pointInContainer = activeTextContainer.convert(event.locationInWindow, from: nil)
            if activeTextContainer.bounds.insetBy(dx: -8, dy: -4).contains(pointInContainer) {
                return
            }

            activeInputWindow = window
            pendingDismissResponder = window.firstResponder

        case .leftMouseUp:
            guard let window = activeInputWindow,
                  let initialResponder = pendingDismissResponder
            else {
                activeInputWindow = nil
                pendingDismissResponder = nil
                return
            }
            activeInputWindow = nil
            pendingDismissResponder = nil

            DispatchQueue.main.async { [weak initialResponder] in
                guard let initialResponder,
                      window.firstResponder === initialResponder
                else { return }

                window.makeFirstResponder(nil)
                onDismissFocus()
            }

        default:
            break
        }
    }

    private func activeTextInputView(in window: NSWindow) -> NSView? {
        if let textView = window.firstResponder as? NSTextView {
            return (textView.delegate as? NSView) ?? textView
        }
        if let textField = window.firstResponder as? NSTextField {
            return textField
        }
        return nil
    }
}
