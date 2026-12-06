import Foundation

struct ZIPEntry {
    let path: String
    let data: Data
}

enum ZIPArchiveError: LocalizedError {
    case invalidArchive
    case unsupportedCompression
    case checksumMismatch(String)
    case unsafePath(String)
    case outOfRange

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "归档文件损坏或格式不正确"
        case .unsupportedCompression:
            return "归档使用了不支持的压缩方式"
        case .checksumMismatch(let path):
            return "归档校验失败：\(path)"
        case .unsafePath(let path):
            return "归档包含不安全路径：\(path)"
        case .outOfRange:
            return "归档内容超出可处理范围"
        }
    }
}

/// 最小 ZIP 读写实现，仅使用 store 模式，避免引入第三方依赖。
enum ZIPArchive {
    static func write(_ entries: [ZIPEntry], to url: URL) throws {
        var output = Data()
        var centralRecords: [CentralRecord] = []
        let stamp = dosDateTime(Date())

        for entry in entries {
            let name = Data(try normalizedPath(entry.path).utf8)
            guard name.count <= Int(UInt16.max), entry.data.count <= Int(UInt32.max) else {
                throw ZIPArchiveError.outOfRange
            }
            let checksum = crc32(entry.data)
            let localOffset = UInt32(output.count)

            var local = Data()
            local.append(le32(0x0403_4b50))
            local.append(le16(20))
            local.append(le16(0))
            local.append(le16(0))
            local.append(le16(stamp.time))
            local.append(le16(stamp.date))
            local.append(le32(checksum))
            local.append(le32(UInt32(entry.data.count)))
            local.append(le32(UInt32(entry.data.count)))
            local.append(le16(UInt16(name.count)))
            local.append(le16(0))
            local.append(name)
            local.append(entry.data)
            output.append(local)

            centralRecords.append(CentralRecord(
                name: name,
                checksum: checksum,
                size: UInt32(entry.data.count),
                localOffset: localOffset
            ))
        }

        let centralStart = UInt32(output.count)
        var central = Data()
        for record in centralRecords {
            central.append(le32(0x0201_4b50))
            central.append(le16(20))
            central.append(le16(20))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(stamp.time))
            central.append(le16(stamp.date))
            central.append(le32(record.checksum))
            central.append(le32(record.size))
            central.append(le32(record.size))
            central.append(le16(UInt16(record.name.count)))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le32(0))
            central.append(le32(record.localOffset))
            central.append(record.name)
        }
        output.append(central)

        let centralSize = UInt32(central.count)
        var end = Data()
        end.append(le32(0x0605_4b50))
        end.append(le16(0))
        end.append(le16(0))
        end.append(le16(UInt16(centralRecords.count)))
        end.append(le16(UInt16(centralRecords.count)))
        end.append(le32(centralSize))
        end.append(le32(centralStart))
        end.append(le16(0))
        output.append(end)

        try output.write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> [String: Data] {
        let data = try Data(contentsOf: url)
        guard let endOffset = findEndRecord(in: data) else {
            throw ZIPArchiveError.invalidArchive
        }
        guard endOffset + 22 <= data.count else { throw ZIPArchiveError.invalidArchive }

        let count = Int(le16(data, endOffset + 10))
        var offset = Int(le32(data, endOffset + 16))
        var result: [String: Data] = [:]

        for _ in 0..<count {
            guard offset + 46 <= data.count,
                  le32(data, offset) == 0x0201_4b50 else {
                throw ZIPArchiveError.invalidArchive
            }
            let method = le16(data, offset + 10)
            let checksum = le32(data, offset + 16)
            let compressedSize = Int(le32(data, offset + 20))
            let nameLength = Int(le16(data, offset + 28))
            let extraLength = Int(le16(data, offset + 30))
            let commentLength = Int(le16(data, offset + 32))
            let localOffset = Int(le32(data, offset + 42))
            let nameEnd = offset + 46 + nameLength
            guard nameEnd <= data.count else { throw ZIPArchiveError.invalidArchive }

            let name = String(decoding: data.subdata(in: (offset + 46)..<nameEnd), as: UTF8.self)
            let safeName = try normalizedPath(name)
            guard method == 0 else { throw ZIPArchiveError.unsupportedCompression }
            guard localOffset + 30 <= data.count,
                  le32(data, localOffset) == 0x0403_4b50 else {
                throw ZIPArchiveError.invalidArchive
            }

            let localNameLength = Int(le16(data, localOffset + 26))
            let localExtraLength = Int(le16(data, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLength + localExtraLength
            let dataEnd = dataStart + compressedSize
            guard dataEnd <= data.count else { throw ZIPArchiveError.invalidArchive }

            let fileData = data.subdata(in: dataStart..<dataEnd)
            guard crc32(fileData) == checksum else {
                throw ZIPArchiveError.checksumMismatch(safeName)
            }
            result[safeName] = fileData

            offset = nameEnd + extraLength + commentLength
        }
        return result
    }

    static func crc32(_ data: Data) -> UInt32 {
        var value: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((value ^ UInt32(byte)) & 0xFF)
            value = crcTable[index] ^ (value >> 8)
        }
        return value ^ 0xFFFF_FFFF
    }

    private struct CentralRecord {
        let name: Data
        let checksum: UInt32
        let size: UInt32
        let localOffset: UInt32
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    private static func findEndRecord(in data: Data) -> Int? {
        let lowerBound = max(0, data.count - 65_557)
        var offset = data.count - 22
        while offset >= lowerBound {
            if le32(data, offset) == 0x0605_4b50 { return offset }
            offset -= 1
        }
        return nil
    }

    private static func normalizedPath(_ raw: String) throws -> String {
        let replaced = raw.replacingOccurrences(of: "\\", with: "/")
        let components = replaced.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.contains("..") else { throw ZIPArchiveError.unsafePath(raw) }
        return components.joined(separator: "/")
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        let components = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        let year = UInt16(max(1980, min(2107, components.year ?? 1980)))
        let month = UInt16(components.month ?? 1)
        let day = UInt16(components.day ?? 1)
        let hour = UInt16(components.hour ?? 0)
        let minute = UInt16(components.minute ?? 0)
        let second = UInt16(components.second ?? 0)
        return (
            (hour << 11) | (minute << 5) | (second / 2),
            ((year - 1980) << 9) | (month << 5) | day
        )
    }

    private static func le16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func le32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func le16(_ value: UInt16) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 2)
    }

    private static func le32(_ value: UInt32) -> Data {
        var little = value.littleEndian
        return Data(bytes: &little, count: 4)
    }
}
