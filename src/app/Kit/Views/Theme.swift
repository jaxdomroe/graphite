import AppKit
import SwiftUI

/// Colors, type and metrics. Every color resolves for the current light or
/// dark appearance, so the whole app follows the system (or the override in
/// Settings) without redrawing logic of its own.
public enum Theme {
    // MARK: Palette

    static func dynamic(_ name: String, light: UInt32, dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: name) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light, alpha: alpha)
        }
    }

    public enum NS {
        /// Title row and document tab strip.
        public static let chrome = dynamic("chrome", light: 0xDADADA, dark: 0x1D1D1D)
        /// Raised surfaces in the top bar, such as the selected graph tab.
        public static let raised = dynamic("raised", light: 0xF3F3F3, dark: 0x343434)
        public static let panel = dynamic("panel", light: 0xEFEFEF, dark: 0x262626)
        public static let panelHeader = dynamic("panelHeader", light: 0xE2E2E2, dark: 0x2F2F2F)
        public static let canvas = dynamic("canvas", light: 0xE6E6E6, dark: 0x1A1A1A)
        public static let field = dynamic("field", light: 0xFFFFFF, dark: 0x1C1C1C)
        public static let fieldBorder = dynamic("fieldBorder", light: 0xC2C2C2, dark: 0x3C3C3C)
        /// Hairlines between regions.
        public static let separator = dynamic("separator", light: 0xBDBDBD, dark: 0x111111)
        /// Hairlines inside a region.
        public static let divider = dynamic("divider", light: 0xD3D3D3, dark: 0x363636)
        public static let hover = dynamic("hover", light: 0x000000, dark: 0xFFFFFF, alpha: 0.06)
        public static let pressed = dynamic("pressed", light: 0x000000, dark: 0xFFFFFF, alpha: 0.11)

        public static let text = dynamic("text", light: 0x1C1C1C, dark: 0xE4E4E4)
        public static let textSecondary = dynamic("textSecondary", light: 0x5A5A5A, dark: 0xA3A3A3)
        public static let textTertiary = dynamic("textTertiary", light: 0x8E8E8E, dark: 0x707070)

        public static let card = dynamic("card", light: 0xFFFFFF, dark: 0x2E2E2E)
        public static let cardBorder = dynamic("cardBorder", light: 0xC6C6C6, dark: 0x3F3F3F)
        public static let cardBorderHover = dynamic("cardBorderHover", light: 0x9C9C9C, dark: 0x5A5A5A)
        public static let link = dynamic("link", light: 0x8D8D8D, dark: 0x6C6C6C)
        public static let slot = dynamic("slot", light: 0x000000, dark: 0xFFFFFF, alpha: 0.07)

        public static var accent: NSColor { .controlAccentColor }
        public static let done = dynamic("done", light: 0x2E8B4E, dark: 0x4CB872)
        public static let blocked = dynamic("blocked", light: 0xC8372D, dark: 0xE5574B)
        public static let active = dynamic("active", light: 0x1F6FD1, dark: 0x4D9CF0)
    }

    public static let chrome = Color(nsColor: NS.chrome)
    public static let raised = Color(nsColor: NS.raised)
    public static let panel = Color(nsColor: NS.panel)
    public static let panelHeader = Color(nsColor: NS.panelHeader)
    public static let canvas = Color(nsColor: NS.canvas)
    public static let field = Color(nsColor: NS.field)
    public static let fieldBorder = Color(nsColor: NS.fieldBorder)
    public static let separator = Color(nsColor: NS.separator)
    public static let divider = Color(nsColor: NS.divider)
    public static let hover = Color(nsColor: NS.hover)
    public static let pressed = Color(nsColor: NS.pressed)
    public static let text = Color(nsColor: NS.text)
    public static let textSecondary = Color(nsColor: NS.textSecondary)
    public static let textTertiary = Color(nsColor: NS.textTertiary)
    public static let card = Color(nsColor: NS.card)
    public static let cardBorder = Color(nsColor: NS.cardBorder)
    public static let done = Color(nsColor: NS.done)
    public static let blocked = Color(nsColor: NS.blocked)
    public static let active = Color(nsColor: NS.active)
    public static var accent: Color { Color(nsColor: .controlAccentColor) }

    /// A card or category color, adjusted so it reads on the current background.
    public static func nsColor(rgb: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let base = NSColor(rgb: rgb)
            return isDark ? base : (base.blended(withFraction: 0.22, of: .black) ?? base)
        }
    }

    public static func color(rgb: UInt32) -> Color { Color(nsColor: nsColor(rgb: rgb)) }

    public static func statusColor(_ s: CardStatus) -> Color {
        switch s {
        case .todo: textTertiary
        case .active: active
        case .done: done
        case .blocked: blocked
        }
    }

    public static func nsStatusColor(_ s: CardStatus) -> NSColor {
        switch s {
        case .todo: NS.textTertiary
        case .active: NS.active
        case .done: NS.done
        case .blocked: NS.blocked
        }
    }

    /// Swatches offered for a card's own color.
    public static let swatches: [UInt32] = [
        0xE5534B, 0xE8833A, 0xD9B43C, 0x57AB5A, 0x3BA99C, 0x4A9FE0, 0x6C7FE8, 0x9A6FE0, 0xD265B4, 0x8A8F98,
    ]
    public static let swatchNames = ["Red", "Orange", "Yellow", "Green", "Teal", "Blue", "Indigo", "Purple", "Pink", "Gray"]

    // MARK: Type

    public enum Font {
        public static let ui = SwiftUI.Font.system(size: 11)
        public static let uiMedium = SwiftUI.Font.system(size: 11, weight: .medium)
        public static let label = SwiftUI.Font.system(size: 11)
        public static let small = SwiftUI.Font.system(size: 10)
        public static let header = SwiftUI.Font.system(size: 11, weight: .semibold)
        public static let body = SwiftUI.Font.system(size: 12)
        public static let mono = SwiftUI.Font.system(size: 11, design: .monospaced)
        public static let title = SwiftUI.Font.system(size: 15, weight: .semibold)
    }

    // MARK: Metrics

    public static let statusBarHeight: CGFloat = 22
    /// Panel headers and the canvas toolbar share one height so they line up.
    public static let panelHeaderHeight: CGFloat = 26
    public static let cornerRadius: CGFloat = 4
}

extension NSColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}
