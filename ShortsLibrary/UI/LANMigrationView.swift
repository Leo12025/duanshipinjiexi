import SwiftUI
import SwiftData

struct LANMigrationView: View {
    @Environment(\.modelContext) private var modelContext
    @StateObject private var service = LANMigrationService()

    @State private var options = LibraryRestoreOptions()
    @State private var servingURL: URL?
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                sendSection
                receiveSection
                optionsSection
            }
            .navigationTitle("局域网迁移")
            .navigationBarTitleDisplayMode(.inline)
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .onDisappear {
                service.stopNetwork()
                if let servingURL { try? FileManager.default.removeItem(at: servingURL) }
            }
        }
    }

    private var sendSection: some View {
        Section {
            Button {
                startSending()
            } label: {
                Label("开始发送", systemImage: "antenna.radiowaves.left.and.right")
            }
            .disabled(service.isServing)

            if service.isServing {
                Button(role: .destructive) {
                    service.stopServing()
                    if let servingURL {
                        try? FileManager.default.removeItem(at: servingURL)
                        self.servingURL = nil
                    }
                } label: {
                    Label("停止发送", systemImage: "stop.circle")
                }
            }

            Text(service.status)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("发送本机存档")
        } footer: {
            Text("发送方会在局域网内广播临时服务。仅持有归档链接的同一局域网设备可以下载，传输结束后自动关闭。")
        }
    }

    private var receiveSection: some View {
        Section("附近设备") {
            if service.isDiscovering {
                Button(role: .destructive) {
                    service.stopDiscovery()
                } label: {
                    Label("停止搜索", systemImage: "stop.circle")
                }
            } else {
                Button {
                    service.startDiscovery()
                } label: {
                    Label("搜索附近设备", systemImage: "wave.3.right")
                }
            }

            if service.peers.isEmpty {
                Text(service.isDiscovering ? "正在搜索…" : "尚未发现设备")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(service.peers) { peer in
                    Button {
                        receive(from: peer)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(peer.name)
                            Text("\(peer.host):\(peer.port)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var optionsSection: some View {
        Section("合并选项") {
            Toggle("资源库条目与媒体", isOn: $options.includeItems)
            Toggle("创作者", isOn: $options.includeCreators)
            Toggle("平台账号", isOn: $options.includeAccounts)
            Toggle("待处理候选", isOn: $options.includeCandidates)
            Toggle("关联反馈", isOn: $options.includeFeedbacks)

            Picker("同名媒体", selection: $options.mediaConflictPolicy) {
                ForEach(MediaConflictPolicy.allCases) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }
        }
    }

    private func startSending() {
        do {
            let url = try LibraryBackup.exportArchive(in: modelContext)
            servingURL = url
            Task {
                do {
                    try await service.startServing(archiveURL: url)
                } catch {
                    await MainActor.run { alertMessage = error.localizedDescription }
                }
            }
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    private func receive(from peer: LANPeer) {
        Task {
            do {
                let archive = try await service.downloadArchive(from: peer)
                defer { try? FileManager.default.removeItem(at: archive) }
                let count = try await MainActor.run {
                    try LibraryBackup.restore(from: archive, options: options, in: modelContext)
                }
                await MainActor.run {
                    alertMessage = "已从 \(peer.name) 合并 \(count) 条数据"
                }
            } catch {
                await MainActor.run { alertMessage = error.localizedDescription }
            }
        }
    }
}
