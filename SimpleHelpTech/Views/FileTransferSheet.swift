import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FileTransferSheet: View {
    @ObservedObject var session: SessionClient
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(FileTransferProtocol.limitation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(session.fileTransfer.status)
                        .font(.caption)
                    if session.fileTransfer.phase == .downloading || session.fileTransfer.phase == .uploading {
                        ProgressView(value: session.fileTransfer.progress)
                        Text(session.fileTransfer.progressLabel)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if !session.fileTransfer.lastError.isEmpty {
                        Text(session.fileTransfer.lastError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                Section("Common paths") {
                    ForEach(FileTransferProtocol.commonPaths, id: \.title) { item in
                        Button(item.title) {
                            let path = session.osKind == .windows ? item.windows : item.unix
                            session.browseRemotePath(path)
                        }
                    }
                    Button("Volumes / root") {
                        session.browseRemotePath("")
                    }
                }
                Section(session.fileTransfer.currentPath.isEmpty ? "Remote files" : session.fileTransfer.currentPath) {
                    if !session.fileTransfer.currentPath.isEmpty {
                        Button("Up one folder") {
                            session.browseRemotePath(FileTransferProtocol.parent(of: session.fileTransfer.currentPath))
                        }
                    }
                    if session.fileTransfer.entries.isEmpty {
                        Text("No remote listing yet. Choose a common path or Volumes.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(session.fileTransfer.entries) { entry in
                        Button {
                            if entry.isDirectory {
                                session.browseRemotePath(entry.path)
                            } else {
                                session.downloadRemoteFile(entry)
                            }
                        } label: {
                            HStack {
                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                                    .foregroundStyle(entry.isDirectory ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).foregroundStyle(.primary)
                                    if let size = entry.size, !entry.isDirectory {
                                        Text(MachineDiskInfo.formatBytes(size))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if !entry.isDirectory {
                                    Text("Download")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("File Transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Upload") { showImporter = true }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        session.uploadLocalFile(url: url, remoteDirectory: session.fileTransfer.currentPath)
                    }
                case .failure(let error):
                    session.fileTransfer.phase = .failed
                    session.fileTransfer.lastError = error.localizedDescription
                }
            }
            .onChange(of: session.fileTransfer.downloadedFileURL) { _, url in
                shareURL = url
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
