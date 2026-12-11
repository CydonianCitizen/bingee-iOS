import Foundation

/// Exact TMDB portable artwork URL allowlist from BACKUP-002 / V3.md.
///
/// Policy:
/// - URL > 2,048 UTF-16 code units fails semantic validation (`.urlTooLong`).
/// - URL <= 2,048 UTF-16 code units is retained ONLY when it exactly matches:
///   `https://image.tmdb.org/t/p/<size>/<file>`
///   where `<size>` is `w300`, `w342`, `w500`, or `w780`, `<file>` consists solely of
///   ASCII `[A-Za-z0-9._-]+` followed by `.` and case-insensitive `jpg`, `jpeg`, `png`, or `webp`.
/// - Unsupported in-limit URLs normalize to `nil` without failing the backup.
enum TMDBArtworkPolicy {
    enum Evaluation: Equatable, Sendable {
        case absent
        case retained(ExactText)
        case strippedUnsupported
        case oversized
    }

    private static let exactPrefix = Array("https://image.tmdb.org/t/p/".utf8)
    private static let approvedSizes: [[UInt8]] = [
        Array("w300/".utf8),
        Array("w342/".utf8),
        Array("w500/".utf8),
        Array("w780/".utf8)
    ]

    static func evaluate(_ candidate: ExactText?) -> Evaluation {
        guard let candidate else { return .absent }
        guard candidate.utf16Count <= BackupLimits.maxURLUTF16Units else {
            return .oversized
        }
        return isApprovedTMDBArtworkURL(candidate.string) ? .retained(candidate) : .strippedUnsupported
    }

    static func isApprovedTMDBArtworkURL(_ urlString: String) -> Bool {
        let bytes = Array(urlString.utf8)
        let prefixCount = exactPrefix.count
        guard bytes.count > prefixCount else { return false }

        // 1. Exact lowercase scheme + host + /t/p/ prefix.
        for i in 0..<prefixCount {
            if bytes[i] != exactPrefix[i] { return false }
        }

        // 2. Exact approved size segment followed by '/'.
        var fileStart: Int?
        for size in approvedSizes {
            let end = prefixCount + size.count
            guard bytes.count > end else { continue }
            var matched = true
            for j in 0..<size.count {
                if bytes[prefixCount + j] != size[j] {
                    matched = false
                    break
                }
            }
            if matched {
                fileStart = end
                break
            }
        }
        guard let start = fileStart else { return false }

        // 3. Filename: [A-Za-z0-9._-]+\.(jpg|jpeg|png|webp) (case-insensitive extension, no query/fragment/slashes).
        var lastDot: Int?
        for i in start..<bytes.count {
            let b = bytes[i]
            if b == 0x2E { // '.'
                lastDot = i
            } else if !isAllowedFilenameByte(b) {
                return false
            }
        }
        guard let dot = lastDot, dot > start else { return false }

        // Check ASCII case-insensitive extension after the final '.'.
        let extStart = dot + 1
        let extLen = bytes.count - extStart
        switch extLen {
        case 3:
            return matchesLowercaseASCII(bytes, from: extStart, expected: (0x6A, 0x70, 0x67)) // jpg
                || matchesLowercaseASCII(bytes, from: extStart, expected: (0x70, 0x6E, 0x67)) // png
        case 4:
            return matchesLowercaseASCII(bytes, from: extStart, expected: (0x6A, 0x70, 0x65, 0x67)) // jpeg
                || matchesLowercaseASCII(bytes, from: extStart, expected: (0x77, 0x65, 0x62, 0x70)) // webp
        default:
            return false
        }
    }

    @inline(__always)
    private static func isAllowedFilenameByte(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x61 && b <= 0x7A) // a-z
            || (b >= 0x30 && b <= 0x39) // 0-9
            || b == 0x5F // '_'
            || b == 0x2D // '-'
    }

    @inline(__always)
    private static func asciiLower(_ b: UInt8) -> UInt8 {
        (b >= 0x41 && b <= 0x5A) ? (b + 32) : b
    }

    @inline(__always)
    private static func matchesLowercaseASCII(
        _ bytes: [UInt8],
        from start: Int,
        expected: (UInt8, UInt8, UInt8)
    ) -> Bool {
        asciiLower(bytes[start]) == expected.0
            && asciiLower(bytes[start + 1]) == expected.1
            && asciiLower(bytes[start + 2]) == expected.2
    }

    @inline(__always)
    private static func matchesLowercaseASCII(
        _ bytes: [UInt8],
        from start: Int,
        expected: (UInt8, UInt8, UInt8, UInt8)
    ) -> Bool {
        asciiLower(bytes[start]) == expected.0
            && asciiLower(bytes[start + 1]) == expected.1
            && asciiLower(bytes[start + 2]) == expected.2
            && asciiLower(bytes[start + 3]) == expected.3
    }
}
