import SwiftUI

/// The live log, with a share button. Log files also show in the Windows "Apple Devices" app
/// (Files > Remote Play > Logs) so they can be copied to the laptop.
struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [String] = []

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(lines.enumerated()), id: \.offset) { i, line in
                    Text(line).font(.caption2.monospaced()).id(i)
                }
                .listStyle(.plain)
                .onAppear {
                    lines = Log.shared.snapshot()
                    if !lines.isEmpty { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
                }
            }
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if let url = Log.shared.fileURL { ShareLink(item: url) }
                }
            }
        }
    }
}
