import AppKit
@preconcurrency import ApplicationServices

/// Only check the running build. A previous build can still be listed in System Settings.
struct MacPermissions: Equatable {
    let accessibility: Bool
    let screenRecording: Bool

    static func current() -> Self {
        Self(accessibility: AXIsProcessTrusted(), screenRecording: CGPreflightScreenCaptureAccess())
    }

    enum Kind: CaseIterable {
        case accessibility, screenRecording

        var name: String {
            switch self {
            case .accessibility: "Accessibility"
            case .screenRecording: "Screen recording"
            }
        }

        var settingsURL: URL {
            let pane = self == .accessibility ? "Accessibility" : "ScreenCapture"
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)!
        }

        @MainActor func openSettings() {
            // Requests only belong on a click. Never prompt during status refresh.
            if !MacPermissions.current().allows(self) {
                switch self {
                case .accessibility:
                    let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                    _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
                case .screenRecording:
                    _ = CGRequestScreenCaptureAccess()
                }
            }
            NSWorkspace.shared.open(settingsURL)
        }
    }

    func allows(_ kind: Kind) -> Bool {
        switch kind {
        case .accessibility: accessibility
        case .screenRecording: screenRecording
        }
    }
}
