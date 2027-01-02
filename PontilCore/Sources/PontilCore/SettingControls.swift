import Foundation

/// The settings that the assistant can change, in words that a model understands.
public struct SettingControl: Sendable {
    public var name: String
    public var about: String
    /// What it can be, as shown to the model.
    public var values: String
    /// Whether the person has to agree, because it concerns their safety or their data.
    public var asks: Bool
    public let read: @Sendable (SharedSettings) -> JSONValue
    /// Returns false if the value doesn't fit.
    public let write: @Sendable (inout SharedSettings, JSONValue) -> Bool

    private init(_ name: String, _ about: String, values: String, asks: Bool, read: @escaping @Sendable (SharedSettings) -> JSONValue, write: @escaping @Sendable (inout SharedSettings, JSONValue) -> Bool) {
        (self.name, self.about, self.values, self.asks, self.read, self.write) = (name, about, values, asks, read, write)
    }

    private static func flag(_ name: String, _ path: WritableKeyPath<SharedSettings, Bool> & Sendable, _ about: String, asks: Bool = false) -> Self {
        Self(name, about, values: "true or false", asks: asks, read: { .bool($0[keyPath: path]) }) { settings, value in
            guard let flag = value.flag else { return false }
            settings[keyPath: path] = flag
            return true
        }
    }

    private static func choice<T: RawRepresentable<String> & CaseIterable & SendableMetatype>(_ name: String, _ path: WritableKeyPath<SharedSettings, T> & Sendable, _ about: String, asks: Bool = false, without left: Set<String> = []) -> Self {
        let all = T.allCases.map(\.rawValue).filter { !left.contains($0) }
        return Self(name, about, values: all.joined(separator: ", "), asks: asks, read: { .string($0[keyPath: path].rawValue) }) { settings, value in
            guard let text = value.text, let match = all.first(where: { $0.caseInsensitiveCompare(text.replacing(/[\s_-]/, with: "")) == .orderedSame }), let new = T(rawValue: match) else { return false }
            settings[keyPath: path] = new
            return true
        }
    }

    private static func amount(_ name: String, _ path: WritableKeyPath<SharedSettings, Double> & Sendable, _ range: ClosedRange<Double>, _ about: String) -> Self {
        Self(name, about, values: "a number from \(range.lowerBound) to \(range.upperBound)", asks: false, read: { .number($0[keyPath: path]) }) { settings, value in
            guard let number = value.number, range.contains(number) else { return false }
            settings[keyPath: path] = number
            return true
        }
    }

    private static func count(_ name: String, _ path: WritableKeyPath<SharedSettings, Int> & Sendable, _ range: ClosedRange<Int>, _ about: String) -> Self {
        Self(name, about, values: "a whole number from \(range.lowerBound) to \(range.upperBound)", asks: false, read: { .number(Double($0[keyPath: path])) }) { settings, value in
            guard let number = value.whole, range.contains(number) else { return false }
            settings[keyPath: path] = number
            return true
        }
    }

    public static func named(_ name: String) -> SettingControl? { all.first { $0.name.caseInsensitiveCompare(name.replacing(/[\s_-]/, with: "")) == .orderedSame } }

