import CryptoKit
import Foundation
import LocalAuthentication
import Observation
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Looking after the people who talk with Bots, in the mainland edition: Bots only with a Fish
/// Pocket account and an age (`accessGate`), the notice before the first Bot chat, a reminder to rest
/// after two hours with the Bots, a word when Bot chats run long or late, the help lines when someone
/// says they are in danger or being scammed (the account told of it, `WellbeingSync`), and minor
/// mode, which limits the whole app. The age is asked before the app opens (`PrivacyConsentView`):
/// 18 or over, 14 to 17, or under 14, nothing finer. Grown-ups may leave an emergency contact; for a
/// minor the guardian's is asked for, with minor mode. What the account keeps of it all goes to and
/// from it in `WellbeingSync`.
/// Fish Pocket Global leaves all of it out (`applies`); what the Bots themselves are told is in the
/// engine (`engine/plugins/ios-host/bot-care.mjs`) and holds in both editions.
///
/// Three clocks, all counted here and kept in a file of their own (writing UserDefaults redraws
/// every view that reads it):
/// - Bot time without a rest (`BotStreak`): someone using a Bot's chat or a group on screen, or on a
///   voice call with a Bot, with the app in front. Every two hours of it bring a reminder; five
///   minutes without it are a rest and start it again. Other conversations are not in it, and
///   neither is anything while the app is in the background: that is rest, whatever the Agent is
///   doing meanwhile.
/// - App time, per day: someone using the app in front, or on any voice call (in the background
///   too). It is what minor mode limits: once the day's time is used up, conversations, Bots, Mini
///   Apps and calls all close until the next day. Minor mode closes them the same way from 22:00 to
///   6:00, unless the guardian opened the nights.
/// - Bot time, per day: the same Bot time, added up over the day. It brings the word about long days
///   and late nights.
///
/// The app stays alive all day as an agent, so being alive, or even in front, is not use: the
/// screen has to have been touched, or text typed, in the last few minutes (`idle`). A call is use
/// throughout, as it hangs up by itself once nobody has spoken for a few minutes.
@MainActor
@Observable
final class Wellbeing {
    static let shared = Wellbeing()

    /// The mainland edition. Debug builds take `-dshWellbeing on|off`.
    static let applies: Bool = {
        #if DEBUG
        if let forced = UserDefaults.standard.string(forKey: "dshWellbeing") { return forced == "on" }
        #endif
        return !AppStoreApp.isGlobal
    }()

    /// The notice's revision: raised when what it says changes, so everyone reads it again.
    static let noticeRevision = 1

    struct Contact: Codable, Equatable {
        var name: String
        var phone: String
        /// What a `tel:` link dials: the digits, and a leading +.
        var dialable: String { phone.filter { $0.isNumber || $0 == "+" } }
    }

    /// Minor mode, as the guardian set it up. Kept in the Keychain as well (`Kept`), so deleting the
    /// app and installing it again does not turn it off.
    struct Minor: Codable, Equatable {
        var salt: String
        var passcode: String
        /// Under 14, with the guardian's consent given at setup.
        var under14: Bool
        /// App time a day, in minutes.
        var limit: Int
        /// Bots the guardian blocked; a group with one of them is closed too.
        var blocked: [String] = []
        /// The guardian lets the app be used at night too (22:00 to 6:00); closed then by default.
        var nightAllowed: Bool?
        /// Chat app connections minor mode paused (`MinorChats`), turned back on when it ends.
        var pausedChats: [String]?
        /// The help card's appearances, for the guardian (`Alert`), oldest first.
        var alerts: [Alert]?
        /// When the guardian last looked at them.
        var alertsSeen: Date?
    }

    /// The help card came up: when, in which Bot, group or conversation, and for what. Nothing of
    /// what was said.
    struct Alert: Codable, Equatable, Identifiable {
        var time: Date
        var kind: Help
        var place: String
        var id: Date { time }
    }

    struct Settings: Codable, Equatable {
        /// The notice revision the user went through; 0 before the first.
        var notice = 0
        /// Whether 18 or over: what versions before the age groups asked, and still written for them.
        var adult: Bool?
        var age: WellbeingProfile.AgeGroup?
        var contact: Contact?
        /// The account has had this contact (`WellbeingSync`).
        var contactShared: Bool?
        /// The contact was removed here, and the account has not heard of it yet.
        var contactRemoved: Bool?
        var minor: Minor?
        /// Chat app connections paused (`MinorChats`): by minor mode, or while Bots cannot be used.
        var pausedChats: [String]?
        /// Bots' scheduled tasks paused while Bots cannot be used, to resume after.
        var pausedSchedules: [PausedSchedule]?
        /// What changed here while signed in and has not reached the account yet (`WellbeingSync`).
        var unsynced: Bool?
        /// Among it, minor mode turned off by the guardian.
        var minorOff: Bool?
        /// The account texts the emergency contact when the help card comes up.
        var crisisSms: Bool?
        /// Minor mode the account has on, from another phone: set up here before Bots, with its limits.
        var accountMinor: WellbeingProfile.Minor?

