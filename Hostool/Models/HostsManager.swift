import AppKit
import Foundation
import Observation

enum HostsError: LocalizedError {
    case cancelled
    case scriptCreationFailed
    case scriptExecutionFailed(String)
    case invalidRules(Int)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return String(localized: "Administrator authorization was cancelled")
        case .scriptCreationFailed:
            return String(localized: "Unable to create administrator authorization script")
        case .scriptExecutionFailed(let message):
            return message
        case .invalidRules(let count):
            return String(localized: "There are \(count) rules with invalid format. Please fix the IP or domain before saving.")
        }
    }
}

@Observable
@MainActor
final class HostsManager {
    var lines: [HostDocumentLine] = []
    private(set) var rawText = ""
    private(set) var backups: [HostBackup] = []
    private(set) var lastLoadedAt: Date?

    /// 磁盘原文与其规范化序列化结果；两者任一与当前文本一致都视为未修改，避免 Tab 等格式差异导致误判。
    private var savedText = ""
    private var savedCanonicalText = ""

    let hostsPath = "/etc/hosts"
    private let realHostsPath = "/private/etc/hosts"
    private let maxBackups = 7
    private let backupsDirectoryURL = URL.applicationSupportDirectory
        .appending(path: "Hostool/Backups", directoryHint: .isDirectory)

    private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    var hasUnsavedChanges: Bool {
        rawText != savedText && rawText != savedCanonicalText
    }

    var rules: [HostRule] {
        lines.compactMap(\.rule)
    }

    var activeRuleCount: Int {
        rules.filter(\.isEnabled).count
    }

    var disabledRuleCount: Int {
        rules.count - activeRuleCount
    }

    var invalidRuleCount: Int {
        rules.filter { !$0.isValid }.count
    }

    var emptyDomainRuleCount: Int {
        rules.filter { $0.trimmedDomains.isEmpty }.count
    }

    // MARK: - 读取与保存

    func loadHostsFile() throws {
        let content = try String(contentsOfFile: hostsPath, encoding: .utf8)
        rawText = content
        lines = HostsParser.parse(content)
        markSaved(content)
    }

    func discardChanges() {
        rawText = savedText
        lines = HostsParser.parse(savedText)
    }

    func saveHostsFile(validateRules: Bool = true) throws {
        if validateRules && invalidRuleCount > 0 {
            throw HostsError.invalidRules(invalidRuleCount)
        }
        try? createAutoBackupIfNeeded()
        try writeWithPrivileges(content: rawText)
        markSaved(rawText)
    }

    private func markSaved(_ text: String) {
        savedText = text
        savedCanonicalText = HostsParser.serialize(HostsParser.parse(text))
        lastLoadedAt = Date()
        pruneOldBackups()
    }

    // MARK: - 规则编辑

    func updateRawText(_ newText: String) {
        guard rawText != newText else { return }
        rawText = newText
        lines = HostsParser.parse(newText)
    }

    func addRule() -> UUID {
        let rule = HostRule()
        lines.append(HostDocumentLine(kind: .rule(rule)))
        commit()
        return rule.id
    }

    func updateRule(_ updated: HostRule) {
        guard let index = index(of: updated.id), lines[index].rule != updated else { return }
        lines[index].kind = .rule(updated)
        commit()
    }

    func updateGroupComment(leaderID: UUID, comment: String) {
        guard let index = index(of: leaderID), var rule = lines[index].rule, rule.comment != comment else { return }
        rule.comment = comment
        lines[index].kind = .rule(rule)
        commit()
    }

    func deleteRule(id: UUID) {
        guard let index = index(of: id), let deleted = lines[index].rule else { return }

        // 删除组首时，将紧随其后的组员提升为新组首并继承备注
        if !deleted.sharesPreviousComment,
           let nextIndex = lines[(index + 1)...].firstIndex(where: { !$0.isBlank }),
           var next = lines[nextIndex].rule,
           next.sharesPreviousComment {
            next.sharesPreviousComment = false
            if next.trimmedComment.isEmpty {
                next.comment = deleted.comment
            }
            lines[nextIndex].kind = .rule(next)
        }

        lines.remove(at: index)
        commit()
    }

    func mergeWithPreviousComment(ruleID: UUID) {
        guard let currentIndex = index(of: ruleID),
              var current = lines[currentIndex].rule,
              let prevIndex = lines[..<currentIndex].lastIndex(where: { $0.rule != nil })
        else { return }

        var leaderIndex = prevIndex
        while lines[leaderIndex].rule?.sharesPreviousComment == true,
              let earlier = lines[..<leaderIndex].lastIndex(where: { $0.rule != nil }) {
            leaderIndex = earlier
        }

        if var leader = lines[leaderIndex].rule, leader.trimmedComment.isEmpty, !current.trimmedComment.isEmpty {
            leader.comment = current.comment
            lines[leaderIndex].kind = .rule(leader)
        }

        current.sharesPreviousComment = true
        current.comment = ""
        lines[currentIndex].kind = .rule(current)

        // 移除两组之间的空行，保证序列化后仍是连续分组
        for idx in ((prevIndex + 1)..<currentIndex).reversed() where lines[idx].isBlank {
            lines.remove(at: idx)
        }
        commit()
    }

    func splitFromPreviousComment(ruleID: UUID) {
        guard let index = index(of: ruleID), var rule = lines[index].rule else { return }
        rule.sharesPreviousComment = false
        lines[index].kind = .rule(rule)
        commit()
    }

