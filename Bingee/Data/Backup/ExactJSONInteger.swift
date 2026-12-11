import Foundation

/// Exact signed integer conversion from strict RFC 8259 JSON numeric tokens without `Double` or `Float`,
/// matching Android's exact `BigDecimal` integral conversion in O(tokenLength) time and O(1) space.
enum ExactJSONInteger {
    enum ConversionError: Error, Equatable, Sendable {
        case invalidSyntax
        case nonIntegral
        case overflow
        case excessiveExponent
    }

    struct Result<Value: SignedInteger & Sendable>: Equatable, Sendable {
        let value: Value
        let isCanonicalIntegerSpelling: Bool
    }

    static func parseInt64(_ text: String) -> Swift.Result<Result<Int64>, ConversionError> {
        Array(text.utf8).withUnsafeBufferPointer { buffer in
            parseInt64(buffer)
        }
    }

    static func parseInt32(_ text: String) -> Swift.Result<Result<Int32>, ConversionError> {
        Array(text.utf8).withUnsafeBufferPointer { buffer in
            parseInt32(buffer)
        }
    }

    static func parseInt32(_ bytes: UnsafeBufferPointer<UInt8>) -> Swift.Result<Result<Int32>, ConversionError> {
        switch parseInt64(bytes) {
        case .success(let parsed):
            guard let int32 = Int32(exactly: parsed.value) else {
                return .failure(.overflow)
            }
            return .success(Result(value: int32, isCanonicalIntegerSpelling: parsed.isCanonicalIntegerSpelling))
        case .failure(let error):
            return .failure(error)
        }
    }

