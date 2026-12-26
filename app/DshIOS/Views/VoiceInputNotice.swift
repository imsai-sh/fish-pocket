import Foundation

/// Hold-to-talk that did not work. What the user has to settle first (no key, a key refused, no
/// balance, a phone number to bind) is a card from the bottom with the ways on: Fish Pocket credits
/// where they can be bought (`offeredOnQuota`), topping up, or the settings. What passes by itself
/// (a busy service, the network) stays a toast.
@MainActor
enum VoiceInputNotice {
    static func show(_ error: Error, app: AppModel, settings: @escaping () -> Void) {
        let line = Line.current
        Telemetry.record("voice-input.failed", ["line": .string(line.rawValue), "kind": .string(kind(error))])
        if let error = error as? VoiceError {
            switch error {
            case .fishPocketBalance where app.fishPocket.offeredOnQuota:
                Task { await askTopUp(app: app, settings: settings) }
                return
            case .fishPocketPhone:
                Task { await askPhone(error, app: app) }
                return
            default: break
            }
        }
        guard let reason = reason(error) else { return app.showToast(error.localizedDescription) }
        Task { await ask(reason, line: line, app: app, settings: settings) }
    }

    /// Which way the words went.
    private enum Line: String {
        case deepseek, own, fish

        @MainActor static var current: Line {
            guard VoicePreferences.shared.source == .volcengine else { return .deepseek }
            return VolcSpeech.shared.route == .fishPocket ? .fish : .own
        }
    }

    /// Why hold-to-talk will not work until something is settled; nil when trying again may do.
    private static func reason(_ error: Error) -> String? {
        switch error as? DeepSeekSpeechError {
        case .noCredential?, .accountRefused?: return String(localized: "语音输入现在用的是 DeepSeek。它要用 DeepSeek API Key，只登录 DeepSeek 账号还不行。")
        case .rejected?: return String(localized: "语音输入现在用的是 DeepSeek，它没有接受你的 API Key。Key 可能填错了，或者已经删掉了。")
        case .noBalance?: return String(localized: "语音输入现在用的是 DeepSeek，你的 DeepSeek 账户余额不足。")
        default: break
        }
        switch error as? VoiceError {
        case .notSetUp?, .rejected?, .invalidKey?, .noQuota?: return error.localizedDescription
        case .server? where Line.current == .own: return error.localizedDescription
        default: return nil
        }
    }

    private static func ask(_ reason: String, line: Line, app: AppModel, settings: @escaping () -> Void) async {
        var points: [NoticeCard.Point] = [.init(symbol: "waveform.slash", text: reason)]
        let title = String(localized: "语音输入暂时用不了")
        let set = NoticeCard.Action(label: String(localized: "语音输入设置"), kind: .secondary)
        guard app.fishPocket.offeredOnQuota, line != .fish else {
            let index = await NoticeCard.choose(title: title, points: points, actions: [
                .init(label: String(localized: "以后再说"), kind: .secondary),
                .init(label: set.label, kind: .primary),
            ])
            if index == 1 { settings() }
            return
        }
        points.append(.init(symbol: "sparkles", text: String(localized: "可以改用 Fish Pocket：按用量扣积分，不用 API Key，说话时文字就会出现。")))
        // The way in to Volcengine is one for all of the app's speech.
        if VolcSpeech.shared.route == .ownKey, VolcSpeech.shared.key != nil {
            points.append(.init(symbol: "phone", text: String(localized: "语音通话和朗读用的火山引擎也会一起改用 Fish Pocket。")))
        }
        let index = await NoticeCard.choose(title: title, points: points, actions: [
            set,
            .init(label: String(localized: "用 Fish Pocket"), kind: .primary),
            .init(label: String(localized: "以后再说"), kind: .plain),
        ])
        switch index {
        case 0: settings()
        case 1: move(app)
        default: break
        }
    }

    /// With credits in hand hold-to-talk moves to them; before that Fish Pocket opens, to sign in or
    /// to buy, and nothing changes.
    private static func move(_ app: AppModel) {
        guard FishPocketSwitch.ready(app) else { return FishPocketSwitch.open(place: "voice-input", app: app) }
        guard FishPocketSwitch.moveSpeech(place: "voice-input", app: app) else { return }
        VoicePreferences.shared.source = .volcengine
        Haptics.success()
        app.showToast(String(localized: "语音输入已改用 Fish Pocket，再按住说一次吧。"))
    }

    private static func askTopUp(app: AppModel, settings: @escaping () -> Void) async {
        let index = await NoticeCard.choose(title: String(localized: "Fish Pocket 积分不够了"), points: [
            .init(symbol: "creditcard", text: String(localized: "语音输入按用量扣积分，充值后就能接着用。")),
        ], actions: [
            .init(label: String(localized: "语音输入设置"), kind: .secondary),
            .init(label: String(localized: "充值"), kind: .primary),
            .init(label: String(localized: "以后再说"), kind: .plain),
        ])
        switch index {
        case 0: settings()
        case 1: FishPocketSwitch.open(place: "voice-input", app: app)
        default: break
        }
    }

    private static func askPhone(_ error: VoiceError, app: AppModel) async {
        let index = await NoticeCard.choose(title: String(localized: "需要绑定手机号"), points: [
            .init(symbol: "iphone", text: String(localized: "按照国家有关规定，使用生成式人工智能服务需要绑定手机号。")),
        ], actions: [
            .init(label: String(localized: "以后再说"), kind: .secondary),
            .init(label: String(localized: "绑定手机号"), kind: .primary),
        ])
        if index == 1 { app.fishPocket.phonePrompt = true }
    }

    /// The failure in one fixed word, for usage statistics.
    private static func kind(_ error: Error) -> String {
        switch error as? DeepSeekSpeechError {
        case .noCredential?: return "no-key"
        case .accountRefused?, .rejected?: return "key"
        case .noBalance?: return "balance"
        case .busy?: return "busy"
        case .tooLong?: return "too-long"
        case .server?: return "server"
        case .network?: return "network"
        case nil: break
        }
        switch error as? VoiceError {
        case .notSetUp?: return "no-key"
        case .rejected?, .invalidKey?: return "key"
        case .noQuota?, .fishPocketBalance?: return "balance"
        case .fishPocketPhone?: return "phone"
        case .fishPocketSignedOut?: return "signed-out"
        case .busy?, .fishPocketBusy?: return "busy"
        case .timedOut?: return "timeout"
        case .network?: return "network"
        case .server?, .fishPocketUnavailable?: return "server"
        case .microphoneDenied?, .noMicrophone?: return "microphone"
        case nil: return "other"
        }
    }
}
