import AppKit
import Carbon

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let prefs = PrefsStore()
    let stats = StatsStore()
    lazy var controller = AppController(prefs: prefs, stats: stats)
    private var statusItem: StatusItemController?
    private var keepAlive: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Blink is a windowless menu bar app, which macOS treats as "safe to quit"
        // (Automatic Termination) and may silently close to free memory. It also
        // App-Naps background apps, which delays timers. Opt out of all of these.
        let info = ProcessInfo.processInfo
        info.disableAutomaticTermination("Blink schedules breaks in the background")
        info.disableSuddenTermination()
        keepAlive = info.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .automaticTerminationDisabled, .suddenTerminationDisabled],
                                       reason: "Blink schedules breaks in the background")

        controller.start()
        statusItem = StatusItemController(controller: controller)

        let mods = UInt32(cmdKey | optionKey | controlKey)
        HotKeys.register(keyCode: UInt32(kVK_ANSI_B), modifiers: mods) { [weak self] in self?.controller.takeBreak(.short) }
        HotKeys.register(keyCode: UInt32(kVK_ANSI_L), modifiers: mods) { [weak self] in self?.controller.takeBreak(.long) }
        HotKeys.register(keyCode: UInt32(kVK_ANSI_P), modifiers: mods) { [weak self] in
            guard let c = self?.controller else { return }
            c.manualPauseUntil == nil ? c.pause(for: nil) : c.resume()
        }

        if !UserDefaults.standard.bool(forKey: "didOnboard") {
            UserDefaults.standard.set(true, forKey: "didOnboard")
            controller.openSettings()
        }
    }

    /// Opening Blink again (Finder, Spotlight, Launchpad) while it's running shows Settings,
    /// so it never looks like nothing happened, e.g. when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.openSettings()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { controller.handle(url: url) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }
}

/// Global shortcuts via Carbon hot keys (no Accessibility permission required).
enum HotKeys {
    nonisolated(unsafe) private static var handlers: [UInt32: () -> Void] = [:]
    nonisolated(unsafe) private static var refs: [EventHotKeyRef] = []
    nonisolated(unsafe) private static var installed = false
    nonisolated(unsafe) private static var nextID: UInt32 = 1

    static func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { HotKeys.handlers[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x424C_4E4B), id: id) // "BLNK"
        if RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            refs.append(ref)
            handlers[id] = handler
        }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
