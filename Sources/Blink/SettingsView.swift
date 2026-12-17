import AppKit
import SwiftUI
import Charts
import ServiceManagement
import UniformTypeIdentifiers
import BlinkCore

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(controller: AppController) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView()
                .environmentObject(controller)
                .environmentObject(controller.prefsStore)
                .environmentObject(controller.stats))
            let w = NSWindow(contentViewController: host)
            w.title = "Blink Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 620, height: 560))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            BreaksTab().tabItem { Label("Breaks", systemImage: "eye") }
            SmartPauseTab().tabItem { Label("Smart Pause", systemImage: "pause.circle") }
            WellnessTab().tabItem { Label("Wellness", systemImage: "figure.stand") }
            ScheduleTab().tabItem { Label("Schedule", systemImage: "calendar") }
            StatsTab().tabItem { Label("Stats", systemImage: "chart.bar") }
        }
        .frame(width: 620, height: 560)
    }
}

// MARK: Helpers

private func minutesLabel(_ m: Double) -> String { DurationFormat.short(m * 60) }

struct DurationStepper: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: General

struct GeneralTab: View {
    @EnvironmentObject var store: PrefsStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Show countdown in the menu bar", isOn: $store.prefs.showTimerInMenuBar)
            }

            Section("Presets") {
                ForEach(Preferences.presets) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.name)
                            Text(p.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Use") { store.prefs.apply(p) }
                    }
                }
            }

            Section("Keyboard shortcuts") {
                LabeledContent("Take a break now", value: "⌃⌥⌘B")
                LabeledContent("Take a long break", value: "⌃⌥⌘L")
                LabeledContent("Pause / resume", value: "⌃⌥⌘P")
                LabeledContent("Skip break", value: "⎋ ⎋ on the break screen")
            }

            Section("Automation") {
                Text("Control Blink from Shortcuts, Raycast, Alfred or a script with URLs, e.g. `open blink://break`. Also: `long-break`, `break?seconds=60`, `skip`, `snooze?minutes=5`, `pause?minutes=30`, `resume`, `reset`.")
                    .font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Breaks

struct BreaksTab: View {
    @EnvironmentObject var store: PrefsStore

    var body: some View {
        Form {
            Section("Schedule") {
                DurationStepper(title: "Work for", value: $store.prefs.workMinutes, range: 1...180, step: 1, format: minutesLabel)
                DurationStepper(title: "Short break", value: $store.prefs.shortBreakSeconds, range: 5...900, step: 5, format: DurationFormat.short)
                Toggle("Long breaks", isOn: $store.prefs.longBreakEnabled)
                if store.prefs.longBreakEnabled {
                    DurationStepper(title: "Long break", value: $store.prefs.longBreakMinutes, range: 1...60, step: 1, format: minutesLabel)
                    Stepper("Every \(store.prefs.longBreakEvery) short breaks", value: $store.prefs.longBreakEvery, in: 1...12)
                }
            }

            Section("Before a break") {
                Toggle("Show a reminder before a break", isOn: $store.prefs.showReminder)
                if store.prefs.showReminder {
                    DurationStepper(title: "Remind me", value: $store.prefs.reminderLeadSeconds, range: 5...600, step: 5) { "\(DurationFormat.short($0)) before" }
                    DurationStepper(title: "Keep it visible for", value: $store.prefs.reminderVisibleSeconds, range: 3...120, step: 1, format: DurationFormat.short)
                }
            }

            Section("Break screen") {
                Picker("Skipping", selection: $store.prefs.skipDifficulty) {
                    ForEach(SkipDifficulty.allCases) { Text($0.title).tag($0) }
                }
                if store.prefs.skipDifficulty == .balanced {
                    DurationStepper(title: "Skip unlocks after", value: $store.prefs.skipLockSeconds, range: 1...60, step: 1, format: DurationFormat.short)
                }
                Toggle("Let me end a break early when it's nearly done", isOn: $store.prefs.allowEndEarly)
                Stepper(store.prefs.maxSnoozesPerDay == 0 ? "Snoozes per day: unlimited" : "Snoozes per day: \(store.prefs.maxSnoozesPerDay)",
                        value: $store.prefs.maxSnoozesPerDay, in: 0...50)
                Picker("Background", selection: $store.prefs.background) {
                    ForEach(BreakBackground.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Cover all displays", isOn: $store.prefs.showOnAllScreens)
                Toggle("Turn the display off when a break starts", isOn: $store.prefs.sleepDisplayOnBreak)
                VStack(alignment: .leading) {
                    Text("Your own break messages (one per line, picked at random)")
                    TextEditor(text: $store.prefs.customMessages)
                        .font(.body)
                        .frame(height: 70)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                }
            }

            Section("Sounds") {
                Toggle("Play sounds", isOn: $store.prefs.playSounds)
                if store.prefs.playSounds {
                    soundPicker("Break starts", $store.prefs.startSound)
                    soundPicker("Break ends", $store.prefs.endSound)
                    soundPicker("Reminder", $store.prefs.reminderSound)
                    Slider(value: $store.prefs.volume, in: 0...1) { Text("Volume") }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func soundPicker(_ title: String, _ binding: Binding<String>) -> some View {
        HStack {
            Picker(title, selection: binding) {
                ForEach(Sounds.available, id: \.self) { Text($0).tag($0) }
            }
            Button { Sounds.play(binding.wrappedValue, prefs: store.prefs) } label: { Image(systemName: "play.circle") }
                .buttonStyle(.borderless)
        }
    }
}

// MARK: Smart pause

struct SmartPauseTab: View {
    @EnvironmentObject var store: PrefsStore

    var body: some View {
        Form {
            Section {
                LiveDetectionRow()
            }
            Section("Don't interrupt me when") {
                Toggle("My camera is on (video calls)", isOn: $store.prefs.pauseOnCamera)
                Toggle("My microphone is in use (calls, dictation)", isOn: $store.prefs.pauseOnMicrophone)
                Toggle("I'm watching a video", isOn: $store.prefs.pauseOnVideo)
                if store.prefs.pauseOnVideo {
                    Picker("Detect video", selection: $store.prefs.videoMode) {
                        ForEach(VideoMode.allCases) { Text($0.title).tag($0) }
                    }
                    VStack(alignment: .leading) {
                        Text("Ignore these apps (comma separated)")
                        TextField("", text: $store.prefs.videoExclusions, axis: .vertical).lineLimit(2...4)
                    }
                }
                Toggle("A game is fullscreen", isOn: $store.prefs.pauseOnFullscreenGames)
                Toggle("Any app is fullscreen", isOn: $store.prefs.pauseOnAnyFullscreen)
                Toggle("I'm typing or dragging (holds a due break up to 30 s)", isOn: $store.prefs.deferWhileTyping)
            }

            Section("Focus apps") {
                ForEach($store.prefs.focusApps) { $app in
                    HStack {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                        }
                        Text(app.name)
                        Spacer()
                        Picker("", selection: $app.mode) {
                            ForEach(FocusAppMode.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        Button { store.prefs.focusApps.removeAll { $0.id == app.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add App…", action: addApp)
            }

            Section("After a pause") {
                Picker("Wait before showing a due break", selection: $store.prefs.postPauseGraceSeconds) {
                    Text("Don't wait").tag(0.0)
                    Text("1 minute").tag(60.0)
                    Text("2 minutes").tag(120.0)
                    Text("5 minutes").tag(300.0)
                }
                DurationStepper(title: "Count time away as a break after", value: $store.prefs.idleResetMinutes, range: 1...60, step: 1, format: minutesLabel)
            }
        }
        .formStyle(.grouped)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let b = Bundle(url: url), let id = b.bundleIdentifier, !store.prefs.focusApps.contains(where: { $0.bundleID == id }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            store.prefs.focusApps.append(FocusApp(bundleID: id, name: name))
        }
    }
}

struct LiveDetectionRow: View {
    @EnvironmentObject var controller: AppController
    var body: some View {
        HStack {
            Image(systemName: controller.smartPauseReason == nil ? "checkmark.circle" : "pause.circle.fill")
                .foregroundStyle(controller.smartPauseReason == nil ? Color.secondary : Color.orange)
            Text(controller.smartPauseReason.map { "Breaks on hold: \($0)" } ?? "Nothing detected right now. Breaks run normally.")
        }
    }
}

// MARK: Wellness

struct WellnessTab: View {
    @EnvironmentObject var store: PrefsStore

    var body: some View {
        Form {
            Section {
                Text("Small nudges at the top of the screen between breaks. They disappear on their own.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Reminders") {
                ForEach($store.prefs.wellness) { $r in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $r.enabled).labelsHidden()
                        Image(systemName: r.symbol).frame(width: 20)
                        TextField("", text: $r.title, prompt: Text("Title"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(minWidth: 160, maxWidth: .infinity)
                        Text("every \(minutesLabel(r.intervalMinutes))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 80, alignment: .trailing)
                        Stepper("", value: $r.intervalMinutes, in: 1...240, step: 1)
                            .labelsHidden()
                        Button { store.prefs.wellness.removeAll { $0.id == r.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                if store.prefs.wellness.count < 8 {
                    Menu("Add Reminder") {
                        Button("Stretch") { add("Stretch", "figure.flexibility", 45) }
                        Button("Breathe") { add("Take a deep breath", "wind", 20) }
                        Button("Relax shoulders") { add("Relax your shoulders", "figure.mind.and.body", 25) }
                        Button("Stand up") { add("Stand up for a bit", "figure.walk", 60) }
                        Button("Custom") { add("Reminder", "bell", 30) }
                    }
                    .fixedSize()
                }
            }
            Section {
                Toggle("Play a sound", isOn: $store.prefs.wellnessSounds)
                Toggle("Show on every display", isOn: $store.prefs.wellnessOnAllScreens)
            }
        }
        .formStyle(.grouped)
    }

    private func add(_ title: String, _ symbol: String, _ minutes: Double) {
        store.prefs.wellness.append(WellnessReminder(title: title, symbol: symbol, intervalMinutes: minutes))
    }
}

// MARK: Schedule

struct ScheduleTab: View {
    @EnvironmentObject var store: PrefsStore
    private let days = [(2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat"), (1, "Sun")]

    var body: some View {
        Form {
            Section("Office hours") {
                Toggle("Only run during office hours", isOn: $store.prefs.officeHours.enabled)
                if store.prefs.officeHours.enabled {
                    DatePicker("From", selection: timeBinding(\.startMinutes), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: timeBinding(\.endMinutes), displayedComponents: .hourAndMinute)
                    HStack {
                        ForEach(days, id: \.0) { day in
                            Toggle(day.1, isOn: Binding(
                                get: { store.prefs.officeHours.weekdays.contains(day.0) },
                                set: { on in
                                    if on { store.prefs.officeHours.weekdays.insert(day.0) }
                                    else { store.prefs.officeHours.weekdays.remove(day.0) }
                                }))
                            .toggleStyle(.button)
                        }
                    }
                }
            }
            Section("Run a command") {
                Text("Shell commands run when a break starts and ends. For example `shortcuts run \"Focus Off\"` or `osascript -e 'tell app \"Music\" to pause'`.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("When a break starts", text: $store.prefs.runOnBreakStart)
                TextField("When a break ends", text: $store.prefs.runOnBreakEnd)
            }
        }
        .formStyle(.grouped)
    }

    private func timeBinding(_ key: WritableKeyPath<OfficeHours, Int>) -> Binding<Date> {
        Binding(
            get: {
                let m = store.prefs.officeHours[keyPath: key]
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                store.prefs.officeHours[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

// MARK: Stats

struct StatsTab: View {
    @EnvironmentObject var stats: StatsStore
    @EnvironmentObject var store: PrefsStore
    @State private var confirmReset = false

    var body: some View {
        let work = store.prefs.workMinutes * 60
        let today = stats.today
        let week = stats.lastDays(7)
        Form {
            Section("Today") {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                    GridRow { Text("Screen score"); Text("\(today.score(workInterval: work, current: stats.currentSession)) / 100").bold() }
                    GridRow { Text("Screen time"); Text(DurationFormat.short(today.screenTime)) }
                    GridRow { Text("Breaks taken"); Text("\(today.breaksTaken)  ·  skipped \(today.breaksSkipped)  ·  snoozed \(today.snoozes)") }
                    GridRow { Text("Time away"); Text("\(today.awayBreaks) times") }
                    GridRow { Text("Longest session"); Text(DurationFormat.short(today.longestSession(current: stats.currentSession))) }
                    GridRow { Text("Median session"); Text(DurationFormat.short(today.medianSession())) }
                }
            }
            Section("Last 7 days") {
                Chart(week, id: \.date) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.stats.screenTime / 3600))
                        .foregroundStyle(.tint)
                }
                .chartYAxisLabel("Hours")
                .frame(height: 140)
            }
            Section("Top apps today") {
                let apps = today.apps.sorted { $0.value > $1.value }.prefix(8)
                if apps.isEmpty { Text("No data yet").foregroundStyle(.secondary) }
                ForEach(Array(apps), id: \.key) { app in
                    HStack {
                        Text(app.key)
                        Spacer()
                        Text(DurationFormat.short(app.value)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Text("Stats stay on this Mac in ~/Library/Application Support/Blink.").font(.caption).foregroundStyle(.secondary)
                Button("Reset All Stats…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all stats? This can't be undone.", isPresented: $confirmReset) {
            Button("Delete", role: .destructive) { stats.reset() }
        }
    }
}