    public static let all: [SettingControl] = [
        choice("searchEngine", \.searchEngine, "The search engine for the address field", without: ["custom"]),
        flag("showsSuggestions", \.showsSuggestions, "Suggestions while typing an address or a search"),
        choice("startup", \.startup, "What opens when Pontil starts: restore brings back the last tabs, fresh starts empty"),
        choice("newTab", \.newTab, "Whether a new tab shows the new tab page or stays on the current page"),
        flag("asksWhereToSave", \.asksWhereToSave, "Ask where to save each download"),
        flag("confirmsQuit", \.confirmsQuit, "Ask before quitting"),
        flag("checksForUpdates", \.checksForUpdates, "Look for new versions of Pontil", asks: true),
        choice("theme", \.theme, "Light or dark look"),
        choice("layout", \.layout, "Tabs in a sidebar or in a bar at the top"),
        choice("pageFrame", \.pageFrame, "Whether pages float with rounded corners or reach the edges of the window"),
        choice("glass", \.glass, "The window's material"),
        choice("density", \.density, "How close rows are"),
        amount("roundness", \.roundness, 0...1, "How round corners are"),
        amount("tintStrength", \.tintStrength, 0...1, "How much of the Space's color the window takes on"),
        flag("showsFullAddress", \.showsFullAddress, "Show whole addresses instead of only the site"),
        flag("showsLinkAddresses", \.showsLinkAddresses, "Show where a link leads when the pointer is on it"),
        flag("startShowsOrb", \.startShowsOrb, "Pontil's logo on the new tab page"),
        flag("startShowsPins", \.startShowsPins, "Pinned tabs on the new tab page"),
        flag("startShowsOtherMacs", \.startShowsOtherMacs, "Tabs from other Macs on the new tab page"),
        choice("newTabPosition", \.newTabPosition, "Where new tabs go"),
        flag("opensLinksInFront", \.opensLinksInFront, "Show tabs opened from links right away"),
        flag("switchesTabsByRecency", \.switchesTabsByRecency, "Control-Tab goes to the tab used last"),
        flag("closesWindowWithLastTab", \.closesWindowWithLastTab, "Close the window with its last tab"),
        flag("alwaysShowsCloseButtons", \.alwaysShowsCloseButtons, "Always show close buttons on tabs"),
        flag("shiftClickPeeks", \.shiftClickPeeks, "Shift-click a link to peek at it"),
        count("sleepAfterMinutes", \.sleepAfterMinutes, 0...720, "Minutes until unused tabs sleep to save memory. 0 means never"),
        flag("blocksAds", \.blocksAds, "Block ads and trackers", asks: true),
        choice("httpsMode", \.httpsMode, "Encrypted connections: prefer, strict or off", asks: true),
        flag("warnsAboutFraud", \.warnsAboutFraud, "Warn about dangerous sites", asks: true),
        flag("allowsPopUps", \.allowsPopUps, "Let sites open windows by themselves", asks: true),
        flag("cleansLinks", \.cleansLinks, "Take trackers out of links"),
        flag("remembersHistory", \.remembersHistory, "Remember visited pages", asks: true),
        flag("clearsOnQuit", \.clearsOnQuit, "Delete history and website data when quitting", asks: true),
        flag("savesPasswords", \.savesPasswords, "Offer to save passwords", asks: true),
        flag("offersPasskeys", \.offersPasskeys, "Offer Pontil's passkeys", asks: true),
        flag("fillsCards", \.fillsCards, "Offer saved cards", asks: true),
        flag("fillsAddresses", \.fillsAddresses, "Offer saved addresses", asks: true),
        flag("asksBeforeFilling", \.asksBeforeFilling, "Ask for Touch ID before a password is filled in", asks: true),
        amount("defaultZoom", \.defaultZoom, 0.5...3, "How large pages are. 1 is normal"),
        count("minimumFontSize", \.minimumFontSize, 0...24, "The smallest text size on pages. 0 means no limit"),
        choice("autoplay", \.autoplay, "Which videos play by themselves"),
        flag("runsJavaScript", \.runsJavaScript, "Let pages run JavaScript", asks: true),
        flag("predictsText", \.predictsText, "Suggest words while typing on pages"),
        flag("tabKeyFocusesLinks", \.tabKeyFocusesLinks, "The Tab key also goes to links"),
        flag("printsBackgrounds", \.printsBackgrounds, "Print backgrounds"),
        flag("allowsInspector", \.allowsInspector, "Tools for web developers"),
        choice("readerFont", \.readerFont, "The reader's typeface"),
        count("readerSize", \.readerSize, 14...32, "The reader's text size"),
        choice("readerWidth", \.readerWidth, "How wide the reader's text is"),
        choice("readerPaper", \.readerPaper, "The reader's background"),
        flag("offersTranslation", \.offersTranslation, "Offer to translate pages in other languages"),
        flag("swipeNavigates", \.swipeNavigates, "Swipe to go back and forward"),
        flag("swipeSwitchesSpaces", \.swipeSwitchesSpaces, "Swipe in the sidebar to change Spaces"),
        flag("pinchZooms", \.pinchZooms, "Pinch to zoom pages"),
    ]

    /// The settings that a request speaks of, for a model that can't take all of them.
    public static func matching(_ request: String) -> [SettingControl] {
        let said = Set(request.lowercased().split { !$0.isLetter }.map(String.init)).subtracting(["the", "a", "to", "of", "and", "my", "is", "on", "off", "for", "in", "how", "where", "turn", "set", "change", "make", "show", "pages", "page", "mode"])
        return all.filter { control in
            let words = "\(control.about) \(control.values) \(control.name.replacing(/([A-Z])/) { " \($0.1)" })".lowercased().split { !$0.isLetter }
            return words.contains { said.contains(String($0)) }
        }
    }

    /// All settings with their values, one per line.
    public static func list(_ settings: SharedSettings) -> String {
        all.map { "\($0.name) = \($0.read(settings).text ?? "") (\($0.values)). \($0.about)." }.joined(separator: "\n")
    }
}
