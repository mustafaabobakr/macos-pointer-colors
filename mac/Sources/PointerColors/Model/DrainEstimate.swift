import Foundation

/// The drain report as it stood at one midnight, so the chart can show how it moved and why.
struct DrainEstimate: Equatable {
    /// The midnight it was worked out at, starting the day it was shown.
    let day: Date
    let report: DrainReport

    /// Days of estimates the chart goes back, unless set otherwise.
    static let historyDays = 60
}

extension MouseHistory {
    /// The report at each midnight it could be worked out, oldest first, over the last `days`
    /// days up to today's, each with the use a day from the `useDays` days before it.
    ///
    /// The log is gone through once, adding each midnight's drops to the ones before. Starting over for every midnight took
    /// a second for half a year of them, while the page waited.
    func drainEstimates(days: Int = DrainEstimate.historyDays, useDays: Int = DrainReport.useDays,
                        calendar: Calendar = .current, now: Date = .now) -> [DrainEstimate] {
        let today = calendar.startOfDay(for: now)
        let midnights = (0...days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var log = DrainLog(charges: charges, calendar: calendar)
        return midnights.compactMap { midnight in
            // A clock that was set back leaves drops out of order, which only looking through all of them gets right.
            let report = log.isInOrder ? log.report(asOf: midnight, useDays: useDays)
                                       : drainReport(asOf: midnight, useDays: useDays, calendar: calendar)
            return report.map { DrainEstimate(day: midnight, report: $0) }
        }
    }
}

/// A mouse's measured drops and its days of use, both oldest first, read from one midnight to the next.
private struct DrainLog {
    /// Each drop ends no earlier than the one before it, and the days follow each other.
    let isInOrder: Bool
    private let steps: [DrainStep]
    private let days: [DrainDay]
    private let calendar: Calendar
    private var totals = DrainTotals()
    /// The first drop, and the first day, not reached yet.
    private var nextStep = 0
    private var firstDay = 0

    init(charges: [Charge], calendar: Calendar) {
        steps = DrainReport.measured(charges.flatMap(\.steps))
        days = charges.flatMap { $0.daily(calendar: calendar) }
        self.calendar = calendar
        isInOrder = zip(steps, steps.dropFirst()).allSatisfy { $0.end <= $1.end } && zip(days, days.dropFirst()).allSatisfy { $0.day <= $1.day }
    }

    /// The report from the drops finished by `midnight`. Midnights must come oldest first.
    mutating func report(asOf midnight: Date, useDays: Int) -> DrainReport? {
        while nextStep < steps.count, steps[nextStep].end <= midnight {
            totals.add(steps[nextStep])
            nextStep += 1
        }
        return DrainReport(totals: totals, useHoursPerDay: useHoursPerDay(before: midnight, days: useDays))
    }

    /// As `MouseHistory.useHoursPerDay`, from the days already worked out.
    private mutating func useHoursPerDay(before midnight: Date, days count: Int) -> Double? {
        guard let first = calendar.date(byAdding: .day, value: -count, to: midnight) else { return nil }
        while firstDay < days.count, days[firstDay].day < first { firstDay += 1 }
        let counted = days[firstDay...].prefix { $0.day < midnight }
        let inUse = counted.reduce(0) { $0 + $1.inUse }, recorded = counted.reduce(0) { $0 + $1.inUse + $1.idle }
        return recorded > 0 ? 24 * inUse / recorded : nil
    }
}
