import NaturalLanguage
import Observation
import PontilCore
@preconcurrency import Translation
import WebKit

/// Translates one page with the translator that comes with macOS. The page's words never leave the Mac.
@Observable
final class PageTranslation {
    enum State: Equatable { case offered, working, done, original, failed(String) }

    private(set) var state = State.offered
    let source: Locale.Language
    let target: Locale.Language
    /// Set while macOS has to ask whether it may download a language. A view has to be there for that question.
    private(set) var download: TranslationSession.Configuration?
    @ObservationIgnored private weak var tab: Tab?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var translator: Translator?

    init(source: Locale.Language, target: Locale.Language, tab: Tab) {
        self.source = source
        self.target = target
        self.tab = tab
    }

    var isOn: Bool { state == .working || state == .done }

    func start() {
        guard work == nil, let tab else { return }
        let wasShown = state == .original
        state = .working
        work = Task { [weak self] in
            if wasShown { _ = await tab.call("pontilTranslate.turn(true)") }
            await self?.run(on: tab)
            self?.work = nil
        }
    }

    func showOriginal() {
        stop()
        state = .original
        Task { _ = await tab?.call("globalThis.pontilTranslate?.turn(false)") }
    }

    func stop() {
        work?.cancel()
        work = nil
        downloadEnded(false)
    }

    /// The page added something.
    func more() { if state == .done { start() } }

    /// macOS has downloaded the language, or the person decided against it.
    func downloadEnded(_ isThere: Bool) {
        download = nil
        answer?.resume(returning: isThere)
        answer = nil
    }

    private func run(on tab: Tab) async {
        if translator == nil {
            switch await LanguageAvailability().status(from: source, to: target) {
            case .installed: break
            case .supported:
                let isThere = await withCheckedContinuation { waiting in
                    answer = waiting
                    download = TranslationSession.Configuration(source: source, target: target)
                }
                guard isThere else {
                    if !Task.isCancelled { state = .offered }
                    return
                }
            default: return state = .failed("macOS can't translate \(Self.name(source)) into \(Self.name(target)) yet.")
            }
            translator = Translator(source, target)
        }
        guard let translator, let webView = tab.webView, !Task.isCancelled else { return }
        _ = try? await webView.evaluateJavaScript(WebSetup.resource("Translate") + "\n;0", in: nil, contentWorld: WebSetup.world)
        while !Task.isCancelled {
            guard let batch = await tab.call("return pontilTranslate.next(30)") as? [[String: Any]], !batch.isEmpty else { break }
            let sentences = batch.map { $0["pieces"] as? [String] ?? [] }
            do {
                let translated = try await translator.translate(sentences)
                guard !Task.isCancelled else { return }
                let list = zip(batch, translated).map { ["id": $0["id"] ?? 0, "pieces": $1] }
                _ = await tab.call("pontilTranslate.put(list)", ["list": list])
            } catch {
                if !Task.isCancelled { state = .failed("The translation stopped. \(error.localizedDescription)") }
                return
            }
        }
        guard !Task.isCancelled, state == .working else { return }
        state = .done
    }

    // MARK: Languages

    static func name(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? language.minimalIdentifier
        return Locale.current.localizedString(forIdentifier: language.script == nil || code != "zh" ? code : language.minimalIdentifier) ?? code
    }

    /// The language that pages are translated into.
    static var target: Locale.Language {
        let chosen = Browser.shared.settings.translatesInto
        return Locale.Language(identifier: chosen.isEmpty ? Locale.preferredLanguages.first ?? "en" : chosen)
    }

    /// Everything that macOS can translate, by name.
    static func supported() async -> [String] {
        let all = Set(await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier))
        return all.sorted { name(.init(identifier: $0)).localizedStandardCompare(name(.init(identifier: $1))) == .orderedAscending }
    }

    static func canTranslate(_ source: Locale.Language, into target: Locale.Language) async -> Bool {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed, .supported: true
        default: false
        }
    }

    /// The language of a text. What the page claims only counts if the text itself is too short to tell.
    @concurrent static func language(of sample: String, declared: String) async -> Locale.Language? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        if sample.count > 40, let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.75 { return Locale.Language(identifier: best.key.rawValue) }
        return declared.isEmpty ? nil : Locale.Language(identifier: declared)
    }
}

