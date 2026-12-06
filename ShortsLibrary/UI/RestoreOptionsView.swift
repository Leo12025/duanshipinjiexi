import SwiftUI

struct RestoreOptionsView: View {
    let url: URL
    let onRestore: (LibraryRestoreOptions) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options = LibraryRestoreOptions()

    var body: some View {
        NavigationStack {
            Form {
                Section("恢复内容") {
                    Toggle("资源库条目与媒体", isOn: $options.includeItems)
                    Toggle("创作者", isOn: $options.includeCreators)
                    Toggle("平台账号", isOn: $options.includeAccounts)
                    Toggle("待处理候选", isOn: $options.includeCandidates)
                    Toggle("关联反馈", isOn: $options.includeFeedbacks)
                }

                Section("同名媒体") {
                    Picker("冲突处理", selection: $options.mediaConflictPolicy) {
                        ForEach(MediaConflictPolicy.allCases) { policy in
                            Text(policy.displayName).tag(policy)
                        }
                    }
                    Text("保留本机文件适合跨设备合并；覆盖适合从主设备完整恢复。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text(url.lastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    Text("归档文件")
                }
            }
            .navigationTitle("恢复选项")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始") {
                        onRestore(options)
                        dismiss()
                    }
                }
            }
        }
    }
}
