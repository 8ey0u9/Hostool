import Darwin
import Foundation

struct HostRule: Identifiable, Hashable {
    let id: UUID
    var isEnabled: Bool
    var ip: String
    var domains: String
    var comment: String
    /// 为 true 时与上一条规则共用同一个顶部备注（同组）。
    var sharesPreviousComment: Bool

    init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        ip: String = "127.0.0.1",
        domains: String = "",
        comment: String = "",
        sharesPreviousComment: Bool = false
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.ip = ip
        self.domains = domains
        self.comment = comment
        self.sharesPreviousComment = sharesPreviousComment
    }

    var trimmedIP: String {
        ip.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedDomains: String {
        domains.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    var trimmedComment: String {
        comment.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isIPValid: Bool {
        IPValidator.isValid(trimmedIP)
    }

    var isDomainsValid: Bool {
        !trimmedDomains.isEmpty && !trimmedDomains.contains("#")
    }

    var isValid: Bool {
        isIPValid && isDomainsValid
    }

    var dedupKey: String {
        "\(trimmedIP.lowercased())|\(trimmedDomains.lowercased())"
    }

    func formattedMappingLine() -> String {
        let prefix = isEnabled ? "" : "# "
        return trimmedDomains.isEmpty ? "\(prefix)\(trimmedIP)" : "\(prefix)\(trimmedIP)\t\(trimmedDomains)"
    }

    func formattedLine(comment note: String) -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? formattedMappingLine() : "\(formattedMappingLine())\t# \(note)"
    }
}

/// `/etc/hosts` 中的一行；非规则行原样保留，保证系统注释与空行不丢失。
struct HostDocumentLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case rule(HostRule)
        case raw(String)
    }

    let id = UUID()
    var kind: Kind

    var rule: HostRule? {
        if case .rule(let rule) = kind {
            return rule
        }
        return nil
    }

    var isBlank: Bool {
        if case .raw(let text) = kind {
            return text.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return false
    }
}

struct HostBackup: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let createdAt: Date
    let isAutomatic: Bool
}

enum EditorMode: CaseIterable, Identifiable {
    case list
    case text

    var id: Self { self }

    var title: String {
        switch self {
        case .list:
            return String(localized: "View")
        case .text:
            return String(localized: "Text")
        }
    }
}

struct HostRuleGroup: Identifiable, Hashable {
    var id: UUID { leaderID }
    let leaderID: UUID
    let sharedComment: String
    let members: [HostRule]
}

enum IPValidator {
    static func isValid(_ rawIP: String) -> Bool {
        let ip = rawIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ip.isEmpty else { return false }

        var ipv4 = in_addr()
        if inet_pton(AF_INET, ip, &ipv4) == 1 {
            return true
        }

        // 兼容带作用域后缀的链路本地 IPv6 地址，例如 fe80::1%lo0
        let ipv6Part = ip.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ip
        var ipv6 = in6_addr()
        return inet_pton(AF_INET6, ipv6Part, &ipv6) == 1
    }
}

/// hosts 文本与 `HostDocumentLine` 之间的双向转换。
/// 规则上方紧邻的 `# 注释` 视为该组备注，其后连续无行内备注的规则归入同组。
enum HostsParser {
    static func parse(_ content: String) -> [HostDocumentLine] {
        var rawLines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if rawLines.count > 1, rawLines.last == "" {
            rawLines.removeLast()
        }

        var result: [HostDocumentLine] = []
        var pendingHeaderComments: [String] = []
        var insideBannerBlock = false
        var activeGroupHasHeaderComment = false

        func flushPendingHeaderAsRaw() {
            result += pendingHeaderComments.map { HostDocumentLine(kind: .raw($0)) }
            pendingHeaderComments.removeAll()
        }

        func appendRaw(_ line: String) {
            flushPendingHeaderAsRaw()
            activeGroupHasHeaderComment = false
            result.append(HostDocumentLine(kind: .raw(line)))
        }

        func appendRule(_ parsed: HostRule) {
            var rule = parsed
            if !pendingHeaderComments.isEmpty {
                if rule.trimmedComment.isEmpty {
                    rule.comment = pendingHeaderComments.map(stripCommentMarker).joined(separator: " ")
                }
                pendingHeaderComments.removeAll()
                activeGroupHasHeaderComment = true
            } else if activeGroupHasHeaderComment && rule.trimmedComment.isEmpty {
                rule.sharesPreviousComment = true
            } else {
                activeGroupHasHeaderComment = false
            }
            result.append(HostDocumentLine(kind: .rule(rule)))
        }

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 系统自带的 `## ... ##` 说明区块原样保留
            if trimmed.hasPrefix("##") {
                appendRaw(line)
                insideBannerBlock.toggle()
            } else if insideBannerBlock {
                result.append(HostDocumentLine(kind: .raw(line)))
            } else if trimmed.isEmpty {
                appendRaw(line)
            } else if trimmed.hasPrefix("#") {
                if let disabledRule = parseRuleBody(stripCommentMarker(trimmed), isEnabled: false) {
                    appendRule(disabledRule)
                } else {
                    activeGroupHasHeaderComment = false
                    pendingHeaderComments.append(line)
                }
            } else if let rule = parseRuleBody(trimmed, isEnabled: true) {
                appendRule(rule)
            } else {
                appendRaw(line)
            }
        }

        flushPendingHeaderAsRaw()
        return result
    }

    static func serialize(_ lines: [HostDocumentLine]) -> String {
        var output: [String] = []
        var activeGroupHasComment = false
        var previousWasRule = false

        for line in lines {
            switch line.kind {
            case .raw(let text):
                output.append(text)
                previousWasRule = false
                activeGroupHasComment = false

            case .rule(let rule):
                if !(rule.sharesPreviousComment && previousWasRule) {
                    let note = rule.trimmedComment
                    // 新的带备注分组与上一组之间补一个空行，保证再次解析时分组不变
                    if previousWasRule, !note.isEmpty || activeGroupHasComment,
                       let last = output.last, !last.trimmingCharacters(in: .whitespaces).isEmpty {
                        output.append("")
                    }
                    if !note.isEmpty {
                        output.append("# \(note)")
                    }
                    activeGroupHasComment = !note.isEmpty
                }
                output.append(rule.formattedMappingLine())
                previousWasRule = true
            }
        }

        return output.isEmpty ? "" : output.joined(separator: "\n") + "\n"
    }

    private static func stripCommentMarker(_ line: String) -> String {
        String(line.trimmingCharacters(in: .whitespaces).drop { $0 == "#" || $0 == " " || $0 == "\t" })
    }

    private static func parseRuleBody(_ body: String, isEnabled: Bool) -> HostRule? {
        let parts = body.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let tokens = parts[0].split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count >= 2 else { return nil }

        let ip = tokens[0]
        // 被注释掉的行只有首段是合法 IP 时才视为禁用规则，避免把普通注释误识别为规则
        if !isEnabled && !IPValidator.isValid(ip) {
            return nil
        }

        return HostRule(
            isEnabled: isEnabled,
            ip: ip,
            domains: tokens.dropFirst().joined(separator: " "),
            comment: parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        )
    }
}
