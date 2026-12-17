import Foundation

/// A 0–100 score for a day of screen use.
/// - Up to 60 points for session discipline: the share of screen time spent in
///   sessions no longer than 1.25× the work interval.
/// - Up to 40 points for break adherence: breaks taken / breaks due.
public enum ScreenScore {
    public static func compute(sessions: [TimeInterval],
                               breaksTaken: Int,
                               breaksSkipped: Int,
                               workInterval: TimeInterval) -> Int {
        let limit = max(workInterval, 60) * 1.25
        let total = sessions.reduce(0, +)
        let healthy = sessions.reduce(0) { $0 + min($1, limit) }
        let discipline = total > 0 ? 60 * healthy / total : 60

        let due = breaksTaken + breaksSkipped
        let adherence = due > 0 ? 40 * Double(breaksTaken) / Double(due) : 40

        return Int((discipline + adherence).rounded())
    }
}

public enum DurationFormat {
    /// 75 -> "1:15", 3725 -> "1:02:05"
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds).rounded(.up))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// 45 -> "45s", 300 -> "5m", 5400 -> "1h 30m"
    public static func short(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds).rounded())
        if s < 60 { return "\(s)s" }
        let h = s / 3600, m = (s % 3600) / 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
