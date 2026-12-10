/// Scalar-exact text for portable values and identifiers. Valid UTF-8 uniquely encodes each scalar sequence.
public struct ExactText: Hashable, Comparable, Sendable {
    public let string: String

    public init(_ string: String) {
        self.string = string
    }

    public var utf16Count: Int { string.utf16.count }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.string.utf8.elementsEqual(rhs.string.utf8)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.string.utf8.lexicographicallyPrecedes(rhs.string.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(string.utf8.count)
        for byte in string.utf8 { hasher.combine(byte) }
    }

    var isPortableLabel: Bool {
        guard utf16Count <= 8192 else { return false }
        return string.unicodeScalars.contains { scalar in
            // Kotlin/JVM blank checks include Character.isWhitespace and Character.isSpaceChar.
            switch scalar.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator: return false
            default: return !(9...13).contains(scalar.value) && !(28...31).contains(scalar.value)
            }
        }
    }
}
