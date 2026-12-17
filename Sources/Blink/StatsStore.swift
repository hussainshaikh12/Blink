import Foundation
import BlinkCore

struct DayStats: Codable, Equatable {
    var screenTime: TimeInterval = 0
    var breaksTaken = 0
    var breaksSkipped = 0
    var snoozes = 0
    var awayBreaks = 0
    /// Lengths of finished continuous screen sessions (time between rests).
    var sessions: [TimeInterval] = []
    var apps: [String: TimeInterval] = [:]

    func score(workInterval: TimeInterval, current: TimeInterval = 0) -> Int {
        ScreenScore.compute(sessions: sessions + (current > 0 ? [current] : []),
                            breaksTaken: breaksTaken, breaksSkipped: breaksSkipped,
                            workInterval: workInterval)
    }

    func longestSession(current: TimeInterval = 0) -> TimeInterval {
        max(sessions.max() ?? 0, current)
    }

    func medianSession() -> TimeInterval {
        let s = sessions.sorted()
        guard !s.isEmpty else { return 0 }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

/// Daily usage stats, stored locally as JSON. Nothing leaves the Mac.
final class StatsStore: ObservableObject {
    @Published private(set) var days: [String: DayStats] = [:]
    /// The running session since the last rest.
    @Published private(set) var currentSession: TimeInterval = 0

    private let url: URL
    private var dirty = false
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Blink", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("stats.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: DayStats].self, from: data) {
            days = decoded
        }
    }

    static func key(for date: Date) -> String { formatter.string(from: date) }

    var today: DayStats { days[Self.key(for: Date())] ?? DayStats() }

    func lastDays(_ n: Int) -> [(date: Date, stats: DayStats)] {
        let cal = Calendar.current
        return (0..<n).reversed().compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: Date())) else { return nil }
            return (d, days[Self.key(for: d)] ?? DayStats())
        }
    }

    private func mutateToday(_ body: (inout DayStats) -> Void) {
        let k = Self.key(for: Date())
        var d = days[k] ?? DayStats()
        body(&d)
        days[k] = d
        dirty = true
    }

    func addActiveTime(_ dt: TimeInterval, app: String?) {
        currentSession += dt
        mutateToday {
            $0.screenTime += dt
            if let app { $0.apps[app, default: 0] += dt }
        }
    }

    func breakTaken() { mutateToday { $0.breaksTaken += 1 }; endSession() }
    func breakSkipped() { mutateToday { $0.breaksSkipped += 1 } }
    func snoozed() { mutateToday { $0.snoozes += 1 } }
    func away() { mutateToday { $0.awayBreaks += 1 }; endSession() }

    func endSession() {
        if currentSession >= 60 {
            let s = currentSession
            mutateToday { $0.sessions.append(s) }
        }
        currentSession = 0
    }

    func restoreSession(_ seconds: TimeInterval) { currentSession = max(0, seconds) }

    func reset() {
        days = [:]
        currentSession = 0
        dirty = true
        save()
    }

    func save() {
        guard dirty else { return }
        dirty = false
        // Keep a year of history.
        let cutoff = Self.key(for: Date().addingTimeInterval(-366 * 86400))
        let trimmed = days.filter { $0.key >= cutoff }
        if let data = try? JSONEncoder().encode(trimmed) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
