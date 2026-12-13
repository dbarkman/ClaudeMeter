import Foundation
import Testing
@testable import ClaudeMeterCore

struct ParsingTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-12T20:00:00Z")!

    @Test func parsesBothWindows() throws {
        let json = """
        {"five_hour":{"utilization":51.0,"resets_at":"2026-11-12T22:05:00.123456+00:00"},
         "seven_day":{"utilization":25,"resets_at":"2026-11-15T18:00:00Z"},
         "seven_day_opus":null}
        """
        let usage = try UsageService.parse(Data(json.utf8), now: now)
        #expect(usage.sessionUsed == 51)
        #expect(usage.sessionLeft == 49)
        #expect(usage.weekUsed == 25)
        let sessionReset = try #require(usage.sessionResetsAt)
        #expect(abs(sessionReset.timeIntervalSince(ISO8601DateFormatter().date(from: "2026-11-12T22:05:00Z")!)) < 1)
        #expect(usage.weekResetsAt == ISO8601DateFormatter().date(from: "2026-11-15T18:00:00Z")!)
    }

    @Test func missingResetsFallBack() throws {
        let json = #"{"five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":3}}"#
        let usage = try UsageService.parse(Data(json.utf8), now: now)
        #expect(usage.sessionResetsAt == nil)
        #expect(usage.weekResetsAt == Schedule.nextSundayEleven(after: now))
    }

    @Test func weekOnlyPlanHasNoSession() throws {
        // Max 20x: no session limit, so five_hour is null.
        let json = """
        {"five_hour":null,
         "seven_day":{"utilization":29,"utilization_precise":28.1,"resets_at":"2026-12-13T18:00:00.194105+00:00"},
         "limits":[{"kind":"weekly_all","percent":29,"percent_precise":28.1,"resets_at":"2026-12-13T17:59:59.704141+00:00"}]}
        """
        let usage = try UsageService.parse(Data(json.utf8), now: now)
        #expect(usage.sessionUsed == nil)
        #expect(usage.sessionLeft == nil)
        #expect(!usage.hasSessionLimit)
        #expect(usage.weekUsed == 29)
        #expect(usage.highestUsed == 29)
    }

    @Test func missingSessionKeyMeansNoSession() throws {
        let usage = try UsageService.parse(Data(#"{"seven_day":{"utilization":12}}"#.utf8), now: now)
        #expect(usage.sessionUsed == nil)
    }

    @Test func sessionPlanShowsBoth() throws {
        let json = #"{"five_hour":{"utilization":51.4},"seven_day":{"utilization":24.6}}"#
        let usage = try UsageService.parse(Data(json.utf8), now: now)
        #expect(usage.sessionUsed == 51.4)
        #expect(usage.highestUsed == 51.4)
    }

    @Test func menuTitleWithSessionShowsSessionWeekAndElapsed() {
        let resets = now.addingTimeInterval(4.55 * 86_400) // 35% of the week gone
        let usage = Usage(sessionUsed: 50.4, sessionResetsAt: nil, weekUsed: 24.6, weekResetsAt: resets, fetchedAt: now)
        #expect(usage.menuTitle(now: now) == "50/25/35")
    }

    @Test func menuTitleWeekOnlyShowsWeekAndElapsed() {
        let resets = now.addingTimeInterval(4.55 * 86_400)
        let usage = Usage(sessionUsed: nil, sessionResetsAt: nil, weekUsed: 25, weekResetsAt: resets, fetchedAt: now)
        #expect(usage.menuTitle(now: now) == "25/35")
        #expect(usage.menuTitle(now: resets) == "25/100")
        #expect(usage.menuTitle(now: resets.addingTimeInterval(-7 * 86_400)) == "25/0")
    }

    @Test func weekFallsBackToLimitsList() throws {
        let json = """
        {"five_hour":null,"seven_day":null,
         "limits":[{"kind":"weekly_scoped","percent":4},
                   {"kind":"weekly_all","percent":29,"percent_precise":28.1,"resets_at":"2026-12-13T18:00:00Z"}]}
        """
        let usage = try UsageService.parse(Data(json.utf8), now: now)
        #expect(usage.weekUsed == 28.1)
        #expect(usage.weekResetsAt == ISO8601DateFormatter().date(from: "2026-12-13T18:00:00Z")!)
        #expect(usage.sessionUsed == nil)
    }

    @Test func noWeeklyLimitIsUnexpected() {
        #expect(throws: UsageProblem.badResponse) {
            try UsageService.parse(Data(#"{"five_hour":{"utilization":10},"seven_day":null}"#.utf8), now: now)
        }
    }

    @Test func rejectsUnexpectedShape() {
        #expect(throws: UsageProblem.badResponse) {
            try UsageService.parse(Data(#"{"error":"nope"}"#.utf8), now: now)
        }
    }

    @Test func readsTokenAndExpiry() throws {
        let expiresMs = (now.timeIntervalSince1970 + 3600) * 1000
        let creds = #"{"claudeAiOauth":{"accessToken":"abc","expiresAt":\#(Int(expiresMs))}}"#
        let parsed = try UsageService.credentials(from: Data(creds.utf8))
        #expect(parsed.token == "abc")
        #expect(parsed.expiresAt == now.addingTimeInterval(3600))
    }

    @Test func missingTokenMeansSignedOut() {
        #expect(throws: UsageProblem.notSignedIn) {
            try UsageService.credentials(from: Data(#"{"claudeAiOauth":{}}"#.utf8))
        }
    }
}

struct RenewalTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func renewsShortlyBeforeExpiry() {
        #expect(!Renewal.isDue(expiresAt: now.addingTimeInterval(3600), now: now))
        #expect(!Renewal.isDue(expiresAt: now.addingTimeInterval(Renewal.margin + 1), now: now))
        #expect(Renewal.isDue(expiresAt: now.addingTimeInterval(Renewal.margin), now: now))
        #expect(Renewal.isDue(expiresAt: now.addingTimeInterval(-60), now: now))
        #expect(!Renewal.isDue(expiresAt: nil, now: now))
    }

    @Test func paidRenewalIsRateLimited() {
        let start = Date().addingTimeInterval(10 * 365 * 86400)  // far from any real call
        #expect(ClaudeCLI.renewalSteps(now: start) == [ClaudeCLI.statusStep, ClaudeCLI.requestStep])
        #expect(ClaudeCLI.renewalSteps(now: start.addingTimeInterval(60)) == [ClaudeCLI.statusStep])
        #expect(ClaudeCLI.renewalSteps(now: start.addingTimeInterval(ClaudeCLI.requestCooldown)) == [ClaudeCLI.statusStep, ClaudeCLI.requestStep])
    }
}

struct ScheduleTests {
    @Test func nextSundayElevenIsSundayAtEleven() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Phoenix")!
        // Thursday 2026-11-12 13:00 Phoenix.
        let thursday = ISO8601DateFormatter().date(from: "2026-11-12T20:00:00Z")!
        let reset = Schedule.nextSundayEleven(after: thursday, calendar: calendar)
        let parts = calendar.dateComponents([.weekday, .hour, .minute, .day], from: reset)
        #expect(parts.weekday == 1)
        #expect(parts.hour == 11)
        #expect(parts.minute == 0)
        #expect(parts.day == 15)
    }

    @Test func weekFraction() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(Schedule.weekElapsedFraction(resetsAt: now.addingTimeInterval(Schedule.week), now: now) == 0)
        #expect(Schedule.weekElapsedFraction(resetsAt: now.addingTimeInterval(Schedule.week / 2), now: now) == 0.5)
        #expect(Schedule.weekElapsedFraction(resetsAt: now, now: now) == 1)
    }

    @Test func spokenDurations() {
        #expect(Schedule.spokenDuration(2 * 3600 + 5 * 60) == "2 hours 5 minutes")
        #expect(Schedule.spokenDuration(3600) == "1 hour")
        #expect(Schedule.spokenDuration(61) == "2 minutes")
        #expect(Schedule.spokenDuration(0) == "less than a minute")
        #expect(Schedule.spokenDuration(26 * 3600 + 600) == "1 day 2 hours")
    }
}
