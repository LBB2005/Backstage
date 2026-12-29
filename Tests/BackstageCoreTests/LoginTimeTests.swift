import Foundation
import Testing
@testable import BackstageCore

@Suite struct LoginTimeTests {
    private let login = Date(timeIntervalSince1970: 1_000_000)

    @Test(arguments: [(0.0, true), (90, true), (121, false), (-5, false)])
    func `only apps opened just after login are explained by it`(seconds: Double, expected: Bool) {
        #expect(LoginTime.explains(launched: login + seconds, login: login) == expected)
    }

    @Test func `an unknown login time explains nothing`() {
        #expect(!LoginTime.explains(launched: login, login: nil))
    }

    @Test func `a login time is never in the future`() {
        if let time = LoginTime.current() { #expect(time <= .now) }
    }
}
