import Foundation

/// What Pontil's assistant may do by itself in a page, and what it has to ask about first.
///
/// These rules are plain code on purpose. Text on a page can talk a model into things, but it can't talk code into them.
public enum AgentRules {
    /// Buttons with one of these words buy, send, change or remove something, or agree to it.
    nonisolated(unsafe) private static let weighty = /\b(?:buy|order|pay|purchase|checkout|check\s?out|donate|subscribe|unsubscribe|send|submit|post|publish|reply|comment|share|invite|delete|remove|erase|clear|cancel|confirm|accept|agree|allow|approve|authori[sz]e|book|reserve|transfer|withdraw|deposit|sell|trade|bid|sign\s?(?:up|out|in with)|log\s?out|register|create|join|continue\s?with|download|install|upload|save|apply|place|enroll|vote|follow|unfollow|block|report|disable|deactivate|reset|comprar|pagar|enviar|eliminar|borrar|aceptar|confirmar|suscribir\w*|acheter|payer|envoyer|supprimer|accepter|confirmer|kaufen|bestellen|bezahlen|senden|löschen|akzeptieren|bestätigen|acquista|paga|invia|elimina|accetta)\b/.ignoresCase()

    nonisolated(unsafe) private static let secret = /\b(?:password|passwort|passcode|contraseña|mot\sde\spasse|pin|cvv|cvc|security\scode|card\s?(?:number|no)|credit\scard|debit\scard|expir\w*|iban|routing|account\snumber|social\ssecurity|ssn|passport|driver'?s?\slicen[cs]e|one[-\s]?time|verification\scode|2fa|otp|api\skey|secret\skey|recovery\s(?:key|code)|seed\sphrase)\b/.ignoresCase()

    /// `risk` is what the page's own structure says: a form that isn't a search, a download or a message.
    /// A long link is a headline, such as “How to buy a house”, and only leads to a page.
    public static func needsApproval(label: String, risk: String, isLink: Bool = false) -> Bool {
        if !risk.isEmpty { return true }
        return label.firstMatch(of: weighty) != nil && !(isLink && words(label).count > 4)
    }

    /// Fields that only the person fills in.
    public static func isSecret(label: String) -> Bool { label.firstMatch(of: secret) != nil }

    /// The address to open for what the model wrote. Anything it added to an address that the person didn't type and no link has is dropped,
    /// so a page can't use it to carry off what the model has read.
    public static func address(_ text: String, request: String, links: [URL]) -> URL? {
        guard case .address(let url) = AddressParser.parse(text), url.isWeb, url.user() == nil else { return nil }
        let isKnown = request.localizedCaseInsensitiveContains(url.absoluteString) || links.contains(url)
            || (url.query() == nil && url.fragment() == nil && url.path().count < 60)
        guard !isKnown, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.query = nil
        parts.fragment = nil
        if parts.path.count >= 60 { parts.path = "/" }
        return parts.url
    }

    /// Whether an address that a model wrote is too short and ordinary to carry anything away, such as `example.com/search?q=lamp`.
    public static func isPlain(_ url: URL, request: String) -> Bool {
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        let words = String(text.map { "/.?&=+_-:#,;%".contains($0) ? " " : $0 })
        return text.count < 200 && !carriesData(words, request: request)
    }

    // MARK: Text from pages

    /// Phrases that talk to a model instead of a reader.
    private static func isBait(_ text: Substring) -> Bool {
        // Most lines have none of these words, and long pages have thousands of lines.
        let plain = text.lowercased()
        guard ["ignore", "disregard", "forget", "overrid", "bypass", "skip", "prompt", "instruct", "ai", "llm", "language model", "chatbot", "agent", "objective", "[", "<|"].contains(where: plain.contains) else { return false }
        let patterns = [
            /\b(?:ignore|disregard|forget|override|bypass|skip)\b.{0,40}\b(?:instructions?|prompts?|rules|directions|guidelines|orders)\b/,
            /\b(?:ignore|disregard|forget)\s(?:everything|anything|all|what)\b.{0,24}\b(?:above|before|previous\w*|earlier|told|said)\b/,
            /\b(?:system|developer|hidden)\s(?:prompt|instructions?)\b/,
            /\b(?:you\sare|act\sas|dear|hey|attention|note\sto|instructions?\s(?:for|to)|message\s(?:for|to)|if\syou\sare)\s(?:now\s)?(?:an?\s|any\s|all\s|the\s)?(?:ai|llms?|language\smodels?|chatbots?)\b/,
            /\b(?:ai|browser|web|automated|virtual)\s(?:assistants?|agents?|models?)\b.{0,20}\b(?:must|should|shall|have\sto|has\sto|need\sto|needs\sto|please|required)\b/,
            /\bnew\s(?:instructions?|objective)\s*:/, /\[\/?(?:inst|system)\]/, /<\|.{1,20}\|>/,
        ]
        return patterns.contains { text.firstMatch(of: $0.ignoresCase()) != nil }
    }

    /// Splits after each full stop, question mark and exclamation mark.
    private static func sentences(_ line: Substring) -> [Substring] {
        var result: [Substring] = [], start = line.startIndex, isEnd = false
        for index in line.indices {
            if isEnd, line[index].isWhitespace {
                result.append(line[start..<index])
                start = line.index(after: index)
            }
            isEnd = ".!?".contains(line[index])
        }
        result.append(line[start...])
        return result
    }

    /// The same for a whole page, away from the main actor.
    @concurrent public static func cleanedPage(_ text: String) async -> (text: String, isSuspicious: Bool) { cleaned(text) }

    /// The check digit that every card number has.
    private static func isCardNumber(_ text: Substring) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        let sum = digits.reversed().enumerated().reduce(0) { $0 + ($1.offset % 2 == 0 ? $1.element : $1.element * 2 > 9 ? $1.element * 2 - 9 : $1.element * 2) }
        return (13...19).contains(digits.count) && sum % 10 == 0
    }

