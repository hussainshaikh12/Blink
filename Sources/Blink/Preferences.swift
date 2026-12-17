import Foundation
import Combine
import BlinkCore

enum SkipDifficulty: String, Codable, CaseIterable, Identifiable {
    case casual, balanced, hardcore
    var id: String { rawValue }
    var title: String {
        switch self {
        case .casual: return "Casual — skip anytime"
        case .balanced: return "Balanced — skip after a few seconds"
        case .hardcore: return "Hardcore — no skipping"
        }
    }
}

enum BreakBackground: String, Codable, CaseIterable, Identifiable {
    case blur, wallpaper, gradient, aurora
    var id: String { rawValue }
    var title: String {
        switch self {
        case .blur: return "Blurred desktop"
        case .wallpaper: return "Blurred wallpaper"
        case .gradient: return "Gradient"
        case .aurora: return "Aurora (animated)"
        }
    }
}

enum VideoMode: String, Codable, CaseIterable, Identifiable {
    case anyApp, frontmostOnly
    var id: String { rawValue }
    var title: String { self == .anyApp ? "Even in the background" : "Only when the player is frontmost" }
}

enum FocusAppMode: String, Codable, CaseIterable, Identifiable {
    case foregroundFullscreen, foreground, running
    var id: String { rawValue }
    var title: String {
        switch self {
        case .foregroundFullscreen: return "When frontmost & fullscreen"
        case .foreground: return "When frontmost"
        case .running: return "When open"
        }
    }
}

struct FocusApp: Codable, Identifiable, Hashable {
    var bundleID: String
    var name: String
    var mode: FocusAppMode = .foreground
    var id: String { bundleID }
}

struct WellnessReminder: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var symbol: String
    var intervalMinutes: Double
    var enabled: Bool = true
}

struct OfficeHours: Codable, Equatable {
    var enabled = false
    var startMinutes = 9 * 60
    var endMinutes = 18 * 60
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return true }
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let wd = c.weekday, weekdays.contains(wd) else { return false }
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return startMinutes <= endMinutes ? (m >= startMinutes && m < endMinutes)
                                          : (m >= startMinutes || m < endMinutes)
    }
}

struct Preferences: Codable, Equatable {
    // Schedule
    var workMinutes: Double = 20
    var shortBreakSeconds: Double = 20
    var longBreakEnabled = false
    var longBreakMinutes: Double = 5
    var longBreakEvery = 3

    // Break screen
    var skipDifficulty: SkipDifficulty = .balanced
    var skipLockSeconds: Double = 5
    var allowEndEarly = true
    var maxSnoozesPerDay = 0
    var background: BreakBackground = .blur
    var customMessages = ""
    var showOnAllScreens = true
    var sleepDisplayOnBreak = false

    // Reminder before a break
    var showReminder = true
    var reminderLeadSeconds: Double = 60
    var reminderVisibleSeconds: Double = 10

    // Sounds
    var playSounds = true
    var startSound = "Glass"
    var endSound = "Hero"
    var reminderSound = "Tink"
    var volume: Double = 0.5

    // Menu bar
    var showTimerInMenuBar = true

    // Smart pause
    var pauseOnCamera = true
    var pauseOnMicrophone = true
    var pauseOnVideo = true
    var videoMode: VideoMode = .anyApp
    var videoExclusions = "caffeinate, Amphetamine, Caffeine, KeepingYouAwake, Lungo, Theine, Spotify, Music, Final Cut Pro, DaVinci Resolve, Endel"
    var pauseOnFullscreenGames = true
    var pauseOnAnyFullscreen = false
    var focusApps: [FocusApp] = []
    var deferWhileTyping = true
    var postPauseGraceSeconds: Double = 60
    var idleResetMinutes: Double = 5

    // Wellness reminders
    var wellness: [WellnessReminder] = [
        WellnessReminder(title: "Blink", symbol: "eye", intervalMinutes: 10),
        WellnessReminder(title: "Check your posture", symbol: "figure.stand", intervalMinutes: 30),
        WellnessReminder(title: "Drink some water", symbol: "drop.fill", intervalMinutes: 60, enabled: false),
    ]
    var wellnessSounds = false
    var wellnessOnAllScreens = false

    // Office hours & automations
    var officeHours = OfficeHours()
    var runOnBreakStart = ""
    var runOnBreakEnd = ""

    var engineConfig: EngineConfig {
        EngineConfig(workInterval: workMinutes * 60,
                     shortBreak: shortBreakSeconds,
                     longBreak: longBreakMinutes * 60,
                     longBreakEvery: longBreakEnabled ? max(1, longBreakEvery) : 0,
                     reminderLead: showReminder ? reminderLeadSeconds : 0,
                     idleReset: max(1, idleResetMinutes) * 60,
                     postPauseGrace: postPauseGraceSeconds)
    }

    var videoExclusionList: [String] {
        videoExclusions.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    struct Preset: Identifiable {
        let name: String, detail: String
        let work: Double, shortBreak: Double, longEnabled: Bool, longMinutes: Double, every: Int
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: "20-20-20", detail: "20 min work · 20 s break", work: 20, shortBreak: 20, longEnabled: false, longMinutes: 5, every: 3),
        Preset(name: "Deep focus", detail: "45 min · 30 s · 5 min every 3rd", work: 45, shortBreak: 30, longEnabled: true, longMinutes: 5, every: 3),
        Preset(name: "Eye care", detail: "15 min · 15 s · 3 min every 4th", work: 15, shortBreak: 15, longEnabled: true, longMinutes: 3, every: 4),
        Preset(name: "Wellness", detail: "25 min · 45 s · 5 min every 2nd", work: 25, shortBreak: 45, longEnabled: true, longMinutes: 5, every: 2),
    ]

    mutating func apply(_ p: Preset) {
        workMinutes = p.work
        shortBreakSeconds = p.shortBreak
        longBreakEnabled = p.longEnabled
        longBreakMinutes = p.longMinutes
        longBreakEvery = p.every
    }

    /// Decodes stored JSON on top of the defaults so new settings get default values.
    static func decode(_ data: Data) -> Preferences? {
        guard let defaults = try? JSONEncoder().encode(Preferences()),
              var base = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any],
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        base.merge(stored) { _, new in new }
        guard let merged = try? JSONSerialization.data(withJSONObject: base) else { return nil }
        return try? JSONDecoder().decode(Preferences.self, from: merged)
    }
}

final class PrefsStore: ObservableObject {
    private static let key = "preferences.v1"

    @Published var prefs: Preferences {
        didSet {
            if let data = try? JSONEncoder().encode(prefs) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let p = Preferences.decode(data) {
            prefs = p
        } else {
            prefs = Preferences()
        }
    }
}
