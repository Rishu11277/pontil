import Foundation
import Testing

@testable import PontilCore

@Suite struct ToolTests {
    @Test(arguments: [
        ("2+2", 4.0), ("12 * (3 + 4)", 84), ("2^10", 1024), ("-3 + 5", 2), ("15% of 80", 12), ("10/4", 2.5),
        ("2^-1", 0.5), ("-2^2", -4), ("1,000 * 3 =", 3000), ("50%*50%", 0.25), ("2^3^2", 512),
    ])
    func calculates(input: String, expected: Double) throws {
        #expect(abs(try #require(Calculator.evaluate(input)) - expected) < 1e-9)
    }

    @Test(arguments: [
        "hello", "42", "-7", "1/0", "2+", "(2+3", "555-123-4567", "12/31/2026", "c++", "2 apples + 3", "", "..+1",
    ])
    func leavesOtherTextAlone(input: String) {
        #expect(Calculator.evaluate(input) == nil)
    }

    @Test func deeplyNestedInputIsSafe() {
        #expect(Calculator.evaluate(String(repeating: "-", count: 190) + "1") == nil)
    }

    @Test func readsPasswordExports() {
        let chrome = "name,url,username,password,note\r\nExample,https://login.example.com/x,asha,\"p,\"\"w\",\r\nBad,,u,p,\r\n"
        #expect(PasswordCSV.parse(chrome) == [.init(host: "login.example.com", username: "asha", password: "p,\"w")])
        let safari = "\u{FEFF}Title,URL,Username,Password,Notes,OTPAuth\nA,https://a.com/,u,\"line\nbreak\",,\n"
        #expect(PasswordCSV.parse(safari) == [.init(host: "a.com", username: "u", password: "line\nbreak")])
        #expect(PasswordCSV.parse("just,some,text").isEmpty)
    }
}
