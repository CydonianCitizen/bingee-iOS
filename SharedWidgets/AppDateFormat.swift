import Foundation

/// Numeric order used for every civil date shown by the app and its widget.
enum AppDateFormat: String, CaseIterable, Codable, Sendable {
    case dayMonthYear
    case monthDayYear
    case yearMonthDay

    var pattern: String {
        switch self {
        case .dayMonthYear: "dd/mm/yyyy"
        case .monthDayYear: "mm/dd/yyyy"
        case .yearMonthDay: "yyyy/mm/dd"
        }
    }

    func string(year: Int, month: Int, day: Int) -> String {
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let (y, m, d) = (padded(year, 4), padded(month, 2), padded(day, 2))
        return switch self {
        case .dayMonthYear: "\(d)/\(m)/\(y)"
        case .monthDayYear: "\(m)/\(d)/\(y)"
        case .yearMonthDay: "\(y)/\(m)/\(d)"
        }
    }
}
