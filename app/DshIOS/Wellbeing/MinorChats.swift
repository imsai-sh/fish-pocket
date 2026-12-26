import Foundation

/// What keeps Bots at work with nobody in the app: the chat apps a Bot is connected to (DS Bot's IM
/// bridge, Bot 设置 → 聊天软件) and the Bots' scheduled tasks. They are paused while what the user
/// is held to elsewhere would not let them in:
/// - Minor mode pauses the chat apps: messages from them would reach a Bot past the day's limit and
///   the night, past blocked Bots and without the help card.
/// - Bots closed (`Wellbeing.accessGate`: no Fish Pocket account, or a minor's setup not done)
///   pause the chat apps and the scheduled tasks, as the Bots' own pages are closed.
/// Each one paused here is remembered (`Wellbeing.Settings.pausedChats`, `pausedSchedules`) and
/// turned back on once nothing keeps it paused; one switched on meanwhile is paused again. The
/// pages to switch them on are behind the guardian's passcode (`GuardianLock`) or the closed Bot tab.
@MainActor
final class MinorChats {
    static let shared = MinorChats()

    private weak var app: AppModel?
    private var task: Task<Void, Never>?
    private var again = false

    func attach(_ app: AppModel) {
        self.app = app
        settle()
    }

    private var pausesChats: Bool { Wellbeing.shared.minorOn || !Wellbeing.shared.botsOpen }
    private var pausesSchedules: Bool { !Wellbeing.shared.botsOpen }

    /// Pause what should be paused now, and resume what no longer should. Called whenever the Bot
    /// team's state, minor mode, the account or the age and contact change.
    func settle() {
        guard Wellbeing.applies, let team = app?.botTeam, team.status == .ready else { return }
        guard task == nil else {
            again = true
            return
        }
        task = Task {
            await chats(team)
            await schedules(team)
            task = nil
            if again {
                again = false
                settle()
            }
        }
    }

    private func chats(_ team: BotModel) async {
        let connections = team.team["im"]["connections"].array
        if pausesChats {
            let on = connections.filter { $0["enabled"].bool != false }.compactMap { $0["id"].string }
            var paused: [String] = []
            for id in on where await team.run("im-update", ["id": .string(id), "enabled": .bool(false)]) {
                paused.append(id)
            }
            Wellbeing.shared.notePausedChats(paused)
        } else {
            let paused = Wellbeing.shared.takePausedChats()
            guard !paused.isEmpty else { return }
            // Those still there: one removed meanwhile is gone for good.
            let present = Set(connections.compactMap { $0["id"].string })
            for id in paused where present.contains(id) {
                _ = await team.run("im-update", ["id": .string(id), "enabled": .bool(true)])
            }
        }
    }

    private func schedules(_ team: BotModel) async {
        if pausesSchedules {
            guard let value = try? await team.call("schedules"), value["canPause"].bool == true else { return }
            var paused: [Wellbeing.PausedSchedule] = []
            for task in value["tasks"].array where Self.pausable(task) {
                guard let id = task["id"].string else { continue }
                let sessionId = task["sessionId"].string ?? task["target"]["sessionId"].string ?? ""
                let done = try? await team.call("schedule-pause", ["id": .string(id), "active": .bool(false), "sessionId": .string(sessionId)])
                if done != nil { paused.append(.init(id: id, sessionId: sessionId)) }
            }
            Wellbeing.shared.notePausedSchedules(paused)
        } else {
            for entry in Wellbeing.shared.takePausedSchedules() {
                _ = try? await team.call("schedule-pause", ["id": .string(entry.id), "active": .bool(true), "sessionId": .string(entry.sessionId)])
            }
        }
    }

    /// A Bot's or a group's task that is running, and that ds-bot can pause (`BotSchedules.pausable`):
    /// not a one-time task whose time has come.
    private static func pausable(_ task: JSON) -> Bool {
        guard task["status"].string == "active", !task["botId"].isNull || !task["roomId"].isNull else { return false }
        let once = ["at", "after"].contains(task["kind"].string ?? "")
        return !once || (ScheduleFormat.date(task["scheduledAt"].string) ?? .distantFuture) > .now
    }
}
