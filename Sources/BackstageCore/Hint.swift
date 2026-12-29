import Foundation

/// A note from the stand-in `open` to the app: "Claude is about to open this."
/// It carries no power. A forged one can only cause a wrong label.
public struct Hint: Codable, Equatable, Sendable {
    public let assistant: Assistant
    public let target: OpenTarget
    /// The assistant asked for the app to come to the front on purpose.
    public let foreground: Bool
    /// When the stand-in sent it, just before the app was opened. Reading it can take longer on a busy Mac.
    public let sent: Date

    public static let maximumSize = 2048

    public init(assistant: Assistant, target: OpenTarget, foreground: Bool, sent: Date = .now) {
        self.assistant = assistant
        self.target = target
        self.foreground = foreground
        self.sent = sent
    }

    /// The bytes to send, or nil if the hint is too big to be worth sending.
    public var message: [UInt8]? {
        guard let data = try? JSONEncoder().encode(self), data.count <= Self.maximumSize else { return nil }
        return Array(data)
    }

    public init?(message: [UInt8]) {
        guard message.count <= Self.maximumSize,
              let hint = try? JSONDecoder().decode(Hint.self, from: Data(message)) else { return nil }
        self = hint
    }
}
