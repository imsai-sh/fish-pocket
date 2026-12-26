import SwiftUI

/// What dsh-image-gen's tools made, under their row in the conversation: the pictures at full
/// size (tap for the viewer, which saves, shares and marks them up; no line on who made them,
/// a report still carries it), a placeholder while they are being made, and, when it failed,
/// why, with the way past it: Fish Pocket credits, topping up, or the settings. The row above still
/// opens the call's details.
struct ImageGenCard: View {
    let call: ToolCall
    let live: Bool
    @EnvironmentObject private var app: AppModel
    @Environment(\.sessionModel) private var session

    static let tools: Set<String> = ["generate_image", "generate_images", "edit_image"]
    static func handles(_ call: ToolCall) -> Bool { tools.contains(call.displayName) }

    /// Two to a row, small enough for the narrowest conversation column.
    private static let tile = CGSize(width: 140, height: 140)

    private var batch: Bool { call.displayName == "generate_images" }
    private var expected: Int { batch ? max(1, call.arguments["prompts"].array.count) : 1 }

    var body: some View {
        if !call.finished {
            // A call a finished turn never answered shows nothing here: its row says it stopped.
            if live { placeholder }
        } else if call.isError {
            if call.errorCode != "interrupted" { ImageGenFailureCard(call: call, message: call.result ?? "") }
        } else if batch, call.resultImages.isEmpty, let message = Self.batchFailures(call).first?.error {
            // A batch says it is done even when it made nothing.
            ImageGenFailureCard(call: call, message: message)
        } else {
            results
        }
    }

