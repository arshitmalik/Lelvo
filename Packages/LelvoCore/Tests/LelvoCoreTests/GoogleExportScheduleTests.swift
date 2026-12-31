import Foundation
import Testing
@testable import LelvoCore

@Suite struct GoogleExportScheduleTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func reminders(_ names: [String], now: Date) -> [Date] {
        GoogleExportSchedule.reminders(zipNames: names, now: now, calendar: calendar)
    }

    @Test func readsTheDateGoogleWritesInTheName() {
        // 09:30 UTC is 15:00 in India.
        #expect(GoogleExportSchedule.exportDate(zipName: "takeout-20260601T093000Z-3-001.zip") == date(2026, 6, 1, 15))
        #expect(GoogleExportSchedule.exportDate(zipName: "takeout-20260601T093000Z-001 (1).zip") == date(2026, 6, 1, 15))
        for name in ["takeout-001.zip", "photos.zip", "takeout-20261399T093000Z-001.zip", ""] {
            #expect(GoogleExportSchedule.exportDate(zipName: name) == nil)
        }
    }

    @Test func remindsTheDayAfterEachExportForAYear() {
        let days = reminders(["takeout-20260601T093000Z-3-001.zip"], now: date(2026, 6, 4))
        #expect(days == [date(2026, 8, 2, 10), date(2026, 10, 2, 10), date(2026, 12, 2, 10),
                         date(2027, 2, 2, 10), date(2027, 4, 2, 10), date(2027, 6, 2, 10)])
    }

    @Test func aLateImportKeepsGooglesDates() {
        let days = reminders(["takeout-20260601T093000Z-3-001.zip"], now: date(2026, 9, 20))
        #expect(days.first == date(2026, 10, 2, 10))
        #expect(days.count == 5)
    }

    @Test func theNewestZipCounts() {
        let names = ["takeout-20260601T093000Z-3-001.zip", "photos.zip", "takeout-20260801T093000Z-3-001.zip"]
        #expect(reminders(names, now: date(2026, 8, 3)).first == date(2026, 10, 2, 10))
    }

    @Test func countsFromTodayWithoutAUsableDate() {
        let now = date(2026, 6, 4, 18)
        let fromToday = [date(2026, 8, 5, 10), date(2026, 10, 5, 10), date(2026, 12, 5, 10),
                         date(2027, 2, 5, 10), date(2027, 4, 5, 10), date(2027, 6, 5, 10)]
        #expect(reminders(["photos.zip"], now: now) == fromToday)
        #expect(reminders([], now: now) == fromToday)
        // Its year is over, or the clock on the phone is wrong.
        #expect(reminders(["takeout-20240601T093000Z-3-001.zip"], now: now) == fromToday)
        #expect(reminders(["takeout-20300601T093000Z-3-001.zip"], now: now) == fromToday)
    }

    @Test func endOfMonthDatesStayValid() {
        let days = reminders(["takeout-20261231T060000Z-3-001.zip"], now: date(2027, 1, 1))
        // Two months after 31 December is 28 February, and the reminder comes a day later.
        #expect(days.first == date(2027, 3, 1, 10))
        #expect(days.count == 6)
    }
}
