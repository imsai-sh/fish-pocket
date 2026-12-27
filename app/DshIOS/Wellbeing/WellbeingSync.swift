import Foundation

/// The mainland edition's Fish Pocket account keeps a copy of what Bots ask of the user: the age
/// group, the emergency contact and minor mode with its daily limit (not the guardian's passcode,
/// which stays on the phone). Once signed in, the account's copy wins: a new phone, or the app
/// installed again, takes it back (`WellbeingProfile.merge`), and what it lacks goes up. What
/// changes here while signed in goes up as it changes, or the next time the account can be reached
/// (`Wellbeing.Settings.unsynced`).
///
/// It also hears, by the day, how long Bots and calls were used (`POST /v1/me/usage`), and that the
/// help card came up and for what (`POST /v1/me/crisis`): never anything of what was said. The
/// account may then text the emergency contact.
@MainActor
final class WellbeingSync {
    static let shared = WellbeingSync()

    private weak var app: AppModel?
    private var signedIn = false
    private var lastSync: Date?
    private var lastUsage: Date?
    private var pushing: Task<Void, Never>?
    private var pushAgain = false
    private let observation = ObservationToken()

    private static let path = "v1/me/wellbeing"
    private static let syncEvery: TimeInterval = 10 * 60
    private static let usageEvery: TimeInterval = 15 * 60

    func attach(_ app: AppModel) {
        self.app = app
        follow()
    }

    private var account: FishPocketAccount? {
        guard Wellbeing.applies, let account = app?.fishPocket, account.available else { return nil }
        return account
    }

    /// Signing in brings the account's copy, and settles what Bots keep paused.
    private func follow() {
        guard let app else { return }
        observation.watch([app.objectWillChange, app.fishPocket.objectWillChange]) {
            Task { @MainActor in WellbeingSync.shared.follow() }
        }
        let now = app.fishPocket.signedIn && !app.fishPocket.phoneRequired
        guard now != signedIn else { return }
        signedIn = now
        MinorChats.shared.settle()
        if now {
            Task {
                await sync()
                await reportUsage()
            }
        }
    }

    /// The app came to the front: read the account's copy now and then, and tell it the days'
    /// minutes. Leaving it tells it the minutes too.
    func sceneChanged(active: Bool) {
        Task {
            if active, Self.due(lastSync, Self.syncEvery) { await sync() }
            if Self.due(lastUsage, active ? Self.usageEvery : 60) { await reportUsage() }
        }
    }

    private static func due(_ last: Date?, _ every: TimeInterval) -> Bool {
        last.map { Date().timeIntervalSince($0) > every } ?? true
    }

    /// What changed here while signed in first goes up, then the account's copy is read and taken.
    func sync() async {
        guard let account, account.signedIn else { return }
        lastSync = .now
        if Wellbeing.shared.settings.unsynced == true {
            await upload()
            // Not there yet: the account's older copy would undo what was changed here.
            guard Wellbeing.shared.settings.unsynced != true else { return }
        }
        guard let reply = try? await account.read(Self.path) else { return }
        let remote = WellbeingProfile.Remote(reply)
        let merged = WellbeingProfile.merge(local: Wellbeing.shared.profileForAccount, remote: remote)
        Wellbeing.shared.adopt(merged, crisisSms: remote.crisisSms)
        if !merged.upload.isEmpty { await send(merged.upload) }
    }

    /// Something changed here (`minorOff`: the guardian turned minor mode off). Signed in, it goes
    /// up, one at a time (a change while sending sends again); signed out it stays here, and the
    /// account's copy wins when the account comes in.
    func changed(minorOff: Bool = false) {
        guard let account, account.signedIn else { return }
        Wellbeing.shared.markUnsynced(minorOff: minorOff)
        guard pushing == nil else {
            pushAgain = true
            return
        }
        pushing = Task {
            await upload()
            pushing = nil
            if pushAgain {
                pushAgain = false
                changed()
            }
        }
    }

    /// What this phone holds: the age and the contact, and minor mode when it is on here; that the
    /// contact was removed or the guardian turned minor mode off, when it was here. What this phone
    /// merely lacks is left as the account has it.
    private func upload() async {
        let local = Wellbeing.shared.profileForAccount
        var upload = WellbeingProfile.Upload(age: local.age)
        if let contact = local.contact {
            upload.contact = .some(contact)
        } else if Wellbeing.shared.settings.contactRemoved == true {
            upload.contact = .some(nil)
        }
        if let minor = local.minor {
            upload.minor = .some(minor)
        } else if Wellbeing.shared.settings.minorOff == true {
            upload.minor = .some(nil)
        }
        await send(upload)
    }

    private func send(_ upload: WellbeingProfile.Upload) async {
        guard let account, account.signedIn, !upload.isEmpty else { return }
        do {
            let reply = try await account.sendSignedIn("PUT", Self.path, body: upload.json)
            Wellbeing.shared.synced()
            let remote = WellbeingProfile.Remote(reply)
            if remote.crisisSms != (Wellbeing.shared.settings.crisisSms ?? false) {
                Wellbeing.shared.adopt(WellbeingProfile.merge(local: Wellbeing.shared.profileForAccount, remote: remote),
                                       crisisSms: remote.crisisSms)
            }
        } catch let error as FishPocketError where error.status == 400 {
            // Refused as it stands, so sending it again would not help: the account's copy holds.
            Wellbeing.shared.synced()
        } catch {
            // Kept as unsynced: it goes up the next time the app comes to the front.
        }
    }

    /// The days' Bot minutes and call minutes, the days this phone keeps; the account keeps the
    /// larger of what it heard for a day.
    func reportUsage() async {
        guard let account, account.signedIn else { return }
        let usage = Wellbeing.shared.usageForAccount
        let body = WellbeingProfile.usage(bot: usage.bot, call: usage.call)
        guard !body["days"].array.isEmpty else { return }
        lastUsage = .now
        _ = try? await account.sendSignedIn("POST", "v1/me/usage", body: body)
    }

    /// The help card came up: which kind and when. True when the account texted the emergency contact.
    func reportCrisis(_ kind: Wellbeing.Help) async -> Bool {
        guard let account, account.signedIn else { return false }
        let body: JSON = ["kind": .string(kind == .crisis ? "self_harm" : "fraud"),
                          "at": .string(ISO8601DateFormatter().string(from: .now))]
        let reply = try? await account.sendSignedIn("POST", "v1/me/crisis", body: body)
        return reply?["notified"].bool ?? false
    }
}
