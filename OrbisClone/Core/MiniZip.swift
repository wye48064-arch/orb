import Foundation
import Compression

/// 极简 ZIP 读取器（仅支持 stored / deflate，用于本地 EPUB 解析）
enum MiniZip {
    static func unzip(_ data: Data) -> [String: Data] {
        let bytes = [UInt8](data)
        let n = bytes.count
        if n < 22 { return [:] }

        // 查找 End of Central Directory
        var eocd = -1
        let minPos = max(0, n - 22 - 65535)
        var i = n - 22
        while i >= minPos {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        if eocd < 0 { return [:] }

        let total = Int(readU16(bytes, eocd + 10))
        let cdOffset = Int(readU32(bytes, eocd + 16))
        if cdOffset <= 0 || cdOffset >= n { return [:] }

        var result: [String: Data] = [:]
        var p = cdOffset
        var count = 0
        while count < total && p + 46 <= n {
            count += 1
            if !(bytes[p] == 0x50 && bytes[p + 1] == 0x4b && bytes[p + 2] == 0x01 && bytes[p + 3] == 0x02) { break }
            let method = Int(readU16(bytes, p + 10))
            let compSize = Int(readU32(bytes, p + 20))
            let uncompSize = Int(readU32(bytes, p + 24))
            let nameLen = Int(readU16(bytes, p + 28))
            let extraLen = Int(readU16(bytes, p + 30))
            let commentLen = Int(readU16(bytes, p + 32))
            let localOffset = Int(readU32(bytes, p + 42))
            if p + 46 + nameLen > n { break }
            let nameData = Data(bytes[(p + 46)..<(p + 46 + nameLen)])
            var name = (String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? "")
                .replacingOccurrences(of: "\\", with: "/")
            while name.hasPrefix("./") { name.removeFirst(2) }
            if name.hasPrefix("/") { name.removeFirst() }
            p += 46 + nameLen + extraLen + commentLen

            if name.hasSuffix("/") || name.isEmpty { continue }
            if method != 0 && method != 8 { continue }
            if localOffset + 30 > n { continue }
            if !(bytes[localOffset] == 0x50 && bytes[localOffset + 1] == 0x4b && bytes[localOffset + 2] == 0x03 && bytes[localOffset + 3] == 0x04) { continue }
            let lNameLen = Int(readU16(bytes, localOffset + 26))
            let lExtraLen = Int(readU16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            if dataStart < 0 || dataStart + compSize > n { continue }
            if method == 0 {
                result[name] = Data(bytes[dataStart..<(dataStart + compSize)])
            } else if let out = inflateRaw(bytes, start: dataStart, count: compSize, expectedSize: uncompSize) {
                result[name] = Data(out)
            }
        }
        return result
    }

    private static func readU16(_ b: [UInt8], _ off: Int) -> UInt16 {
        if off < 0 || off + 2 > b.count { return 0 }
        return UInt16(b[off]) | (UInt16(b[off + 1]) << 8)
    }

    private static func readU32(_ b: [UInt8], _ off: Int) -> UInt32 {
        if off < 0 || off + 4 > b.count { return 0 }
        return UInt32(b[off])
            | (UInt32(b[off + 1]) << 8)
            | (UInt32(b[off + 2]) << 16)
            | (UInt32(b[off + 3]) << 24)
    }

    private static func inflateRaw(_ bytes: [UInt8], start: Int, count: Int, expectedSize: Int) -> [UInt8]? {
        if count <= 0 || expectedSize <= 0 { return nil }
        var out = [UInt8](repeating: 0, count: expectedSize)
        let comp = Array(bytes[start..<(start + count)])
        let decoded: Int = out.withUnsafeMutableBufferPointer { dst in
            comp.withUnsafeBufferPointer { src in
                guard let dstBase = dst.baseAddress, let srcBase = src.baseAddress else { return 0 }
                return compression_decode_buffer(dstBase, expectedSize, srcBase, comp.count, nil, COMPRESSION_ZLIB)
            }
        }
        if decoded <= 0 { return nil }
        if decoded < expectedSize { out.removeLast(expectedSize - decoded) }
        return out
    }
}