/// Keeps Apple's session away from the main actor. A page asks for one batch after another, so it is never used twice at once.
private nonisolated final class Translator: @unchecked Sendable {
    private let session: TranslationSession

    init(_ source: Locale.Language, _ target: Locale.Language) { session = TranslationSession(installedSource: source, target: target) }

    /// Each sentence comes in the pieces that the page splits it into, and goes back in as many.
    @concurrent func translate(_ sentences: [[String]]) async throws -> [[String]] {
        var requests: [TranslationSession.Request] = []
        for (index, pieces) in sentences.enumerated() {
            if pieces.count == 1 {
                requests.append(.init(sourceText: pieces[0], clientIdentifier: "\(index)"))
            } else if #available(macOS 26.4, *) {
                requests.append(.init(sourceText: Self.marked(pieces), clientIdentifier: "\(index)"))
            } else {
                for (place, piece) in pieces.enumerated() where piece.contains(where: \.isLetter) { requests.append(.init(sourceText: piece, clientIdentifier: "\(index).\(place)")) }
            }
        }
        var result = sentences
        for response in try await session.translations(from: requests) {
            let parts = (response.clientIdentifier ?? "").split(separator: ".").compactMap { Int($0) }
            guard let index = parts.first, result.indices.contains(index) else { continue }
            if parts.count == 2 {
                if result[index].indices.contains(parts[1]) { result[index][parts[1]] = Self.spaced(response.targetText, like: sentences[index][parts[1]]) }
            } else if result[index].count == 1 {
                result[index] = [response.targetText]
            } else if #available(macOS 26.4, *), let text = response.attributedTargetText {
                result[index] = SentencePieces.arrange(Self.pieces(text), count: sentences[index].count)
            }
        }
        return result
    }

    /// Links survive a translation, so each piece carries one that says which piece it is.
    private static func marked(_ pieces: [String]) -> AttributedString {
        var text = AttributedString()
        for (place, piece) in pieces.enumerated() {
            var part = AttributedString(piece)
            part.link = URL(string: "pontil:\(place)")
            text.append(part)
        }
        return text
    }

    private static func pieces(_ text: AttributedString) -> [SentencePieces.Piece] {
        text.runs.map { run in
            let mark = run.link?.absoluteString ?? ""
            return .init(mark.hasPrefix("pontil:") ? Int(mark.dropFirst(7)) : nil, String(text[run.range].characters))
        }
    }

    /// Pieces that were translated by themselves lose the spaces around them.
    private static func spaced(_ text: String, like original: String) -> String {
        (original.first?.isWhitespace == true ? " " : "") + text.trimmingCharacters(in: .whitespacesAndNewlines) + (original.last?.isWhitespace == true ? " " : "")
    }
}

extension Tab {
    /// Offers to translate a page in a language that the person doesn't use.
    func considerTranslation(sample: String, declared: String) {
        let settings = Browser.shared.settings
        guard translation == nil, let address = url, address.isWeb, settings.offersTranslation || continuesTranslation(address) else { return }
        Task {
            guard let source = await PageTranslation.language(of: sample, declared: declared), let code = source.languageCode?.identifier, url == address, translation == nil else { return }
            let target = PageTranslation.target, continues = continuesTranslation(address) && lastTranslation?.language == code
            let own = Set(Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier })
            guard code != target.languageCode?.identifier, continues || !own.contains(code) && !settings.keptLanguages.contains(code) else { return }
            guard await PageTranslation.canTranslate(source, into: target), url == address, translation == nil else { return }
            let new = PageTranslation(source: source, target: target, tab: self)
            translation = new
            if continues { new.start() }
        }
    }

    /// Someone who reads a site in translation wants the next page of it translated too.
    private func continuesTranslation(_ address: URL) -> Bool { lastTranslation.map { $0.host == address.host() } ?? false }

    func translate() {
        if let translation {
            if translation.isOn {
                translation.showOriginal()
                lastTranslation = nil
            } else {
                begin(translation)
            }
            return
        }
        Task {
            let sample = await text(limit: 1_000), address = url, target = PageTranslation.target
            let declared = await call("return document.documentElement.lang") as? String ?? ""
            guard url == address, translation == nil else { return }
            guard let source = await PageTranslation.language(of: sample, declared: declared) else {
                window?.show(.init(symbol: "character.bubble", text: "Pontil can't tell which language this is"))
                return
            }
            if source.languageCode == target.languageCode {
                window?.show(.init(symbol: "character.bubble", text: "This page is already in \(PageTranslation.name(target))"))
                return
            }
            let new = PageTranslation(source: source, target: target, tab: self)
            translation = new
            begin(new)
        }
    }

    private func begin(_ translation: PageTranslation) {
        if reader != nil { toggleReader() }
        let code = translation.source.languageCode?.identifier ?? ""
        lastTranslation = url?.host().map { (host: $0, language: code) }
        translation.start()
    }

    func dismissTranslation() {
        guard let translation else { return }
        translation.stop()
        self.translation = nil
    }
}
