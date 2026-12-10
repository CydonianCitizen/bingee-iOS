/// A proleptic Gregorian day in Java LocalDate's range, independent of time zone.
public struct CivilDate: Hashable, Comparable, Sendable {
    public static let min = CivilDate(validatedEpochDay: -365_243_219_162)
    public static let max = CivilDate(validatedEpochDay: 365_241_780_471)

    public let epochDay: Int64

    public init?(year: Int32, month: Int32, day: Int32) {
        guard let date = GregorianDate(year: Int64(year), month: Int64(month), day: Int64(day)) else { return nil }
        self.init(epochDay: date.epochDay)
    }

    public init?(epochDay: Int64) {
        guard (Self.min.epochDay...Self.max.epochDay).contains(epochDay) else { return nil }
        self.init(validatedEpochDay: epochDay)
    }

    public init?(iso8601: String) {
        var parser = ISODateTimeParser(iso8601)
        guard let date = parser.readDate(), parser.isAtEnd else { return nil }
        self.init(epochDay: date.epochDay)
    }

    private init(validatedEpochDay: Int64) {
        epochDay = validatedEpochDay
    }

    private var date: GregorianDate { GregorianDate(epochDay: epochDay) }

    public var year: Int32 { Int32(date.year) }
    public var month: Int32 { Int32(date.month) }
    public var day: Int32 { Int32(date.day) }
    public var iso8601: String { date.iso8601 }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.epochDay < rhs.epochDay
    }

    public func adding(days: Int64) -> Self? {
        let (result, overflow) = epochDay.addingReportingOverflow(days)
        return overflow ? nil : Self(epochDay: result)
    }
}

// Shared by civil dates and the outer years of Instant. Callers enforce their own ranges.
struct GregorianDate {
    static let secondsPerDay: Int64 = 86_400

    let year: Int64
    let month: Int64
    let day: Int64

    init?(year: Int64, month: Int64, day: Int64) {
        guard (-1_000_000_001...1_000_000_001).contains(year), (1...12).contains(month) else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthLengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...Int64(monthLengths[Int(month - 1)])).contains(day) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    // March-based 400-year cycles keep February's leap day at the end of each year.
    var epochDay: Int64 {
        let shiftedYear = year - (month <= 2 ? 1 : 0)
        let era = Self.floorDivide(shiftedYear, by: 400)
        let yearOfEra = shiftedYear - era * 400
        let shiftedMonth = month + (month > 2 ? -3 : 9)
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + day - 1
        let dayOfEra = 365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    // The epoch day must come from a validated CivilDate or a validated PortableInstant.
    init(epochDay: Int64) {
        let shiftedDay = epochDay + 719_468
        let era = Self.floorDivide(shiftedDay, by: 146_097)
        let dayOfEra = shiftedDay - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        month = shiftedMonth + (shiftedMonth < 10 ? 3 : -9)
        year = era * 400 + yearOfEra + (month <= 2 ? 1 : 0)
    }

    var iso8601: String {
        let sign = year < 0 ? "-" : year > 9999 ? "+" : ""
        return sign + Self.padded(abs(year), to: 4) + "-" + Self.padded(month, to: 2) + "-" + Self.padded(day, to: 2)
    }

    static func padded(_ value: Int64, to width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    static func floorDivide(_ value: Int64, by positiveDivisor: Int64) -> Int64 {
        let (quotient, remainder) = value.quotientAndRemainder(dividingBy: positiveDivisor)
        return quotient - (remainder < 0 ? 1 : 0)
    }
}

struct ISODateTimeParser {
    private let bytes: [UInt8]
    private var index = 0

    init(_ text: String) {
        // The longest supported date-time spelling fits in 64 bytes.
        bytes = Array(text.utf8.prefix(65))
    }

    var isAtEnd: Bool { index == bytes.count }

    mutating func consume(_ ascii: Unicode.Scalar) -> Bool {
        guard !isAtEnd, bytes[index] == UInt8(ascii: ascii) else { return false }
        index += 1
        return true
    }

    mutating func readDigits(upTo limit: Int) -> (value: Int64, count: Int) {
        var value: Int64 = 0
        let start = index
        while !isAtEnd, index - start < limit, (48...57).contains(bytes[index]) {
            value = value * 10 + Int64(bytes[index] - 48)
            index += 1
        }
        return (value, index - start)
    }

    mutating func readTwoDigits() -> Int64? {
        let digits = readDigits(upTo: 2)
        return digits.count == 2 ? digits.value : nil
    }

    mutating func readDate() -> GregorianDate? {
        let negative = consume("-")
        let positiveSign = !negative && consume("+")
        let year = readDigits(upTo: 10)
        guard year.count >= 4,
              !negative || year.value != 0,
              negative || (positiveSign ? year.count > 4 : year.count == 4),
              consume("-"), let month = readTwoDigits(),
              consume("-"), let day = readTwoDigits()
        else { return nil }
        return GregorianDate(year: negative ? -year.value : year.value, month: month, day: day)
    }
}
