import AppKit
import SwiftUI

enum RuleFocusTarget: Hashable {
    case ip(UUID)
    case domain(UUID)
    case comment(UUID)
}

enum RuleLayout {
    static let ipWidth: CGFloat = 150
    static let toggleWidth: CGFloat = 40
    static let deleteWidth: CGFloat = 26
    static let trailingSpacing: CGFloat = 8
    static let trailingGroupWidth: CGFloat = toggleWidth + trailingSpacing + deleteWidth
}

/// 共用同一顶部备注的规则组卡片。
struct HostRuleGroupCard: View {
    let group: HostRuleGroup
    @Binding var comment: String
    let canMergeWithPrevious: Bool
    let isEditingComment: Bool
    @FocusState.Binding var focusedField: RuleFocusTarget?
    let ruleBinding: (HostRule) -> Binding<HostRule>
    let onBeginCommentEditing: () -> Void
    let onEndCommentEditing: () -> Void
    let onMergeWithPrevious: () -> Void
    let onSplitRule: (UUID) -> Void
    let onDuplicate: (UUID) -> Void
    let onRequestDelete: (HostRule) -> Void

    @State private var isCardHovered = false
    @State private var isMergeHovered = false
    @State private var isCommentHovered = false

    private var hasComment: Bool {
        !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var cardBorderColor: Color {
        if group.members.contains(where: { !$0.isValid }) {
            return Color.red.opacity(0.55)
        }
        return Color.primary.opacity(isCardHovered ? 0.16 : 0.08)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            commentHeaderRow

            VStack(spacing: 0) {
                ForEach(Array(group.members.enumerated()), id: \.element.id) { index, member in
                    if index > 0 {
                        Divider()
                            .padding(.vertical, 7)
                    }
                    HostRuleMemberRow(
                        rule: ruleBinding(member),
                        sharedComment: comment,
                        canSplit: member.sharesPreviousComment,
                        focusedField: $focusedField,
                        onSplit: { onSplitRule(member.id) },
                        onDuplicate: { onDuplicate(member.id) },
                        onRequestDelete: { onRequestDelete(member) }
                    )
                    .id(member.id)
                }
            }
        }
        .padding(10)
        .background(shape.fill(Color(nsColor: .controlBackgroundColor).opacity(isCardHovered ? 0.96 : 0.8)))
        .overlay(shape.strokeBorder(cardBorderColor, lineWidth: 1))
        .animation(.easeOut(duration: 0.14), value: isCardHovered)
        .onHover { isCardHovered = $0 }
    }

    private var commentHeaderRow: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                if isEditingComment {
                    commentEditor
                } else {
                    commentDisplay
                }

                if canMergeWithPrevious {
                    mergeCommentButton
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(
                isEditingComment
                    ? Color(nsColor: .textBackgroundColor).opacity(0.9)
                    : (isCommentHovered ? Color.primary.opacity(0.04) : Color.clear)
            ))
            .overlay(shape.strokeBorder(isEditingComment ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1))
            .onHover { isCommentHovered = $0 }

            Spacer()
                .frame(width: RuleLayout.trailingGroupWidth)
        }
    }

    @ViewBuilder
    private var commentEditor: some View {
        commentMarker(isActive: true)

        ZStack(alignment: .leading) {
            if comment.isEmpty {
                Text("Enter comment")
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .allowsHitTesting(false)
            }
            TextField("", text: $comment)
                .textFieldStyle(.plain)
                .foregroundStyle(Color.primary.opacity(0.92))
                .focused($focusedField, equals: .comment(group.leaderID))
                .onAppear {
                    // 输入框出现即自动聚焦（点击备注或拆分新组时）
                    DispatchQueue.main.async {
                        if isEditingComment {
                            focusedField = .comment(group.leaderID)
                        }
                    }
                }
                .onSubmit(onEndCommentEditing)
                .onExitCommand(perform: onEndCommentEditing)
        }
        .font(.system(size: 12))
        .frame(minHeight: 18)
    }

    private var commentDisplay: some View {
        HStack(spacing: 6) {
            commentMarker(isActive: hasComment)

            Group {
                if hasComment {
                    Text(verbatim: comment)
                        .foregroundStyle(Color.primary.opacity(0.85))
                } else {
                    Text("Enter comment")
                        .foregroundStyle(Color.secondary.opacity(0.35))
                }
            }
            .font(.system(size: 12))
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .frame(minHeight: 18)
        .contentShape(Rectangle())
        .onTapGesture(perform: onBeginCommentEditing)
    }

    private func commentMarker(isActive: Bool) -> some View {
        Text(verbatim: "#")
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(isActive ? Color.accentColor.opacity(0.9) : Color.secondary.opacity(0.35))
    }

    /// 编辑态下高亮显示，展示态下仅在悬停时加强。
    private var mergeCommentButton: some View {
        let foreground: Color = isEditingComment || isMergeHovered
            ? .accentColor
            : (isCardHovered ? .secondary : Color.secondary.opacity(0.4))
        let background: Color = isEditingComment
            ? Color.accentColor.opacity(isMergeHovered ? 0.22 : 0.12)
            : (isMergeHovered ? Color.accentColor.opacity(0.14) : Color.primary.opacity(isCardHovered ? 0.06 : 0))

        return Button(action: onMergeWithPrevious) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(background))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Remove this comment and share the previous group's comment")
        .onHover { isMergeHovered = $0 }
    }
}

