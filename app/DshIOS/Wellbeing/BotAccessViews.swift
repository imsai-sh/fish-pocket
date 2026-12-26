import SwiftUI

// MARK: - Over the Bot tab

/// The whole Bot tab while Bots cannot be used (`Wellbeing.accessGate`): the list, the chat beside it
/// and what is pushed over it stay in sight, with a see-through card over them (`BotAccessCard`).
/// Nothing of a Bot opens past it, from the list or from a link (a shortcut, a widget, something
/// shared to a Bot). Once it goes, whatever was on its way is there.
struct BotAccessCover: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.botAccessCovered, true)
            // Out of touch's reach under the card, so out of VoiceOver's too.
            .accessibilityHidden(!Wellbeing.shared.botsOpen)
            .overlay {
                if let gate = Wellbeing.shared.accessGate { BotAccessCard(gate: gate) }
            }
    }
}

private struct BotAccessCoveredKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Under `BotAccessCover`, so a Bot's chat does not put up a second card of its own (`WellbeingGate`).
    var botAccessCovered: Bool {
        get { self[BotAccessCoveredKey.self] }
        set { self[BotAccessCoveredKey.self] = newValue }
    }
}

/// Why Bots are closed, and the way on: signing in to Fish Pocket, binding its number, or a minor's
/// setup. A see-through card over the page, which shows through it and around it: not a page of its
/// own, and not a popup. The page under it takes no touches but for the corner its back or drawer
/// button is in. Over the Bot tab, and over a Bot's chat or a group elsewhere (`WellbeingGate`).
struct BotAccessCard: View {
    let gate: Wellbeing.Gate
    @EnvironmentObject private var app: AppModel
    /// Bumped by a touch on the page under it: the card gives a nod.
    @State private var nudge = 0

    private var account: FishPocketAccount { app.fishPocket }
    /// Signed in, with the number not bound yet.
    private var binding: Bool { gate == .signIn && account.signedIn && account.phoneRequired }

    var body: some View {
        ZStack {
            // Faded a little, so the card reads as what comes first.
            Palette.background.opacity(0.35).ignoresSafeArea().allowsHitTesting(false)
            shield
            card
                .modifier(Shake(times: CGFloat(nudge)))
                .animation(.default, value: nudge)
                .padding(.horizontal, 28)
        }
        .transition(.opacity)
    }

    /// Takes the touches meant for the page under it, all but the bar's leading end, where its back
    /// or drawer button is. Nothing is laid there, rather than a hole cut in one view: on iOS 17 a
    /// hole (`contentShape`) let no touch through to the bar.
    private var shield: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 76).allowsHitTesting(false)
                touchTaker
            }
            .frame(height: 56)
            touchTaker.ignoresSafeArea(edges: [.horizontal, .bottom])
        }
        .accessibilityHidden(true)
    }

    private var touchTaker: some View {
        Color.clear.contentShape(Rectangle()).onTapGesture {
            Haptics.tap()
            nudge += 1
        }
    }

    private var card: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Palette.ink.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: go) { Text(action) }
                .buttonStyle(.capsule())
                .padding(.top, 6)
            if gate == .signIn {
                GlobalEditionNote().padding(.top, 4)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 26)
        .frame(maxWidth: 380)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Palette.stroke.opacity(0.6)) }
        .shadow(color: .black.opacity(0.08), radius: 24, y: 8)
        // Touches on the card itself are its own.
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onTapGesture {}
    }

    private var title: LocalizedStringKey {
        if binding { return "绑定手机号后使用 Bot" }
        if gate == .signIn { return "登录后使用 Bot" }
        return Wellbeing.shared.settings.ageGroup == nil ? "先确认年龄" : "请监护人完成设置"
    }

    private var detail: LocalizedStringKey {
        if gate == .signIn { return "按照相关政策，使用 Bot 需要先登录。登录只用来确认身份，Bot 仍使用你选择的模型服务。" }
        if Wellbeing.shared.settings.ageGroup == nil { return "按照相关政策，使用 Bot 前需要确认你的年龄。" }
        return "按照相关政策，未满 18 周岁使用 Bot，需要监护人开启未成年人模式，并留下监护人或紧急联系人的手机号。"
    }

    private var action: LocalizedStringKey {
        if binding { return "绑定手机号" }
        return gate == .signIn ? "登录" : "继续"
    }

    private func go() {
        Haptics.tap()
        if binding {
            account.phonePrompt = true
        } else if gate == .signIn {
            Task {
                await FishPocketGate.signInPage(app)
                // Signed in: what the account has comes first, then what is still missing.
                await WellbeingSync.shared.sync()
                if Wellbeing.shared.accessGate == .profile { Wellbeing.shared.showProfile() }
            }
        } else {
            Wellbeing.shared.showProfile()
        }
    }
}