    // MARK: Making

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 6) {
            if expected == 1 {
                Palette.field
                    .frame(width: placeholderSize.width, height: placeholderSize.height)
                    .overlay { making }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                tiles(count: expected) { _ in Palette.field.overlay { ProgressView() } }
                Text("正在生成 \(expected) 张图片…").font(.footnote).foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(call.displayName == "edit_image" ? "正在编辑图片" : "正在生成图片"))
    }

    private var making: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text(call.displayName == "edit_image" ? "正在编辑图片…" : "正在生成图片…")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
    }

    /// The asked-for shape, so the picture lands where its placeholder was.
    private var placeholderSize: CGSize {
        if let ratio = call.arguments["aspect_ratio"].string ?? call.arguments["size"].string {
            let parts = ratio.split(whereSeparator: { $0 == ":" || $0 == "x" }).compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { return ImageGroup.singleSize(CGSize(width: parts[0], height: parts[1])) }
        }
        return ImageGroup.singleSize(CGSize(width: 1, height: 1))
    }

    // MARK: Made

    @ViewBuilder
    private var results: some View {
        let images = call.resultImages.filter { $0.attachmentId != nil }
        VStack(alignment: .leading, spacing: 6) {
            if images.count == 1, let only = images.first {
                AttachmentThumb(attachment: only, size: ImageGroup.singleSize(only), stamps: stamps(0))
                    .modifier(ReportMenu(subject: { await subject(only, index: 0) }))
            } else if !images.isEmpty {
                tiles(count: images.count) { index in
                    AttachmentThumb(attachment: images[index], size: Self.tile, stamps: stamps(index))
                        .modifier(ReportMenu(subject: { await subject(images[index], index: index) }))
                }
            } else if call.meta["kind"].string == "dsh-image-gen-svg" {
                Label(call.meta["savedTo"].string.map { String(localized: "SVG 矢量图已保存到 \($0)") } ?? String(localized: "SVG 矢量图在调用详情里"), systemImage: "square.on.circle")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            ForEach(Array(failures.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(3)
            }
        }
    }

    /// 「Google Gemini」: the first image's maker, as the plugin records it, for a report.
    /// An OpenAI-compatible channel goes by its own name (「Fish Pocket 账号（Seedream）」).
    private var maker: String? {
        let meta = batch ? call.meta["images"][0] : call.meta
        guard let raw = meta["provider"].string else { return nil }
        return raw == ImageGenProvider.openaiCompat.rawValue && meta["channel"].string != nil
            ? ImageGenChannel.title(of: meta["channel"].string ?? "", in: app.settings.namespace(ImageGenModel.namespace)?["value"] ?? .null)
            : ImageGenProvider(rawValue: raw)?.title ?? raw
    }

    /// 「Google Gemini · gemini-3.1-flash-image」: the maker and its model, for a report only.
    private var madeBy: String? {
        guard let maker else { return nil }
        let model = (batch ? call.meta["images"][0] : call.meta)["model"].string ?? ""
        return model.isEmpty ? maker : "\(maker) · \(model)"
    }

    /// Whether the `index`th picture leaves the mainland edition with 「AI生成」 drawn on it: all do
    /// but those whose maker puts a visible mark on them itself. Seedream on the user's own key is
    /// asked for its mark (`Edition.settleImageWatermark`) unless the setting was turned off since
    /// elsewhere, the Fish Pocket channel always has it, and Zhipu marks its pictures unless asked
    /// not to, which the plugin never does. A picture whose maker is not recorded is stamped too.
    private func stamps(_ index: Int) -> Bool {
        guard Edition.isMainland else { return false }
        let meta = batch ? call.meta["images"][index] : call.meta
        switch meta["provider"].string {
        case ImageGenProvider.seedream.rawValue:
            return app.settings.namespace(ImageGenModel.namespace)?["value"]["seedreamWatermark"].bool == false
        case ImageGenProvider.zhipu.rawValue: return false
        case ImageGenProvider.openaiCompat.rawValue: return meta["channel"].string != FishPocketImageGen.channelID
        default: return true
        }
    }

    /// A picture to report: the picture, the prompt it was made from and what made it.
    private func subject(_ attachment: Attachment, index: Int) async -> ContentReports.Subject? {
        guard let id = attachment.attachmentId, let session else { return nil }
        var image = session.cachedImage(id)
        if image == nil { image = await session.image(attachment) }
        guard let image else { return nil }
        let prompts = call.arguments["prompts"].array.compactMap { $0.string ?? $0["prompt"].string }
        let prompt = batch
            ? (prompts.count == call.resultImages.count && index < prompts.count ? prompts[index] : prompts.joined(separator: "\n"))
            : call.arguments["prompt"].string ?? call.arguments["instruction"].string ?? ""
        return ContentReports.Subject(kind: .image, text: prompt, image: image, model: madeBy)
    }

    /// A batch reports the prompts that failed, one line each after its first.
    private var failures: [String] {
        guard batch else { return [] }
        return Self.batchFailures(call).map { String(localized: "「\($0.prompt)」没有生成：\($0.error)") }
    }

    private static func batchFailures(_ call: ToolCall) -> [(prompt: String, error: String)] {
        (call.result ?? "").split(separator: "\n").map(String.init).compactMap { line in
            guard let range = line.range(of: " — failed: ") else { return nil }
            return (String(line[..<range.lowerBound]), String(line[range.upperBound...]))
        }
    }

    private func tiles<Tile: View>(count: Int, @ViewBuilder tile: @escaping (Int) -> Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: count, by: 2)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(start..<min(start + 2, count), id: \.self) { index in
                        tile(index)
                            .frame(width: Self.tile.width, height: Self.tile.height)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }
}

/// Why a picture was not made, and the way past it. Its provider's trouble (no key, no balance, no
/// answer) offers Fish Pocket credits where they can be bought (`offeredOnQuota`); on Fish Pocket
/// already, what the account lacks. A refused prompt or picture only says so. Nothing switches until
/// the user taps, and only the conversation's latest picture asks: an older one is a record.
private struct ImageGenFailureCard: View {
    let call: ToolCall
    let message: String
    @EnvironmentObject private var app: AppModel
    @Environment(\.sessionModel) private var session
    @State private var working = false

    private var cause: ImageGenFailure { ImageGenFailure(message: message) }
    private var offer: Bool { app.fishPocket.offeredOnQuota }

    /// The call went out on Fish Pocket credits: its service says so itself, else by the channel used.
    private var onFishPocket: Bool {
        if message.contains("Fish Pocket") { return true }
        let value = app.settings.namespace(ImageGenModel.namespace)?["value"] ?? .null
        if let provider = call.arguments["provider"].string, !provider.isEmpty, provider != ImageGenProvider.openaiCompat.rawValue { return false }
        if let channel = call.arguments["channel"].string, !channel.isEmpty { return channel == FishPocketImageGen.channelID }
        // A missing key names the provider: another one's was missing before the default moved here.
        if cause == .noKey, !message.contains(ImageGenFailureCard.compatName) { return false }
        return FishPocketImageGen.isChosen(value)
    }
    /// What the plugin calls its OpenAI-compatible channels, Fish Pocket's among them.
    private static let compatName = "OpenAI 兼容"

    /// The conversation's last picture call, with nothing said by the user since.
    private var latest: Bool {
        guard let session else { return false }
        for item in session.items.reversed() {
            switch item {
            case .user, .trigger: return false
            case .assistant(_, let blocks, _, _):
                let pictures = blocks.compactMap { block -> String? in
                    if case .tool(let call) = block, ImageGenCard.handles(call) { return call.id }
                    return nil
                }
                if let last = pictures.last { return last == call.id }
            default: break
            }
        }
        return false
    }

    var body: some View {
        let cause = cause, fish = onFishPocket, latest = latest
        let moves = latest && offer && !fish && cause.elsewhereHelps
        VStack(alignment: .leading, spacing: 10) {
            Label(call.displayName == "edit_image" ? "图片没有编辑成功" : "图片没有生成成功", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink)
            if let reason = reason(cause, fish: fish) {
                Text(verbatim: reason)
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(4)
            }
            if moves {
                Text("也可以用 Fish Pocket 生图：按用量扣积分，不用自己的 API Key。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            // Side by side, or one under the other where the words are long.
            if ![.moderation, .input, .stopped].contains(cause) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions(cause, fish: fish, latest: latest, moves: moves) }
                    VStack(alignment: .leading, spacing: 8) { actions(cause, fish: fish, latest: latest, moves: moves) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func actions(_ cause: ImageGenFailure, fish: Bool, latest: Bool, moves: Bool) -> some View {
        if moves {
            fishPocketButton
            settingsButton
        } else if fish, latest, cause == .balance, offer {
            Button("充值") {
                Haptics.tap()
                FishPocketSwitch.open(place: "image", app: app)
            }
            .buttonStyle(.capsule(.primary, height: 36, fill: false))
            againButton
        } else if fish, latest, cause == .phone, app.fishPocket.signedIn {
            Button("绑定手机号") {
                Haptics.tap()
                app.fishPocket.phonePrompt = true
            }
            .buttonStyle(.capsule(.primary, height: 36, fill: false))
            againButton
        } else if fish, latest, cause == .noKey || cause == .signedOut {
            if app.fishPocket.signedIn {
                againButton
            } else {
                Button("登录 Fish Pocket") {
                    Haptics.tap()
                    app.requestCredentials(.fishPocket)
                }
                .buttonStyle(.capsule(.primary, height: 36, fill: false))
            }
            settingsButton
        } else {
            settingsButton
        }
    }

    /// The plugin's messages are written for the model, in English and naming the web version's
    /// pages: the causes with something to do are said in the app's words, the rest as they came.
    private func reason(_ cause: ImageGenFailure, fish: Bool) -> String? {
        switch cause {
        case .noKey where fish, .signedOut: String(localized: "Fish Pocket 的登录已失效，请重新登录。")
        case .noKey: String(localized: "现在选的生图服务还没有填 API Key 或登录。")
        case .key: String(localized: "生图服务没有接受现在的 API Key，可能填错了、已经失效，或者没有开通生图。")
        case .balance where fish: String(localized: "Fish Pocket 积分不够生成这张图，充值后再试一次。")
        case .balance: String(localized: "生图服务提示余额或额度已用完。")
        case .phone: String(localized: "按照国家有关规定，使用生成式人工智能服务需要绑定手机号。")
        case .moderation: String(localized: "描述或图片没有通过生图服务的内容审核。换个说法，或者换一张参考图再试。")
        default:
            message.isEmpty ? nil : message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var settingsButton: some View {
        Button("生图设置") { app.requestCredentials(.imageGen) }
            .buttonStyle(.capsule(.outline, height: 36, fill: false))
    }

    /// With credits in hand it makes Fish Pocket the default and asks for the picture again; before
    /// that it opens Fish Pocket, to sign in or to buy, and changes nothing.
    @ViewBuilder
    private var fishPocketButton: some View {
        if FishPocketSwitch.ready(app) {
            Button("改用 Fish Pocket 重新生成") { Task { await moveAndAsk() } }
                .buttonStyle(.capsule(.primary, height: 36, fill: false))
                .disabled(working || session?.running == true)
        } else {
            Button("用 Fish Pocket 生图") {
                Haptics.tap()
                FishPocketSwitch.open(place: "image", app: app)
            }
            .buttonStyle(.capsule(.primary, height: 36, fill: false))
        }
    }

    private var againButton: some View {
        Button("重新生成") {
            Haptics.tap()
            Task { await session?.send(text: String(localized: "刚才的图片没有成功，请再试一次。")) }
        }
        .buttonStyle(.capsule(.outline, height: 36, fill: false))
        .disabled(session?.running == true)
    }

    private func moveAndAsk() async {
        Haptics.tap()
        working = true
        defer { working = false }
        do {
            try await FishPocketImageGen.choose(in: app.settings)
        } catch {
            app.showToast(String(localized: "没能切换到 Fish Pocket，请稍后再试。"), tone: .warning)
            return
        }
        Telemetry.record("quota.switch", ["place": .string("image")])
        await session?.send(text: String(localized: "生图已改用 Fish Pocket，请把刚才没成功的图片再做一次。"))
    }
}

/// 举报 on a long press of a made picture, where reporting is offered (no menu at all elsewhere).
private struct ReportMenu: ViewModifier {
    let subject: () async -> ContentReports.Subject?

    func body(content: Content) -> some View {
        if ContentReports.shared.available {
            content.contextMenu { ContentReportButton(subject: subject) }
        } else {
            content
        }
    }
}
