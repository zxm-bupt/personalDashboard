import Foundation

/// 同步用的 JSON 值。字符串按 UTF-16 码元保存：JavaScript 的字符串允许孤立代理项（如 "\ud800"），
/// Swift 的 String 存不下，而冲突决胜要比较规范 JSON 的 UTF-16 序列——必须和 protocol.ts 逐字节一致。
public indirect enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(JSString)
    case array([JSONValue])
    case object(JSONObject)

    public static func str(_ value: String) -> JSONValue { .string(JSString(value)) }
    public static func optionalString(_ value: String?) -> JSONValue { value.map { .str($0) } ?? .null }

    public var stringValue: String? { if case .string(let s) = self { return s.string } else { return nil } }
    public var objectValue: JSONObject? { if case .object(let o) = self { return o } else { return nil } }
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a } else { return nil } }
    public var isNull: Bool { if case .null = self { return true } else { return false } }
}

/// UTF-16 码元组成的字符串（可能含孤立代理项）。
public struct JSString: Hashable, Sendable, Comparable {
    public var units: [UInt16]
    public init(_ string: String) { units = Array(string.utf16) }
    public init(units: [UInt16]) { self.units = units }
    /// 转成 Swift String；孤立代理项替换为 U+FFFD。
    public var string: String { String(decoding: units, as: UTF16.self) }
    /// 按 UTF-16 码元比较，等同于 JavaScript 的字符串比较 / Array.prototype.sort 默认顺序。
    public static func < (a: JSString, b: JSString) -> Bool { a.units.lexicographicallyPrecedes(b.units) }
}

/// 保持插入顺序的 JSON 对象。
public struct JSONObject: Equatable, Sendable {
    public private(set) var entries: [(key: JSString, value: JSONValue)] = []

    public init() {}
    public init(_ pairs: [(String, JSONValue)]) {
        for (key, value) in pairs { self[key] = value }
    }

    public subscript(key: String) -> JSONValue? {
        get { self[JSString(key)] }
        set { self[JSString(key)] = newValue }
    }

