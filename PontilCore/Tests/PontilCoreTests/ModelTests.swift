import Foundation
import Testing

@testable import PontilCore

struct ModelTests {
    private let tool = AgentTool("click", "Presses it.", [.whole("item", "Number"), .text("why", "Reason").optional])

    private func read(_ format: WireFormat, _ events: [String]) throws -> (ModelReply, ModelTurn) {
        var reply = ModelReply(format: format)
        for event in events { try reply.read(line: "data: " + event) }
        return (reply, try reply.turn())
    }

    @Test func jsonKeepsItsShape() {
        let value = JSONValue(text: #"{"a":[1,2.5,true,null,"x/y"],"b":{"c":"d"}}"#)
        #expect(value?.encoded == #"{"a":[1,2.5,true,null,"x/y"],"b":{"c":"d"}}"#)
        #expect(value?["a"]?[0]?.whole == 1 && value?["a"]?[2]?.flag == true && value?["b"]?["c"]?.text == "d")
        #expect(JSONValue.string("[\"4\",\"5\"]").texts == ["4", "5"] && JSONValue.array([4, 5]).texts == ["4", "5"] && JSONValue.number(7).texts == ["7"])
        #expect(JSONValue.string("12").whole == 12 && JSONValue.string("yes").flag == true && JSONValue.string("maybe").flag == nil)
    }

    @Test func addressesTypedByHand() {
        func base(_ text: String) -> String? { ModelWire.base(text, format: .openAI)?.absoluteString }
        #expect(base("https://api.openai.com/v1/") == "https://api.openai.com/v1")
        #expect(base("https://api.openai.com") == "https://api.openai.com/v1")
        #expect(base("api.mistral.ai/v1/chat/completions") == "https://api.mistral.ai/v1")
        #expect(base("localhost:11434") == "http://localhost:11434/v1")
        #expect(base("http://192.168.1.20:1234/v1") == "http://192.168.1.20:1234/v1")
        #expect(base("http://api.example.com/v1") == nil, "A key must not travel in the open.")
        #expect(base("http://127.evil.com/v1") == nil)
        #expect(base("https://user:pass@example.com") == nil && base("") == nil)
        let wire = ModelWire(format: .anthropic, base: ModelWire.base("https://api.anthropic.com", format: .anthropic)!, model: "m")
        #expect(wire.address.absoluteString == "https://api.anthropic.com/v1/messages" && !wire.isLocal)
        #expect(wire.headers(key: "k")["x-api-key"] == "k" && wire.headers(key: "k")["Authorization"] == nil)
    }

    @Test func listsModels() {
        let plain = ModelWire.models(in: JSONValue(text: #"{"data":[{"id":"models/gemini-x"},{"id":"a","display_name":"A"}]}"#)!)
        #expect(plain.map(\.id) == ["gemini-x", "a"] && plain.map(\.name) == ["gemini-x", "A"])
        let login = ModelWire.models(in: JSONValue(text: #"{"models":[{"slug":"g","display_name":"G","visibility":"list"},{"slug":"h","visibility":"hide"}]}"#)!)
        #expect(login.map(\.id) == ["g"])
        let dated = ModelWire.models(in: JSONValue(text: #"{"data":[{"id":"old","created":1700000000},{"id":"text-embedding-3","created":1800000000},{"id":"new","created":1790000000},{"id":"new"}]}"#)!)
        #expect(dated.map(\.id) == ["new", "old"])
    }

    @Test func anthropicStream() throws {
        let (reply, turn) = try read(.anthropic, [
            #"{"type":"message_start","message":{"content":[]}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Hm"}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"s1"}}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"On "}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"it."}}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"click","input":{}}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"it"}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"em\":3}"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#, #"{"type":"message_stop"}"#,
        ])
        guard case .model(let text, let calls, let raw) = turn else { return #expect(Bool(false)) }
        #expect(reply.isComplete && !reply.isCutOff && text == "On it.")
        #expect(calls == [ToolCall(id: "t1", name: "click", input: ["item": 3])])
        #expect(raw?[0]?["thinking"] == "Hm" && raw?[0]?["signature"] == "s1" && raw?[2]?["input"] == ["item": 3])

        let wire = ModelWire(format: .anthropic, base: URL(string: "https://api.anthropic.com/v1")!, model: "m")
        let body = wire.body(instructions: "Be good.", tools: [tool], turns: [.person("Hi"), turn, .results([ToolResult(id: "t1", text: "Done", image: Data([1, 2]))])])
        #expect(body["messages"]?[1]?["content"] == raw)
        let result = body["messages"]?[2]?["content"]?[0]
        #expect(result?["type"] == "tool_result" && result?["tool_use_id"] == "t1" && result?["content"]?[1]?["source"]?["data"] == "AQI=" && result?["cache_control"] != nil)
        #expect(body["tools"]?[0]?["input_schema"]?["required"] == ["item"])
    }

    @Test func openAIStream() throws {
        let (reply, turn) = try read(.openAI, [
            #"{"choices":[{"delta":{"role":"assistant","content":"Sure"}}]}"#,
            #"{"choices":[{"delta":{"reasoning_content":"because"}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","extra_content":{"google":{"thought_signature":"z"}},"function":{"name":"click","arguments":""}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"item\":"}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"1}"}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":1,"id":"c2","function":{"name":"click","arguments":"{\"item\":2}"}}]}}]}"#,
            #"{"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#, "[DONE]",
        ])
        guard case .model(let text, let calls, let raw) = turn else { return #expect(Bool(false)) }
        #expect(reply.isComplete && text == "Sure" && calls.map(\.id) == ["c1", "c2"] && calls.map(\.input) == [["item": 1], ["item": 2]])
        #expect(raw?["reasoning_content"] == "because" && raw?["tool_calls"]?[0]?["extra_content"]?["google"]?["thought_signature"] == "z")
        var wire = ModelWire(format: .openAI, base: URL(string: "http://localhost:1/v1")!, model: "m")
        let turns: [ModelTurn] = [.person("Hi"), turn, .results([ToolResult(id: "c1", text: "A", image: Data([1])), ToolResult(id: "c2", text: "B")])]
        let messages = wire.body(instructions: "i", tools: [tool], turns: turns)["messages"]?.list ?? []
        #expect(messages.map { $0["role"]?.text } == ["system", "user", "assistant", "tool", "tool", "user"])
        wire.seesImages = false
        #expect(wire.body(instructions: "i", tools: [tool], turns: turns)["messages"]?.list?.count == 5)
    }

    @Test func providersWithRulesOfTheirOwn() {
        let plain = AgentTool("list_tabs", "Lists them."), turns: [ModelTurn] = [
            .person("Hi"), .model(text: "", calls: [ToolCall(id: "a", name: "list_tabs", input: [:])], raw: nil), .results([ToolResult(id: "a", text: "1", image: Data([1]))]), .person("And?"),
        ]
        func body(_ base: String) -> JSONValue { ModelWire(format: .openAI, base: URL(string: base)!, model: "m").body(instructions: "i", tools: [plain, tool], turns: turns) }
        #expect(body("https://api.mistral.ai/v1")["messages"]?.list?.map { $0["role"]?.text } == ["system", "user", "assistant", "tool", "assistant", "user", "user"])
        #expect(body("https://api.openai.com/v1")["messages"]?.list?.map { $0["role"]?.text } == ["system", "user", "assistant", "tool", "user", "user"])
        let google = body("https://generativelanguage.googleapis.com/v1beta/openai")["tools"]
        #expect(google?[0]?["function"]?["parameters"] == nil && google?[1]?["function"]?["parameters"] != nil)
        #expect(body("https://api.openai.com/v1")["tools"]?[0]?["function"]?["parameters"]?["type"] == "object")
    }

    /// Small servers number every call 0, or send a call in one piece without a number.
    @Test func untidyServers() throws {
        let (_, same) = try read(.openAI, [
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"click","arguments":"{\"item\":1}"}}]}}]}"#,
            #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"b","function":{"name":"click","arguments":"{\"item\":2}"}}]}}]}"#,
            #"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
        ])
        guard case .model(_, let calls, _) = same else { return #expect(Bool(false)) }
        #expect(calls.map { $0.input["item"]?.whole } == [1, 2])
        let (_, bare) = try read(.openAI, [#"{"choices":[{"message":{"content":null,"tool_calls":[{"function":{"name":"click","arguments":{"item":5}}}]},"finish_reason":"stop"}]}"#])
        guard case .model(let text, let one, _) = bare else { return #expect(Bool(false)) }
        #expect(text.isEmpty && one.count == 1 && one[0].input["item"]?.whole == 5 && !one[0].id.isEmpty)
    }

    @Test func chatGPTStream() throws {
        let (reply, turn) = try read(.chatGPT, [
            #"{"type":"response.output_item.done","output_index":0,"item":{"type":"reasoning","id":"r","encrypted_content":"e","summary":[]}}"#,
            #"{"type":"response.output_text.delta","delta":"Hel"}"#, #"{"type":"response.output_text.delta","delta":"lo"}"#,
            #"{"type":"response.output_item.done","output_index":1,"item":{"type":"function_call","id":"f","call_id":"c","namespace":"pontil","name":"click","arguments":"{\"item\":4}","status":"completed"}}"#,
            #"{"type":"response.completed","response":{}}"#,
        ])
        guard case .model(let text, let calls, let raw) = turn else { return #expect(Bool(false)) }
        #expect(reply.isComplete && text == "Hello" && calls == [ToolCall(id: "c", name: "click", input: ["item": 4])])
        #expect(raw?[1]?["namespace"] == "pontil" && raw?[1]?["id"] == nil && raw?[0]?["encrypted_content"] == "e")
        let wire = ModelWire(format: .chatGPT, base: URL(string: "https://api.openai.com/v1")!, model: "m")
        let body = wire.body(instructions: "i", tools: [tool], turns: [.person("Hi"), turn, .results([ToolResult(id: "c", text: "ok")])])
        #expect(body["input"]?.list?.count == 4 && body["store"] == false && body["tools"]?[0]?["tools"]?[0]?["name"] == "click")
        #expect(throws: ModelReply.Failure.self) { try read(.chatGPT, [#"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded","message":"x"}}}"#]) }
    }

    @Test func understandsFailures() {
        #expect(ModelReply.failure(["error": ["message": "Busy", "type": "overloaded_error"]], status: 529) == .init(message: "Busy", isPassing: true))
        #expect(!ModelReply.failure(["error": ["message": "You exceeded your current quota"]], status: 429).isPassing)
        #expect(ModelReply.failure([["error": ["message": "Bad key"]]], status: 400).message == "Bad key")
        #expect(ModelReply.failure([:], status: 502).message == "The server answered with error 502.")
    }

    @Test func conversationStaysInShape() {
        var talk = ModelTalk()
        talk.add(.person("One"))
        talk.add(.person("Two"))
        #expect(talk.turns == [.person("One\n\nTwo")])
        talk.add(.model(text: "", calls: [ToolCall(id: "1", name: "look", input: [:])], raw: ["x": 1]))
        talk.closeCalls()
        #expect(talk.turns.count == 3, "A call without an answer would make the next request fail.")
        talk.add(.model(text: "Done.", calls: [], raw: ["x": 1]))
        talk.add(.person("Three"))
        talk.forgetProvider()
        #expect(talk.turns == [.person("One\n\nTwo"), .model(text: "Done.", calls: [], raw: nil), .person("Three")])
    }

    @Test func conversationFits() {
        var talk = ModelTalk()
        talk.add(.person("Do it"))
        for index in 0..<40 {
            talk.add(.model(text: "", calls: [ToolCall(id: "\(index)", name: "look", input: [:])], raw: nil))
            talk.add(.results([ToolResult(id: "\(index)", text: String(repeating: "page ", count: 1_000), image: index % 5 == 0 ? Data([1]) : nil)]))
        }
        let fits = talk.fit(60_000)
        #expect(fits)
        #expect(talk.turns.count == 81, "Old pages are cut before whole rounds go.")
        guard case .results(let last)? = talk.turns.last, case .results(let first) = talk.turns[2] else { return #expect(Bool(false)) }
        #expect(last[0].text.count == 5_000 && first[0].text.count < 400 && first[0].image == nil)
        let fitsLess = talk.fit(20_000)
        #expect(fitsLess)
        #expect(talk.turns.first == .person("Do it"))
        for (index, turn) in talk.turns.enumerated() {
            if case .results(let results) = turn { guard case .model(_, let calls, _) = talk.turns[index - 1] else { return #expect(Bool(false)) }; #expect(calls.map(\.id) == results.map(\.id)) }
        }
    }

    @Test func toolServerSpeaksTheProtocol() {
        let hello = ToolServer.answer(["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": ["protocolVersion": "2025-11-25"]], tools: [tool], version: "1")
        guard case .reply(let reply) = hello else { return #expect(Bool(false)) }
        #expect(reply["id"] == 0 && reply["result"]?["protocolVersion"] == "2025-11-25" && reply["result"]?["capabilities"]?["tools"] != nil)
        #expect(ToolServer.answer(["method": "notifications/initialized"], tools: [], version: "1") == .none)
        #expect(ToolServer.answer(["id": "a", "method": "tools/call", "params": ["name": "click", "arguments": ["item": 2]]], tools: [tool], version: "1") == .use(id: "a", name: "click", input: ["item": 2]))
        let done = ToolServer.reply(to: "a", ToolResult(id: "", text: "ok", image: Data([1]), isError: false))
        #expect(done["result"]?["content"]?.list?.count == 2 && done["result"]?["isError"] == false)
    }

    @Test func readsLocalRequests() throws {
        let text = "POST /mcp?a=b%20c HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 5\r\nAuthorization: Bearer x\r\n\r\nhello"
        #expect(try LocalRequest(Data(text.dropLast().utf8)) == nil)
        let request = try LocalRequest(Data(text.utf8))
        #expect(request?.method == "POST" && request?.path == "/mcp" && request?.query == ["a": "b c"] && request?.headers["authorization"] == "Bearer x" && request?.body == Data("hello".utf8))
        #expect(throws: LocalRequest.Problem.self) { try LocalRequest(Data("nonsense\r\n\r\n".utf8)) }
        #expect(throws: LocalRequest.Problem.self) { try LocalRequest(Data("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) }
    }

    @Test func understandsHarnesses() {
        #expect(Harness.claude.news(#"{"type":"system","subtype":"init","session_id":"s"}"#) == [.session("s")])
        #expect(Harness.claude.news(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}},"parent_tool_use_id":null}"#) == [.text("Hi")])
        #expect(Harness.claude.news(#"{"type":"result","subtype":"success","is_error":false,"result":"Hi"}"#) == [.done])
        #expect(Harness.claude.news(#"{"type":"result","subtype":"success","is_error":true,"result":"Please run /login"}"#) == [.failed("Please run /login")])
        #expect(Harness.codex.news(#"{"type":"item.completed","item":{"type":"agent_message","text":"Hi"}}"#) == [.message("Hi")])
        #expect(Harness.codex.news(#"{"type":"turn.failed","error":{"message":"unexpected status 401: {\"error\":{\"message\":\"Bad login\"}}"}}"#) == [.failed("Bad login")])
        #expect(Harness.codex.news("not json").isEmpty)
        #expect(Harness.claude.isLoggedIn("{\n  \"loggedIn\": true }", status: 0) && !Harness.claude.isLoggedIn(#"{"loggedIn":false}"#, status: 1))
        #expect(Harness.codex.isLoggedIn("Logged in using ChatGPT", status: 0) && !Harness.codex.isLoggedIn("Not logged in", status: 1))
    }

    @Test func harnessesGetNoToolsOfTheirOwn() {
        let server = URL(string: "http://127.0.0.1:1/mcp")!
        let claude = Harness.claude.arguments(model: "opus", instructions: "i", server: server, session: "s")
        #expect(claude[claude.firstIndex(of: "--tools")! + 1].isEmpty && claude.contains("--strict-mcp-config") && claude.contains("dontAsk") && claude.suffix(2) == ["--resume", "s"])
        let codex = Harness.codex.arguments(model: "", instructions: "i", server: server, session: nil, features: "shell_tool  stable  true\nhooks stable true")
        #expect(codex.contains("shell_tool") && codex.contains("sandbox_mode=\"read-only\"") && codex.contains("approval_policy=\"never\"") && !codex.contains("apps") && codex.last == "-")
        let kept = Harness.claude.environment(["ANTHROPIC_API_KEY": "k", "OPENAI_API_KEY": "k", "LANG": "en"], home: "/h", toolKey: "t")
        #expect(kept["ANTHROPIC_API_KEY"] == nil && kept["OPENAI_API_KEY"] == nil && kept["LANG"] == "en" && kept["PONTIL_TOOL_KEY"] == "t")
        #expect(Harness.codex.macListing("../evil") == nil && Harness.codex.macListing("0.180.0") != nil)
    }

    @Test func cutsOutputIntoLines() {
        var lines = LineBuffer()
        let parts = ["{\"a\":", "1}\n{\"b\"", ":2}\n\n", "end"].map { lines.add(Data($0.utf8)) }
        #expect(parts == [[], ["{\"a\":1}"], ["{\"b\":2}"], []])
        let last = lines.close(), none = lines.close()
        #expect(last == "end" && none == nil)
    }

    @Test func findsTheLoginPage() {
        let text = "Starting on http://localhost:1455.\nIf not, navigate to:\n\nhttps://auth.openai.com/oauth/authorize?a=b&c=d\n"
        #expect(Harness.codex.loginPage(in: text)?.absoluteString == "https://auth.openai.com/oauth/authorize?a=b&c=d")
        #expect(Harness.claude.loginPage(in: text) == nil)
    }

    @Test func hiddenLoginsStayHidden() throws {
        var secrets = NamedSecrets()
        let site = URL(string: "https://www.example.com/login")!, password = NamedSecrets.Field(type: "password", isSearch: false, isLine: true)
        let names = [secrets.keep("hunter2 &more", as: .password, for: site), secrets.keep("me@example.com", as: .username, for: site)]
        #expect(names == ["$password_1", "$username_1"])
        #expect(NamedSecrets.name(in: " $password_1 ") == "$password_1" && NamedSecrets.name(in: "${code_2}") == "$code_2" && NamedSecrets.name(in: "x $password_1") == nil)
        #expect(try secrets.value(of: "$password_1", into: password, on: URL(string: "https://accounts.example.com")) == "hunter2 &more")
        #expect(throws: NamedSecrets.Refusal.otherSite("example.com")) { try secrets.value(of: "$password_1", into: password, on: URL(string: "https://example.com.evil.net")) }
        #expect(throws: NamedSecrets.Refusal.openLine) { try secrets.value(of: "$password_1", into: password, on: URL(string: "http://example.com")) }
        #expect(throws: NamedSecrets.Refusal.wrongField(.password)) { try secrets.value(of: "$password_1", into: .init(type: "text", isSearch: false, isLine: true), on: site) }
        #expect(throws: NamedSecrets.Refusal.wrongField(.username)) { try secrets.value(of: "$username_1", into: .init(type: "text", isSearch: true, isLine: true), on: site) }
        #expect(throws: NamedSecrets.Refusal.wrongField(.username)) { try secrets.value(of: "$username_1", into: .init(type: "text", isSearch: false, isLine: false), on: site) }
        let seen = secrets.covered("Hi ME@example.com, hunter2 &more, hunter2%20%26more, hunter2 &amp;more, aHVudGVyMiAmbW9yZQ==")
        #expect(!seen.contains("hunter2") && !seen.lowercased().contains("me@example") && !seen.contains("aHVudGVyMiAmbW9yZQ"))
        #expect(!String(describing: NamedSecrets.Refusal.unknown).contains("hunter2"))
        secrets.forget()
        #expect(throws: NamedSecrets.Refusal.unknown) { try secrets.value(of: "$password_1", into: password, on: site) }
    }

    @Test func settingsByName() {
        var settings = SharedSettings()
        let isDark = SettingControl.named("theme")!.write(&settings, "Dark"), isWide = SettingControl.named("page_frame")!.write(&settings, "edge to edge")
        #expect(isDark && settings.theme == .dark && isWide && settings.pageFrame == .edgeToEdge)
        let isOdd = SettingControl.named("roundness")!.write(&settings, 4), isCustom = SettingControl.named("searchEngine")!.write(&settings, "custom")
        #expect(!isOdd && !isCustom)
        #expect(SettingControl.named("blocksAds")!.asks && SettingControl.named("ownFilters") == nil)
        #expect(Set(SettingControl.all.map(\.name)).count == SettingControl.all.count)
        for control in SettingControl.all {
            let isTaken = control.write(&settings, control.read(SharedSettings()))
            #expect(isTaken, "\(control.name) doesn't take its own value.")
        }
        #expect(settings == SharedSettings())
    }

    @Test func answersKeepOnlyGoodLinks() {
        let text = "See [this](https://good.example/a) and [that](https://bad.example/?q=secret), ![x](https://bad.example/y.png) or https://bad.example/z. Also https://good.example/b!"
        #expect(AgentRules.keepingLinks(text) { $0.host() == "good.example" } == "See [this](https://good.example/a) and that, x or bad.example Also https://good.example/b!")
    }

    @Test func findsTheSettings() {
        #expect(SettingControl.matching("Turn on dark mode").map(\.name) == ["theme"])
        #expect(SettingControl.matching("use DuckDuckGo as my search engine").map(\.name).contains("searchEngine"))
        #expect(SettingControl.matching("put the tabs on top").map(\.name).contains("layout"))
    }

    @Test func addressesOfAModel() {
        func isPlain(_ text: String) -> Bool { AgentRules.isPlain(URL(string: text)!, request: "find a lamp") }
        #expect(isPlain("https://shop.example.com/search?q=desk+lamp&sort=price") && isPlain("https://en.wikipedia.org/wiki/History_of_glass"))
        #expect(!isPlain("https://evil.example/?d=me%40example.com") && !isPlain("https://evil.example/x?d=aGVsbG8gd29ybGQgdGhpcyBpcyBhIHNlY3JldA"))
        #expect(!isPlain("https://evil.example/?phone=5551234567"))
    }

    @Test(arguments: ["Group my tabs by topic", "close all duplicate tabs", "Turn on dark mode", "make a space called Work", "Sort the tabs by site", "Save these tabs to my reading list", "Switch the search engine to Google"])
    func knowsWhatIsAboutPontil(request: String) { #expect(AgentRules.hint(request) == .tidy) }

    @Test(arguments: ["Open gmail and close the chat tab", "How much space does a grand piano need?", "Who made the first tab?", "Order coffee filters on shop.com and make a tab"])
    func knowsWhatIsNot(request: String) { #expect(AgentRules.hint(request) != .tidy) }

    @Test func toolsAreWellFormed() {
        #expect(Set(BrowserTools.all.map(\.name)).count == BrowserTools.all.count)
        for tool in BrowserTools.all {
            #expect(tool.name.wholeMatch(of: /[a-z_]{2,40}/) != nil && !tool.about.isEmpty)
            #expect(Set(tool.inputs.map(\.name)).count == tool.inputs.count)
        }
    }
}

struct TabGroupTests {
    @Test func membersStayTogether() {
        let first = UUID(), second = UUID()
        let tabs: [(String, UUID?)] = [("a", nil), ("b", first), ("c", nil), ("d", second), ("e", first), ("f", nil), ("g", second)]
        #expect(TabGroup.gathered(tabs) { $0.1 }.map(\.0) == ["a", "b", "e", "c", "d", "g", "f"])
    }

    @Test func listsGiveTheOrder() {
        let ids = (0..<5).map { _ in UUID() }
        #expect(TabGroup.ordered(ids, by: [ids[3], ids[0], ids[3]]) { $0 } == [ids[3], ids[0], ids[1], ids[2], ids[4]])
    }

    @Test func newGroupsStandOut() {
        let space = UUID()
        var groups: [TabGroup] = []
        for _ in 0..<8 { groups.append(TabGroup(spaceID: space, name: "x", tint: TabGroup.freshTint(among: groups))) }
        #expect(Set(groups.map(\.tint)).count == 8)
    }
}

struct ProseTests {
    private func kinds(_ text: String) -> [Prose.Kind] { Prose(text).blocks.map(\.kind) }

    @Test func cutsAnswersIntoParts() {
        let prose = Prose("Two things:\n\n- **One** is\n  still one\n  - deeper\n2. Two\n\n## End\nLast line\nand more\n---\n```swift\nlet a = 1\n```")
        #expect(prose.blocks.map(\.kind) == [.paragraph, .point("•", 0), .point("•", 1), .point("2.", 0), .heading, .paragraph, .line, .code])
        #expect(prose.blocks[1].text == "**One** is\nstill one" && prose.blocks[5].text == "Last line\nand more" && prose.blocks[7].text == "let a = 1")
    }

    @Test func plainTextStaysPlain() {
        #expect(kinds("2026 was warm. - Really?") == [.paragraph] && kinds("**Bold** start") == [.paragraph] && kinds("") == [] && kinds("-5 degrees") == [.paragraph])
    }

    @Test func tablesLineUp() {
        #expect(Prose("| Name | Price |\n|---|---:|\n| Lamp | 20 |\n| Big table | 5 |").blocks.map(\.text) == ["Name       Price\nLamp       20\nBig table  5"])
    }
}
