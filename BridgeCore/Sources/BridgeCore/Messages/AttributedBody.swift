import Foundation

/// The plain words inside `attributedBody`, an NSAttributedString in Apple's
/// old typedstream format. Swift has no reader for it, so this takes the one
/// part we need: after the class name "NSString" come five control bytes, a
/// length, then the text in UTF-8.
enum AttributedBody {
    static func text(from data: Data) -> String? {
        let bytes = [UInt8](data)
        guard let name = data.range(of: Data("NSString".utf8)) else { return nil }
        var i = data.distance(from: data.startIndex, to: name.upperBound) + 5
        guard i < bytes.count else { return nil }

        // Under 0x80 the byte is the length. 0x81 and 0x82 say a 2 or 4 byte
        // length follows, lowest byte first.
        let width: Int
        switch bytes[i] {
        case 0x81: width = 2
        case 0x82: width = 4
        case 0x80, 0x83...: return nil
        default: width = 0
        }
        var length = Int(bytes[i])
        i += 1
        if width > 0 {
            guard i + width <= bytes.count else { return nil }
            length = (0..<width).reduce(0) { $0 | Int(bytes[i + $1]) << (8 * $1) }
            i += width
        }
        guard length > 0, length <= bytes.count - i else { return nil }

        let text = String(decoding: bytes[i..<(i + length)], as: UTF8.self)
            .replacingOccurrences(of: "\0", with: "")
        return text.isEmpty ? nil : text
    }
}