    public subscript(key: JSString) -> JSONValue? {
        get { entries.first { $0.key == key }?.value }
        set {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                if let newValue { entries[index].value = newValue } else { entries.remove(at: index) }
            } else if let newValue {
                entries.append((key, newValue))
            }
        }
    }

    public var keys: [JSString] { entries.map(\.key) }

    public static func == (a: JSONObject, b: JSONObject) -> Bool {
        a.entries.count == b.entries.count && zip(a.entries, b.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

public struct JSONParseError: Error, Equatable {}

// MARK: - 解析

public enum JSON {
    public static func parse(_ text: String) throws -> JSONValue {
        var parser = Parser(units: Array(text.utf16))
        parser.skipWhitespace()
        let value = try parser.parseValue()
        parser.skipWhitespace()
        guard parser.index == parser.units.count else { throw JSONParseError() }
        return value
    }

    public static func parse(_ data: Data) throws -> JSONValue {
        guard let text = String(data: data, encoding: .utf8) else { throw JSONParseError() }
        return try parse(text)
    }

    /// 普通 JSON 文本（键按插入顺序）。数字和字符串的写法和规范 JSON 相同。
    public static func serialize(_ value: JSONValue) -> String {
        var out: [UInt16] = []
        write(value, into: &out, sortKeys: false)
        return String(decoding: out, as: UTF16.self)
    }

    /// 规范 JSON：键按 UTF-16 码元排序，输出和 protocol.ts 的 canonicalJson 逐字节相同。
    public static func canonical(_ value: JSONValue) -> [UInt16] {
        var out: [UInt16] = []
        write(value, into: &out, sortKeys: true)
        return out
    }

    public static func canonicalString(_ value: JSONValue) -> String {
        String(decoding: canonical(value), as: UTF16.self)
    }

    private static func write(_ value: JSONValue, into out: inout [UInt16], sortKeys: Bool) {
        switch value {
        case .null: out.append(contentsOf: "null".utf16)
        case .bool(let b): out.append(contentsOf: (b ? "true" : "false").utf16)
        case .number(let n): out.append(contentsOf: jsNumber(n).utf16)
        case .string(let s): writeString(s.units, into: &out)
        case .array(let items):
            out.append(0x5B)
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(0x2C) }
                write(item, into: &out, sortKeys: sortKeys)
            }
            out.append(0x5D)
        case .object(let object):
            out.append(0x7B)
            let entries = sortKeys ? object.entries.sorted { $0.key < $1.key } : object.entries
            for (i, entry) in entries.enumerated() {
                if i > 0 { out.append(0x2C) }
                writeString(entry.key.units, into: &out)
                out.append(0x3A)
                write(entry.value, into: &out, sortKeys: sortKeys)
            }
            out.append(0x7D)
        }
    }

    /// JavaScript JSON.stringify 的字符串转义：只转义引号、反斜杠、控制字符和孤立代理项。
    private static func writeString(_ units: [UInt16], into out: inout [UInt16]) {
        out.append(0x22)
        var i = 0
        while i < units.count {
            let c = units[i]
            switch c {
            case 0x22: out.append(contentsOf: "\\\"".utf16)
            case 0x5C: out.append(contentsOf: "\\\\".utf16)
            case 0x08: out.append(contentsOf: "\\b".utf16)
            case 0x0C: out.append(contentsOf: "\\f".utf16)
            case 0x0A: out.append(contentsOf: "\\n".utf16)
            case 0x0D: out.append(contentsOf: "\\r".utf16)
            case 0x09: out.append(contentsOf: "\\t".utf16)
            default:
                if c < 0x20 {
                    out.append(contentsOf: unicodeEscape(c).utf16)
                } else if (0xD800...0xDBFF).contains(c), i + 1 < units.count, (0xDC00...0xDFFF).contains(units[i + 1]) {
                    out.append(c)
                    out.append(units[i + 1])
                    i += 1
                } else if (0xD800...0xDFFF).contains(c) {
                    out.append(contentsOf: unicodeEscape(c).utf16)
                } else {
                    out.append(c)
                }
            }
            i += 1
        }
        out.append(0x22)
    }

    private static func unicodeEscape(_ c: UInt16) -> String {
        let hex = String(c, radix: 16)
        return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
    }

    /// JavaScript Number.prototype.toString（ECMA-262 Number::toString）。
    /// Swift 的 Double.description 给出能往返的最短十进制数字，这里只按 JS 的规则重新排版。
    public static func jsNumber(_ value: Double) -> String {
        if value.isNaN || value.isInfinite { return "null" }
        if value == 0 { return "0" }
        if value < 0 { return "-" + jsNumber(-value) }

        let text = value.description.lowercased()
        let parts = text.split(separator: "e", maxSplits: 1)
        let mantissa = String(parts[0])
        let exponent = parts.count > 1 ? Int(parts[1])! : 0
        let point = mantissa.firstIndex(of: ".")
        let raw = mantissa.replacingOccurrences(of: ".", with: "")
        var n = (point.map { mantissa.distance(from: mantissa.startIndex, to: $0) } ?? mantissa.count) + exponent
        let trimmedLeading = raw.drop { $0 == "0" }
        n -= raw.count - trimmedLeading.count
        var digits = String(trimmedLeading)
        while digits.hasSuffix("0") { digits.removeLast() }
        if digits.isEmpty { return "0" }
        let k = digits.count

        if k <= n && n <= 21 { return digits + String(repeating: "0", count: n - k) }
        if 0 < n && n <= 21 {
            let index = digits.index(digits.startIndex, offsetBy: n)
            return digits[..<index] + "." + digits[index...]
        }
        if -6 < n && n <= 0 { return "0." + String(repeating: "0", count: -n) + digits }

        let e = n - 1
        let head = k == 1 ? digits : String(digits.prefix(1)) + "." + digits.dropFirst()
        return "\(head)e\(e < 0 ? "-" : "+")\(abs(e))"
    }

    private struct Parser {
        let units: [UInt16]
        var index = 0

        mutating func skipWhitespace() {
            while index < units.count, [0x20, 0x09, 0x0A, 0x0D].contains(units[index]) { index += 1 }
        }

        mutating func parseValue() throws -> JSONValue {
            guard index < units.count else { throw JSONParseError() }
            switch units[index] {
            case 0x7B: return try parseObject()
            case 0x5B: return try parseArray()
            case 0x22: return .string(JSString(units: try parseString()))
            case 0x74: try expect("true"); return .bool(true)
            case 0x66: try expect("false"); return .bool(false)
            case 0x6E: try expect("null"); return .null
            default: return try parseNumber()
            }
        }

        mutating func expect(_ literal: String) throws {
            for unit in literal.utf16 {
                guard index < units.count, units[index] == unit else { throw JSONParseError() }
                index += 1
            }
        }

        mutating func parseObject() throws -> JSONValue {
            index += 1
            var object = JSONObject()
            skipWhitespace()
            if index < units.count, units[index] == 0x7D { index += 1; return .object(object) }
            while true {
                skipWhitespace()
                guard index < units.count, units[index] == 0x22 else { throw JSONParseError() }
                let key = JSString(units: try parseString())
                skipWhitespace()
                try expect(":")
                skipWhitespace()
                object[key] = try parseValue()
                skipWhitespace()
                guard index < units.count else { throw JSONParseError() }
                if units[index] == 0x2C { index += 1; continue }
                if units[index] == 0x7D { index += 1; return .object(object) }
                throw JSONParseError()
            }
        }

        mutating func parseArray() throws -> JSONValue {
            index += 1
            var items: [JSONValue] = []
            skipWhitespace()
            if index < units.count, units[index] == 0x5D { index += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try parseValue())
                skipWhitespace()
                guard index < units.count else { throw JSONParseError() }
                if units[index] == 0x2C { index += 1; continue }
                if units[index] == 0x5D { index += 1; return .array(items) }
                throw JSONParseError()
            }
        }

        mutating func parseString() throws -> [UInt16] {
            index += 1
            var out: [UInt16] = []
            while index < units.count {
                let c = units[index]
                index += 1
                if c == 0x22 { return out }
                if c < 0x20 { throw JSONParseError() }
                if c != 0x5C { out.append(c); continue }
                guard index < units.count else { throw JSONParseError() }
                let escape = units[index]
                index += 1
                switch escape {
                case 0x22, 0x5C, 0x2F: out.append(escape)
                case 0x62: out.append(0x08)
                case 0x66: out.append(0x0C)
                case 0x6E: out.append(0x0A)
                case 0x72: out.append(0x0D)
                case 0x74: out.append(0x09)
                case 0x75:
                    guard index + 4 <= units.count,
                          let code = UInt16(String(decoding: units[index..<index + 4], as: UTF16.self), radix: 16)
                    else { throw JSONParseError() }
                    out.append(code)
                    index += 4
                default: throw JSONParseError()
                }
            }
            throw JSONParseError()
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = index
            while index < units.count, let scalar = Unicode.Scalar(units[index]),
                  "+-0123456789.eE".unicodeScalars.contains(scalar) {
                index += 1
            }
            guard index > start, let value = Double(String(decoding: units[start..<index], as: UTF16.self)) else {
                throw JSONParseError()
            }
            return .number(value)
        }
    }
}
