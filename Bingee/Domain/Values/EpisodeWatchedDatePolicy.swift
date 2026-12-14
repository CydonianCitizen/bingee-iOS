import Foundation

/// Pure DST-aware, nanosecond-exact civil-date rebasing policy for episode watched instants (DOMAIN-PROGRESS-004 / R-12).
///
/// Uses integer epoch-second arithmetic and queries `TimeZone.secondsFromGMT(for:)` only at exact integer seconds,
/// never storing or round-tripping sub-second nanoseconds through `Foundation.Date` floating-point representation.
public enum EpisodeWatchedDatePolicy {
    private static let sampleWindowHalfSpanSeconds: Int64 = 19 * 3600
    private static let sampleStepSeconds: Int64 = 1800 // 30 minutes
    // Exact integer-second precision bound of IEEE-754 binary64 (~285 million years).
    private static let exactDoubleSecondLimit: Int64 = 9_007_199_254_740_992

    /// Validates a requested civil date against known episode `airDate` and local `today`.
    public static func validate(
        targetDate: CivilDate,
        airDate: CivilDate?,
        today: CivilDate
    ) throws {
        if targetDate > today {
            throw PersonalTrackingError.watchedDateInFuture(date: targetDate, today: today)
        }
        if let airDate, targetDate < airDate {
            throw PersonalTrackingError.watchedDateBeforeAirDate(date: targetDate, airDate: airDate)
        }
    }

    /// Moves `existingWatchedAt` onto `targetDate` in `timeZone` while preserving the original local
    /// hour, minute, second, and exact nanoseconds:
    /// - During a DST overlap, preserves the existing offset if valid on `targetDate`, otherwise picks the earlier occurrence.
    /// - During a DST gap, shifts forward by the gap duration only if the resulting civil day remains `targetDate`.
    /// - Rejects entirely skipped civil days (e.g. `Pacific/Apia` `2011-12-30`) or gaps that push past midnight.
    public static func rebase(
        existingWatchedAt: PortableInstant,
        to targetDate: CivilDate,
        in timeZone: TimeZone
    ) throws -> PortableInstant {
        let originalOffset = try offsetSeconds(at: existingWatchedAt.epochSeconds, in: timeZone)
        let (originalLocalSeconds, ov1) = existingWatchedAt.epochSeconds.addingReportingOverflow(originalOffset)
        guard !ov1 else { throw PersonalTrackingError.clockOutOfCivilDateRange }

        let originalDay = GregorianDate.floorDivide(originalLocalSeconds, by: GregorianDate.secondsPerDay)
        let localSecondOfDay = originalLocalSeconds - originalDay * GregorianDate.secondsPerDay

        let (targetDayStart, ov2) = targetDate.epochDay.multipliedReportingOverflow(by: GregorianDate.secondsPerDay)
        guard !ov2 else { throw PersonalTrackingError.clockOutOfCivilDateRange }
        let (targetLocalSeconds, ov3) = targetDayStart.addingReportingOverflow(localSecondOfDay)
        guard !ov3 else { throw PersonalTrackingError.clockOutOfCivilDateRange }

        let resolvedEpochSeconds = try resolveLocalSeconds(
            targetLocalSeconds,
            targetDate: targetDate,
            preferredOffset: originalOffset,
            in: timeZone
        )

        guard let rebased = PortableInstant(
            epochSeconds: resolvedEpochSeconds,
            nanoseconds: existingWatchedAt.nanoseconds
        ) else {
            throw PersonalTrackingError.clockOutOfCivilDateRange
        }
        return rebased
    }

