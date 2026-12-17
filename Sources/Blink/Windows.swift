import AppKit
import SwiftUI
import BlinkCore

/// Hosting view that reacts to the first click even when its window isn't key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func activeScreen() -> NSScreen {
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
}

// MARK: - Break overlay

final class BreakWindow: NSWindow {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape?() } // Esc
    }
}

@MainActor
final class BreakOverlayController {
    private var windows: [BreakWindow] = []
    private var lastEscape: Date?

    func show(controller: AppController) {
        hide(animated: false)
        let prefs = controller.prefs
        let screens = prefs.showOnAllScreens ? NSScreen.screens : [activeScreen()]

        for (i, screen) in screens.enumerated() {
            let w = BreakWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.sharingType = .none
            let view = BreakView(wallpaper: NSWorkspace.shared.desktopImageURL(for: screen), isPrimary: i == 0)
                .environmentObject(controller)
            w.contentView = FirstMouseHostingView(rootView: view)
            w.onEscape = { [weak self, weak controller] in
                guard let self, let controller else { return }
                let now = Date()
                if let last = self.lastEscape, now.timeIntervalSince(last) < 1 {
                    controller.requestSkipFromKeyboard()
                    self.lastEscape = nil
                } else {
                    self.lastEscape = now
                }
            }
            w.alphaValue = 0
            w.orderFrontRegardless()
            windows.append(w)
        }

        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.8
            for w in windows { w.animator().alphaValue = 1 }
        }
    }

    func hide(animated: Bool = true) {
        let closing = windows
        windows = []
        guard !closing.isEmpty else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.5
                for w in closing { w.animator().alphaValue = 0 }
            }, completionHandler: {
                for w in closing { w.orderOut(nil) }
            })
        } else {
            for w in closing { w.orderOut(nil) }
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .fullScreenUI
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct BreakBackgroundView: View {
    let style: BreakBackground
    let wallpaper: URL?

    var body: some View {
        switch style {
        case .blur:
            ZStack {
                VisualEffect(material: .fullScreenUI)
                Color.black.opacity(0.35)
            }
        case .wallpaper:
            ZStack {
                Color.black
                if let wallpaper, let img = NSImage(contentsOf: wallpaper) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).blur(radius: 40).opacity(0.9)
                }
                Color.black.opacity(0.35)
            }
        case .gradient:
            LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.30), Color(red: 0.20, green: 0.32, blue: 0.38), Color(red: 0.12, green: 0.22, blue: 0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .aurora:
            AuroraView()
        }
    }
}

struct AuroraView: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate / 8
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack {
                    Color(red: 0.03, green: 0.05, blue: 0.10)
                    blob(Color(red: 0.15, green: 0.75, blue: 0.60), x: 0.3 + 0.2 * sin(t), y: 0.4 + 0.15 * cos(t * 1.3), w: w, h: h)
                    blob(Color(red: 0.35, green: 0.30, blue: 0.90), x: 0.7 + 0.2 * cos(t * 0.8), y: 0.5 + 0.2 * sin(t * 1.1), w: w, h: h)
                    blob(Color(red: 0.10, green: 0.45, blue: 0.85), x: 0.5 + 0.25 * sin(t * 0.6), y: 0.7 + 0.1 * cos(t), w: w, h: h)
                }
            }
        }
    }

    private func blob(_ c: Color, x: Double, y: Double, w: CGFloat, h: CGFloat) -> some View {
        Circle()
            .fill(c.opacity(0.55))
            .frame(width: w * 0.6, height: w * 0.6)
            .blur(radius: w * 0.12)
            .position(x: w * x, y: h * y)
    }
}

struct BreakView: View {
    @EnvironmentObject var controller: AppController
    let wallpaper: URL?
    let isPrimary: Bool
    @State private var appeared = false

    private var kind: BreakKind {
        if case let .onBreak(k, _, _) = controller.engine.phase { return k }
        return .short
    }

