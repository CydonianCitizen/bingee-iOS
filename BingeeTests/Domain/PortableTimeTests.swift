import Testing
@testable import Bingee

struct PortableTimeTests {
    // Seconds, nanos and canonical text verified with OpenJDK 21 Instant.parse.
    @Test(arguments: [
        InstantVector("1970-01-01T00:00:00Z", 0, 0),
        InstantVector("1969-12-31T23:59:59.999999999Z", -1, 999_999_999),
        InstantVector("1970-01-01T00:00:00.1Z", 0, 100_000_000, "1970-01-01T00:00:00.100Z"),
        InstantVector("1970-01-01T00:00:00.0001Z", 0, 100_000, "1970-01-01T00:00:00.000100Z"),
        InstantVector("1970-01-01T00:00:00.0000001Z", 0, 100, "1970-01-01T00:00:00.000000100Z"),
        InstantVector("1970-01-01t00:00:00.z", 0, 0, "1970-01-01T00:00:00Z"),
        InstantVector("1970-01-01T00:00:00+01:00:05", -3605, 0, "1969-12-31T22:59:55Z"),
        InstantVector("1970-01-01T00:00:00+18:00", -64_800, 0, "1969-12-31T06:00:00Z"),
        InstantVector("2016-12-31T23:59:60.5Z", 1_483_228_799, 500_000_000, "2016-12-31T23:59:59.500Z"),
        InstantVector("1970-01-01T23:59:60+01:00", 82_799, 0, "1970-01-01T22:59:59Z"),
        InstantVector("1970-01-01T24:00:00.0-01:00", 90_000, 0, "1970-01-02T01:00:00Z"),
        InstantVector("+00000-01-01T00:00:00Z", -62_167_219_200, 0, "0000-01-01T00:00:00Z"),
        InstantVector("-00001-01-01T00:00:00Z", -62_198_755_200, 0, "-0001-01-01T00:00:00Z"),
        InstantVector("-1000000000-01-01T00:00:00Z", -31_557_014_167_219_200, 0),
        InstantVector("+1000000000-12-31T23:59:59.999999999Z", 31_556_889_864_403_199, 999_999_999),
        InstantVector("+1000000001-01-01T00:00:00+01:00", 31_556_889_864_399_600, 0, "+1000000000-12-31T23:00:00Z"),
        InstantVector("-1000000001-12-31T23:59:59-00:00:01", -31_557_014_167_219_200, 0, "-1000000000-01-01T00:00:00Z")
    ])
    func instantParsing(_ vector: InstantVector) throws {
        let instant = try #require(PortableInstant(iso8601: vector.input))
        #expect(instant.epochSeconds == vector.seconds)
        #expect(instant.nanoseconds == vector.nanos)
        #expect(instant.iso8601 == vector.canonical)
        #expect(PortableInstant(iso8601: vector.canonical) == instant)
    }

    @Test(arguments: [
        "1970-01-01T00:00Z", "1970-01-01T00:00:00+00", "1970-01-01T00:00:00+0100",
        "1970-01-01T00:00:00-18:00:01", "1970-01-01T00:00:00+00:60",
        "1970-01-01T00:00:00.0000000000Z", "1970-01-01T00:00:00,1Z",
        "1970-01-01T22:59:60-01:00", "1970-01-01T24:00:00.1Z",
        "1900-02-29T00:00:00Z", "1970-13-01T00:00:00Z", "1970-01-01T00:00:00Z ",
        "-1000000000-01-01T00:00:00+00:00:01", "+1000000001-01-01T00:00:00Z",
        "+9999999999-01-01T00:00:00Z", "１９７０-01-01T00:00:00Z"
    ])
    func rejectsInvalidInstant(_ input: String) {
        #expect(PortableInstant(iso8601: input) == nil)
    }