    static func parseInt64(_ bytes: UnsafeBufferPointer<UInt8>) -> Swift.Result<Result<Int64>, ConversionError> {
        let count = bytes.count
        guard count > 0, let base = bytes.baseAddress else {
            return .failure(.invalidSyntax)
        }

        var index = 0
        let negative: Bool
        if base[index] == 0x2D { // '-'
            negative = true
            index += 1
        } else {
            negative = false
        }
        guard index < count else { return .failure(.invalidSyntax) }

        // Integer part: "0" or [1-9][0-9]*
        let intStart = index
        if base[index] == 0x30 { // '0'
            index += 1
            if index < count && base[index] >= 0x30 && base[index] <= 0x39 {
                return .failure(.invalidSyntax)
            }
        } else if base[index] >= 0x31 && base[index] <= 0x39 {
            index += 1
            while index < count && base[index] >= 0x30 && base[index] <= 0x39 {
                index += 1
            }
        } else {
            return .failure(.invalidSyntax)
        }
        let intEnd = index

        // Optional fraction part: "." [0-9]+
        var fracStart = intEnd
        var fracEnd = intEnd
        var hasFraction = false
        if index < count && base[index] == 0x2E { // '.'
            hasFraction = true
            index += 1
            fracStart = index
            while index < count && base[index] >= 0x30 && base[index] <= 0x39 {
                index += 1
            }
            fracEnd = index
            guard fracEnd > fracStart else { return .failure(.invalidSyntax) }
        }

        // Optional exponent part: ("e" | "E") ["+" | "-"] [0-9]+
        var hasExponent = false
        var exponent: Int64 = 0
        if index < count && (base[index] == 0x65 || base[index] == 0x45) { // 'e' | 'E'
            hasExponent = true
            index += 1
            guard index < count else { return .failure(.invalidSyntax) }
            var expNegative = false
            if base[index] == 0x2D { // '-'
                expNegative = true
                index += 1
            } else if base[index] == 0x2B { // '+'
                index += 1
            }
            let expDigitsStart = index
            while index < count && base[index] == 0x30 {
                index += 1
            }
            var expMagnitude: UInt64 = 0
            let maxAllowedExpMagnitude: UInt64 = expNegative
                ? UInt64(Int64(Int32.max)) + 1 // 2_147_483_648 (Int32.min magnitude)
                : UInt64(Int32.max)             // 2_147_483_647
            var expOverflowed = false
            while index < count && base[index] >= 0x30 && base[index] <= 0x39 {
                let digit = UInt64(base[index] - 0x30)
                if !expOverflowed {
                    let (scaled, ov1) = expMagnitude.multipliedReportingOverflow(by: 10)
                    let (added, ov2) = scaled.addingReportingOverflow(digit)
                    if ov1 || ov2 || added > maxAllowedExpMagnitude {
                        expOverflowed = true
                    } else {
                        expMagnitude = added
                    }
                }
                index += 1
            }
            guard index > expDigitsStart else { return .failure(.invalidSyntax) }
            guard index == count else { return .failure(.invalidSyntax) }
            if expOverflowed {
                return .failure(.excessiveExponent)
            }
            if expNegative {
                exponent = expMagnitude == UInt64(Int64(Int32.max)) + 1
                    ? Int64(Int32.min)
                    : -Int64(expMagnitude)
            } else {
                exponent = Int64(expMagnitude)
            }
        }

        guard index == count else { return .failure(.invalidSyntax) }

        let intDigitCount = intEnd - intStart
        let fracDigitCount = fracEnd - fracStart
        let totalDigits = intDigitCount + fracDigitCount

        @inline(__always)
        func digitAt(_ logicalPos: Int) -> UInt8 {
            if logicalPos < intDigitCount {
                return base[intStart + logicalPos] - 0x30
            } else {
                return base[fracStart + (logicalPos - intDigitCount)] - 0x30
            }
        }

        var firstNonZero: Int?
        var lastNonZero: Int?
        for pos in 0..<totalDigits {
            if digitAt(pos) != 0 {
                if firstNonZero == nil {
                    firstNonZero = pos
                }
                lastNonZero = pos
            }
        }

        // Mathematical zero (e.g. 0, -0, 0.0, 0e100, -0.0e-50).
        guard let first = firstNonZero, let last = lastNonZero else {
            let canonical = !negative && !hasFraction && !hasExponent
            return .success(Result(value: 0, isCanonicalIntegerSpelling: canonical))
        }

        let significantCount = last - first + 1
        // Place weight of `last`: digit at `intDigitCount - 1` has place weight 10^0 before exponent.
        let (netExponent, expAddOverflow) = Int64(intDigitCount - 1 - last).addingReportingOverflow(exponent)
        guard !expAddOverflow else {
            return .failure(exponent >= 0 ? .overflow : .nonIntegral)
        }

        if netExponent < 0 {
            return .failure(.nonIntegral)
        }

        // Any signed Int64 has at most 19 decimal digits.
        let (totalIntegerDigits, digitCountOverflow) = Int64(significantCount).addingReportingOverflow(netExponent)
        if digitCountOverflow || totalIntegerDigits > 19 {
            return .failure(.overflow)
        }

        // Accumulate unsigned magnitude using checked integer arithmetic (at most 19 digits total).
        var magnitude: UInt64 = 0
        for pos in first...last {
            let (scaled, ov1) = magnitude.multipliedReportingOverflow(by: 10)
            let (added, ov2) = scaled.addingReportingOverflow(UInt64(digitAt(pos)))
            if ov1 || ov2 {
                return .failure(.overflow)
            }
            magnitude = added
        }
        if netExponent > 0 {
            for _ in 0..<Int(netExponent) {
                let (scaled, ov) = magnitude.multipliedReportingOverflow(by: 10)
                if ov {
                    return .failure(.overflow)
                }
                magnitude = scaled
            }
        }

        let int64Value: Int64
        if negative {
            let minMagnitude = UInt64(Int64.max) + 1 // 9_223_372_036_854_775_808
            if magnitude == minMagnitude {
                int64Value = Int64.min
            } else if magnitude < minMagnitude {
                int64Value = -Int64(magnitude)
            } else {
                return .failure(.overflow)
            }
        } else {
            if magnitude <= UInt64(Int64.max) {
                int64Value = Int64(magnitude)
            } else {
                return .failure(.overflow)
            }
        }

        let canonical = !hasFraction && !hasExponent
        return .success(Result(value: int64Value, isCanonicalIntegerSpelling: canonical))
    }
}
