import SwiftUI
import SwiftData

struct CreatorDetailView: View {
    @Environment(\.modelContext) private var modelContext

    @Bindable var creator: Creator
    @Query(sort: \LibraryItem.createdAt, order: .reverse) private var allItems: [LibraryItem]

    @State private var editingAccount: FollowedAccount?
    @State private var aiRemark: String?
    @State private var toast: String?

    private var items: [LibraryItem] {
        allItems.filter { !$0.isTrashed && $0.creator?.id == creator.id }
    }

    var body: some View {
        List {
            Section("资料") {
                TextField("备注", text: Binding(
                    get: { creator.note ?? "" },
                    set: { creator.note = $0.isEmpty ? nil : $0 }
                ))
                if !creator.aliases.isEmpty {
                    LabeledContent("别名", value: creator.aliases.joined(separator: " / "))
                }
                LabeledContent("更新于", value: creator.updatedAt.formatted(date: .abbreviated, time: .shortened))
            }

            Section("平台账号（\(creator.accounts.count)）") {
                ForEach(creator.accounts) { account in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(account.displayName)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(account.platformEnum.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("ID：\(account.platformUserId)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let uniqueID = account.uniqueID, !uniqueID.isEmpty {
                            Text("唯一号：\(uniqueID)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let remark = account.remark, !remark.isEmpty {
                            Text("备注：\(remark)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            if let url = account.profileURL {
                                Link("打开主页", destination: url)
                                    .font(.caption)
                            }
                            Button("编辑") { editingAccount = account }
                                .font(.caption)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Section("本地保存（\(items.count)）") {
                if items.isEmpty {
                    Text("还没有关联到本地内容")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        NavigationLink(value: item) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline)
                                    .lineLimit(2)
                                Text("\(item.sourceEnum.displayName) · \(item.kindEnum.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("AI") {
                Button("AI 补充备注") {
                    Task { await generateRemark() }
                }
                .disabled(!AISettings.accountAssistEnabled)
                if !AISettings.accountAssistEnabled {
                    Text("需先在「我的」→「AI 解析设置」中开启账号识别辅助")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(creator.name)
        .navigationDestination(for: LibraryItem.self) { item in
            ItemDetailView(item: item)
        }
        .sheet(item: $editingAccount) { account in
            AccountEditView(account: account)
        }
        .alert("AI 备注建议", isPresented: Binding(
            get: { aiRemark != nil },
            set: { if !$0 { aiRemark = nil } }
        )) {
            Button("取消", role: .cancel) {}
            Button("采用") {
                if let aiRemark {
                    creator.note = aiRemark
                    creator.updatedAt = Date()
                }
            }
        } message: {
            Text(aiRemark ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(toast ?? "")
        }
        .onDisappear { try? modelContext.save() }
    }

    private func generateRemark() async {
        do {
            let suggestion = try await AIAccountAssistant.suggestRemark(for: creator, items: items)
            if suggestion.isEmpty {
                toast = "AI 没有给出建议"
            } else {
                aiRemark = suggestion
            }
        } catch {
            toast = error.localizedDescription
        }
    }
}

private struct AccountEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var account: FollowedAccount

    var body: some View {
        NavigationStack {
            Form {
                Section("账号") {
                    LabeledContent("平台", value: account.platformEnum.displayName)
                    TextField("名称", text: $account.displayName)
                    TextField("ID", text: $account.platformUserId)
                    TextField("唯一号", text: Binding(
                        get: { account.uniqueID ?? "" },
                        set: { account.uniqueID = $0.isEmpty ? nil : $0 }
                    ))
                    TextField("主页链接", text: Binding(
                        get: { account.profileURLString ?? "" },
                        set: { account.profileURLString = $0.isEmpty ? nil : $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                Section("本地信息") {
                    TextField("备注", text: Binding(
                        get: { account.remark ?? "" },
                        set: { account.remark = $0.isEmpty ? nil : $0 }
                    ))
                    TextField("分组", text: Binding(
                        get: { account.groupName ?? "" },
                        set: { account.groupName = $0.isEmpty ? nil : $0 }
                    ))
                }
            }
            .navigationTitle("编辑账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        try? modelContext.save()
                    }
                }
            }
        }
    }
}
