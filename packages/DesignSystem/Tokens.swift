import Foundation

/// Colour tokens from T3 Code's mobile app, apps/mobile/generated-uniwind-themes.css at v0.1.18
/// (default theme, MIT, (c) T3 Tools Inc.). Names follow upstream so they can be compared.
/// scripts/check-tokens.py reports when upstream changes one.
public struct TokenColor: Sendable, Hashable {
    public let light: UInt32
    public let dark: UInt32
    public init(light: UInt32, dark: UInt32) {
        self.light = light
        self.dark = dark
    }
}

public enum Tokens {
    public static let screen = TokenColor(light: 0xFCFCFC, dark: 0x0A0A0A)
    public static let card = TokenColor(light: 0xFFFFFF, dark: 0x111111)
    public static let groupedCard = TokenColor(light: 0xF4F4F5, dark: 0x1A1B1B)
    public static let foreground = TokenColor(light: 0x27272A, dark: 0xF5F5F5)
    public static let foregroundMuted = TokenColor(light: 0x6F6F79, dark: 0x838383)
    public static let border = TokenColor(light: 0xE4E4E7, dark: 0x191919)
    public static let primary = TokenColor(light: 0x1B4ED8, dark: 0x346BF1)
    public static let primaryForeground = TokenColor(light: 0xFFFFFF, dark: 0xFFFFFF)
    public static let primaryText = TokenColor(light: 0x1B4ED8, dark: 0x4B7CF3)
    public static let warning = TokenColor(light: 0xFCF4E8, dark: 0x312108)
    public static let warningForeground = TokenColor(light: 0xBB4D00, dark: 0xFFB900)
    public static let danger = TokenColor(light: 0xFCEBEC, dark: 0x301214)
    public static let dangerForeground = TokenColor(light: 0xC10007, dark: 0xFF6467)
    public static let userBubble = TokenColor(light: 0xEFEFF1, dark: 0x161616)

    // Upstream's adaptive status colours, converted from OKLCH to sRGB.
    public static let working = TokenColor(light: 0x0084D1, dark: 0x00BCFF)  // sky-600-400
    public static let completed = TokenColor(light: 0x009966, dark: 0x00D492)  // emerald-600-400
    public static let failed = TokenColor(light: 0xEC003F, dark: 0xFF637E)  // rose-600-400
}
