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
        let isShared = ["github.io", "pages.dev", "workers.dev", "netlify.app", "vercel.app", "blogspot.com", "web.app", "herokuapp.com"].contains(parts.suffix(2).joined(separator: "."))
        return parts.suffix(isPair || isShared ? 3 : 2).joined(separator: ".")
    }

    /// Whether the person named this site in the request, by address or by name.
    public static func isNamed(_ url: URL, in request: String) -> Bool {
        guard let host = url.host() else { return false }
        let site = site(host), name = site.split(separator: ".").first.map(String.init) ?? site
        return request.localizedCaseInsensitiveContains(site) || (name.count > 2 && words(request).contains(name))
    }

    /// An answer without links or pictures of the model's making. Pontil adds the real sources itself.
    public static func withoutLinks(_ text: String) -> String {
        text.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) }.replacing(/https?:\/\/\S+/) { match in URL(string: String(match.0))?.host() ?? "" }
    }

    /// One short line, for a search or a note.
    public static func line(_ text: String, limit: Int) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}