    func discardEmptyRules() -> Int {
        let emptyIDs = rules.filter { $0.trimmedDomains.isEmpty }.map(\.id)
        for id in emptyIDs {
            deleteRule(id: id)
        }
        return emptyIDs.count
    }

    func duplicateRule(id: UUID) {
        guard let index = index(of: id), let existing = lines[index].rule else { return }
        let copy = HostRule(isEnabled: existing.isEnabled, ip: existing.ip, domains: existing.domains, comment: existing.comment)
        lines.insert(HostDocumentLine(kind: .rule(copy)), at: index + 1)
        commit()
    }

    /// 导入外部文本中的有效规则，跳过与现有规则重复的条目。
    func importRules(from text: String) -> (added: Int, skippedDuplicates: Int, firstAddedID: UUID?) {
        let candidates = HostsParser.parse(text).compactMap(\.rule).filter(\.isValid)
        var existingKeys = Set(rules.map(\.dedupKey))
        var added: [HostRule] = []

        for rule in candidates where existingKeys.insert(rule.dedupKey).inserted {
            added.append(rule)
        }

        if !added.isEmpty {
            lines.append(contentsOf: added.map { HostDocumentLine(kind: .rule($0)) })
            commit()
        }
        return (added.count, candidates.count - added.count, added.first?.id)
    }

    func groupedRules() -> [HostRuleGroup] {
        var groups: [HostRuleGroup] = []
        for rule in rules {
            if rule.sharesPreviousComment, let last = groups.popLast() {
                groups.append(HostRuleGroup(leaderID: last.leaderID, sharedComment: last.sharedComment, members: last.members + [rule]))
            } else {
                groups.append(HostRuleGroup(leaderID: rule.id, sharedComment: rule.comment, members: [rule]))
            }
        }
        return groups
    }

    private func index(of ruleID: UUID) -> Int? {
        lines.firstIndex { $0.rule?.id == ruleID }
    }

    private func commit() {
        rawText = HostsParser.serialize(lines)
    }

    // MARK: - 备份

    func createManualBackup() throws -> String {
        let content = (try? String(contentsOfFile: hostsPath, encoding: .utf8)) ?? savedText
        return try saveBackupFile(content: content, prefix: "manual").deletingPathExtension().lastPathComponent
    }

    func restoreBackupIntoEditor(_ backup: HostBackup) throws {
        updateRawText(try String(contentsOf: backup.url, encoding: .utf8))
    }

    func revealBackupsInFinder() {
        try? FileManager.default.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([backupsDirectoryURL])
    }

    private func createAutoBackupIfNeeded() throws {
        let diskContent = try String(contentsOfFile: hostsPath, encoding: .utf8)
        if let latest = backups.first, (try? String(contentsOf: latest.url, encoding: .utf8)) == diskContent {
            return
        }
        try saveBackupFile(content: diskContent, prefix: "auto")
    }

    @discardableResult
    private func saveBackupFile(content: String, prefix: String) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: backupsDirectoryURL, withIntermediateDirectories: true)

        let timestamp = Self.backupDateFormatter.string(from: Date())
        var url = backupsDirectoryURL.appending(path: "\(prefix)_\(timestamp).hosts")
        var suffix = 2
        while fm.fileExists(atPath: url.path) {
            url = backupsDirectoryURL.appending(path: "\(prefix)_\(timestamp)-\(suffix).hosts")
            suffix += 1
        }
        try content.write(to: url, atomically: true, encoding: .utf8)
        pruneOldBackups()
        return url
    }

    /// 刷新备份列表（按时间倒序），并只保留最近 `maxBackups` 份。
    private func pruneOldBackups() {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: backupsDirectoryURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        )) ?? []

        let all = urls
            .filter { $0.pathExtension == "hosts" }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                let name = url.deletingPathExtension().lastPathComponent
                return HostBackup(
                    url: url,
                    name: name,
                    createdAt: values?.creationDate ?? values?.contentModificationDate ?? .distantPast,
                    isAutomatic: name.hasPrefix("auto_")
                )
            }
            .sorted { $0.createdAt > $1.createdAt }

        for backup in all.dropFirst(maxBackups) {
            try? FileManager.default.removeItem(at: backup.url)
        }
        backups = Array(all.prefix(maxBackups))
    }

    // MARK: - 管理员提权写入

    /// 先写入临时文件，再通过 AppleScript 以管理员权限 `cat` 覆盖目标文件，保留 /etc/hosts 原有权限与所有者。
    private func writeWithPrivileges(content: String) throws {
        let tempFile = FileManager.default.temporaryDirectory.appending(path: "hostool-\(UUID().uuidString).tmp")
        try content.write(to: tempFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let shellCommand = "cat \(shellQuoted(tempFile.path)) > \(shellQuoted(realHostsPath))"
        let escapedCommand = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        guard let script = NSAppleScript(source: "do shell script \"\(escapedCommand)\" with administrator privileges") else {
            throw HostsError.scriptCreationFailed
        }

        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        guard let errorInfo else { return }

        if errorInfo[NSAppleScript.errorNumber] as? Int == -128 {
            throw HostsError.cancelled
        }
        throw HostsError.scriptExecutionFailed(
            errorInfo[NSAppleScript.errorMessage] as? String
                ?? String(localized: "Failed to write /etc/hosts with administrator privileges")
        )
    }

    private func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
