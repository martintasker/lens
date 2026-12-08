/// User-adjustable options. Pure value type so it is easy to test and persist.
struct Settings: Equatable {
    /// "Neutral" mode: turn the (upside-down) camera image round by 180 degrees.
    var rotate180 = true
    var invert = false
    /// Debug overlay (page outline etc.).
    var debugOverlay = false

    static let defaults = Settings()

    /// Applies the toggle/reset part of an action. Returns a short description of
    /// the new state for on-screen display, or nil if the action is not a setting.
    mutating func apply(_ action: Action) -> String? {
        switch action {
        case .toggleRotate180: rotate180.toggle(); return "Rotate 180°: \(rotate180 ? "on" : "off")"
        case .toggleInvert:    invert.toggle();    return "Invert: \(invert ? "on" : "off")"
        case .toggleDebug:     debugOverlay.toggle(); return "Debug overlay: \(debugOverlay ? "on" : "off")"
        case .reset:           self = .defaults;   return "Reset to defaults"
        default:               return nil
        }
    }

    // MARK: Persistence (plain dictionary, so UserDefaults can hold it)

    var dictionary: [String: Bool] { ["rotate180": rotate180, "invert": invert, "debugOverlay": debugOverlay] }

    init() {}

    init(dictionary: [String: Bool]) {
        self.init()
        rotate180 = dictionary["rotate180"] ?? rotate180
        invert = dictionary["invert"] ?? invert
        debugOverlay = dictionary["debugOverlay"] ?? debugOverlay
    }
}