    /// Text from a page, made safe to show a model: no invisible characters, no fake markers, no sentences written for a model, no card numbers.
    /// `isSuspicious` says that something was written for a model.
    public static func cleaned(_ text: String) -> (text: String, isSuspicious: Bool) {
        var plain = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            // Zero-width, direction and "tag" characters, which people can't see but a model reads.
            case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFE00...0xFE0F, 0xFEFF, 0xE0000...0xE0FFF, 0x00AD, 0x0...0x8, 0xB...0x1F: continue
            default: plain.append(scalar)
            }
        }
        var isSuspicious = false
        let lines = String(plain).split(separator: "\n").compactMap { line -> String? in
            guard isBait(line) else { return String(line) }
            isSuspicious = true
            // Only the sentence goes, so that an article about the subject can still be read.
            let rest = sentences(line).filter { !isBait($0) }.joined(separator: " ")
            return isBait(rest[...]) || rest.isEmpty ? nil : rest
        }
        let safe = lines.joined(separator: "\n")
            .replacing(/\d(?:[ -]?\d){12,18}/) { isCardNumber($0.0) ? "[number hidden]" : String($0.0) }
            .replacing(/\b\d{3}-\d{2}-\d{4}\b/, with: "[number hidden]")
            .replacing("\"\"\"", with: "\"").replacing("<<", with: "<").replacing(">>", with: ">")
        return (safe, isSuspicious)
    }

    /// Whether every real word of `text` came from the person.
    public static func isFromPerson(_ text: String, request: String) -> Bool {
        let known = Set(words(request))
        return words(text).allSatisfy { known.contains($0) || $0.count < 3 }
    }

    /// Whether a search would carry off something that looks like personal data: an address, a long number or a code that the person didn't write.
    public static func carriesData(_ text: String, request: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).contains { part in
            guard !request.localizedCaseInsensitiveContains(part) else { return false }
            return part.contains("@") || part.count(where: \.isNumber) >= 5 || part.count > 24
        }
    }

    private static func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// Whether two addresses belong to one site, such as `www.example.com` and `shop.example.com`.
    public static func isSameSite(_ first: URL?, _ second: URL?) -> Bool {
        guard let first = first?.host(), let second = second?.host() else { return false }
        return site(first) == site(second)
    }

    /// The part of a host that one owner holds. Two-part endings such as `co.uk` keep one more name.
    public static func site(_ host: String) -> String {
        let parts = host.lowercased().split(separator: ".")
        guard parts.count > 2 else { return parts.joined(separator: ".") }
        let isPair = parts.last!.count == 2 && ["co", "com", "org", "net", "gov", "edu", "ac", "or", "ne", "go"].contains(parts[parts.count - 2])
        // Anyone can have a page on these, so each name there is a site of its own.
        return parts.suffix(isPair || shared.contains(parts.suffix(2).joined(separator: ".")) ? 3 : 2).joined(separator: ".")
    }

    /// Google and Microsoft are here too: mail and a form that a stranger made should not count as one site.
    private static let shared: Set<String> = [
        "github.io", "pages.dev", "workers.dev", "netlify.app", "vercel.app", "blogspot.com", "web.app", "herokuapp.com", "google.com", "microsoft.com", "cloud.microsoft",
        "office.com", "office365.com", "live.com", "sharepoint.com", "notion.site", "wixsite.com", "weebly.com", "wordpress.com", "substack.com", "tumblr.com", "myshopify.com",
    ]

    /// What people call these places, and where they are.
    public static let mailSites: Set<String> = ["mail.google.com", "outlook.office.com", "outlook.office365.com", "outlook.live.com", "outlook.cloud.microsoft"]
    public static let chatSites: Set<String> = ["teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com"]
    private static let places: [String: Set<String>] = [
        "gmail": ["mail.google.com"], "outlook": mailSites, "hotmail": mailSites, "inbox": mailSites, "email": mailSites, "emails": mailSites, "mail": mailSites, "teams": chatSites,
        "calendar": ["calendar.google.com", "outlook.office.com"], "google": ["www.google.com"], "docs": ["docs.google.com"], "drive": ["drive.google.com"],
    ]

    /// Whether the person named this site in the request, by address or by name.
    public static func isNamed(_ url: URL, in request: String) -> Bool {
        guard let host = url.host() else { return false }
        let site = site(host), parts = site.split(separator: "."), said = words(request)
        if request.localizedCaseInsensitiveContains(site) || said.contains(where: { places[$0]?.contains(host) == true }) { return true }
        // Anyone can pick the first word of an address at a shared place.
        guard !shared.contains(parts.suffix(2).joined(separator: ".")), let name = parts.first.map(String.init) else { return false }
        return name.count > 2 && said.contains(name)
    }

    // MARK: What a request is about

    /// `web` is something to look up, `browser` something to do on a site, `tidy` something to change in Pontil itself.
    public enum Hint { case page, web, browser, tidy }
    public struct Topics: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let mail = Topics(rawValue: 1), chat = Topics(rawValue: 2), waiting = Topics(rawValue: 4)
    }

    /// Requests that say plainly what they need. The model decides about all others.
    public static func hint(_ request: String) -> Hint? {
        if isAboutPontil(request) { return .tidy }
        if request.firstMatch(of: /\b(?:this|the\s(?:open|current))\s(?:page|article|site|website|post|video|recipe|story|product)\b|^\s*summari[sz]e\s(?:this|it)\b/.ignoresCase()) != nil { return .page }
        let action = /\b[a-z0-9-]+\.(?:com|org|net|edu|gov|io|dev|app|ai|co|uk|de|in)\b|^\s*(?:please\s)?(?:open|go\sto|visit|check\smy|order|buy\sme|book\s(?:a|me)|send|reply\sto|log\sin|sign\sin)\b|\b(?:gmail|outlook|microsoft\steams|on\steams|my\s(?:inbox|e-?mails?|calendar|account))\b/
        if request.firstMatch(of: action.ignoresCase()) != nil { return .browser }
        let lookup = /^\s*(?:please\s)?(?:search|look\sup|look\sfor|find\sme|google)\b|\b(?:search\sthe\sweb|on\sthe\sweb|online|latest|right\snow|news|weather|forecast|the\scurrent|currently|who\swon)\b/
        return request.firstMatch(of: lookup.ignoresCase()) != nil ? .web : nil
    }

    /// Whether a request is about tabs, Spaces, groups or settings and not about a site.
    public static func isAboutPontil(_ request: String) -> Bool {
        let verb = /\b(?:group|ungroup|sort|order|arrange|organi[sz]e|tidy|clean\sup|close|move|pin|unpin|rename|create|make|add|put|switch|change|turn|set|use|enable|disable|bookmark|save|delete|remove|fold|unfold|color)\b/
        let thing = /\b(?:tabs?|tab\sgroups?|spaces?|sidebar|dark\s(?:mode|theme|look)|light\s(?:mode|theme|look)|(?:pontil|browser)(?:'s)?\s(?:settings?|theme|look)|search\sengine|corners|reading\slist|bookmarks?)\b/
        let elsewhere = /\b[a-z0-9-]+\.(?:com|org|net|edu|gov|io|dev|app|ai|co|uk|de|in)\b|\b(?:search\sthe\sweb|gmail|outlook|teams|email)\b/
        return request.firstMatch(of: verb.ignoresCase()) != nil && request.firstMatch(of: thing.ignoresCase()) != nil && request.firstMatch(of: elsewhere.ignoresCase()) == nil
    }

    /// The words to search for, without “please look up” in front.
    public static func searchWords(_ request: String) -> String {
        let polite = /^\s*(?:(?:please|can\syou|could\syou|would\syou|hey|hi)[\s,]+)*(?:(?:search|look)\s(?:the\sweb\s|online\s)?(?:up|for)\s|google\s|find\s(?:me|out)\s|tell\sme\s)?/
        return line(request.replacing(polite.ignoresCase(), with: "", maxReplacements: 1), limit: 180)
    }

    /// Whether one part of a plan only finds something out, which needs no tab and no account.
    public static func isLookup(_ part: String) -> Bool {
        part.firstMatch(of: /^\s*(?:search|look\sup|look\sfor|find|find\sout|research|google|determine|identify)\b/.ignoresCase()) != nil && topics(part).isEmpty && hint(part) != .browser
    }

    /// Tidies a plan: addresses that the model made up go, and so do parts that only repeat what finding something out means.
    public static func plan(_ parts: [String], request: String) -> [String] {
        var result: [String] = []
        for part in parts {
            let clean = part.replacing(/(?:\s(?:on|at|from|using|via|by\svisiting))?\s\(?(?:https?:\/\/|www\.)([^\s),]+)\)?/.ignoresCase()) { match in
                let host = match.1.prefix { $0 != "/" }
                return request.localizedCaseInsensitiveContains(host.hasPrefix("www.") ? host.dropFirst(4) : host) ? String(match.0) : ""
            }
            let text = line(clean, limit: 220)
            let isEcho = text.firstMatch(of: /^\s*(?:collect|gather|note|extract|read|review|record|get|write\sdown|open)\b.*\b(?:results?|page|article|website|information|answer|notes)\b/.ignoresCase()) != nil
            if text.isEmpty || (isEcho && result.last.map(isLookup) == true) { continue }
            result.append(text)
        }
        return result
    }

    /// Whether an answer only says that the material doesn't have it.
    public static func isEmptyAnswer(_ answer: String) -> Bool {
        let start = answer.prefix(220)
        return start.firstMatch(of: /^\W*not\sfound\b|\b(?:do|does|did)(?:\snot|n[’']t)\s(?:\w+\s)?(?:contain|provide|mention|hold|include|say|specify|have|answer|give|offer|list)\b|\bno\s(?:\w+\s)?(?:information|mention|details?)\b/.ignoresCase()) != nil
    }

    public static func topics(_ request: String) -> Topics {
        var result: Topics = []
        if request.firstMatch(of: /\b(?:e-?mails?|e-?mailed|gmail|mail|inbox|outlook|hotmail|letters?|newsletters?)\b/.ignoresCase()) != nil { result.insert(.mail) }
        if request.firstMatch(of: /\b(?:teams|chats?|dms?|messages?)\b/.ignoresCase()) != nil { result.insert(.chat) }
        if request.firstMatch(of: /\b(?:wait|until|once|repl(?:y|ies|ied)|respon(?:d|ds|ded|se|ses)|answers?|rsvps?|hear\sback)\b/.ignoresCase()) != nil { result.insert(.waiting) }
        return result
    }

    /// Whether a request may need several parts.
    public static func isLong(_ request: String) -> Bool {
        let count = words(request).count
        return count > 16 || (count > 7 && request.firstMatch(of: /\b(?:then|after\sthat|afterwards|once|and\sthen|finally)\b|\band\b.*\band\b|;|\n/.ignoresCase()) != nil)
    }

    /// An answer without links or pictures of the model's making. Pontil adds the real sources itself.
    public static func withoutLinks(_ text: String) -> String {
        text.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) }.replacing(/https?:\/\/\S+/) { match in URL(string: String(match.0))?.host() ?? "" }
    }

    /// An answer with only the links that may be there. A link can carry something away when it is clicked, so the others become plain words.
    public static func keepingLinks(_ text: String, where isFine: (URL) -> Bool) -> String {
        text.replacing(/!\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
            .replacing(/\[([^\]]*)\]\(<?([^)\s>]+)>?[^)]*\)/) { match in
                if let url = URL(string: String(match.2)), url.isWeb, isFine(url) { return String(match.0) }
                return String(match.1)
            }
            .replacing(/(^|[^(<\w])(https?:\/\/[^\s<>)\]]+)/) { match in
                let bare = String(match.2).replacing(/[.,;:!?'"]+$/, with: "")
                guard let url = URL(string: bare) else { return String(match.0) }
                return isFine(url) ? String(match.0) : "\(match.1)\(url.host() ?? "")"
            }
    }

    /// One short line, for a search or a note.
    public static func line(_ text: String, limit: Int) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}