// MARK: - The age, and a minor's setup

/// Before Bots (`Wellbeing.showProfile`), for what is still missing: the age when it is not known,
/// and for a minor, the guardian's number and minor mode for the guardian to set up. A grown-up who
/// has answered the age never sees it.
struct BotProfileSheet: View {
    @State private var age = Wellbeing.shared.settings.ageGroup
    @State private var name = Wellbeing.shared.settings.contact?.name ?? ""
    @State private var phone = Wellbeing.shared.settings.contact?.phone ?? ""
    @State private var path: [Step] = []
    @State private var nudge = 0
    @State private var typing = false

    private enum Step: Hashable { case minor }

    private let asksAge = Wellbeing.shared.settings.ageGroup == nil
    /// A minor by the age, or with minor mode on in the account.
    private var minor: Bool { age?.isMinor == true || Wellbeing.shared.settings.accountMinor != nil }
    private var contact: Wellbeing.Contact? { EmergencyContactFields.contact(name: name, phone: phone) }
    private var ready: Bool { age != nil && (!minor || contact != nil) }
    /// Minor mode is to be set up here.
    private var needsSetup: Bool { minor && Wellbeing.shared.settings.minor == nil }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(spacing: 8) {
                        Text("使用 Bot 之前")
                            .font(.largeTitle.bold())
                            .foregroundStyle(Palette.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(minor
                             ? "按照相关政策，未满 18 周岁使用 Bot，需要监护人开启未成年人模式，并留下监护人或紧急联系人的手机号。"
                             : "按照相关政策，使用 Bot 前需要确认你的年龄。")
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    if asksAge { AgeChoice(age: $age) }
                    if minor { EmergencyContactFields(name: $name, phone: $phone, minor: true) }
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.grouped)
            .safeAreaInset(edge: .bottom) { if !typing { actions } }
            .modifier(KeyboardWatch(up: $typing))
            .closeButton { Wellbeing.shared.closeProfile() }
            .steadyBar()
            .navigationDestination(for: Step.self) { _ in
                MinorSetupPage(guardianFirst: true, under14: age == .under14,
                               limit: Wellbeing.shared.settings.accountMinor?.dailyLimitMinutes) {
                    save()
                }
                .settingsStyle()
            }
        }
    }

    private var actions: some View {
        Button(needsSetup && ready ? "下一步：请监护人设置" : "继续") {
            Haptics.tap()
            if !ready {
                nudge += 1
                Haptics.warning()
            } else if needsSetup {
                path.append(.minor)
            } else {
                save()
            }
        }
        .buttonStyle(.capsule(ready ? .primary : .secondary))
        .modifier(Shake(times: CGFloat(nudge)))
        .animation(.default, value: nudge)
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: Palette.grouped.opacity(0), location: 0),
                                   .init(color: Palette.grouped, location: 0.4)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private func save() {
        guard let age else { return }
        Wellbeing.shared.setAge(age, contact: minor ? contact : nil)
        Haptics.success()
        Wellbeing.shared.profileDone()
    }
}

extension WellbeingProfile.AgeGroup {
    var title: LocalizedStringKey {
        switch self {
        case .adult: "已满 18 周岁"
        case .minor: "14–17 周岁"
        case .under14: "未满 14 周岁"
        }
    }
}

/// 你的年龄: three capsules, and what a younger one means once it is picked.
struct AgeChoice: View {
    @Binding var age: WellbeingProfile.AgeGroup?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("你的年龄").font(.headline).foregroundStyle(Palette.ink)
            HStack(spacing: 8) {
                ForEach(WellbeingProfile.AgeGroup.allCases, id: \.self) { group in
                    choice(group, picked: age == group)
                }
            }
            if age?.isMinor == true {
                Text("未满 18 周岁会开启未成年人模式，需要监护人设置。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
        }
    }

    private func choice(_ group: WellbeingProfile.AgeGroup, picked: Bool) -> some View {
        Button {
            Haptics.select()
            withAnimation(.fpSmooth) { age = group }
        } label: {
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(picked ? Palette.onInk : Palette.ink)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background {
                    if picked { Capsule().fill(Palette.ink) } else { Capsule().strokeBorder(Palette.stroke) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// While the keyboard is up, `up` is true, so the page's buttons pinned to the bottom step aside
/// rather than ride up over the fields; 完成 above the keyboard puts it away (the phone pad has no
/// return key).
struct KeyboardWatch: ViewModifier {
    @Binding var up: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in up = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in up = false }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}
