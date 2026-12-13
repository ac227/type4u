import Foundation

/// Input mode, shared by every input session and the menu bar.
///
/// - `mixed`: Chinese and English together — letters compose pinyin, and the
///   bundled English lexicon also suggests words (中英混合).
/// - `english`: every key goes straight to the app (纯英文, letters/digits).
///
/// Each client app gets its own `InputController`, so the mode cannot live in
/// one controller instance: it is persisted in `UserDefaults` and broadcast
/// through `didChangeNotification` whenever it changes.
enum InputMode: String {
    case mixed = "zh"
    case english = "en"

    static let defaultsKey = "type4u.inputMode"
    static let didChangeNotification = Notification.Name("type4u.inputModeDidChange")

    /// Current mode. Mixed Chinese/English is the default.
    static var current: InputMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
                  let mode = InputMode(rawValue: raw) else { return .mixed }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }

    var label: String {
        switch self {
        case .mixed: return "中英"
        case .english: return "英"
        }
    }

    var toggled: InputMode {
        self == .mixed ? .english : .mixed
    }
}
