import Foundation

public enum BreakKind: String, Codable, Sendable {
    case short, long, custom
}

public enum EnginePhase: Equatable, Sendable {
    case working
    case onBreak(kind: BreakKind, total: TimeInterval, remaining: TimeInterval)
}

public enum EngineEvent: Equatable, Sendable {
    /// A break is coming up soon.
    case reminder(kind: BreakKind, secondsUntil: TimeInterval)
    case breakStarted(kind: BreakKind, duration: TimeInterval)
    /// The break ran to the end (or was ended early once nearly done).
    case breakFinished(kind: BreakKind)
    case breakSkipped(kind: BreakKind)
    case snoozed(seconds: TimeInterval)
    /// The user was away long enough that it counts as a break.
    case idleReset(idleSeconds: TimeInterval)
}

public struct EngineConfig: Equatable, Sendable {
    public var workInterval: TimeInterval
    public var shortBreak: TimeInterval
    public var longBreak: TimeInterval
    /// A long break replaces every Nth break. 0 disables long breaks.
    public var longBreakEvery: Int
    /// Seconds before a break to emit `.reminder`. 0 disables reminders.
    public var reminderLead: TimeInterval
    /// Idle for this long counts as a natural break and resets the work timer.
    public var idleReset: TimeInterval
    /// After a pause ends, guarantee at least this much time before the next break.
    public var postPauseGrace: TimeInterval
    /// Max time a due break may be held back while the user is typing.
    public var maxTypingDefer: TimeInterval

    public init(workInterval: TimeInterval = 20 * 60,
                shortBreak: TimeInterval = 20,
                longBreak: TimeInterval = 5 * 60,
                longBreakEvery: Int = 0,
                reminderLead: TimeInterval = 60,
                idleReset: TimeInterval = 5 * 60,
                postPauseGrace: TimeInterval = 60,
                maxTypingDefer: TimeInterval = 30) {
        self.workInterval = workInterval
        self.shortBreak = shortBreak
        self.longBreak = longBreak
        self.longBreakEvery = longBreakEvery
        self.reminderLead = reminderLead
        self.idleReset = idleReset
        self.postPauseGrace = postPauseGrace
        self.maxTypingDefer = maxTypingDefer
    }
}

public struct TickInput: Sendable {
    public var dt: TimeInterval
    public var idleSeconds: TimeInterval
    public var paused: Bool
    public var typing: Bool

    public init(dt: TimeInterval, idleSeconds: TimeInterval = 0, paused: Bool = false, typing: Bool = false) {
        self.dt = dt
        self.idleSeconds = idleSeconds
        self.paused = paused
        self.typing = typing
    }
}

/// The break schedule as a pure state machine. Feed it `tick`s; it returns events.
public struct BreakEngine: Equatable, Sendable {
    public var config: EngineConfig
    public private(set) var phase: EnginePhase = .working
    public private(set) var workElapsed: TimeInterval = 0
    /// Extra time added by snoozing (may be negative after snoozing from a break).
    public private(set) var extra: TimeInterval = 0
    public private(set) var shortsSinceLong = 0

    private var reminderSent = false
    private var typingDeferred: TimeInterval = 0
    private var wasPaused = false
    private var idleHandled = false

    /// Ticks longer than this (sleep, hangs) are not counted as work.
    static let maxWorkStep: TimeInterval = 5

    public init(config: EngineConfig = EngineConfig()) {
        self.config = config
    }

    public var target: TimeInterval { config.workInterval + extra }
    public var remaining: TimeInterval { max(0, target - workElapsed) }
    public var isOnBreak: Bool { if case .onBreak = phase { return true }; return false }

    public var nextKind: BreakKind {
        config.longBreakEvery > 0 && shortsSinceLong >= config.longBreakEvery ? .long : .short
    }

    public var breakRemaining: TimeInterval {
        if case let .onBreak(_, _, r) = phase { return r }
        return 0
    }

