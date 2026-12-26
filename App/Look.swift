// The shared look (PadinaDesignSystem) with this app's one own colour, the icon's violet.
import AppKit
import PadinaDesignSystem
import SwiftUI

extension Theme {
    static let accent = PDAccent(light: 0x6B35C0, dark: 0xCDB5F8)
    static let look = PDTheme(accent: accent)
    /// For the system's own checkbox, radio and filled buttons: their white marks need the violet deep in dark mode too.
    static let controls = dyn(light: NSColor(red: 0.42, green: 0.21, blue: 0.75, alpha: 1), dark: NSColor(red: 0.52, green: 0.34, blue: 0.84, alpha: 1))
}

extension View {
    /// Type, colours and accent, once on each root view.
    func sharedLook() -> some View {
        fontDesign(.rounded).tint(Theme.look.accent).foregroundStyle(Theme.look.ink).environment(\.pdTheme, Theme.look)
    }
}