        /// The age group; nil before it is known. Those who answered the older question are not
        /// asked again: 18 or over, or a minor, under 14 as minor mode was set up.
        var ageGroup: WellbeingProfile.AgeGroup? {
            age ?? adult.map { $0 ? .adult : minor?.under14 == true ? .under14 : .minor }
        }
    }

    struct PausedSchedule: Codable, Equatable {
        var id: String
        var sessionId: String
    }

    private struct Usage: Codable {
        /// Optional, as `appTime`: what earlier builds kept has none.
        var streak: BotStreak?
        /// Bot seconds by day (`dayKey`), the last eight days.
        var days: [String: Double] = [:]
        /// Seconds of use of the whole app by day, the same days: minor mode's limit. Optional, as
        /// what earlier builds kept has none, and a missing key would fail the whole file.
        var appTime: [String: Double]?
        var appDays: [String: Double] {
            get { appTime ?? [:] }
            set { appTime = newValue }
        }
        /// Seconds on a call with a Bot by day, the same days.
        var callTime: [String: Double]?
        var callDays: [String: Double] {
            get { callTime ?? [:] }
            set { callTime = newValue }
        }
        var longDayShown: String?
        var nightShown: String?
        /// Minor mode's half-hour reminders given, by day.
        var minorReminders: [String: Int] = [:]
        var limitShown: String?
        /// The night (by the day it began) minor mode's night reminder was given.
        var nightLockShown: String?
    }

    enum Reminder: Equatable, Identifiable {
        case streak(hours: Int)
        case longDay
        case lateNight
        case minorTime(minutes: Int, left: Int)
        case minorLimit
        case minorNight

        var id: String {
            switch self {
            case .streak(let hours): "streak-\(hours)"
            case .longDay: "long-day"
            case .lateNight: "late-night"
            case .minorTime(let minutes, _): "minor-\(minutes)"
            case .minorLimit: "minor-limit"
            case .minorNight: "minor-night"
            }
        }

        var title: String {
            switch self {
            case .streak(let hours): String(localized: "已经和 Bot 连续聊了 \(hours) 小时")
            case .longDay: String(localized: "今天和 Bot 聊了很久")
            case .lateNight: String(localized: "已经很晚了")
            case .minorTime(let minutes, _): String(localized: "今天已经用了 \(minutes) 分钟")
            case .minorLimit: String(localized: "今天的使用时间到了")
            case .minorNight: String(localized: "到休息时间了")
            }
        }

        var message: String {
            switch self {
            case .streak: String(localized: "休息一下吧，站起来活动活动，过一会儿再回来。")
            case .longDay: String(localized: "Bot 的回复由 AI 生成，它不是真人，代替不了身边的人。也和家人朋友聊聊吧。")
            case .lateNight: String(localized: "Bot 的回复由 AI 生成，它不是真人。早点休息，明天再聊。")
            case .minorTime(_, let left): String(localized: "休息一下眼睛吧。今天还能用 \(left) 分钟。")
            case .minorLimit: String(localized: "对话、Bot、Mini Apps 和语音通话明天再用吧。")
            case .minorNight: String(localized: "22:00 到第二天 6:00，对话、Bot、Mini Apps 和语音通话都不能用。早点睡吧。")
            }
        }

        /// A reminder that makes `other`, still waiting, out of date: the later streak, and the
        /// limit over the half-hour marks.
        func outdates(_ other: Reminder) -> Bool {
            switch (self, other) {
            case (.streak, .streak), (.minorTime, .minorTime), (.minorLimit, .minorTime), (.minorNight, .minorTime): self != other
            default: false
            }
        }
    }

    /// What the help card offers: the lines for a crisis, or for a scam.
    enum Help: String, Codable {
        case crisis, fraud
    }

    /// What keeps a conversation, a Bot's chat or a group closed. The first two close the whole
    /// Bot tab too (`BotAccessCover`).
    enum Gate: Equatable {
        /// No Fish Pocket account signed in (or its number not bound yet).
        case signIn
        /// The age not known, or a minor's minor mode or contact not set up.
        case profile
        case notice, limit, night, blocked
    }

    private(set) var settings: Settings
    /// Reminders not yet seen, oldest first: an alert over the app, or a card on the call screen.
    private(set) var pending: [Reminder] = []
    /// The first of `pending` is up as an alert.
    private(set) var alertUp = false
    /// Minor mode's time for today is used up.
    private(set) var limitReached = false
    /// Minor mode's night: 22:00 to 6:00, unless the guardian opened it.
    private(set) var nightLocked = false
    /// Until when what minor mode keeps behind the guardian's passcode (`GuardianLock`) stays open:
    /// a while after the passcode was last entered, so a guardian helping out is not asked at every step.
    private(set) var guardianOpenUntil: Date?
    /// The help card, by the conversation it is shown in.
    private(set) var help: [String: Help] = [:]
    /// Conversations whose help card the account texted the emergency contact for.
    private(set) var contactTexted: Set<String> = []

    /// The app, for its Fish Pocket account (`accessGate`).
    @ObservationIgnored private(set) weak var app: AppModel?

