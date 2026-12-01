import AppKit
import SwiftUI

struct TextEditorView: View {
    @Environment(HostsManager.self) private var hostsManager
    @State private var copied = false

    private var lineCount: Int {
        hostsManager.rawText.isEmpty ? 0 : hostsManager.rawText.components(separatedBy: "\n").count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(hostsManager.hostsPath, systemImage: "doc.plaintext")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(lineCount) lines")
                    .font(.caption)
                    .foregroundStyle(.tertiary)

                Button(action: copyAll) {
                    Label(
                        copied ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy All"),
                        systemImage: copied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(copied ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Color.primary.opacity(0.03))

            Divider()

            TextEditor(text: Binding(get: { hostsManager.rawText }, set: { hostsManager.updateRawText($0) }))
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .hostoolCardSurface(fillOpacity: 0.55)
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hostsManager.rawText, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            copied = false
        }
    }
}