    private static func resolveLocalSeconds(
        _ targetLocalSeconds: Int64,
        targetDate: CivilDate,
        preferredOffset: Int64,
        in timeZone: TimeZone
    ) throws -> Int64 {
        let (windowStart, ovStart) = targetLocalSeconds.subtractingReportingOverflow(sampleWindowHalfSpanSeconds)
        let (windowEnd, ovEnd) = targetLocalSeconds.addingReportingOverflow(sampleWindowHalfSpanSeconds)
        guard !ovStart, !ovEnd else { throw PersonalTrackingError.clockOutOfCivilDateRange }

        var observedOffsets: [Int64] = []
        observedOffsets.reserveCapacity(4)
        var samples: [(utc: Int64, offset: Int64)] = []
        samples.reserveCapacity(Int((sampleWindowHalfSpanSeconds * 2) / sampleStepSeconds) + 2)

        var cursor = windowStart
        while cursor <= windowEnd {
            let offset = try offsetSeconds(at: cursor, in: timeZone)
            samples.append((utc: cursor, offset: offset))
            if !observedOffsets.contains(offset) {
                observedOffsets.append(offset)
            }
            if cursor == windowEnd { break }
            let next = cursor + sampleStepSeconds
            cursor = next > windowEnd ? windowEnd : next
        }
        if !observedOffsets.contains(preferredOffset) {
            observedOffsets.append(preferredOffset)
        }

        // Test every candidate offset O for exact solution u + offset(u) == targetLocalSeconds.
        var matches: [(utc: Int64, offset: Int64)] = []
        for candidateOffset in observedOffsets {
            let (candidateUTC, ov) = targetLocalSeconds.subtractingReportingOverflow(candidateOffset)
            guard !ov else { continue }
            let actualOffset = try offsetSeconds(at: candidateUTC, in: timeZone)
            if actualOffset == candidateOffset {
                if !matches.contains(where: { $0.utc == candidateUTC }) {
                    matches.append((utc: candidateUTC, offset: candidateOffset))
                }
            }
        }
        matches.sort { $0.utc < $1.utc }

        if let firstMatch = matches.first {
            if matches.count == 1 {
                return firstMatch.utc
            }
            // DST overlap: preserve existing offset when valid, otherwise use the earlier occurrence.
            if let preserved = matches.first(where: { $0.offset == preferredOffset }) {
                return preserved.utc
            }
            return firstMatch.utc
        }

        // No exact match exists -> local wall time falls inside a forward transition gap.
        // Locate the exact transition instant T where f(T - 1) < targetLocalSeconds < f(T).
        var bracket: (lo: Int64, hi: Int64)?
        for index in 0..<(samples.count - 1) {
            let left = samples[index]
            let right = samples[index + 1]
            let (leftLocal, ovL) = left.utc.addingReportingOverflow(left.offset)
            let (rightLocal, ovR) = right.utc.addingReportingOverflow(right.offset)
            guard !ovL, !ovR else { throw PersonalTrackingError.clockOutOfCivilDateRange }
            if leftLocal < targetLocalSeconds && rightLocal >= targetLocalSeconds {
                bracket = (lo: left.utc, hi: right.utc)
                break
            }
        }
        guard var lo = bracket?.lo, var hi = bracket?.hi else {
            throw PersonalTrackingError.unresolvableEpisodeLocalDate(date: targetDate)
        }

        while lo + 1 < hi {
            let mid = lo + (hi - lo) / 2
            let midOffset = try offsetSeconds(at: mid, in: timeZone)
            let (midLocal, ovM) = mid.addingReportingOverflow(midOffset)
            guard !ovM else { throw PersonalTrackingError.clockOutOfCivilDateRange }
            if midLocal < targetLocalSeconds {
                lo = mid
            } else {
                hi = mid
            }
        }

        let offsetBefore = try offsetSeconds(at: lo, in: timeZone)
        let offsetAfter = try offsetSeconds(at: hi, in: timeZone)
        let gapDuration = offsetAfter - offsetBefore
        guard gapDuration > 0 else {
            throw PersonalTrackingError.unresolvableEpisodeLocalDate(date: targetDate)
        }

        let (shiftedLocal, ovShift) = targetLocalSeconds.addingReportingOverflow(gapDuration)
        guard !ovShift else { throw PersonalTrackingError.clockOutOfCivilDateRange }

        // Allow gap shift ONLY if the resulting civil day remains the requested targetDate.
        let shiftedDay = GregorianDate.floorDivide(shiftedLocal, by: GregorianDate.secondsPerDay)
        guard shiftedDay == targetDate.epochDay else {
            throw PersonalTrackingError.unresolvableEpisodeLocalDate(date: targetDate)
        }

        let (resolvedUTC, ovResolved) = targetLocalSeconds.subtractingReportingOverflow(offsetBefore)
        guard !ovResolved else { throw PersonalTrackingError.clockOutOfCivilDateRange }

        let verifiedOffset = try offsetSeconds(at: resolvedUTC, in: timeZone)
        let (verifiedLocal, ovVer) = resolvedUTC.addingReportingOverflow(verifiedOffset)
        guard !ovVer,
              verifiedLocal == shiftedLocal,
              GregorianDate.floorDivide(verifiedLocal, by: GregorianDate.secondsPerDay) == targetDate.epochDay
        else {
            throw PersonalTrackingError.unresolvableEpisodeLocalDate(date: targetDate)
        }

        return resolvedUTC
    }

    private static func offsetSeconds(at epochSeconds: Int64, in timeZone: TimeZone) throws -> Int64 {
        guard epochSeconds >= -exactDoubleSecondLimit && epochSeconds <= exactDoubleSecondLimit else {
            throw PersonalTrackingError.clockOutOfCivilDateRange
        }
        return Int64(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(epochSeconds))))
    }
}
