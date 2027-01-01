import AppKit
import PontilCore
import Testing
import WebKit

@testable import Pontil

/// The assistant's tools, used the way a model uses them.
extension BrowserTests {
    /// Says yes to everything the assistant asks while something runs, and returns the questions.
    private func agreeing(in window: WindowModel, _ work: () async throws -> Void) async rethrows -> [String] {
        var questions: [String] = []
        let person = Task {
            while !Task.isCancelled {
                if let approval = window.assistant.approval {
                    questions.append(approval.question)
                    window.assistant.decide(.yes)
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { person.cancel() }
        try await work()
        return questions
    }

    private func number(_ name: String, in page: String) throws -> Int {
        let line = try #require(page.split(separator: "\n").first { $0.contains("“\(name)”") }, "\(name) in \(page)")
        return try #require(Int(line.drop { $0 != "[" }.dropFirst().prefix { $0.isNumber }))
    }

    @Test func assistantTidiesAndUndoes() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tabs = ["basic", "notes", "music", "mail"].map { window.open(page("\($0).html"), in: .newTab) }
        let tools = window.assistant.tools(), before = window.tabs.map(\.id)
        tools.begin("Tidy my tabs", in: window)
        let list = await tools.use("list_tabs", [:])
        #expect(!list.isError && list.text.contains("4. "))
        #expect(await !tools.use("group_tabs", ["tabs": [1, 3], "name": "Reading", "color": "moss"]).isError)
        #expect(window.tabs.map(\.id) == [tabs[0], tabs[2], tabs[1], tabs[3]].map(\.id) && window.groups.first?.name == "Reading")
        #expect(await !tools.use("close_tabs", ["tabs": ["4"]]).isError)
        #expect(window.tabs.count == 3)
        #expect(await !tools.use("create_space", ["name": "Later"]).isError)
        #expect(await !tools.use("move_tabs", ["tabs": [2], "space": "later"]).isError)
        #expect(window.spaceTabs.count == 2)
        #expect(await !tools.use("change_setting", ["name": "density", "value": "compact"]).isError)
        #expect(browser.settings.density == .compact)
        #expect(await tools.use("close_tabs", ["tabs": [99]]).isError)
        window.assistant.offerUndo()
        window.assistant.undo()
        #expect(window.tabs.map(\.id) == before && window.groups.isEmpty && browser.settings.density == .regular)
        #expect(!browser.spaces.contains { $0.name == "Later" })
    }

    @Test func assistantNeverSeesLogins() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("login.html"), in: .newTab)
        try await until("the page is there") { !tab.isLoading && tab.webView?.url != nil }
        let tools = window.assistant.tools()
        tools.begin("Sign in here", in: window)
        let asking = Task { await tools.use("get_login", [:]) }
        try await until("it asks for the login") { window.assistant.loginRequest != nil }
        window.assistant.give(.init(username: "ada@example.com", password: "correct horse"))
        let answer = await asking.value
        #expect(answer.text.contains("$username_1") && answer.text.contains("$password_1") && !answer.text.contains("horse"))
        let look = await tools.use("look", [:]).text
        let field = try #require(look.split(separator: "\n").first { $0.contains("field") && $0.contains("login, a code") })
        let index = try #require(Int(field.drop { $0 != "[" }.dropFirst().prefix { $0.isNumber }))
        #expect(await !tools.use("type", ["item": .number(Double(index)), "text": "$password_1"]).isError)
        #expect(try await script(tab, "return document.querySelector('input[type=password]').value") as? String == "correct horse")
        #expect(await !tools.use("look", [:]).text.contains("correct horse"))
        // The names are worth nothing after the task.
        tools.end()
        #expect(await tools.use("type", ["item": .number(Double(index)), "text": "$password_1"]).isError)
    }

    @Test func assistantUploadsOnlyAfterAsking() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("upload.html"), in: .newTab)
        try await loaded(tab, "Upload")
        let file = FileManager.default.temporaryDirectory.appending(path: "report.txt")
        try Data("hello".utf8).write(to: file)
        let tools = window.assistant.tools()
        tools.begin("Upload my report", in: window)
        tools.add([file])
        let look = await tools.use("look", [:]).text, button = try number("Attach files", in: look)
        // A plain click must not leave the person with a window to close.
        #expect(await tools.use("click", ["item": .number(Double(button))]).text.contains("upload_files"))
        let again = await tools.use("look", [:]).text, item = JSONValue.number(Double(try number("Attach files", in: again)))
        let questions = await agreeing(in: window) { #expect(await !tools.use("upload_files", ["item": item, "files": ["report.txt"]]).isError) }
        #expect(questions.count == 1)
        try await until("the page has the file") { (try? await script(tab, "return document.getElementById('names').textContent")) as? String == "report.txt 5" }
    }

    /// A whole conversation with a model that only exists here.
    @Test func assistantWorksWithAnyModel() async throws {
        let window = try await newWindow()
        defer { close(window) }
        _ = window.open(page("notes.html"), in: .newTab)
        var requests: [JSONValue] = []
        let server = try LocalServer { request in
            guard request.path == "/v1/chat/completions", let body = JSONValue(request.body) else { return .done(LocalRequest.response("404 Not Found")) }
            requests.append(body)
            let call: JSONValue = ["id": "c1", "type": "function", "function": ["name": "list_tabs", "arguments": "{}"]]
            let message: JSONValue = requests.count == 1 ? ["role": "assistant", "content": "", "tool_calls": [call]] : ["role": "assistant", "content": "You have **one** tab."]
            let reply: JSONValue = ["choices": [["message": message, "finish_reason": "stop"]]]
            return .done(LocalRequest.response("200 OK", type: "application/json", reply.data))
        }
        try await server.start()
        defer { server.stop() }
        let hub = ModelHub.shared, connection = ModelHub.Connection(name: "Test", format: .openAI, base: URL(string: "http://127.0.0.1:\(server.port)/v1")!, models: [.init(id: "m", name: "M")])
        try await hub.save(connection, key: nil)
        hub.choice = .init(source: .key, model: "m", name: "M", connection: connection.id)
        defer { hub.choice = .init(source: .apple) }
        window.assistant.take("How many tabs do I have?", in: window)
        try await until("it answers") { !window.assistant.isAnswering }
        #expect(window.assistant.messages.last?.text == "You have **one** tab.")
        #expect(requests.count == 2)
        #expect(requests.last?["messages"]?.list?.last?["content"]?.text?.contains("Notes") == true)
        await hub.remove(connection)
    }
}