private struct HostRuleMemberRow: View {
    @Binding var rule: HostRule
    let sharedComment: String
    let canSplit: Bool
    @FocusState.Binding var focusedField: RuleFocusTarget?
    let onSplit: () -> Void
    let onDuplicate: () -> Void
    let onRequestDelete: () -> Void

    @State private var isRowHovered = false
    @State private var isSplitHovered = false
    @State private var isDeleteHovered = false

    var body: some View {
        HStack(spacing: 10) {
            ruleField(
                placeholder: "127.0.0.1",
                text: $rule.ip,
                isValid: rule.isIPValid,
                errorHelp: "Invalid IP address format (supports IPv4 / IPv6)",
                focusTarget: .ip(rule.id)
            )
            .frame(width: RuleLayout.ipWidth)

            ruleField(
                placeholder: "example.local",
                text: $rule.domains,
                isValid: rule.isDomainsValid,
                errorHelp: "Domain cannot be empty and cannot contain #",
                showsDisabledBadge: !rule.isEnabled,
                showsSplitButton: canSplit,
                focusTarget: .domain(rule.id)
            )
            .frame(maxWidth: .infinity)

            HStack(spacing: RuleLayout.trailingSpacing) {
                Toggle("", isOn: $rule.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .frame(width: RuleLayout.toggleWidth)
                    .help(rule.isEnabled ? LocalizedStringKey("Click to disable this rule") : LocalizedStringKey("Click to enable this rule"))

                Button(role: .destructive, action: onRequestDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(isDeleteHovered ? Color.red : (isRowHovered ? Color.secondary : Color.secondary.opacity(0.55)))
                        .frame(width: RuleLayout.deleteWidth, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isDeleteHovered ? Color.red.opacity(0.1) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete this rule")
                .onHover { isDeleteHovered = $0 }
            }
        }
        .onHover { isRowHovered = $0 }
        .contextMenu {
            Button(rule.isEnabled ? LocalizedStringKey("Disable Rule") : LocalizedStringKey("Enable Rule")) {
                rule.isEnabled.toggle()
            }
            if canSplit {
                Button("Edit Separate Comment (Split to New Group)", action: onSplit)
            }
            Button("Duplicate", action: onDuplicate)

            Divider()

            Button("Copy Full Rule Line") {
                copyToPasteboard(rule.formattedLine(comment: sharedComment))
            }
            Button("Copy IP Only") {
                copyToPasteboard(rule.trimmedIP)
            }
            Button("Copy Domain Only") {
                copyToPasteboard(rule.trimmedDomains)
            }

            Divider()

            Button("Delete Rule", role: .destructive, action: onRequestDelete)
        }
    }

    private func ruleField(
        placeholder: String,
        text: Binding<String>,
        isValid: Bool,
        errorHelp: LocalizedStringKey,
        showsDisabledBadge: Bool = false,
        showsSplitButton: Bool = false,
        focusTarget: RuleFocusTarget
    ) -> some View {
        let isFocused = focusedField == focusTarget
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let borderColor: Color = !isValid
            ? Color.red.opacity(0.8)
            : (isFocused ? Color.accentColor.opacity(0.65) : Color.primary.opacity(rule.isEnabled ? 0.1 : 0.06))

        return HStack(spacing: 5) {
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(!isValid ? Color.red : (rule.isEnabled ? Color.primary : Color.secondary))
                .focused($focusedField, equals: focusTarget)

            if showsDisabledBadge {
                Text("Disabled")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
            }

            if showsSplitButton {
                Button(action: onSplit) {
                    Text(verbatim: "#")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isSplitHovered ? Color.accentColor : (isRowHovered ? Color.secondary : Color.secondary.opacity(0.5)))
                        .frame(width: 18, height: 18)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isSplitHovered ? Color.accentColor.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Expand independent comment (split into new group)")
                .onHover { isSplitHovered = $0 }
            }

            if !isValid {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .help(errorHelp)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(shape.fill(
            rule.isEnabled ? Color(nsColor: .textBackgroundColor) : Color(nsColor: .windowBackgroundColor).opacity(0.55)
        ))
        .overlay(shape.strokeBorder(borderColor, lineWidth: isFocused && isValid ? 1.25 : 1))
    }

    private func copyToPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
