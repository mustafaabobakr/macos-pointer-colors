import Foundation

/// What a battery check changes while no level does: each mouse's latest reading and when it was made. Kept in a small file next to
/// the history, so a check every minute needn't write the whole history again, which a year of charges makes over 100 KB long.
struct LatestReadings: Codable, Equatable {
    struct Mouse: Codable, Equatable {
        let id: String
        let name: String
        let checkedAt: Date
        /// How many readings the mouse has, `reading` being the last.
        let count: Int
        let reading: BatteryReading
    }

    let mice: [Mouse]
    /// When the history's file was written that these go on from, in seconds since 2001. With any other file they're out of date.
    /// A plain number, since the dates here keep only whole seconds.
    let historyWritten: TimeInterval

    /// Nil when they can't stand in for the whole history: a mouse without readings, or a log that a clock set back left out of
    /// order, which reads back in another order than it was written in.
    init?(of history: BatteryHistory, historyWritten: TimeInterval) {
        var mice: [Mouse] = []
        for mouse in history.mice {
            guard let last = mouse.readings.last, mouse.endsWithItsNewest else { return nil }
            mice.append(Mouse(id: mouse.id, name: mouse.name, checkedAt: mouse.checkedAt, count: mouse.readings.count, reading: last))
        }
        self.mice = mice
        self.historyWritten = historyWritten
    }

    /// `history` with these in place of each mouse's latest reading. Nil when they don't fit it.
    func applied(to history: BatteryHistory) -> BatteryHistory? {
        guard mice.map(\.id) == history.mice.map(\.id) else { return nil }
        var history = history
        for (index, latest) in mice.enumerated() {
            guard history.mice[index].readings.count == latest.count, history.mice[index].readings.last?.date == latest.reading.date else { return nil }
            history.mice[index].name = latest.name
            history.mice[index].checkedAt = latest.checkedAt
            history.mice[index].readings[latest.count - 1] = latest.reading
        }
        return history
    }
}

extension BatteryHistory {
    /// Each mouse and how many readings it has: while this stays the same, checks change only what `LatestReadings` holds.
    var shape: [String: Int] { Dictionary(mice.map { ($0.id, $0.readings.count) }, uniquingKeysWith: max) }
}

private extension MouseHistory {
    /// Its last reading is newer than every other, by the whole seconds the file keeps.
    var endsWithItsNewest: Bool {
        guard let last = readings.last?.date.timeIntervalSince1970.rounded(.down) else { return false }
        return readings.dropLast().allSatisfy { $0.date.timeIntervalSince1970.rounded(.down) < last }
    }
}
