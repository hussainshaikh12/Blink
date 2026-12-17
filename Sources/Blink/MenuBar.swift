import AppKit
import SwiftUI
import Combine
import BlinkCore

@MainActor
final class StatusItemController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let controller: AppController
    private var cancellables = Set<AnyCancellable>()

    init(controller: AppController) {
        self.controller = controller
        super.init()
        // Lets macOS and menu bar managers (Ice, Bartender) remember where the user put the icon.
        item.autosaveName = "BlinkStatusItem"
        item.behavior = []

        let host = NSHostingController(rootView: MenuView(close: { [weak popover] in popover?.performClose(nil) })
            .environmentObject(controller)
            .environmentObject(controller.stats))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient

        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }

        controller.objectWillChange
            .merge(with: controller.prefsStore.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        refresh()
    }

    private func refresh() {
        guard let button = item.button else { return }
        let image = NSImage(systemSymbolName: controller.menuSymbol, accessibilityDescription: "Blink")
        image?.isTemplate = true
        button.image = image
        let title = controller.prefs.showTimerInMenuBar ? controller.menuTitle : ""
        button.title = title.isEmpty ? "" : " " + title
        button.toolTip = controller.pauseReason ?? "Next break in \(DurationFormat.clock(controller.engine.remaining))"
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showQuickMenu()
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showQuickMenu() {
        let menu = NSMenu()
        func add(_ title: String, _ key: String = "", _ action: @escaping () -> Void) {
            let i = ClosureMenuItem(title: title, keyEquivalent: key, action: action)
            menu.addItem(i)
        }
        add("Take a Break Now") { [weak controller] in controller?.takeBreak(.short) }
        add("Take a Long Break") { [weak controller] in controller?.takeBreak(.long) }
        add("Snooze 5 Minutes") { [weak controller] in controller?.snooze(300) }
        menu.addItem(.separator())
        if controller.manualPauseUntil != nil {
            add("Resume") { [weak controller] in controller?.resume() }
        } else {
            add("Pause for 1 Hour") { [weak controller] in controller?.pause(for: 3600) }
        }
        add("Reset Timer") { [weak controller] in controller?.resetTimer() }
        menu.addItem(.separator())
        add("Settings…", ",") { [weak controller] in controller?.openSettings() }
        add("Quit Blink", "q") { NSApp.terminate(nil) }

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, keyEquivalent: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

struct MenuView: View {
    @EnvironmentObject var controller: AppController
    @EnvironmentObject var stats: StatsStore
    let close: () -> Void

    var body: some View {
        let today = stats.today
        let work = controller.prefs.workMinutes * 60
        VStack(alignment: .leading, spacing: 14) {
            header

            statusCard

            HStack(spacing: 8) {
                Button { controller.takeBreak(.short); close() } label: {
                    Label("Break now", systemImage: "eye").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(controller.isOnBreak)

                Menu {
                    Button("Long break (\(DurationFormat.short(controller.prefs.longBreakMinutes * 60)))") { controller.takeBreak(.long); close() }
                    Divider()
                    ForEach([60.0, 120, 300, 600, 900], id: \.self) { s in
                        Button("\(DurationFormat.short(s)) break") { controller.takeBreak(.custom, duration: s); close() }
                    }
                } label: { Text("More") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(controller.isOnBreak)
            }

            HStack(spacing: 8) {
                if controller.manualPauseUntil != nil {
                    Button { controller.resume() } label: { Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity) }
                } else {
                    Menu {
                        Button("For 30 minutes") { controller.pause(for: 1800) }
                        Button("For 1 hour") { controller.pause(for: 3600) }
                        Button("For 2 hours") { controller.pause(for: 7200) }
                        Button("Until tomorrow") { controller.pauseUntilTomorrow() }
                        Divider()
                        Button("Until I resume") { controller.pause(for: nil) }
                    } label: { Label("Pause", systemImage: "pause.fill") }
                    .frame(maxWidth: .infinity)
                }
                Button { controller.snooze(300) } label: { Label("+5 min", systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity) }
                    .disabled(!controller.canSnooze || controller.isPaused)
                Button { controller.resetTimer() } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("Reset timer")
            }
            .controlSize(.regular)

            Divider()

            Text("Today").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                stat(DurationFormat.short(today.screenTime), "Screen time")
                stat("\(today.breaksTaken)", "Breaks")
                stat(DurationFormat.short(today.longestSession(current: stats.currentSession)), "Longest")
                stat("\(today.score(workInterval: work, current: stats.currentSession))", "Score")
            }

            Divider()

            HStack {
                Button("Settings…") { close(); controller.openSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var header: some View {
        HStack {
            Image(systemName: "eye.circle.fill").font(.title2).foregroundStyle(.tint)
            Text("Blink").font(.headline)
            Spacer()
        }
    }

    @ViewBuilder
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.isOnBreak {
                Text("On a break").font(.subheadline).foregroundStyle(.secondary)
                Text(DurationFormat.clock(controller.engine.breakRemaining))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
            } else if let reason = controller.pauseReason {
                Label(reason, systemImage: "pause.circle").font(.subheadline).foregroundStyle(.secondary)
                Text(DurationFormat.clock(controller.engine.remaining))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text(controller.engine.nextKind == .long ? "Next long break in" : "Next break in")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(DurationFormat.clock(controller.engine.remaining))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
            }
            ProgressView(value: progress).progressViewStyle(.linear)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private var progress: Double {
        if controller.isOnBreak { return controller.engine.breakProgress }
        let t = controller.engine.target
        return t > 0 ? min(1, controller.engine.workElapsed / t) : 0
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.body, design: .rounded).weight(.semibold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
