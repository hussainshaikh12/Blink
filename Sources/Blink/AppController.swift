import AppKit
import Combine
import BlinkCore

@MainActor
final class AppController: ObservableObject {
    @Published private(set) var engine: BreakEngine
    @Published private(set) var smartPauseReason: String?
    @Published private(set) var manualPauseUntil: Date?
    @Published private(set) var breakMessage = ""
    @Published private(set) var breakStartedAt = Date()

    let prefsStore: PrefsStore
    let stats: StatsStore

    private var timer: Timer?
    private var lastTick = Date()
    private var tickCount = 0
    private let detector = SmartPauseDetector()
    private var screenLocked = false
    private var wellnessElapsed: [UUID: TimeInterval] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var savedPresentation: NSApplication.PresentationOptions = []

    private let overlay = BreakOverlayController()
    private let reminder = ReminderPanelController()
    private let wellnessPanel = WellnessPanelController()

    var prefs: Preferences { prefsStore.prefs }

    init(prefs: PrefsStore, stats: StatsStore) {
        self.prefsStore = prefs
        self.stats = stats
        self.engine = BreakEngine(config: prefs.prefs.engineConfig)
    }

    // MARK: Lifecycle

    func start() {
        restoreState()

        prefsStore.$prefs
            .map(\.engineConfig)
            .removeDuplicates()
            .sink { [weak self] config in self?.engine.config = config }
            .store(in: &cancellables)

        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenLocked = true }
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenLocked = false }
            }
        }
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenLocked = true }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenLocked = false }
        }

        lastTick = Date()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    func shutdown() {
        persistState()
        stats.save()
    }

    // MARK: State for the UI

    var isOnBreak: Bool { engine.isOnBreak }

    var pauseReason: String? {
        if let until = manualPauseUntil {
            if until == .distantFuture { return "Paused" }
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        }
        if !prefs.officeHours.contains(Date()) { return "Outside office hours" }
        return smartPauseReason
    }

    var isPaused: Bool { pauseReason != nil }

    var canSnooze: Bool {
        prefs.maxSnoozesPerDay == 0 || stats.today.snoozes < prefs.maxSnoozesPerDay
    }

    var snoozesLeft: Int? {
        prefs.maxSnoozesPerDay == 0 ? nil : max(0, prefs.maxSnoozesPerDay - stats.today.snoozes)
    }

    var canSkipNow: Bool {
        switch prefs.skipDifficulty {
        case .casual: return true
        case .hardcore: return false
        case .balanced: return Date().timeIntervalSince(breakStartedAt) >= prefs.skipLockSeconds
        }
    }

    /// Once 80% of the break is done, "Skip" turns into "Done" and counts as taken.
    var canEndEarly: Bool {
        prefs.allowEndEarly && engine.breakProgress >= 0.8
    }

    var menuTitle: String {
        if isOnBreak { return DurationFormat.clock(engine.breakRemaining) }
        if isPaused { return "" }
        return DurationFormat.clock(engine.remaining)
    }

    var menuSymbol: String {
        if isOnBreak { return "eye.trianglebadge.exclamationmark" }
        if isPaused { return "eye.slash" }
        return "eye"
    }

    // MARK: Tick

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        tickCount += 1

        if let until = manualPauseUntil, until <= now { manualPauseUntil = nil }

        if !engine.isOnBreak && (tickCount % 3 == 1) {
            let reason = detector.detect(prefs)
            if reason != smartPauseReason { smartPauseReason = reason }
        }

        let idle = screenLocked ? .greatestFiniteMagnitude : SystemIdle.seconds
        let paused = isPaused
        let typing = prefs.deferWhileTyping && SystemIdle.secondsSinceKeyOrDrag < 2

        let events = engine.tick(TickInput(dt: dt, idleSeconds: idle, paused: paused, typing: typing))

        let activeStep = min(dt, 5)
        if !engine.isOnBreak && idle < 60 {
            stats.addActiveTime(activeStep, app: NSWorkspace.shared.frontmostApplication?.localizedName)
            if !paused { advanceWellness(activeStep) }
        }

        for e in events { handle(e) }

        reminder.tick()
        if tickCount % 15 == 0 { persistState() }
        if tickCount % 60 == 0 { stats.save() }
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case let .reminder(kind, _):
            if prefs.showReminder {
                reminder.show(controller: self, kind: kind, visibleFor: prefs.reminderVisibleSeconds)
                Sounds.play(prefs.reminderSound, prefs: prefs)
            }
        case let .breakStarted(kind, _):
            reminder.hide()
            breakStartedAt = Date()
            breakMessage = Messages.pick(kind: kind, custom: prefs.customMessages)
            overlay.show(controller: self)
            applyHardcorePresentation(true)
            Sounds.play(prefs.startSound, prefs: prefs)
            Automation.run(prefs.runOnBreakStart)
            if prefs.sleepDisplayOnBreak { Automation.sleepDisplay() }
        case .breakFinished:
            endBreakUI()
            stats.breakTaken()
            Sounds.play(prefs.endSound, prefs: prefs)
            Automation.run(prefs.runOnBreakEnd)
        case .breakSkipped:
            endBreakUI()
            stats.breakSkipped()
            Automation.run(prefs.runOnBreakEnd)
        case .snoozed:
            if engine.phase == .working { endBreakUI() }
            reminder.hide()
            stats.snoozed()
        case .idleReset:
            stats.away()
            wellnessElapsed.removeAll()
        }
    }

    private func endBreakUI() {
        overlay.hide()
        applyHardcorePresentation(false)
    }

    private func applyHardcorePresentation(_ on: Bool) {
        // Hardcore hides the Dock & menu bar and blocks ⌘-Tab while the break runs.
        // Force Quit (⌥⌘⎋) always stays available as an escape hatch.
        if on && prefs.skipDifficulty == .hardcore {
            savedPresentation = NSApp.presentationOptions
            NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]
        } else if !on {
            NSApp.presentationOptions = savedPresentation
        }
    }

    private func advanceWellness(_ dt: TimeInterval) {
        for r in prefs.wellness where r.enabled {
            let e = (wellnessElapsed[r.id] ?? 0) + dt
            if e >= r.intervalMinutes * 60 {
                wellnessElapsed[r.id] = 0
                wellnessPanel.show(r, allScreens: prefs.wellnessOnAllScreens)
                if prefs.wellnessSounds { Sounds.play("Pop", prefs: prefs, force: true) }
            } else {
                wellnessElapsed[r.id] = e
            }
        }
    }

    // MARK: Actions

    func takeBreak(_ kind: BreakKind = .short, duration: TimeInterval? = nil) {
        if engine.isOnBreak { return }
        handle(engine.startBreak(kind, duration: duration))
    }

    func skipBreak() {
        guard canSkipNow || canEndEarly else { return }
        if canEndEarly, let e = engine.finishBreak() { handle(e) }
        else if let e = engine.skipBreak() { handle(e) }
    }

    /// Used by Esc on the break screen.
    func requestSkipFromKeyboard() { skipBreak() }

    func snooze(_ seconds: TimeInterval) {
        guard canSnooze else { return }
        handle(engine.snooze(seconds))
    }

    func pause(for duration: TimeInterval?) {
        manualPauseUntil = duration.map { Date().addingTimeInterval($0) } ?? .distantFuture
        reminder.hide()
    }

    func pauseUntilTomorrow() {
        let cal = Calendar.current
        manualPauseUntil = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))
        reminder.hide()
    }

    func resume() { manualPauseUntil = nil }

    func resetTimer() {
        if engine.isOnBreak { endBreakUI() }
        engine.resetCycle()
        stats.endSession()
    }

    func openSettings() { SettingsWindowController.shared.show(controller: self) }

    /// blink://break, blink://long-break, blink://break?seconds=60, blink://skip,
    /// blink://snooze?minutes=5, blink://pause?minutes=30, blink://resume, blink://reset
    func handle(url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Double? { items.first { $0.name == name }?.value.flatMap(Double.init) }
        switch url.host ?? url.path {
        case "break": takeBreak(number("seconds") == nil ? .short : .custom, duration: number("seconds"))
        case "long-break": takeBreak(.long)
        case "skip": if let e = engine.skipBreak() { handle(e) }
        case "snooze": snooze((number("minutes") ?? 5) * 60)
        case "pause": pause(for: number("minutes").map { $0 * 60 })
        case "resume": resume()
        case "reset": resetTimer()
        case "settings": openSettings()
        default: break
        }
    }

    // MARK: Persistence across restarts

    private func persistState() {
        let d = UserDefaults.standard
        d.set(engine.workElapsed, forKey: "state.workElapsed")
        d.set(engine.shortsSinceLong, forKey: "state.shortsSinceLong")
        d.set(stats.currentSession, forKey: "state.session")
        d.set(Date().timeIntervalSince1970, forKey: "state.savedAt")
    }

    private func restoreState() {
        let d = UserDefaults.standard
        let savedAt = d.double(forKey: "state.savedAt")
        guard savedAt > 0, Date().timeIntervalSince1970 - savedAt < prefs.engineConfig.idleReset else { return }
        engine.restore(workElapsed: d.double(forKey: "state.workElapsed"),
                       shortsSinceLong: d.integer(forKey: "state.shortsSinceLong"))
        stats.restoreSession(d.double(forKey: "state.session"))
    }
}

enum Sounds {
    static let available = ["None", "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    static func play(_ name: String, prefs: Preferences, force: Bool = false) {
        guard (prefs.playSounds || force), name != "None", let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        sound.volume = Float(prefs.volume)
        sound.play()
    }
}

enum Automation {
    static func run(_ command: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", cmd]
        try? p.run()
    }

    static func sleepDisplay() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["displaysleepnow"]
        try? p.run()
    }
}

enum Messages {
    static let short = [
        "Look at something at least 20 feet away.",
        "Let your eyes relax. Blink slowly a few times.",
        "Look out of a window if you can.",
        "Close your eyes and take a slow, deep breath.",
        "Relax your jaw and drop your shoulders.",
        "Focus on the farthest thing you can see.",
    ]
    static let long = [
        "Stand up and stretch your arms over your head.",
        "Take a short walk and get some water.",
        "Roll your shoulders and neck gently.",
        "Step away from the desk. Your work will be here.",
        "Refill your water and look outside for a minute.",
    ]

    static func pick(kind: BreakKind, custom: String) -> String {
        let mine = custom.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !mine.isEmpty { return mine.randomElement()! }
        return (kind == .long ? long : short).randomElement()!
    }
}