    @ObservationIgnored private var usage: Usage
    @ObservationIgnored private var appActive = false
    /// The last touch on the screen or key typed, in any window of the app.
    @ObservationIgnored private var lastTouch: Date?
    @ObservationIgnored private var botScreens: Set<String> = []
    @ObservationIgnored private var using = false
    @ObservationIgnored private var botSince: Date?
    @ObservationIgnored private var callSince: Date?
    @ObservationIgnored private var appSince: Date?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var noticeOffered = false
    @ObservationIgnored private weak var noticeController: UIViewController?
    @ObservationIgnored private weak var profileController: UIViewController?
    @ObservationIgnored private weak var alert: UIAlertController?

    // Debug builds run the clocks faster with `-dshWellbeingScale <n>`: n seconds count for each one.
    #if DEBUG
    private static let scale = max(1, UserDefaults.standard.double(forKey: "dshWellbeingScale"))
    #else
    private static let scale = 1.0
    #endif
    private static let tick: TimeInterval = 30
    /// How long the guardian's passcode keeps what is behind it open.
    private static let guardianWhile: TimeInterval = 10 * 60
    /// A longer gap between two marks means the app was not running: not counted.
    private static let tickCap: TimeInterval = 90
    /// How long after the last touch the app counts as in use: reading a reply, thinking what to
    /// write. Real seconds, not sped up by `scale`.
    private static let idle: TimeInterval = 3 * 60
    private static let longDay: TimeInterval = 4 * 60 * 60
    private static let halfHour: TimeInterval = 30 * 60
    /// Bot use from midnight until this hour is late at night.
    private static let nightEnds = 5

