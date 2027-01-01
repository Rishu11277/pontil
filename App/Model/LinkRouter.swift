import Foundation
import PontilCore
import SwiftUI

/// Sends links from other apps to the Space that the person's rules choose.
extension Browser {
    /// The Space for a link. Nil without a matching rule, or when its Space is gone.
    func space(for url: URL) -> Space? { settings.linkRules.first(for: url).flatMap { space($0.spaceID) } }

    /// Opens a link that was clicked in another app. Private windows never get one.
    @discardableResult
    func openFromOutside(_ url: URL) -> Tab {
        let window = regularWindow ?? openWindow()
        if let chosen = space(for: url) { withAnimation(Theme.spring) { window.select(space: chosen.id) } }
        return window.open(url, in: .newTab)
    }

    /// The Space that one whole site always opens in, for the tab menu.
    func linkSpace(forSite host: String) -> Binding<UUID?> {
        Binding(
            get: { self.settings.linkRules.rule(forSite: host).flatMap { $0.isOn ? $0.spaceID : nil } },
            set: { self.settings.linkRules.setSpace($0, forSite: host) })
    }
}
