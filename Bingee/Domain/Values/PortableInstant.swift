/// An exact instant in Java Instant's range, using floor seconds and a nonnegative remainder.
public struct PortableInstant: Hashable, Comparable, Sendable {
    private static let nanosPerSecond: Int64 = 1_000_000_000
    public static let min = PortableInstant(validatedSeconds: -31_557_014_167_219_200, nanoseconds: 0)
    public static let max = PortableInstant(validatedSeconds: 31_556_889_864_403_199, nanoseconds: 999_999_999)

    public let epochSeconds: Int64
    public let nanoseconds: Int32

    public init?(epochSeconds: Int64, nanoseconds: Int32) {
        guard (Self.min.epochSeconds...Self.max.epochSeconds).contains(epochSeconds),
              (0...Self.max.nanoseconds).contains(nanoseconds)
        else { return nil }
        self.init(validatedSeconds: epochSeconds, nanoseconds: nanoseconds)
    }

    fileprivate init(validatedSeconds: Int64, nanoseconds: Int32) {
        self.epochSeconds = validatedSeconds
        self.nanoseconds = nanoseconds
    }

    public init?(iso8601: String) {
        var parser = ISODateTimeParser(iso8601)
        guard let date = parser.readDate(), parser.consume("T") || parser.consume("t"),
              let hour = parser.readTwoDigits(), parser.consume(":"),
              let minute = parser.readTwoDigits(), parser.consume(":"),
              var second = parser.readTwoDigits()
        else { return nil }

        var nanos: Int64 = 0
        if parser.consume(".") {
            let fraction = parser.readDigits(upTo: 9)
            nanos = fraction.value
            for _ in fraction.count..<9 { nanos *= 10 }
        }
        guard let offset = parser.readOffset(), parser.isAtEnd else { return nil }

        if hour == 23 && minute == 59 && second == 60 { second = 59 }
        let endOfDay = hour == 24 && minute == 0 && second == 0 && nanos == 0
        guard (hour < 24 || endOfDay) && minute < 60 && second < 60 else { return nil }
        let seconds = date.epochDay * GregorianDate.secondsPerDay + hour * 3600 + minute * 60 + second - offset
        self.init(epochSeconds: seconds, nanoseconds: Int32(nanos))
    }

    public var iso8601: String {
        let day = GregorianDate.floorDivide(epochSeconds, by: GregorianDate.secondsPerDay)
        let secondOfDay = epochSeconds - day * GregorianDate.secondsPerDay
        let hour = GregorianDate.padded(secondOfDay / 3600, to: 2)
        let minute = GregorianDate.padded(secondOfDay / 60 % 60, to: 2)
        let second = GregorianDate.padded(secondOfDay % 60, to: 2)
        let time = GregorianDate(epochDay: day).iso8601 + "T" + hour + ":" + minute + ":" + second
        guard nanoseconds != 0 else { return time + "Z" }
        let digits = GregorianDate.padded(Int64(nanoseconds), to: 9)
        let width = nanoseconds % 1_000_000 == 0 ? 3 : nanoseconds % 1000 == 0 ? 6 : 9
        return time + "." + String(digits.prefix(width)) + "Z"
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.epochSeconds, lhs.nanoseconds) < (rhs.epochSeconds, rhs.nanoseconds)
    }

    public func adding(seconds: Int64 = 0, nanoseconds: Int64 = 0) -> Self? {
        let (wholeSeconds, remainder) = nanoseconds.quotientAndRemainder(dividingBy: Self.nanosPerSecond)
        let nanos = Int64(self.nanoseconds) + remainder
        let carry = GregorianDate.floorDivide(nanos, by: Self.nanosPerSecond)
        // The bounded instant and the whole seconds in an Int64 nanosecond delta fit in Int64 together.
        let (result, overflow) = (epochSeconds + wholeSeconds + carry).addingReportingOverflow(seconds)
        guard !overflow else { return nil }
        return Self(epochSeconds: result, nanoseconds: Int32(nanos - carry * Self.nanosPerSecond))
    }
}

extension CivilDate {
    /// Earliest instant at which this civil day begins at UTC+14, for exact cutoff comparisons.
    public var utcPlus14Midnight: PortableInstant {
        // The entire LocalDate range, even shifted by 14 hours, fits within Instant's range.
        PortableInstant(validatedSeconds: epochDay * GregorianDate.secondsPerDay - 14 * 3600, nanoseconds: 0)
    }
}

/// BACKUP-002's restore rule for a supplied movie or series watched date.
public enum PortableWatchDatePolicy {
    public static func permits(
        _ date: CivilDate,
        restoreLocalDate: CivilDate,
        exportedAt: PortableInstant,
        restoreInstant: PortableInstant
    ) -> Bool {
        date <= restoreLocalDate || date.utcPlus14Midnight <= min(exportedAt, restoreInstant)
    }
}

private extension ISODateTimeParser {
    mutating func readOffset() -> Int64? {
        if consume("Z") || consume("z") { return 0 }

        let negative = consume("-")
        guard negative || consume("+"),
              let hour = readTwoDigits(), consume(":"),
              let minute = readTwoDigits(), minute < 60
        else { return nil }
        var second: Int64 = 0
        if consume(":") {
            guard let seconds = readTwoDigits(), seconds < 60 else { return nil }
            second = seconds
        }
        let total = hour * 3600 + minute * 60 + second
        guard total <= 18 * 3600 else { return nil }
        return negative ? -total : total
    }
}