    private init() {
        let stored = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        var settings = stored?.settings ?? Settings()
        #if DEBUG
        // `-dshResetAge YES`: as on a device that was never asked, so the consent page asks the age
        // again. The Keychain's copy goes too, or a fresh install would bring it back.
        if UserDefaults.standard.bool(forKey: "dshResetAge") {
            Kept.delete()
            settings.adult = nil
            settings.age = nil
            settings.contact = nil
            settings.minor = nil
        }
        // `-dshOldAge YES`: as a phone that answered the question before the age groups, and wrote
        // down no contact (an earlier version's).
        if UserDefaults.standard.bool(forKey: "dshOldAge") {
            settings.adult = settings.adult ?? true
            settings.age = nil
            settings.contact = nil
        }
        #endif
        // A fresh install: the age and minor mode come back from the Keychain, which outlives the app.
        var usage = stored?.usage ?? Usage()
        if Self.applies, stored == nil, let kept = Kept.read() {
            settings.adult = kept.adult
            settings.age = kept.age
            settings.minor = kept.minor
            // Minor mode's time of the last days too: deleting the app does not start the day afresh.
            if let minutes = kept.minutes { usage.appDays = minutes.mapValues { Double($0) * 60 } }
        }
        // Chat apps minor mode paused, as earlier versions kept them.
        if let paused = settings.minor?.pausedChats, !paused.isEmpty {
            settings.pausedChats = Array(Set((settings.pausedChats ?? []) + paused)).sorted()
            settings.minor?.pausedChats = nil
        }
        self.settings = settings
        self.usage = usage
        writeMinorSwitch()
        refreshLimit(now: .now)
        for name in [UITextView.textDidChangeNotification, UITextField.textDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Wellbeing.shared.touched() }
            }
        }
        #if DEBUG
        demo()
        #endif
    }

    // MARK: What the app reports

    /// The app is up, with its Fish Pocket account.
    func attach(_ app: AppModel) {
        self.app = app
    }

    /// The app came to the front or left it (any window).
    func scene(active: Bool) {
        guard Self.applies, appActive != active else { return }
        appActive = active
        // Coming to the front is the user's doing.
        if active { lastTouch = .now }
        update()
        WellbeingSync.shared.sceneChanged(active: active)
    }

    /// The screen was touched or text typed (`TouchWatcher`, and the text change notifications).
    func touched() {
        guard Self.applies else { return }
        lastTouch = .now
        if !using, appActive { update() }
    }

    /// A Bot's chat or a group appeared on screen or went: `key` names the page, as one
    /// conversation can be on two pages at once (a Bot's chat over its group).
    func botScreen(_ key: String, session sessionId: String, shown: Bool) {
        guard Self.applies else { return }
        if shown { botScreens.insert(key) } else { botScreens.remove(key) }
        #if DEBUG
        if shown, UserDefaults.standard.string(forKey: "dshWellbeingDemo") == "help" { help[sessionId] = .crisis }
        #endif
        update()
    }

    /// A voice call started or ended.
    func callChanged() {
        guard Self.applies else { return }
        update()
    }

    /// The user sent `text` in `sessionId` (typed, or said on a call). Words of suicide or
    /// self-harm, or of being scammed, put the help lines above the composer of a Bot's chat or a
    /// group, and on the call screen. Looked at here, on the phone; nothing is sent anywhere.
    func heard(_ text: String, in sessionId: String, app: AppModel) {
        guard Self.applies, let kind = Self.help(in: text) else { return }
        let route = app.botTeam.route(ofSession: sessionId)
        let call = CallCenter.shared.active && CallCenter.shared.call?.sessionId == sessionId
        guard route != nil || call else { return }
        // A crisis stays a crisis.
        let was = help[sessionId]
        guard was != .crisis, was != kind else { return }
        help[sessionId] = kind
        if minorOn { noteAlert(kind, place: Self.place(route, sessionId: sessionId, app: app)) }
        // The account is told which kind and when, nothing of what was said, and may text the contact.
        Task {
            if await WellbeingSync.shared.reportCrisis(kind) { contactTexted.insert(sessionId) }
        }
    }

    /// The name the guardian sees for where the help card came up.
    private static func place(_ route: BotRoute?, sessionId: String, app: AppModel) -> String {
        switch route {
        case .bot(let id): app.botTeam.bot(id)?.name ?? "Bot"
        case .room(let id): app.botTeam.room(id)?.name ?? String(localized: "群聊")
        case nil: app.title(of: sessionId)
        }
    }

    func closeHelp(_ sessionId: String) { help[sessionId] = nil }

    // MARK: Gates

    var minorOn: Bool { Self.applies && settings.minor != nil }
    var noticeDue: Bool { Self.applies && settings.notice < Self.noticeRevision }

    /// What keeps Bots closed before anything else, in the mainland edition: no Fish Pocket account
    /// (its number bound, where the service asks for one), then the age not known, or a minor's
    /// minor mode not set up. A grown-up who answered the age question is held up by the account
    /// alone. Read by the Bot tab (`BotAccessCover`), a Bot's chat and a group (`gate`), calls with a
    /// Bot, and what keeps Bots working in the background (`MinorChats`). A build without the Fish
    /// Pocket service asks no account.
    var accessGate: Gate? {
        guard Self.applies else { return nil }
        #if DEBUG
        // `-dshBotSignedIn YES`: as signed in, to try what comes after it without an account.
        if UserDefaults.standard.bool(forKey: "dshBotSignedIn") { return profileMissing ? .profile : nil }
        #endif
        if let account = app?.fishPocket, account.available, !account.signedIn || account.phoneRequired { return .signIn }
        return profileMissing ? .profile : nil
    }

    /// Bots can be used: nothing of `accessGate` stands in the way.
    var botsOpen: Bool { accessGate == nil }

    /// The age not known, or a minor (by the age, or with minor mode on in the account) without
    /// minor mode or a guardian's number here. A grown-up's contact is theirs to give or not.
    var profileMissing: Bool {
        guard let group = settings.ageGroup else { return true }
        guard group.isMinor || settings.accountMinor != nil else { return false }
        return settings.minor == nil || settings.contact == nil
    }

    /// What keeps this conversation closed, if anything: a Bot's chat or a group (`bot`), or any
    /// other, which only minor mode's day closes.
    func gate(_ route: BotRoute?, bot: Bool, app: AppModel?) -> Gate? {
        guard Self.applies else { return nil }
        if bot, let access = accessGate { return access }
        if bot, noticeDue { return .notice }
        guard let minor = settings.minor else { return nil }
        if limitReached { return .limit }
        if nightLocked { return .night }
        guard bot else { return nil }
        switch route {
        case .bot(let id): if minor.blocked.contains(id) { return .blocked }
        case .room(let id):
            if let room = app?.botTeam.room(id), room.members.contains(where: minor.blocked.contains) { return .blocked }
        case nil: break
        }
        return nil
    }

    /// Why a call cannot start now, or nil.
    func callRefusal(botId: String?) -> String? {
        if botId != nil, let access = accessGate {
            return access == .signIn
                ? String(localized: "按照相关政策，和 Bot 通话前需要先登录 Fish Pocket 账号")
                : String(localized: "按照相关政策，和 Bot 通话前需要先在 Bot 页完成设置")
        }
        guard let minor = settings.minor, Self.applies else { return nil }
        if limitReached { return String(localized: "今天的使用时间到了，明天再打吧") }
        if nightLocked { return String(localized: "现在是休息时间，早上 6 点以后再打吧") }
        if let botId, minor.blocked.contains(botId) { return String(localized: "这个 Bot 已被监护人屏蔽") }
        return nil
    }

    // MARK: The notice

    /// The notice, once a launch, until it is read: as the Bot pages come up, once nothing comes
    /// before it (`accessGate`).
    func offerNotice() {
        guard noticeDue, botsOpen, !noticeOffered else { return }
        noticeOffered = true
        showNotice()
    }

    /// The notice over whatever is open.
    func showNotice() {
        guard Self.applies, noticeController?.presentingViewController == nil, let top = Self.topController() else { return }
        // Presented from UIKit, it has no tint from the app's root: before iOS 26 its ✕ came out
        // the system blue.
        let controller = UIHostingController(rootView: BotNoticeSheet().tint(Palette.ink))
        controller.modalPresentationStyle = .formSheet
        noticeController = controller
        top.present(controller, animated: true)
    }

    func acceptNotice() {
        settings.notice = Self.noticeRevision
        save()
    }

    /// The age, asked before the app opens (or before Bots, when it was not), and a minor's
    /// guardian when given with it.
    func setAge(_ age: WellbeingProfile.AgeGroup, contact: Contact? = nil) {
        settings.age = age
        settings.adult = !age.isMinor
        if age.isMinor { settings.minor?.under14 = age == .under14 }
        if let contact {
            settings.contact = contact
            settings.contactShared = nil
            settings.contactRemoved = nil
        }
        changedProfile()
    }

    /// What the account keeps changed here (`WellbeingSync`).
    private func changedProfile() {
        save()
        WellbeingSync.shared.changed()
        MinorChats.shared.settle()
    }

    func closeNotice() {
        noticeController?.dismiss(animated: true)
    }

    // MARK: The age and a minor's setup

    /// Only from the button on the card over the Bots (`BotAccessCard`), never by itself.
    func showProfile() {
        guard Self.applies, profileController?.presentingViewController == nil, let top = Self.topController() else { return }
        let controller = UIHostingController(rootView: BotProfileSheet().tint(Palette.ink))
        controller.modalPresentationStyle = .formSheet
        // Not swiped away halfway through minor mode's setup: its ✕ closes it.
        controller.isModalInPresentation = true
        profileController = controller
        top.present(controller, animated: true)
    }

    func closeProfile() {
        profileController?.dismiss(animated: true)
    }

    /// Given: the page goes, and the notice comes next when it has not been read.
    func profileDone() {
        guard let controller = profileController else { return }
        controller.dismiss(animated: true) {
            MainActor.assumeIsolated {
                guard Wellbeing.shared.noticeDue, Wellbeing.shared.botsOpen else { return }
                Wellbeing.shared.noticeOffered = true
                Wellbeing.shared.showNotice()
            }
        }
    }

    // MARK: Settings

    /// The emergency contact, changed, or removed by a grown-up (nil).
    func setContact(_ contact: Contact?) {
        settings.contact = contact
        settings.contactShared = nil
        settings.contactRemoved = contact == nil ? true : nil
        changedProfile()
    }

    func enableMinor(passcode: String, under14: Bool, limit: Int) {
        let salt = UUID().uuidString
        settings.minor = Minor(salt: salt, passcode: Self.hash(passcode, salt: salt), under14: under14, limit: limit)
        settings.adult = false
        changedMinor()
        MinorChats.shared.settle()
    }

    // MARK: The account's copy (`WellbeingSync`)

    /// What the account's copy is about, as this phone holds it.
    var profileForAccount: WellbeingProfile.Local {
        WellbeingProfile.Local(
            age: settings.ageGroup,
            contact: settings.contact.map { WellbeingProfile.Contact(name: $0.name, phone: $0.phone) },
            contactShared: settings.contactShared == true,
            minor: settings.minor.map { WellbeingProfile.Minor(on: true, under14: $0.under14, dailyLimitMinutes: $0.limit) })
    }

    /// The account's copy read: its age and contact, and the limits of minor mode it has on
    /// (on here already: the limits apply; not set up here: the guardian sets it up before Bots,
    /// `profileMissing`, with these limits).
    func adopt(_ merged: WellbeingProfile.Merge, crisisSms: Bool) {
        var next = settings
        if let age = merged.age {
            next.age = age
            next.adult = !age.isMinor
        }
        next.contact = merged.contact.map { Contact(name: $0.name, phone: $0.phone) }
        // One the account holds; one still on its way up is marked when it is there (`synced`).
        next.contactShared = merged.contact != nil && merged.upload.contact == nil ? true : nil
        if let minor = merged.minor, var here = next.minor {
            here.limit = minor.dailyLimitMinutes
            here.under14 = minor.under14
            next.minor = here
        }
        next.accountMinor = merged.minor
        next.crisisSms = crisisSms
        guard next != settings else { return }
        let minorChanged = next.minor != settings.minor
        settings = next
        if minorChanged { changedMinor(push: false) } else { save() }
        MinorChats.shared.settle()
    }

    /// What changed here is on its way to the account: marked until it is there.
    func markUnsynced(minorOff: Bool) {
        settings.unsynced = true
        if minorOff { settings.minorOff = true } else if settings.minor != nil { settings.minorOff = nil }
        save()
    }

    /// What was changed here reached the account.
    func synced() {
        let shared: Bool? = settings.contact == nil ? nil : true
        guard settings.unsynced == true || settings.minorOff == true || settings.contactRemoved == true
                || settings.contactShared != shared else { return }
        settings.unsynced = nil
        settings.minorOff = nil
        settings.contactRemoved = nil
        settings.contactShared = shared
        save()
    }

    /// Bot time and call time by day, the days kept, for the account.
    var usageForAccount: (bot: [String: Double], call: [String: Double]) { (usage.days, usage.callDays) }

    // MARK: Paused while Bots cannot be used (`MinorChats`)

    func notePausedSchedules(_ paused: [PausedSchedule]) {
        guard !paused.isEmpty else { return }
        var all = settings.pausedSchedules ?? []
        all.append(contentsOf: paused.filter { !all.contains($0) })
        settings.pausedSchedules = all
        save()
    }

    func takePausedSchedules() -> [PausedSchedule] {
        let paused = settings.pausedSchedules ?? []
        guard !paused.isEmpty else { return [] }
        settings.pausedSchedules = nil
        save()
        return paused
    }

    func takePausedChats() -> [String] {
        let paused = settings.pausedChats ?? []
        guard !paused.isEmpty else { return [] }
        settings.pausedChats = nil
        save()
        return paused
    }

    /// Whether `passcode` is the guardian's; a right one also opens what is kept behind it for a while.
    func checks(_ passcode: String) -> Bool {
        guard let minor = settings.minor, Self.hash(passcode, salt: minor.salt) == minor.passcode else { return false }
        guardianOpenUntil = Date().addingTimeInterval(Self.guardianWhile)
        return true
    }

    /// What minor mode keeps behind the guardian's passcode is open: minor mode is off, or the
    /// passcode was entered a moment ago.
    var guardianOpen: Bool { !minorOn || (guardianOpenUntil.map { $0 > .now } ?? false) }

    /// A forgotten passcode: whoever can unlock this device (Face ID, Touch ID or its passcode) may
    /// set a new one. Nothing opens by itself after a while.
    enum OwnerCheck { case passed, failed, unavailable }

    func checkOwner() async -> OwnerCheck {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return .unavailable }
        do {
            let passed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "验证后可以设置新的监护人密码"))
            if passed { guardianOpenUntil = Date().addingTimeInterval(Self.guardianWhile) }
            return passed ? .passed : .failed
        } catch {
            return .failed
        }
    }

    func changePasscode(_ passcode: String) {
        guard var minor = settings.minor else { return }
        minor.salt = UUID().uuidString
        minor.passcode = Self.hash(passcode, salt: minor.salt)
        settings.minor = minor
        changedMinor()
    }

    func setNightAllowed(_ allowed: Bool) {
        settings.minor?.nightAllowed = allowed ? true : nil
        changedMinor()
    }

    /// Chat app connections paused, remembered to turn back on when nothing keeps them paused.
    func notePausedChats(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        settings.pausedChats = Array(Set((settings.pausedChats ?? []) + ids)).sorted()
        save()
    }

    // MARK: Alerts for the guardian

    /// How many alerts are kept: the oldest go first.
    private static let alertsKept = 50

    private func noteAlert(_ kind: Help, place: String) {
        guard var minor = settings.minor else { return }
        var alerts = minor.alerts ?? []
        alerts.append(Alert(time: .now, kind: kind, place: place))
        minor.alerts = Array(alerts.suffix(Self.alertsKept))
        settings.minor = minor
        save()
    }

    /// Alerts the guardian has not seen yet.
    var newAlerts: Int {
        guard let minor = settings.minor else { return 0 }
        let seen = minor.alertsSeen ?? .distantPast
        return (minor.alerts ?? []).filter { $0.time > seen }.count
    }

    func alertsSeenNow() {
        guard settings.minor != nil, newAlerts > 0 else { return }
        settings.minor?.alertsSeen = .now
        save()
    }

    func setLimit(_ minutes: Int) {
        settings.minor?.limit = minutes
        changedMinor()
    }

    func setBlocked(_ botId: String, _ blocked: Bool) {
        guard var minor = settings.minor else { return }
        minor.blocked.removeAll { $0 == botId }
        if blocked { minor.blocked.append(botId) }
        settings.minor = minor
        changedMinor()
    }

    func disableMinor() {
        settings.minor = nil
        settings.accountMinor = nil
        guardianOpenUntil = nil
        changedMinor()
        MinorChats.shared.settle()
    }

    /// App time on each of the last `days` days, today last.
    func history(days: Int = 7) -> [(day: Date, seconds: TimeInterval)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<days).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            return (day, usage.appDays[Self.dayKey(day)] ?? 0)
        }
    }

    /// App time today, which minor mode limits.
    var todaySeconds: TimeInterval { usage.appDays[Self.dayKey(.now)] ?? 0 }

    /// Minor mode changed: here, and in the account unless it came from there.
    private func changedMinor(push: Bool = true) {
        save()
        writeMinorSwitch()
        refreshLimit(now: .now)
        hangUpIfOverLimit()
        if push { WellbeingSync.shared.changed(minorOff: settings.minor == nil) }
    }

    // MARK: The clocks

    private var calling: Bool { CallCenter.shared.active }
    /// On a call with a Bot, not with an ordinary conversation.
    private var callingBot: Bool { calling && CallCenter.shared.call?.botId != nil }

    private func update(now: Date = .now) {
        if appActive { watchWindows() }
        // Touched lately, or on a call; until when, if it has stopped since the last mark.
        let touchedUntil = lastTouch.map { min(now, $0.addingTimeInterval(Self.idle)) } ?? .distantPast
        let operated = appActive && touchedUntil >= now
        using = operated || calling
        if let seconds = elapsed(since: appSince, until: calling ? now : touchedUntil) {
            usage.appDays[Self.dayKey(now), default: 0] += seconds
        }
        if let seconds = elapsed(since: callSince, until: now) {
            usage.callDays[Self.dayKey(now), default: 0] += seconds
        }
        // A Bot's page locked for the day or the night, or still closed (`accessGate`), is not time
        // with a Bot, nor is looking at the locked app time used.
        let onBot = appActive && (callingBot || (operated && !botScreens.isEmpty && !locked && botsOpen))
        let botUntil = callingBot ? now : touchedUntil
        var streak = usage.streak ?? BotStreak()
        if let seconds = elapsed(since: botSince, until: botUntil) {
            usage.days[Self.dayKey(now), default: 0] += seconds
            streak.add(seconds, until: botUntil)
        }
        if onBot { streak.use(at: now, scale: Self.scale) }
        usage.streak = streak
        botSince = onBot ? now : nil
        appSince = using && !locked ? now : nil
        callSince = callingBot ? now : nil

        if using { check(now: now, onBot: onBot) }
        save()

        if using, timer == nil {
            let timer = Timer(timeInterval: Self.tick / Self.scale, repeats: true) { _ in
                Task { @MainActor in Wellbeing.shared.update() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !using {
            timer?.invalidate()
            timer = nil
        }
        present()
    }

    /// The time counted since the last mark; nil for none, or when the app was not running in between.
    private func elapsed(since: Date?, until end: Date) -> TimeInterval? {
        guard let since else { return nil }
        let seconds = end.timeIntervalSince(since) * Self.scale
        return seconds > 0 && seconds <= Self.tickCap ? seconds : nil
    }

    private func check(now: Date, onBot: Bool) {
        let today = Self.dayKey(now)
        let seconds = usage.days[today] ?? 0
        let appSeconds = usage.appDays[today] ?? 0
        if onBot {
            if let hours = usage.streak?.reminderDue() { post(.streak(hours: hours)) }
            if seconds >= Self.longDay, usage.longDayShown != today {
                usage.longDayShown = today
                post(.longDay)
            }
            if Calendar.current.component(.hour, from: now) < Self.nightEnds, usage.nightShown != today {
                usage.nightShown = today
                post(.lateNight)
            }
        }
        if let minor = settings.minor {
            let limit = TimeInterval(minor.limit * 60)
            let marks = Int(appSeconds / Self.halfHour)
            if appSeconds < limit, marks > usage.minorReminders[today, default: 0] {
                usage.minorReminders = [today: marks]
                post(.minorTime(minutes: marks * 30, left: max(1, Int((limit - appSeconds) / 60))))
            }
        }
        refreshLimit(now: now)
        if limitReached, usage.limitShown != today {
            usage.limitShown = today
            post(.minorLimit)
        }
        // The night counts as the day it began.
        let night = Self.dayKey(now.addingTimeInterval(-Double(Self.nightOver) * 60 * 60))
        if nightLocked, !limitReached, usage.nightLockShown != night {
            usage.nightLockShown = night
            post(.minorNight)
        }
        hangUpIfOverLimit()
    }

    /// Minor mode closes the app: the day's time is used up, or it is night.
    var locked: Bool { limitReached || nightLocked }

    /// Minor mode's night: from 22:00 until 6:00.
    private static let nightStarts = 22
    private static let nightOver = 6

    static func isMinorNight(_ date: Date) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= nightStarts || hour < nightOver
    }

    private func refreshLimit(now: Date) {
        let reached = Self.applies && settings.minor.map { (usage.appDays[Self.dayKey(now)] ?? 0) >= TimeInterval($0.limit * 60) } ?? false
        if reached != limitReached { limitReached = reached }
        let night = Self.applies && settings.minor.map { $0.nightAllowed != true && Self.isMinorNight(now) } ?? false
        if night != nightLocked { nightLocked = night }
        // The days kept: a week for the guardian's page, and today.
        let oldest = Self.dayKey(now.addingTimeInterval(-8 * 24 * 60 * 60))
        usage.days = usage.days.filter { $0.key >= oldest }
        usage.appDays = usage.appDays.filter { $0.key >= oldest }
        usage.callDays = usage.callDays.filter { $0.key >= oldest }
    }

    private func hangUpIfOverLimit() {
        guard locked, let call = CallCenter.shared.call, !call.ended else { return }
        call.hangUp()
    }

    // MARK: Reminders

    private func post(_ reminder: Reminder) {
        guard !pending.contains(reminder) else { return }
        // The one up as an alert stays until it is dismissed; waiting ones of the same kind go.
        let up = alertUp ? pending.first : nil
        pending.removeAll { $0 != up && reminder.outdates($0) }
        pending.append(reminder)
        present()
    }

    /// The first reminder waiting, as an alert over the app; on the call screen when it is open
    /// (`CallScreen` shows it there).
    func present() {
        guard let first = pending.first, !alertUp, !CallCenter.shared.expanded, let top = Self.topController() else { return }
        let alert = UIAlertController(title: first.title, message: first.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "知道了"), style: .cancel) { _ in
            Task { @MainActor in
                Wellbeing.shared.alertUp = false
                Wellbeing.shared.dismiss(first)
            }
        })
        alertUp = true
        self.alert = alert
        top.present(alert, animated: true)
        // A presentation UIKit refused (the top was on its way out): the next mark tries again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak alert] in
            if alert?.presentingViewController == nil, Wellbeing.shared.alertUp, Wellbeing.shared.pending.first == first {
                Wellbeing.shared.alertUp = false
            }
        }
    }

    /// The call screen opened over an alert: the reminder goes on as the call screen's card, or it
    /// would wait under the call unseen.
    func yieldToCall() {
        guard alertUp, let alert else { return }
        alertUp = false
        alert.dismiss(animated: false)
    }

    func dismiss(_ reminder: Reminder) {
        pending.removeAll { $0 == reminder }
        present()
    }

    /// The window the user works in (not the call's), and what is presented on top of it.
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .sorted { a, _ in a.activationState == .foregroundActive }
        let windows = scenes.flatMap(\.windows).filter { $0.windowLevel == .normal && !$0.isHidden }
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    /// Every window of the app notes touches: the call screen and alerts have windows of their own.
    private func watchWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows where !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchWatcher }) {
                window.addGestureRecognizer(TouchWatcher())
            }
        }
    }

    // MARK: Help

    private static let crisisWords = [
        "自杀", "轻生", "寻死", "不想活", "活不下去", "活着没意思", "活着没意义", "我想死", "好想死", "真想死", "想去死",
        "割腕", "自残", "自伤", "伤害自己", "结束自己", "结束生命", "了结自己", "一了百了", "遗书", "上吊",
        "kill myself", "suicide", "end my life", "self-harm", "self harm", "hurt myself", "want to die",
    ]
    private static let fraudWords = [
        "被骗", "骗了我", "遇到骗子", "被诈骗", "诈骗", "杀猪盘", "被转走", "被盗刷", "安全账户", "冒充公检法", "刷单返利",
        "scammed", "fraud",
    ]

    static func help(in text: String) -> Help? {
        let lowered = text.lowercased()
        if crisisWords.contains(where: lowered.contains) { return .crisis }
        if fraudWords.contains(where: lowered.contains) { return .fraud }
        return nil
    }

    // MARK: Keeping

    private struct Stored: Codable {
        var settings: Settings
        var usage: Usage
    }

    private static let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("wellbeing.json")
    }()

    /// What the Keychain holds now, so it is written only when the age or minor mode changes, not at
    /// every mark of the clocks.
    @ObservationIgnored private var kept: Kept?

    private func save() {
        guard let data = try? JSONEncoder().encode(Stored(settings: settings, usage: usage)) else { return }
        try? data.write(to: Self.file, options: .atomic)
        // Minor mode's time in whole minutes: the Keychain is written once a minute of use at most.
        let now = Kept(adult: settings.adult, age: settings.age, minor: settings.minor,
                       minutes: minorOn ? usage.appDays.mapValues { Int($0 / 60) } : nil)
        if Self.applies, now != kept {
            kept = now
            now.write()
        }
    }

    /// The age and minor mode, also in the Keychain: it stays when the app is deleted, so installing
    /// it again does not ask the age afresh or drop minor mode with its passcode, nor give back a
    /// day's time already used. This device only, not synced (the account has its own copy).
    private struct Kept: Codable, Equatable {
        var adult: Bool?
        var age: WellbeingProfile.AgeGroup?
        var minor: Minor?
        /// Minor mode's minutes of use by day (`dayKey`), the days `Usage.appTime` keeps.
        var minutes: [String: Int]?

        private static let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "wellbeing",
            kSecAttrAccount as String: "age-and-minor-mode",
        ]

        static func read() -> Kept? {
            var query = query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
            return try? JSONDecoder().decode(Kept.self, from: data)
        }

        #if DEBUG
        static func delete() {
            SecItemDelete(query as CFDictionary)
        }
        #endif

        func write() {
            guard let data = try? JSONEncoder().encode(self) else { return }
            let update: [String: Any] = [kSecValueData as String: data]
            if SecItemUpdate(Self.query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
                var add = Self.query
                add[kSecValueData as String] = data
                add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                SecItemAdd(add as CFDictionary, nil)
            }
        }
    }

    /// The switch the engine reads (`bot-care.mjs`): Bots are told the user is a minor.
    private func writeMinorSwitch() {
        let file = EnginePaths.real(EnginePaths.shared + "/minor-mode.json")
        let on = minorOn
        guard on || FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"on":\#(on)}"#.utf8).write(to: file, options: .atomic)
    }

    private static func hash(_ passcode: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + passcode).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    private static func dayKey(_ date: Date) -> String {
        dayFormat.timeZone = .current
        return dayFormat.string(from: date)
    }

    #if DEBUG
    /// `-dshWellbeingDemo streak|longday|night|minor|limit|minornight|help|notice` shows one of them as
    /// the app starts (`help` on every Bot chat that opens).
    private func demo() {
        guard Self.applies, let demo = UserDefaults.standard.string(forKey: "dshWellbeingDemo") else { return }
        let reminder: Reminder? = switch demo {
        case "streak": .streak(hours: 2)
        case "longday": .longDay
        case "night": .lateNight
        case "minor": .minorTime(minutes: 30, left: 30)
        case "limit": .minorLimit
        case "minornight": .minorNight
        default: nil
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            if let reminder { post(reminder) }
            if demo == "notice" { showNotice() }
        }
    }
    #endif
}

/// Notes each touch in a window for `Wellbeing.touched` and takes no part in it: it fails at once,
/// never delays or cancels the touch, and never stands in another gesture's way (as the desk pet's
/// `TouchObserver`).
private final class TouchWatcher: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        Wellbeing.shared.touched()
        state = .failed
    }
}