    var body: some View {
        let prefs = controller.prefs
        ZStack {
            BreakBackgroundView(style: prefs.background, wallpaper: wallpaper)
                .ignoresSafeArea()

            VStack(spacing: 28) {
                Text(kind == .long ? "LONG BREAK" : "SHORT BREAK")
                    .font(.system(size: 13, weight: .semibold)).tracking(3)
                    .foregroundStyle(.white.opacity(0.6))

                Text(kind == .long ? "Time to step away" : "Look away from your screen")
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text(controller.breakMessage)
                    .font(.system(size: 20))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 640)

                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: controller.engine.breakProgress)
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: controller.engine.breakProgress)
                    Text(DurationFormat.clock(controller.engine.breakRemaining))
                        .font(.system(size: 46, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .frame(width: 180, height: 180)
                .padding(.top, 8)

                if isPrimary { controls(prefs) }
            }
            .padding(60)
            .scaleEffect(appeared ? 1 : 0.96)
            .opacity(appeared ? 1 : 0)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.8)) { appeared = true } }
    }

    @ViewBuilder
    private func controls(_ prefs: Preferences) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                if controller.canEndEarly {
                    pill("Done", primary: true) { controller.skipBreak() }
                } else if prefs.skipDifficulty != .hardcore {
                    pill("Skip", primary: false) { controller.skipBreak() }
                        .disabled(!controller.canSkipNow)
                        .opacity(controller.canSkipNow ? 1 : 0.4)
                }
                if prefs.skipDifficulty != .hardcore && controller.canSnooze {
                    pill("+1 min") { controller.snooze(60) }
                    pill("+5 min") { controller.snooze(300) }
                }
            }
            if prefs.skipDifficulty != .hardcore {
                Group {
                    if let left = controller.snoozesLeft { Text("\(left) snoozes left today · ") + Text("Press ⎋ twice to skip") }
                    else { Text("Press ⎋ twice to skip") }
                }
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func pill(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 20).padding(.vertical, 9)
                .foregroundStyle(primary ? .black : .white)
                .background(Capsule().fill(primary ? Color.white : Color.white.opacity(0.15)))
                .overlay(Capsule().stroke(.white.opacity(0.25), lineWidth: primary ? 0 : 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pre-break reminder

@MainActor
final class ReminderPanelController {
    private var panel: NSPanel?
    private var hideAt: Date?

    func show(controller: AppController, kind: BreakKind, visibleFor: TimeInterval) {
        hide()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 120),
                        styleMask: [.nonactivatingPanel, .borderless],
                        backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.sharingType = .none
        let host = FirstMouseHostingView(rootView: ReminderView(kind: kind, onClose: { [weak self] in self?.hide() })
            .environmentObject(controller))
        host.setFrameSize(host.fittingSize)
        p.contentView = host
        p.setContentSize(host.fittingSize)

        let vf = activeScreen().visibleFrame
        let size = p.frame.size
        p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 16, y: vf.maxY - size.height - 12))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; p.animator().alphaValue = 1 }
        panel = p
        hideAt = Date().addingTimeInterval(visibleFor)
    }

    func tick() {
        if let hideAt, Date() >= hideAt { hide() }
    }

    func hide() {
        hideAt = nil
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 },
                                             completionHandler: { p.orderOut(nil) })
    }
}

struct ReminderView: View {
    @EnvironmentObject var controller: AppController
    let kind: BreakKind
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: kind == .long ? "figure.walk" : "eye")
                    .font(.system(size: 15, weight: .semibold))
                Text(kind == .long ? "Long break" : "Eye break")
                    .font(.system(size: 13, weight: .semibold))
                Text("in \(DurationFormat.clock(controller.engine.remaining))")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("Start now") { controller.takeBreak(kind); onClose() }
                    .buttonStyle(.borderedProminent)
                if controller.canSnooze {
                    Button("+1m") { controller.snooze(60) }
                    Button("+5m") { controller.snooze(300) }
                    Button("+15m") { controller.snooze(900) }
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
        .background(VisualEffect(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.12)))
    }
}

// MARK: - Wellness nudge (blink, posture, water…)

@MainActor
final class WellnessPanelController {
    private var panels: [NSPanel] = []

    func show(_ reminder: WellnessReminder, allScreens: Bool) {
        for p in panels { p.orderOut(nil) }
        panels = []
        let screens = allScreens ? NSScreen.screens : [activeScreen()]
        for screen in screens {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.ignoresMouseEvents = true
            p.hasShadow = true
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.sharingType = .none
            let host = NSHostingView(rootView: WellnessPill(reminder: reminder))
            p.contentView = host
            p.setContentSize(host.fittingSize)
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: vf.midX - p.frame.width / 2, y: vf.maxY - p.frame.height - 14))
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.35; p.animator().alphaValue = 1 }
            panels.append(p)
        }
        let shown = panels
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.6
                for p in shown { p.animator().alphaValue = 0 }
            }, completionHandler: { for p in shown { p.orderOut(nil) } })
        }
    }
}

struct WellnessPill: View {
    let reminder: WellnessReminder
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: reminder.symbol).font(.system(size: 16, weight: .semibold))
            Text(reminder.title).font(.system(size: 14, weight: .medium))
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(VisualEffect(material: .hudWindow))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.15)))
        .padding(6)
    }
}
