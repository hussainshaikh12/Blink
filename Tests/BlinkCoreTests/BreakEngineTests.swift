import Testing
@testable import BlinkCore

private func run(_ e: inout BreakEngine, seconds: Int, input: TickInput = TickInput(dt: 1)) -> [EngineEvent] {
    var all: [EngineEvent] = []
    for _ in 0..<seconds { all += e.tick(input) }
    return all
}

@Test func startsBreakAfterWorkInterval() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, shortBreak: 10, reminderLead: 0))
    #expect(run(&e, seconds: 59).isEmpty)
    #expect(e.tick(TickInput(dt: 1)) == [.breakStarted(kind: .short, duration: 10)])
    #expect(e.isOnBreak)
}

@Test func breakFinishesAndTimerRestarts() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, shortBreak: 10, reminderLead: 0))
    _ = run(&e, seconds: 60)
    let events = run(&e, seconds: 10)
    #expect(events == [.breakFinished(kind: .short)])
    #expect(e.phase == .working)
    #expect(e.remaining == 60)
}

@Test func remindsBeforeBreakOnce() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, shortBreak: 10, reminderLead: 15))
    let events = run(&e, seconds: 50)
    #expect(events == [.reminder(kind: .short, secondsUntil: 15)])
}

@Test func longBreakEveryN() {
    var e = BreakEngine(config: EngineConfig(workInterval: 10, shortBreak: 2, longBreak: 5, longBreakEvery: 2, reminderLead: 0))
    var kinds: [BreakKind] = []
    for _ in 0..<60 {
        for ev in e.tick(TickInput(dt: 1)) {
            if case let .breakStarted(k, _) = ev { kinds.append(k) }
        }
    }
    #expect(Array(kinds.prefix(3)) == [.short, .short, .long])
}

@Test func pauseStopsTheClock() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, reminderLead: 0, postPauseGrace: 0))
    _ = run(&e, seconds: 10)
    _ = run(&e, seconds: 100, input: TickInput(dt: 1, paused: true))
    #expect(e.workElapsed == 10)
}

@Test func graceAfterPause() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, reminderLead: 0, postPauseGrace: 30))
    _ = run(&e, seconds: 55)
    _ = e.tick(TickInput(dt: 1, paused: true))
    _ = e.tick(TickInput(dt: 1))
    #expect(e.remaining >= 28)
}

@Test func idleCountsAsBreak() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, reminderLead: 0, idleReset: 120))
    _ = run(&e, seconds: 30)
    let events = e.tick(TickInput(dt: 1, idleSeconds: 120))
    #expect(events == [.idleReset(idleSeconds: 120)])
    #expect(e.workElapsed == 0)
    #expect(e.tick(TickInput(dt: 1, idleSeconds: 121)).isEmpty)
}

@Test func typingDefersBreakUpToLimit() {
    var e = BreakEngine(config: EngineConfig(workInterval: 10, shortBreak: 5, reminderLead: 0, maxTypingDefer: 3))
    let typing = TickInput(dt: 1, typing: true)
    _ = run(&e, seconds: 9, input: typing)
    #expect(run(&e, seconds: 3, input: typing).isEmpty)
    #expect(e.tick(typing) == [.breakStarted(kind: .short, duration: 5)])
}

@Test func snoozeFromBreakBringsSameBreakBack() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, shortBreak: 10, longBreak: 30, longBreakEvery: 1, reminderLead: 0))
    _ = run(&e, seconds: 60)   // short
    _ = run(&e, seconds: 10)
    _ = run(&e, seconds: 60)   // long
    #expect(e.phase == .onBreak(kind: .long, total: 30, remaining: 30))
    _ = e.snooze(5)
    #expect(e.remaining == 5)
    _ = run(&e, seconds: 5)
    #expect(e.phase == .onBreak(kind: .long, total: 30, remaining: 30))
}

@Test func snoozeWhileWorkingAddsTime() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, reminderLead: 0))
    _ = run(&e, seconds: 50)
    _ = e.snooze(300)
    #expect(e.remaining == 310)
}

@Test func skipResetsTimer() {
    var e = BreakEngine(config: EngineConfig(workInterval: 60, shortBreak: 10, reminderLead: 0))
    _ = run(&e, seconds: 60)
    #expect(e.skipBreak() == .breakSkipped(kind: .short))
    #expect(e.remaining == 60)
}

@Test func longSleepIsNotCountedAsWork() {
    var e = BreakEngine(config: EngineConfig(workInterval: 600, reminderLead: 0))
    _ = e.tick(TickInput(dt: 3600))
    #expect(e.workElapsed == 5)
}

@Test func scoreIsPerfectWithHealthySessions() {
    #expect(ScreenScore.compute(sessions: [1200, 1100], breaksTaken: 3, breaksSkipped: 0, workInterval: 1200) == 100)
}

@Test func scoreDropsForSkipsAndMarathons() {
    let s = ScreenScore.compute(sessions: [6000], breaksTaken: 1, breaksSkipped: 1, workInterval: 1200)
    #expect(s == 15 + 20)
}

@Test func clockFormatting() {
    #expect(DurationFormat.clock(75) == "1:15")
    #expect(DurationFormat.clock(3725) == "1:02:05")
    #expect(DurationFormat.short(5400) == "1h 30m")
}
