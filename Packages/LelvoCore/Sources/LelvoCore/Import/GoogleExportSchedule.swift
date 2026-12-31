import Foundation

/// When Google makes the next export. A scheduled Google Photos export comes every two months for one year, the first
/// one at once, and each later one holds only what is new or changed (support.google.com/accounts/answer/3024190).
/// Its link lasts about 7 days, so Lelvo can remind people to fetch it.
public enum GoogleExportSchedule {
    static let monthsBetween = 2
    static let monthsInAll = 12

    /// The moment Google made an export, from its zip's name: "takeout-20260601T093000Z-3-001.zip". Nil when it was
    /// renamed.
    public static func exportDate(zipName: String) -> Date? {
        guard let stamp = zipName.range(of: "[0-9]{8}T[0-9]{6}Z", options: .regularExpression) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return format.date(from: String(zipName[stamp]))
    }

    /// The days to remind: the day after each export that is still to come, at 10:00, for the year Google keeps the
    /// schedule. They follow the newest zip imported, or today when its name says nothing or its year is over.
    public static func reminders(zipNames: [String], now: Date, calendar: Calendar = .current) -> [Date] {
        let newest = zipNames.compactMap(exportDate).filter { $0 <= now }.max()
        if let newest {
            let coming = reminders(after: newest, calendar: calendar).filter { $0 > now }
            if !coming.isEmpty { return coming }
        }
        return reminders(after: now, calendar: calendar)
    }

    private static func reminders(after export: Date, calendar: Calendar) -> [Date] {
        stride(from: monthsBetween, through: monthsInAll, by: monthsBetween).compactMap { months in
            guard let next = calendar.date(byAdding: .month, value: months, to: export),
                  let day = calendar.date(byAdding: .day, value: 1, to: next) else { return nil }
            return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day)
        }
    }
}