    @Test func normalizationAndCheckedArithmetic() throws {
        let epoch = try #require(PortableInstant(epochSeconds: 0, nanoseconds: 0))
        let justBefore = try #require(epoch.adding(nanoseconds: -1))
        #expect(justBefore.epochSeconds == -1)
        #expect(justBefore.nanoseconds == 999_999_999)
        #expect(justBefore.adding(nanoseconds: 1) == epoch)
        #expect(justBefore.adding(seconds: 1, nanoseconds: -999_999_999) == epoch)
        #expect(epoch.adding(nanoseconds: Int64.min)?.epochSeconds == -9_223_372_037)
        #expect(epoch.adding(nanoseconds: Int64.min)?.nanoseconds == 145_224_192)
        #expect(epoch.adding(nanoseconds: Int64.max)?.nanoseconds == 854_775_807)
        #expect(PortableInstant(epochSeconds: 0, nanoseconds: -1) == nil)
        #expect(PortableInstant(epochSeconds: 0, nanoseconds: 1_000_000_000) == nil)
        #expect(PortableInstant(epochSeconds: .min, nanoseconds: 0) == nil)
        #expect(PortableInstant(epochSeconds: .max, nanoseconds: 0) == nil)
        #expect(PortableInstant.min.adding(nanoseconds: -1) == nil)
        #expect(PortableInstant.max.adding(nanoseconds: 1) == nil)
        #expect(PortableInstant.max.adding(seconds: .max) == nil)
        #expect(PortableInstant.min.adding(seconds: .min) == nil)
    }