    public var breakProgress: Double {
        if case let .onBreak(_, total, r) = phase, total > 0 { return 1 - r / total }
        return 0
    }

    public mutating func tick(_ input: TickInput) -> [EngineEvent] {
        switch phase {
        case let .onBreak(kind, total, rem):
            let r = rem - input.dt
            if r <= 0 {
                phase = .working
                resetWork()
                return [.breakFinished(kind: kind)]
            }
            phase = .onBreak(kind: kind, total: total, remaining: r)
            return []

        case .working:
            var events: [EngineEvent] = []
            if input.idleSeconds >= config.idleReset {
                if !idleHandled {
                    idleHandled = true
                    if workElapsed > 0 || extra != 0 {
                        resetWork()
                        events.append(.idleReset(idleSeconds: input.idleSeconds))
                    }
                }
                return events
            }
            idleHandled = false

            if input.paused {
                wasPaused = true
                return events
            }
            if wasPaused {
                wasPaused = false
                if remaining < config.postPauseGrace {
                    workElapsed = max(0, target - config.postPauseGrace)
                    reminderSent = false
                }
            }

            workElapsed += min(max(input.dt, 0), Self.maxWorkStep)

            if config.reminderLead > 0, !reminderSent, remaining > 0, remaining <= config.reminderLead {
                reminderSent = true
                events.append(.reminder(kind: nextKind, secondsUntil: remaining))
            }
            if remaining <= 0 {
                if input.typing && typingDeferred < config.maxTypingDefer {
                    typingDeferred += input.dt
                    return events
                }
                events.append(startBreak(nextKind))
            }
            return events
        }
    }

    /// Start a break immediately. `duration` overrides the configured length.
    @discardableResult
    public mutating func startBreak(_ kind: BreakKind, duration: TimeInterval? = nil) -> EngineEvent {
        let d: TimeInterval
        switch kind {
        case .long:
            d = duration ?? config.longBreak
            shortsSinceLong = 0
        case .short:
            d = duration ?? config.shortBreak
            shortsSinceLong += 1
        case .custom:
            d = duration ?? config.shortBreak
        }
        phase = .onBreak(kind: kind, total: d, remaining: d)
        return .breakStarted(kind: kind, duration: d)
    }

    /// Skip the current break. Next break comes after a full work interval.
    public mutating func skipBreak() -> EngineEvent? {
        guard case let .onBreak(kind, _, _) = phase else { return nil }
        phase = .working
        resetWork()
        return .breakSkipped(kind: kind)
    }

    /// End the break now, counting it as taken.
    public mutating func finishBreak() -> EngineEvent? {
        guard case let .onBreak(kind, _, _) = phase else { return nil }
        phase = .working
        resetWork()
        return .breakFinished(kind: kind)
    }

    /// Push the next break back. From a break, the same kind of break returns after `seconds`.
    public mutating func snooze(_ seconds: TimeInterval) -> EngineEvent {
        if case let .onBreak(kind, _, _) = phase {
            phase = .working
            switch kind {
            case .long: shortsSinceLong = max(config.longBreakEvery, 1)
            case .short: shortsSinceLong = max(0, shortsSinceLong - 1)
            case .custom: break
            }
            workElapsed = 0
            extra = seconds - config.workInterval
        } else {
            extra += seconds
        }
        reminderSent = false
        typingDeferred = 0
        return .snoozed(seconds: seconds)
    }

    /// Restart the work timer from zero.
    public mutating func resetWork() {
        workElapsed = 0
        extra = 0
        reminderSent = false
        typingDeferred = 0
    }

    public mutating func resetCycle() {
        if isOnBreak { phase = .working }
        resetWork()
        shortsSinceLong = 0
    }

    public mutating func restore(workElapsed: TimeInterval, shortsSinceLong: Int) {
        self.workElapsed = max(0, min(workElapsed, config.workInterval))
        self.shortsSinceLong = max(0, shortsSinceLong)
    }
}
