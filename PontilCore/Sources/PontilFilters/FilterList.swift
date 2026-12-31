import Foundation

/// A public filter list that Pontil can follow. The defaults are the same as uBlock Origin's.
public struct FilterList: Identifiable, Sendable, Equatable {
    public enum Group: String, Sendable, CaseIterable { case essential, annoyances, regions }

    public let id: String
    public let name: String
    public let summary: String
    public let group: Group
    public let url: URL
    /// Only lists from uBlock Origin's own team may use the page fixes that can change what a site does.
    public let isTrusted: Bool
    /// Languages this list is for. A regional list starts on when the Mac uses one of them.
    public let languages: [String]

    private init(_ id: String, _ name: String, _ summary: String, _ group: Group, _ url: String, isTrusted: Bool = false, languages: [String] = []) {
        self.id = id
        self.name = name
        self.summary = summary
        self.group = group
        self.url = URL(string: url)!
        self.isTrusted = isTrusted
        self.languages = languages
    }

    private static let ublock = "https://ublockorigin.github.io/uAssets/"
    private static let easylist = "https://easylist-downloads.adblockplus.org/"
    private static let adguard = "https://filters.adtidy.org/extension/ublock/filters/"

    public static let all: [FilterList] = [
        .init("ublock", "uBlock filters", "Ads, pop-ups, and walls that ask you to turn blocking off", .essential, ublock + "filters/filters.min.txt", isTrusted: true),
        .init("easylist", "EasyList", "Ads", .essential, ublock + "thirdparties/easylist.txt"),
        .init("easyprivacy", "EasyPrivacy", "Trackers", .essential, ublock + "thirdparties/easyprivacy.txt"),
        .init("ublock-privacy", "uBlock privacy", "More trackers, and tracking codes in links", .essential, ublock + "filters/privacy.min.txt", isTrusted: true),
        .init("ublock-badware", "uBlock badware", "Scams and harmful sites", .essential, ublock + "filters/badware.min.txt", isTrusted: true),
        .init("urlhaus", "Malicious URL Blocklist", "Sites that spread malware", .essential, "https://malware-filter.gitlab.io/urlhaus-filter/urlhaus-filter-agh-online.txt"),
        .init("plowe", "Peter Lowe's list", "Ad and tracking servers", .essential, "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=1&mimetype=plaintext"),
        .init("ublock-quick-fixes", "uBlock quick fixes", "Same-day repairs, such as for YouTube", .essential, ublock + "filters/quick-fixes.min.txt", isTrusted: true),
        .init("ublock-unbreak", "uBlock unbreak", "Keeps sites working while ads are blocked", .essential, ublock + "filters/unbreak.min.txt", isTrusted: true),

        .init("easylist-cookies", "Cookie banners", "Hides requests to accept cookies", .annoyances, ublock + "thirdparties/easylist-cookies.txt"),
        .init("ublock-cookies", "Cookie banners, extra", "Repairs pages that wait for an answer. Use with the one above", .annoyances, ublock + "filters/annoyances-cookies.txt", isTrusted: true),
        .init("easylist-newsletters", "Newsletter pop-ups", "Requests to sign up by email", .annoyances, ublock + "thirdparties/easylist-newsletters.txt"),
        .init("easylist-notifications", "Notification requests", "Banners that ask to send notifications", .annoyances, ublock + "thirdparties/easylist-notifications.txt"),
        .init("easylist-chat", "Chat bubbles", "Support chats that float over the page", .annoyances, ublock + "thirdparties/easylist-chat.txt"),
        .init("easylist-social", "Social media buttons", "Share buttons, like boxes, and their trackers", .annoyances, ublock + "thirdparties/easylist-social.txt"),
        .init("easylist-ai", "AI suggestions", "AI answers and helpers that sites add", .annoyances, ublock + "thirdparties/easylist-ai.txt"),
        .init("easylist-annoyances", "Other annoyances", "App banners, overlays, and other clutter", .annoyances, ublock + "thirdparties/easylist-annoyances.txt"),
        .init("ublock-annoyances", "Other annoyances, extra", "uBlock's own list, with fixes for more sites", .annoyances, ublock + "filters/annoyances.min.txt", isTrusted: true),

        .init("region-arabic", "Arabic", "", .regions, easylist + "Liste_AR.txt", languages: ["ar"]),
        .init("region-chinese", "Chinese", "", .regions, adguard + "224.txt", languages: ["zh", "yue"]),
        .init("region-czech", "Czech and Slovak", "", .regions, "https://raw.githubusercontent.com/tomasko126/easylistczechandslovak/master/filters.txt", languages: ["cs", "sk"]),
        .init("region-dutch", "Dutch", "", .regions, adguard + "8.txt", languages: ["nl", "fy", "af"]),
        .init("region-finnish", "Finnish", "", .regions, "https://raw.githubusercontent.com/finnish-easylist-addition/finnish-easylist-addition/gh-pages/Finland_adb.txt", languages: ["fi"]),
        .init("region-french", "French", "", .regions, adguard + "16.txt", languages: ["fr", "oc", "br"]),
        .init("region-german", "German", "", .regions, "https://easylist.to/easylistgermany/easylistgermany.txt", languages: ["de", "lb", "rm"]),
        .init("region-greek", "Greek", "", .regions, "https://www.void.gr/kargig/void-gr-filters.txt", languages: ["el"]),
        .init("region-hebrew", "Hebrew", "", .regions, "https://raw.githubusercontent.com/easylist/EasyListHebrew/master/EasyListHebrew.txt", languages: ["he"]),
        .init("region-hungarian", "Hungarian", "", .regions, "https://cdn.jsdelivr.net/gh/hufilter/hufilter@gh-pages/hufilter-ublock.txt", languages: ["hu"]),
        .init("region-indian", "Indian languages", "", .regions, easylist + "indianlist.txt", languages: ["hi", "bn", "gu", "kn", "ml", "mr", "ne", "pa", "ta", "te", "as", "sa", "sat", "si"]),
        .init("region-indonesian", "Indonesian", "", .regions, "https://raw.githubusercontent.com/ABPindo/indonesianadblockrules/master/subscriptions/abpindo.txt", languages: ["id", "ms"]),
        .init("region-italian", "Italian", "", .regions, easylist + "easylistitaly.txt", languages: ["it", "scn", "sc", "fur"]),
        .init("region-japanese", "Japanese", "", .regions, adguard + "7.txt", languages: ["ja"]),
        .init("region-korean", "Korean", "", .regions, "https://cdn.jsdelivr.net/npm/@filteringdev/filterslists-ko@latest/dist/filterslist-uBlockOrigin-classic.txt", languages: ["ko"]),
        .init("region-nordic", "Norwegian, Danish, Icelandic", "", .regions, "https://raw.githubusercontent.com/DandelionSprout/adfilt/master/NorwegianList.txt", languages: ["nb", "nn", "no", "da", "is"]),
        .init("region-persian", "Persian", "", .regions, "https://raw.githubusercontent.com/PersianBlocker/PersianBlocker/main/PersianBlocker.txt", languages: ["fa", "ps", "tg"]),
        .init("region-polish", "Polish", "", .regions, "https://raw.githubusercontent.com/MajkiIT/polish-ads-filter/master/polish-adblock-filters/adblock.txt", languages: ["pl", "szl"]),
        .init("region-romanian", "Romanian", "", .regions, "https://raw.githubusercontent.com/tcptomato/ROad-Block/master/road-block-filters-light.txt", languages: ["ro"]),
        .init("region-russian", "Russian", "", .regions, "https://raw.githubusercontent.com/easylist/ruadlist/master/RuAdList-uBO.txt", languages: ["ru", "be", "kk", "tt", "uz"]),
        .init("region-spanish", "Spanish and Portuguese", "", .regions, adguard + "9.txt", languages: ["es", "pt", "ca", "gl", "eu"]),
        .init("region-swedish", "Swedish", "", .regions, "https://raw.githubusercontent.com/lassekongo83/Frellwits-filter-lists/master/Frellwits-Swedish-Filter.txt", languages: ["sv"]),
        .init("region-thai", "Thai", "", .regions, "https://raw.githubusercontent.com/easylist-thailand/easylist-thailand/master/subscription/easylist-thailand.txt", languages: ["th"]),
        .init("region-turkish", "Turkish", "", .regions, adguard + "13.txt", languages: ["tr"]),
        .init("region-ukrainian", "Ukrainian", "", .regions, adguard + "23.txt", languages: ["uk"]),
        .init("region-vietnamese", "Vietnamese", "", .regions, "https://raw.githubusercontent.com/abpvn/abpvn/master/filter/abpvn_ublock.txt", languages: ["vi"]),
    ]

    /// The essentials, plus the lists for the languages this Mac uses. Annoyances wait to be chosen.
    public func startsOn(languages preferred: [String]) -> Bool {
        switch group {
        case .essential: return true
        case .annoyances: return false
        case .regions:
            let codes = Set(preferred.map { $0.prefix { $0 != "-" && $0 != "_" }.lowercased() })
            return languages.contains(where: codes.contains)
        }
    }
}
