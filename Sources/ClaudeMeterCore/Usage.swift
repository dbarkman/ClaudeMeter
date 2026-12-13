import Foundation

/// One reading of the Claude plan limits. Percentages are 0–100.
///
/// Some plans (Max 20x) have only a weekly limit; others (Pro, Max 5x) also have a
/// five-hour session limit. `sessionUsed` is nil when the plan has no session limit.
public struct Usage: Equatable {
    public let sessionUsed: Double?
    public let sessionResetsAt: Date?
    public let weekUsed: Double
    public let weekResetsAt: Date
    public let fetchedAt: Date

    public init(sessionUsed: Double?, sessionResetsAt: Date?, weekUsed: Double, weekResetsAt: Date, fetchedAt: Date) {
        self.sessionUsed = sessionUsed
        self.sessionResetsAt = sessionResetsAt
        self.weekUsed = weekUsed
        self.weekResetsAt = weekResetsAt
        self.fetchedAt = fetchedAt
    }

    public var hasSessionLimit: Bool { sessionUsed != nil }

    public var sessionLeft: Double? { sessionUsed.map { max(0, 100 - $0) } }

    /// The higher of the limits the plan has, which sets the menu bar color.
    public var highestUsed: Double { max(sessionUsed ?? 0, weekUsed) }

    /// The menu bar text: session used / week used / week elapsed, such as "51/25/35",
    /// or "25/35" when the plan has only a weekly limit.
    public func menuTitle(now: Date) -> String {
        let week = Int(weekUsed.rounded())
        let elapsed = Int((weekElapsedFraction(now: now) * 100).rounded())
        guard let sessionUsed else { return "\(week)/\(elapsed)" }
        return "\(Int(sessionUsed.rounded()))/\(week)/\(elapsed)"
    }

    /// How far through the current week we are, 0...1.
    public func weekElapsedFraction(now: Date) -> Double {
        Schedule.weekElapsedFraction(resetsAt: weekResetsAt, now: now)
    }
}

public enum UsageProblem: Error, Equatable {
    case notSignedIn
    case expired
    case http(Int)
    case badResponse
    case network(String)

    public var message: String {
        switch self {
        case .notSignedIn:
            return "Claude Code isn't signed in. Run claude in Terminal and use /login."
        case .expired:
            return "Couldn't renew the Claude Code sign-in automatically. Run claude once in Terminal."
        case .http(let code):
            return "The usage service returned an error (\(code))."
        case .badResponse:
            return "The usage service sent a response ClaudeMeter doesn't understand."
        case .network(let detail):
            return "Can't reach Anthropic: \(detail)"
        }
    }
}
