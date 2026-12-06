import Foundation
import CryptoKit
import UIKit
import SwiftData

enum ContentFingerprintService {
    private static let hammingThreshold = 8

    @discardableResult
    @MainActor
    static func refreshAll(in context: ModelContext) -> Int {
        let items = (try? context.fetch(FetchDescriptor<LibraryItem>(
            predicate: #Predicate { $0.isTrashed == false }
        ))) ?? []

        for item in items { update(item: item) }
        let groups = detectDuplicates(items)
        for group in groups {
            guard let groupID = group.map(\.id).min()?.uuidString,
                  let stableID = UUID(uuidString: groupID) else { continue }
            for item in group where item.duplicateGroupID != stableID {
                item.duplicateGroupID = stableID
            }
        }
        let groupedIDs = Set(groups.flatMap { $0.map(\.id) })
        for item in items where !groupedIDs.contains(item.id) {
            item.duplicateGroupID = nil
        }
        try? context.save()
        return groups.count
    }

    @MainActor
    static func update(item: LibraryItem) {
        let candidates = ([item.coverFile] + item.imageFiles).compactMap { $0 }
        guard let file = candidates.first(where: { $0.existsOnDisk }) else { return }
        guard let hash = perceptualHash(at: file.fileURL) else { return }
        item.visualPHash = hash
        item.contentFingerprint = fingerprint(source: item.source, pHash: hash, title: item.title)
    }

    static func detectDuplicates(_ items: [LibraryItem]) -> [[LibraryItem]] {
        let candidates = items.filter { $0.visualPHash != nil || !normalizedTitle($0.title).isEmpty }
        var parent = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0.id) })

        func root(_ id: UUID) -> UUID {
            var current = id
            while parent[current] != current, let next = parent[current] { current = next }
            return current
        }
        func union(_ a: UUID, _ b: UUID) {
            let ra = root(a)
            let rb = root(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in candidates.indices {
            for j in candidates.index(after: i)..<candidates.endIndex {
                if isSimilar(candidates[i], candidates[j]) {
                    union(candidates[i].id, candidates[j].id)
                }
            }
        }

        var grouped: [UUID: [LibraryItem]] = [:]
        for item in candidates {
            grouped[root(item.id), default: []].append(item)
        }
        return grouped.values.filter { $0.count >= 2 }
            .sorted { ($0.first?.createdAt ?? .distantPast) > ($1.first?.createdAt ?? .distantPast) }
    }

    private static func isSimilar(_ a: LibraryItem, _ b: LibraryItem) -> Bool {
        if let left = a.visualPHash, let right = b.visualPHash,
           hammingDistance(left, right) <= hammingThreshold {
            return true
        }
        let leftTitle = normalizedTitle(a.title)
        let rightTitle = normalizedTitle(b.title)
        return a.source == b.source && !leftTitle.isEmpty && leftTitle == rightTitle
    }

    private static func normalizedTitle(_ title: String) -> String {
        let punctuation = CharacterSet.punctuationCharacters
            .union(.whitespacesAndNewlines)
            .union(.symbols)
        return String(title.lowercased().unicodeScalars.filter { !punctuation.contains($0) })
    }

    private static func fingerprint(source: String, pHash: String, title: String) -> String {
        let raw = "\(source)|\(pHash)|\(normalizedTitle(title))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hammingDistance(_ lhs: String, _ rhs: String) -> Int {
        guard lhs.count == rhs.count else { return Int.max }
        return zip(lhs, rhs).reduce(0) { $0 + ($1.0 == $1.1 ? 0 : 1) }
    }

    private static func perceptualHash(at url: URL) -> String? {
        guard let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage else { return nil }
        let size = CGSize(width: 8, height: 8)
        UIGraphicsBeginImageContext(size)
        defer { UIGraphicsEndImageContext() }
        guard let context = UIGraphicsGetCurrentContext() else { return nil }
        context.draw(cg, in: CGRect(origin: .zero, size: size))
        guard let resized = UIGraphicsGetImageFromCurrentImageContext()?.cgImage,
              let raw = resized.dataProvider?.data,
              let pointer = CFDataGetBytePtr(raw),
              CFDataGetLength(raw) >= 8 * 8 * 4 else { return nil }

        var grays: [UInt8] = []
        for index in 0..<(8 * 8) {
            let offset = index * 4
            grays.append(FollowSimilarity.grayscaleByte(pointer[offset], pointer[offset + 1], pointer[offset + 2]))
        }
        let average = grays.reduce(0) { $0 + Int($1) } / grays.count
        return String(grays.map { $0 > UInt8(average) ? "1" : "0" })
    }
}
