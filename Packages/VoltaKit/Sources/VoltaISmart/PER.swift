// Ported from volta-android (core/ismart/Uper.kt), itself a port of mg-ismart-india-client by John Lazarus (MIT):
// https://github.com/john-lazarus/mg-ismart-india-client. Thank you, John.

import Foundation

/// A frame or field that could not be encoded or decoded.
public struct TapFormatError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Bits needed for a constrained INTEGER(lb...ub) in unaligned PER.
func bitsFor(_ lb: Int, _ ub: Int) -> Int {
    precondition(ub >= lb)
    return 64 - UInt64(ub - lb).leadingZeroBitCount
}

/// Minimal ASN.1 PER-unaligned writer: just the constructs the MG India TAP schemas use.
public final class BitWriter {
    private var store: [Bool] = []

    public init() {}

    @discardableResult
    public func bit(_ b: Bool) -> BitWriter {
        store.append(b)
        return self
    }

    @discardableResult
    public func bits(_ value: UInt64, _ count: Int) throws -> BitWriter {
        if count < 64, (value >> UInt64(count)) != 0 {
            throw TapFormatError("value \(value) does not fit in \(count) bits")
        }
        var i = count - 1
        while i >= 0 {
            store.append(((value >> UInt64(i)) & 1) == 1)
            i -= 1
        }
        return self
    }

    @discardableResult
    public func int(_ value: Int, _ lb: Int, _ ub: Int) throws -> BitWriter {
        guard value >= lb, value <= ub else { throw TapFormatError("INTEGER \(value) outside \(lb)...\(ub)") }
        return try bits(UInt64(value - lb), bitsFor(lb, ub))
    }

    private func ascii(_ s: String) throws -> [UInt64] {
        try s.unicodeScalars.map { scalar in
            guard scalar.value < 128 else { throw TapFormatError("non-ASCII character in IA5String") }
            return UInt64(scalar.value)
        }
    }

    @discardableResult
    public func ia5Fixed(_ s: String, _ size: Int) throws -> BitWriter {
        let chars = try ascii(s)
        guard chars.count == size else { throw TapFormatError("IA5String must be \(size) chars, was \(chars.count)") }
        for c in chars { try bits(c, 7) }
        return self
    }

    @discardableResult
    public func ia5(_ s: String, _ minLen: Int, _ maxLen: Int) throws -> BitWriter {
        let chars = try ascii(s)
        try int(chars.count, minLen, maxLen)
        for c in chars { try bits(c, 7) }
        return self
    }

    @discardableResult
    public func numericFixed(_ s: String, _ size: Int) throws -> BitWriter {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count == size else { throw TapFormatError("NumericString must be \(size) chars") }
        for c in scalars {
            if c == " " {
                try bits(0, 4)
            } else if c.value >= 48, c.value <= 57 {
                try bits(UInt64(c.value - 48 + 1), 4)
            } else {
                throw TapFormatError("invalid NumericString character")
            }
        }
        return self
    }

    @discardableResult
    public func octetsFixed(_ b: [UInt8]) throws -> BitWriter {
        for byte in b { try bits(UInt64(byte), 8) }
        return self
    }

    @discardableResult
    public func octets(_ b: [UInt8], _ minLen: Int, _ maxLen: Int) throws -> BitWriter {
        try int(b.count, minLen, maxLen)
        return try octetsFixed(b)
    }

    public func toBytes() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: (store.count + 7) / 8)
        for (i, b) in store.enumerated() where b {
            out[i / 8] |= UInt8(0x80 >> (i % 8))
        }
        return out
    }
}

/// Minimal ASN.1 PER-unaligned reader.
public final class BitReader {
    private let data: [UInt8]
    private var pos: Int

    public init(_ data: [UInt8], pos: Int = 0) {
        self.data = data
        self.pos = pos
    }

    public func bit() throws -> Bool {
        guard pos < data.count * 8 else { throw TapFormatError("truncated PER data") }
        let b = (data[pos / 8] >> UInt8(7 - pos % 8)) & 1
        pos += 1
        return b == 1
    }

    public func bits(_ count: Int) throws -> UInt64 {
        var v: UInt64 = 0
        for _ in 0..<count {
            let b = try bit()
            v = (v << 1) | (b ? 1 : 0)
        }
        return v
    }

    public func int(_ lb: Int, _ ub: Int) throws -> Int {
        let raw = try bits(bitsFor(lb, ub))
        return lb + Int(raw)
    }

    public func ia5Fixed(_ size: Int) throws -> String {
        var s = String.UnicodeScalarView()
        for _ in 0..<size {
            let v = try bits(7)
            s.append(Unicode.Scalar(UInt8(v)))
        }
        return String(s)
    }

    public func ia5(_ minLen: Int, _ maxLen: Int) throws -> String {
        let n = try int(minLen, maxLen)
        return try ia5Fixed(n)
    }

    public func numericFixed(_ size: Int) throws -> String {
        var s = ""
        for _ in 0..<size {
            let v = try bits(4)
            s.append(v == 0 ? " " : Character(Unicode.Scalar(UInt8(48 + Int(v) - 1))))
        }
        return s
    }

    public func octetsFixed(_ size: Int) throws -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(size)
        for _ in 0..<size {
            let v = try bits(8)
            out.append(UInt8(v))
        }
        return out
    }

    public func octets(_ minLen: Int, _ maxLen: Int) throws -> [UInt8] {
        let n = try int(minLen, maxLen)
        return try octetsFixed(n)
    }
}

/// Raw MSB-first bit helpers used by the fixed-layout login frame.
enum FixedBits {
    static func set(_ buf: inout [UInt8], _ offset: Int, _ count: Int, _ value: UInt64) {
        for i in 0..<count {
            let abs = offset + i
            let mask = UInt8(0x80 >> (abs % 8))
            if ((value >> UInt64(count - 1 - i)) & 1) == 1 {
                buf[abs / 8] |= mask
            } else {
                buf[abs / 8] &= ~mask
            }
        }
    }

    static func read(_ buf: [UInt8], _ offset: Int, _ count: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<count {
            let abs = offset + i
            v = (v << 1) | UInt64((buf[abs / 8] >> UInt8(7 - abs % 8)) & 1)
        }
        return v
    }

    static func set7bit(_ buf: inout [UInt8], _ offset: Int, _ s: String) {
        for (i, c) in s.unicodeScalars.enumerated() {
            set(&buf, offset + i * 7, 7, UInt64(c.value))
        }
    }

    static func read7bit(_ buf: [UInt8], _ offset: Int, _ count: Int) -> String {
        var s = String.UnicodeScalarView()
        for i in 0..<count {
            s.append(Unicode.Scalar(UInt8(read(buf, offset + i * 7, 7))))
        }
        return String(s)
    }
}

enum Hex {
    static func bytes(_ s: String) throws -> [UInt8] {
        let chars = Array(s.utf8)
        guard chars.count % 2 == 0 else { throw TapFormatError("odd-length hex") }
        var out = [UInt8]()
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { throw TapFormatError("invalid hex") }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }

    private static func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }

    static func upper(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }
    static func lower<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
