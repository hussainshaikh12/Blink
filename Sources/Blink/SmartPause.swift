import AppKit
import CoreAudio
import CoreMediaIO
import IOKit.pwr_mgt
import Darwin

/// Seconds since the last user input. No permissions needed.
enum SystemIdle {
    static var seconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static var secondsSinceKeyOrDrag: TimeInterval {
        min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDragged))
    }
}

/// Camera / microphone "in use by any process" checks. These read device state only;
/// they never open the camera or mic, so no permission prompt appears.
enum MediaDevices {
    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &devices) == noErr else { return false }

        for device in devices {
            var runAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var running: UInt32 = 0
            var outSize: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &runAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &outSize, &running) == noErr,
               running != 0 {
                return true
            }
        }
        return false
    }

    static func microphoneInUse() -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &devices) == noErr else { return false }

        for device in devices {
            var streamsAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                         mScope: kAudioDevicePropertyScopeInput,
                                                         mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streamsAddr, 0, nil, &streamSize) == noErr, streamSize > 0 else { continue }

            var runAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &runAddr, 0, nil, &runSize, &running) == noErr, running != 0 {
                return true
            }
        }
        return false
    }
}

/// Video players (browsers, IINA, VLC, QuickTime, Zoom…) hold a "keep the display awake"
/// power assertion while playing. We look for those.
enum VideoDetector {
    private static let displayAssertionTypes: Set<String> = ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]

    /// Returns a human-readable name of something playing video, or nil.
    static func playing(mode: VideoMode, exclusions: [String]) -> String? {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let dict = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return nil
        }
        let me = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication

        for (pidNumber, assertions) in dict {
            let pid = pid_t(pidNumber.int32Value)
            guard pid != me else { continue }
            guard assertions.contains(where: { displayAssertionTypes.contains(($0["AssertType"] as? String) ?? "") }) else { continue }

            let path = processPath(pid)
            let app = NSRunningApplication(processIdentifier: pid)
            let names = [app?.localizedName, app?.bundleIdentifier, (path as NSString?)?.lastPathComponent, owningAppName(path)]
                .compactMap { $0?.lowercased() }
            if names.contains(where: { n in exclusions.contains(where: { n.contains($0) }) }) { continue }

            let display = app?.localizedName ?? owningAppName(path) ?? "Video"
            switch mode {
            case .anyApp:
                return display
            case .frontmostOnly:
                guard let front else { continue }
                if front.processIdentifier == pid { return display }
                if let bundlePath = front.bundleURL?.path, let path, path.hasPrefix(bundlePath) { return front.localizedName ?? display }
                // Safari & other WebKit apps play video in a shared system process.
                if let path, path.contains("WebKit"), let id = front.bundleIdentifier,
                   id.contains("Safari") || id.contains("WebKit") || id.contains("orion") {
                    return front.localizedName ?? display
                }
            }
        }
        return nil
    }

    static func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// "/Applications/Google Chrome.app/Contents/Frameworks/…Helper.app/…" -> "Google Chrome"
    static func owningAppName(_ path: String?) -> String? {
        guard let path, let r = path.range(of: ".app/") else { return nil }
        return (String(path[..<r.lowerBound]) as NSString).lastPathComponent
    }
}

enum WindowInspector {
    /// True when the app has a normal-level window covering a whole screen.
    static func isFullscreen(_ app: NSRunningApplication) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let sizes = NSScreen.screens.map { $0.frame.size }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: b) else { continue }
            if sizes.contains(where: { abs($0.width - rect.width) < 2 && abs($0.height - rect.height) < 2 }) {
                return true
            }
        }
        return false
    }

    static func isGame(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL, let info = Bundle(url: url)?.infoDictionary else { return false }
        let category = (info["LSApplicationCategoryType"] as? String) ?? ""
        return category.contains("games")
    }
}

struct SmartPauseDetector {
    /// A short reason when breaks should be held off right now, else nil.
    func detect(_ p: Preferences) -> String? {
        if p.pauseOnCamera && MediaDevices.cameraInUse() { return "Camera in use" }
        if p.pauseOnMicrophone && MediaDevices.microphoneInUse() { return "Microphone in use" }

        let front = NSWorkspace.shared.frontmostApplication

        for focus in p.focusApps {
            switch focus.mode {
            case .running:
                if !NSRunningApplication.runningApplications(withBundleIdentifier: focus.bundleID).isEmpty { return focus.name }
            case .foreground:
                if front?.bundleIdentifier == focus.bundleID { return focus.name }
            case .foregroundFullscreen:
                if let front, front.bundleIdentifier == focus.bundleID, WindowInspector.isFullscreen(front) { return focus.name }
            }
        }

        if let front, p.pauseOnFullscreenGames || p.pauseOnAnyFullscreen,
           front.bundleIdentifier != Bundle.main.bundleIdentifier,
           WindowInspector.isFullscreen(front),
           p.pauseOnAnyFullscreen || WindowInspector.isGame(front) {
            return "\(front.localizedName ?? "App") is fullscreen"
        }

        if p.pauseOnVideo, let name = VideoDetector.playing(mode: p.videoMode, exclusions: p.videoExclusionList) {
            return "Video in \(name)"
        }
        return nil
    }
}
