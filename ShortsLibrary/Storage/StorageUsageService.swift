import Foundation
import SwiftData

struct StorageUsageRow: Identifiable {
    let id = UUID()
    let label: String
    let bytes: Int64
    let count: Int
}

struct StorageCleanupCandidate: Identifiable {
    var id: UUID { item.id }
    let item: LibraryItem
    let reason: String
    let bytes: Int64
}

enum StorageUsageService {
    static func totalBytes(_ items: [LibraryItem]) -> Int64 {
        items.reduce(Int64(0)) { total, item in
            total + item.files.reduce(Int64(0)) { $0 + fileSize($1) }
        }
    }

    static func byPlatform(_ items: [LibraryItem]) -> [StorageUsageRow] {
        Dictionary(grouping: items) { $0.sourceEnum.displayName }
            .map { label, group in
                StorageUsageRow(label: label, bytes: totalBytes(group), count: group.count)
            }
            .sorted { $0.bytes > $1.bytes }
    }

    static func byMonth(_ items: [LibraryItem]) -> [StorageUsageRow] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return Dictionary(grouping: items) { formatter.string(from: $0.createdAt) }
            .map { label, group in
                StorageUsageRow(label: label, bytes: totalBytes(group), count: group.count)
            }
            .sorted { $0.label > $1.label }
    }

    static func cleanupCandidates(_ items: [LibraryItem]) -> [StorageCleanupCandidate] {
        let active = items.filter { !$0.isTrashed }
        let staleCutoff = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()

        var duplicateIDs: Set<UUID> = []
        let grouped = Dictionary(grouping: active) { $0.duplicateGroupID }
        for (groupID, group) in grouped where groupID != nil && group.count > 1 {
            let sorted = group.sorted {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
                return $0.updatedAt > $1.updatedAt
            }
            duplicateIDs.formUnion(sorted.dropFirst().map(\.id))
        }

        return active.compactMap { item in
            var reasons: [String] = []
            if duplicateIDs.contains(item.id) { reasons.append("重复内容") }
            if !item.isFavorite, item.updatedAt < staleCutoff { reasons.append("半年未更新") }
            if item.downloadFailed, item.files.allSatisfy({ !$0.existsOnDisk }) { reasons.append("下载失败且无本地文件") }
            guard !reasons.isEmpty else { return nil }
            return StorageCleanupCandidate(
                item: item,
                reason: reasons.joined(separator: " · "),
                bytes: totalBytes([item])
            )
        }
        .sorted { $0.bytes > $1.bytes }
    }

    private static func fileSize(_ file: MediaFile) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.fileURL.path),
              let number = attributes[.size] as? NSNumber else { return 0 }
        return number.int64Value
    }
}
