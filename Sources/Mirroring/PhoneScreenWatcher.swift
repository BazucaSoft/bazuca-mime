import Foundation

/// Watches the phone's screen for what mirroring has to work around, once a second while mirroring (filtered on the
/// phone, so little comes back):
/// - whether the phone is awake: waking turns its screen back on, which the app may have turned off;
/// - the lock screen, and the fingerprint prompt apps show: the fingerprint sensor is under the screen, so the screen
///   has to be on for them;
/// - protected windows (FLAG_SECURE: the fingerprint prompt, banking apps, some lock screens): Android leaves them out
///   of every screen capture, so the mirror turns black there;
/// - whether the app in front lets the phone turn (the home screen and many apps keep it upright).
final class PhoneScreenWatcher {
    struct State: Equatable {
        var awake = true
        var locked = false       // the lock screen, asking for a fingerprint, PIN or pattern
        var fingerprint = false  // the system's fingerprint prompt (an app asked to confirm it's you)
        var hidden = false       // the window in front protects its screen: black in the mirror
        var canRotate = true     // the app in front doesn't fix its orientation

        /// The screen has to be on, whatever the app's own setting: for the fingerprint sensor and the PIN pad, and
        /// for protected screens, which can only be seen and used on the phone itself.
        var needsScreen: Bool { awake && (locked || fingerprint || hidden) }

        /// What to say over the black picture, if anything.
        var notice: Notice? {
            if !awake { return .asleep }  // Android stops drawing: the mirror is black
            if fingerprint { return .fingerprint }
            if locked { return .locked }  // unlocking happens on the phone: its screen is on for it
            return hidden ? .hidden : nil
        }
    }

    enum Notice { case asleep, fingerprint, locked, hidden }

    /// Called on the main thread with the new state and the one before.
    var onChange: ((State, State) -> Void)?
    private(set) var state = State()
    private var timer: DispatchSourceTimer?
    private var looking = false

    func start() {
        state = State()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.look() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private static let command = "dumpsys power | grep -m1 mWakefulness=; "
        + "dumpsys window | grep -E 'mCurrentFocus=|isKeyguardShowing='; "
        + "dumpsys window displays | grep -E 'Display: mDisplayId=|mCurrentAppOrientation='; "
        + "dumpsys window windows | grep -E '^  Window #|^      fl=|isVisible='"

    private func look() {
        guard !looking else { return }  // the phone is slow to answer: no pile-up
        looking = true
        ADB.queue.async { [weak self] in
            let state = ADB.shell(Self.command).map(Self.state(from:))
            DispatchQueue.main.async {
                guard let self else { return }
                self.looking = false
                guard let state, state != self.state, self.timer != nil else { return }
                let before = self.state
                self.state = state
                note("Phone screen: \(state.awake ? "awake" : "asleep")\(state.locked ? ", locked" : "")"
                     + "\(state.fingerprint ? ", fingerprint prompt" : "")\(state.hidden ? ", protected" : "")"
                     + "\(state.canRotate ? "" : ", fixed orientation").")
                self.onChange?(state, before)
            }
        }
    }

    /// From lines like
    ///       mWakefulness=Awake
    ///       mCurrentFocus=Window{2cc690d u0 com.example/com.example.MainActivity}
    ///         isKeyguardShowing=true
    ///       Display: mDisplayId=0 (organized)
    ///         mCurrentAppOrientation=SCREEN_ORIENTATION_NOSENSOR
    ///       Window #3 Window{d8a46d0 u0 BiometricPrompt}:
    ///           fl=NOT_FOCUSABLE SECURE …
    ///         isVisible=true
    /// The orientations an app can ask for that still let the phone turn (the rest fix it upright or sideways).
    private static let rotatable: Set<String> = ["UNSPECIFIED", "UNSET", "USER", "SENSOR", "FULL_SENSOR", "FULL_USER", "BEHIND"]

    static func state(from text: String) -> State {
        func name(_ line: Substring) -> String? {
            guard let open = line.range(of: " u0 "), let close = line.range(of: "}", range: open.upperBound..<line.endIndex)
            else { return nil }
            return String(line[open.upperBound..<close.lowerBound])
        }
        var s = State()
        var focus: String?
        var display: Substring = ""
        var windows: [(name: String, secure: Bool, visible: Bool)] = []
        for line in text.split(separator: "\n") {
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("mWakefulness=") {
                s.awake = trimmed == "mWakefulness=Awake"
            } else if trimmed.hasPrefix("isKeyguardShowing=true") {
                s.locked = true  // one line per display; any will do
            } else if trimmed.hasPrefix("Display: mDisplayId=") {
                display = trimmed.dropFirst("Display: mDisplayId=".count).prefix { $0.isNumber }
            } else if trimmed.hasPrefix("mCurrentAppOrientation="), display == "0" {  // the phone's own screen
                s.canRotate = rotatable.contains(String(trimmed.dropFirst("mCurrentAppOrientation=SCREEN_ORIENTATION_".count)))
            } else if trimmed.hasPrefix("mCurrentFocus=Window") {
                focus = name(line) ?? focus  // one per display; the phone's own is the one with a window
            } else if trimmed.hasPrefix("Window #"), let n = name(line) {
                windows.append((n, false, false))
            } else if trimmed.hasPrefix("fl="), !windows.isEmpty {
                windows[windows.count - 1].secure = trimmed.split(separator: " ").contains { $0 == "SECURE" || $0 == "fl=SECURE" }
            } else if trimmed.hasPrefix("isVisible="), !windows.isEmpty {
                windows[windows.count - 1].visible = trimmed == "isVisible=true"
            }
        }
        s.fingerprint = windows.contains { $0.name.contains("BiometricPrompt") && $0.visible }
        s.hidden = focus.map { f in windows.contains { $0.name == f && $0.secure } } ?? false
        return s
    }
}