    @Test func exactChronologicalOrderAndHashing() throws {
        // R-01: lexicographic text order would put the whole second after its fractions.
        let ordered = try [
            "1969-12-31T23:59:59Z", "1969-12-31T23:59:59.999999999Z",
            "1970-01-01T00:00:00Z", "1970-01-01T00:00:00.000000001Z",
            "1970-01-01T00:00:00.000001Z", "1970-01-01T00:00:00.001Z"
        ].map { try #require(PortableInstant(iso8601: $0)) }
        let offset = try #require(PortableInstant(iso8601: "1970-01-01T01:30:00+01:30"))
        #expect(ordered.reversed().sorted() == ordered)
        #expect(Set(ordered + [offset]).count == ordered.count)
        #expect(offset == ordered[2])
        #expect(offset.hashValue == ordered[2].hashValue)
    }

    @Test(arguments: [
        DateVector("-999999999-01-01", -365_243_219_162),
        DateVector("-0400-02-29", -865_566),
        DateVector("-0001-12-31", -719_529),
        DateVector("0000-02-29", -719_469),
        DateVector("1969-12-31", -1),
        DateVector("1970-01-01", 0),
        DateVector("2000-02-29", 11_016),
        DateVector("+10000-01-01", 2_932_897),
        DateVector("+999999999-12-31", 365_241_780_471),
        DateVector("+00000-01-01", -719_528, "0000-01-01"),
        DateVector("-00001-01-01", -719_893, "-0001-01-01")
    ])
    func civilDates(_ vector: DateVector) throws {
        let date = try #require(CivilDate(iso8601: vector.input))
        #expect(date.epochDay == vector.epochDay)
        #expect(date.iso8601 == vector.canonical)
        #expect(CivilDate(epochDay: vector.epochDay) == date)
        let canonical = try #require(CivilDate(iso8601: vector.canonical))
        #expect(Set([date, canonical]).count == 1)
    }

    @Test(arguments: [
        "1900-02-29", "2100-02-29", "-0100-02-29", "2024-02-30", "2024-00-01", "2024-13-01",
        "2024-01-00", "2024-04-31", "2024-1-01", "2024-01-01Z", "-0000-01-01", "+9999-01-01",
        "10000-01-01", "+1000000000-01-01", "-1000000000-12-31", " 1970-01-01"
    ])
    func rejectsInvalidCivilDate(_ input: String) {
        #expect(CivilDate(iso8601: input) == nil)
    }

    @Test func civilDateArithmeticAndCutoff() throws {
        let date = try #require(CivilDate(year: 2026, month: 11, day: 29))
        let cutoff = try #require(PortableInstant(iso8601: "2026-11-28T10:00:00Z"))
        let justBefore = try #require(cutoff.adding(nanoseconds: -1))
        let justAfter = try #require(cutoff.adding(nanoseconds: 1))
        #expect(date.utcPlus14Midnight == cutoff)
        #expect(date.utcPlus14Midnight <= cutoff)
        #expect(date.utcPlus14Midnight <= justAfter)
        #expect(justBefore < date.utcPlus14Midnight)
        for offset in ["2026-11-29T00:00:00+14:00", "2026-11-28T00:00:00-10:00"] {
            #expect(PortableInstant(iso8601: offset) == cutoff)
            #expect(date.iso8601 == "2026-11-29")
        }
        #expect(PortableInstant.min < CivilDate.min.utcPlus14Midnight)
        #expect(CivilDate.max.utcPlus14Midnight < PortableInstant.max)
        #expect(CivilDate.min.adding(days: -1) == nil)
        #expect(CivilDate.max.adding(days: 1) == nil)
        #expect(CivilDate.max.adding(days: .max) == nil)
        #expect(CivilDate.min.adding(days: .min) == nil)
        #expect(CivilDate(epochDay: .min) == nil)
        #expect(CivilDate(epochDay: .max) == nil)
        #expect(CivilDate(year: 2000, month: 2, day: 28)?.adding(days: 2) == CivilDate(iso8601: "2000-03-01"))
    }

    @Test func watchedDateRestorePolicyUsesBothInclusiveLimits() throws {
        let date = try #require(CivilDate(iso8601: "2026-06-03"))
        let local = try #require(CivilDate(iso8601: "2026-06-02"))
        let cutoff = try #require(PortableInstant(iso8601: "2026-06-02T10:00:00Z"))
        let justBefore = try #require(cutoff.adding(nanoseconds: -1))
        #expect(PortableWatchDatePolicy.permits(date, restoreLocalDate: local, exportedAt: cutoff, restoreInstant: cutoff))
        #expect(!PortableWatchDatePolicy.permits(date, restoreLocalDate: local, exportedAt: justBefore, restoreInstant: cutoff))
        #expect(!PortableWatchDatePolicy.permits(date, restoreLocalDate: local, exportedAt: cutoff, restoreInstant: justBefore))
        #expect(PortableWatchDatePolicy.permits(date, restoreLocalDate: date, exportedAt: justBefore, restoreInstant: justBefore))
    }

    @Test func seededRoundTripsAndComparableOrder() throws {
        var state: UInt64 = 0xB1_6EE
        var previousInstant: PortableInstant?
        var previousDate: CivilDate?
        for index in 0..<256 {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            let day = -360_000_000_000 + Int64(index) * 2_800_000_000 + Int64(state % 1_000_000)
            let date = try #require(CivilDate(epochDay: day))
            let instant = try #require(PortableInstant(
                epochSeconds: day * 86_400 + Int64(state % 86_400),
                nanoseconds: Int32(state % 1_000_000_000)
            ))
            #expect(date.epochDay == day)
            #expect(CivilDate(iso8601: date.iso8601) == date)
            #expect(PortableInstant(iso8601: instant.iso8601) == instant)
            if let previousDate, let previousInstant {
                #expect(previousDate < date)
                #expect(previousInstant < instant)
            }
            previousDate = date
            previousInstant = instant
        }
    }

    struct InstantVector: Sendable {
        let input: String
        let seconds: Int64
        let nanos: Int32
        let canonical: String

        init(_ input: String, _ seconds: Int64, _ nanos: Int32, _ canonical: String? = nil) {
            self.input = input
            self.seconds = seconds
            self.nanos = nanos
            self.canonical = canonical ?? input
        }
    }

    struct DateVector: Sendable {
        let input: String
        let epochDay: Int64
        let canonical: String

        init(_ input: String, _ epochDay: Int64, _ canonical: String? = nil) {
            self.input = input
            self.epochDay = epochDay
            self.canonical = canonical ?? input
        }
    }
}
