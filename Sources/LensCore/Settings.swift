/// User-adjustable options. Pure value type so it is easy to test and persist.
struct Settings: Equatable {
    /// "Neutral" mode: turn the (upside-down) camera image round by 180 degrees.
    var rotate180 = true
    var invert = false
    /// Page black/white only, everything else grey.
    var binarize = false
    /// Turn the view to follow the page's rotation (within 180 +/- 50 degrees).
    var rectify = false
    /// Show the page flattened (curl and perspective removed).
    var dewarp = false
    /// Which page to show.
    var pageTarget = PageTarget.auto
    /// Debug overlay (page outline etc.).
    var debugOverlay = false

    static let defaults = Settings()

    /// Applies the toggle/reset part of an action. Returns a short description of
    /// the new state for on-screen display, or nil if the action is not a setting.
    mutating func apply(_ action: Action) -> String? {
        switch action {
        case .toggleRotate180: rotate180.toggle(); return "Rotate 180°: \(rotate180 ? "on" : "off")"
        case .toggleInvert:    invert.toggle();    return "Invert: \(invert ? "on" : "off")"
        case .toggleBinarize:  binarize.toggle();  return "Binarize: \(binarize ? "on" : "off")"
        case .toggleRectify:   rectify.toggle();   return "Rectify: \(rectify ? "on" : "off")"
        case .toggleDewarp:    dewarp.toggle();    return "Dewarp: \(dewarp ? "on" : "off")"
        case .pageLeft:        pageTarget = .left;  return "Page: Left"
        case .pageBoth:        pageTarget = .both;  return "Page: Both"
        case .pageRight:       pageTarget = .right; return "Page: Right"
        case .pageAuto:        pageTarget = .auto;  return "Page: Auto"
        case .toggleDebug:     debugOverlay.toggle(); return "Debug overlay: \(debugOverlay ? "on" : "off")"
        case .reset:           self = .defaults;   return "Reset to defaults"
        default:               return nil
        }
    }

    // MARK: Persistence (plain dictionary, so UserDefaults can hold it)

    var dictionary: [String: Any] {
        ["rotate180": rotate180, "invert": invert, "binarize": binarize, "rectify": rectify, "dewarp": dewarp, "debugOverlay": debugOverlay, "pageTarget": pageTarget.rawValue]
    }

    init() {}

    init(dictionary: [String: Any]) {
        self.init()
        rotate180 = dictionary["rotate180"] as? Bool ?? rotate180
        invert = dictionary["invert"] as? Bool ?? invert
        binarize = dictionary["binarize"] as? Bool ?? binarize
        rectify = dictionary["rectify"] as? Bool ?? rectify
        dewarp = dictionary["dewarp"] as? Bool ?? dewarp
        debugOverlay = dictionary["debugOverlay"] as? Bool ?? debugOverlay
        pageTarget = (dictionary["pageTarget"] as? String).flatMap(PageTarget.init(rawValue:)) ?? pageTarget
    }
}
