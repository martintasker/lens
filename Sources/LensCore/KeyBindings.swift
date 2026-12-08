/// Everything the user can trigger from the keyboard.
enum Action: CaseIterable {
    case toggleRotate180, toggleInvert, toggleBinarize, toggleRectify, toggleDewarp
    case cycleCamera, toggleDebug, reset
    case pageLeft, pageBoth, pageRight, pageAuto
    case zoomUp, zoomDown
    case snapshot
}

/// The single place where keys are assigned to actions.
///
/// The right hand stays on the book, so every binding is one unmodified
/// left-hand key from: 1-4, q-r, a-f, z-c. The home row is for the controls used most:
/// a / s / d choose the page (and return to the whole page), f / c scroll up / down
/// through it at full width. Full screen is the standard Ctrl-Cmd-F menu item. Keys are identified by physical
/// key code (ANSI positions), so they do not move with the keyboard layout.
enum KeyBindings {
    static let table: [UInt16: Action] = [
        18: .toggleRotate180,  // 1
        19: .toggleInvert,     // 2
        20: .toggleBinarize,   // 3
        21: .toggleRectify,    // 4
        12: .toggleDewarp,     // q
        13: .cycleCamera,      // w
        14: .toggleDebug,      // e
        15: .reset,            // r
        0:  .pageLeft,         // a
        1:  .pageBoth,         // s
        2:  .pageRight,        // d
        3:  .zoomUp,           // f
        6:  .pageAuto,         // z
        7:  .snapshot,         // x
        8:  .zoomDown,         // c
    ]

    static func action(forKeyCode code: UInt16) -> Action? { table[code] }
}
