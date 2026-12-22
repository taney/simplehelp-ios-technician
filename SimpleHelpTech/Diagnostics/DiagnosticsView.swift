import SwiftUI

struct DiagnosticsView: View {
    @State private var log = DiagnosticsLog.shared

    var body: some View {
        NavigationStack {
            List {
                Section("App") {
                    labeled("Version", AppVersion.label)
                }
                Section("Counters") {
                    labeled("Text in", "\(log.textFramesIn)")
                    labeled("Text out", "\(log.textFramesOut)")
                    labeled("Binary in", "\(log.binaryFramesIn)")
                    labeled("Tiles drawn", "\(log.tilesDrawn)")
                    if let error = log.lastError {
                        Text(error).foregroundStyle(.red)
                    }
                }
                Section("Events") {
                    ForEach(log.events.reversed()) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(event.category) · \(event.date.formatted(date: .omitted, time: .standard))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(event.message)
                                .font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Protocol Diagnostics")
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}
