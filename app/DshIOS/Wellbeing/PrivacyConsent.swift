import SwiftUI

/// The mainland edition asks for agreement to 用户服务协议 and 隐私政策 before anything else: on
/// the first launch, and once on the first launch after an update from a version that did not ask.
/// Until then the app reaches nothing on the network: the engine is not started (`RootView`), and
/// everything else that goes online hangs off the main view the engine brings up. The user's age
/// group is asked on the same page, unless it is known already, so that minor mode covers the whole
/// app and not only the Bots. Fish Pocket Global asks nothing.
@MainActor
final class PrivacyConsent: ObservableObject {
    static let shared = PrivacyConsent()

    /// Raised when the agreements change enough to be agreed to again.
    static let revision = 1
    private static let key = "privacyConsent"

    /// The mainland edition. Debug builds take `-dshConsent on|off`, and `-dshConsent ask` to be
    /// asked again on this launch.
    static let applies: Bool = {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "dshConsent") {
        case "on", "ask": return true
        case "off": return false
        default: break
        }
        #endif
        return Edition.isMainland
    }()

    /// Not agreed to yet: the app waits.
    @Published private(set) var needed: Bool

    private init() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "dshConsent") == "ask" { UserDefaults.standard.removeObject(forKey: Self.key) }
        #endif
        needed = Self.applies && UserDefaults.standard.integer(forKey: Self.key) < Self.revision
    }

    func agree() {
        UserDefaults.standard.set(Self.revision, forKey: Self.key)
        needed = false
    }

    /// 撤回同意 (`PersonalInfoPage`): the page comes back at once and on every launch until agreed
    /// to again. The engine already running is not stopped (it cannot start twice in one process),
    /// so agreeing again picks up where it was.
    func withdraw() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        needed = true
    }
}

/// The page the mainland edition opens on until the agreements are agreed to (`PrivacyConsent`):
/// links to both, the user's age group when it is not known yet, and 同意并继续. Nothing of what the
/// agreements say is repeated here: the rules ask that the first launch point to them, no more, and
/// the points once listed made the page a wall of text (the user's decision).
/// A grown-up is asked nothing more. Under 18 asks, if they like, for the guardian or someone to
/// call in an emergency (needed before Bots), and goes on to minor mode for the guardian to set up.
struct PrivacyConsentView: View {
    @State private var age: WellbeingProfile.AgeGroup?
    @State private var name = ""
    @State private var phone = ""
    @State private var path: [Step] = []
    @State private var declined = false
    @State private var typing = false
    /// Bumped by 同意 tapped before an age is picked: the page goes to the choice and shakes it.
    @State private var ageNudge = 0

    private enum Step: Hashable { case minor }
    private static let contactID = "contact"

    /// Asked only when it is not known already: from an earlier version's question, or from the
    /// Keychain after the app was installed again.
    private let asksAge = Wellbeing.applies && Wellbeing.shared.settings.ageGroup == nil

    private var contact: Wellbeing.Contact? { EmergencyContactFields.contact(name: name, phone: phone) }
    /// A minor whose minor mode is not on yet: the guardian sets it up next.
    private var setsUpMinor: Bool { asksAge && age?.isMinor == true && Wellbeing.shared.settings.minor == nil }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
                GeometryReader { room in ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        welcome
                        if asksAge {
                            AgeChoice(age: $age)
                                .id(Step.minor)
                                .modifier(Shake(times: CGFloat(ageNudge)))
                                .animation(.default, value: ageNudge)
                            if age?.isMinor == true {
                                EmergencyContactFields(name: $name, phone: $phone, minor: true, required: false)
                                    .id(Self.contactID)
                            }
                        }
                    }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                    // In the middle of the page while it is short enough.
                    .frame(maxWidth: .infinity, minHeight: room.size.height)
                } }
                // The contact fields open below the buttons: bring them up, once they are laid out.
                .fpOnChange(of: age?.isMinor) { _, minor in
                    guard minor == true else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(100))
                        withAnimation { scroll.scrollTo(Self.contactID, anchor: .bottom) }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Palette.grouped)
                .safeAreaInset(edge: .top, spacing: 0) { statusBarCover }
                .safeAreaInset(edge: .bottom) { if !typing { actions(scroll) } }
                .modifier(KeyboardWatch(up: $typing))
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Step.self) { _ in
                MinorSetupPage(guardianFirst: true, under14: age == .under14) {
                    if let age { Wellbeing.shared.setAge(age, contact: contact) }
                    PrivacyConsent.shared.agree()
                }
                .settingsStyle()
            }
        }
        .alert("需要你的同意", isPresented: $declined) {
            Button("再看看", role: .cancel) {}
        } message: {
            Text("同意《用户服务协议》和《隐私政策》后才能使用 Fish Pocket。可以先打开它们看看。")
        }
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Image(AppStoreApp.launchMark).resizable().scaledToFit()
                .frame(width: 84, height: 84)
                .accessibilityHidden(true)
            Text("欢迎使用 Fish Pocket")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
    }

    /// No navigation bar here, so nothing keeps the page from scrolling under the clock: solid
    /// behind the status bar, fading out just below it.
    private var statusBarCover: some View {
        Color.clear
            .frame(height: 0)
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    Palette.grouped
                    LinearGradient(colors: [Palette.grouped, Palette.grouped.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                }
                .padding(.bottom, -16)
                .ignoresSafeArea(edges: .top)
            }
    }

    /// The age picked, and a minor's contact typed in full or not at all.
    private var ready: Bool {
        !asksAge || (age != nil && (age == .adult || phone.trimmingCharacters(in: .whitespaces).isEmpty || contact != nil))
    }

    private func actions(_ scroll: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            Text(SignInConsent.linked(String(localized: "请阅读[《用户服务协议》](agreement)和[《隐私政策》](privacy)，同意后开始使用。")))
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
                .tint(Palette.ink)
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)
            Button(setsUpMinor ? "同意，下一步：请监护人设置" : "同意并继续") {
                Haptics.tap()
                if !ready {
                    // The age (or a half-typed number) is further down the page: go there instead.
                    withAnimation {
                        if age == nil { scroll.scrollTo(Step.minor, anchor: .center) } else { scroll.scrollTo(Self.contactID, anchor: .center) }
                    }
                    ageNudge += 1
                } else if setsUpMinor {
                    path.append(.minor)
                } else {
                    if asksAge, let age { Wellbeing.shared.setAge(age) }
                    PrivacyConsent.shared.agree()
                }
            }
            .buttonStyle(.capsule())
            Button("不同意") { declined = true }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .buttonStyle(.plain)
                .frame(minHeight: 36)
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        // Solid under the buttons, fading out just above them.
        .background(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [Palette.grouped.opacity(0), Palette.grouped], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                Palette.grouped
            }
            .padding(.top, -24)
            .ignoresSafeArea()
        }
    }
}

/// 紧急联系人: a name and a mainland mobile number, and why they are asked. A minor's is needed
/// before Bots, and may be left for then on the agreement page (`required`); a grown-up's is theirs
/// to give or not (`EmergencyContactPage`).
struct EmergencyContactFields: View {
    @Binding var name: String
    @Binding var phone: String
    var minor = false
    var required = true

    static let why: LocalizedStringKey = "在 Bot 聊天里说到想伤害自己或被骗时，可以一键打给 TA；必要时我们也可能发短信提醒 TA，短信不含聊天内容。"

    /// What was typed, as a contact; nil without a mainland mobile number.
    static func contact(name: String, phone: String) -> Wellbeing.Contact? {
        guard let number = WellbeingProfile.mainlandPhone(phone) else { return nil }
        return Wellbeing.Contact(name: WellbeingProfile.contactName(name, phone: number), phone: number)
    }

    /// A number typed in full that is not a mainland mobile one: said once it is as long as one,
    /// or has what no number has, not while the digits are still going in.
    static func wrongNumber(_ phone: String) -> Bool {
        guard WellbeingProfile.mainlandPhone(phone) == nil else { return false }
        let digits = phone.filter(\.isNumber).count
        let stray = phone.contains { !$0.isNumber && !" -()+\u{00A0}".contains($0) }
        return digits >= 11 || stray
    }

    private var title: LocalizedStringKey {
        switch (minor, required) {
        case (true, true): "监护人或紧急联系人"
        case (true, false): "监护人或紧急联系人（选填）"
        case (false, _): "紧急联系人"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(Palette.ink)
            VStack(spacing: 0) {
                TextField(minor ? "称呼，比如妈妈" : "称呼，比如家人或朋友", text: $name)
                    .textContentType(.name)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                Divider().padding(.leading, 16)
                TextField("手机号", text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
            }
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if Self.wrongNumber(phone) {
                Text("请填写 11 位中国大陆手机号")
                    .font(.footnote)
                    .foregroundStyle(Palette.spot)
            }
            Text(Self.why)
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One point of a notice: a symbol in an ink square, a title and a line under it.
struct NoticePoint: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Environment(\.colorScheme) private var colorScheme

    private var fill: Color { colorScheme == .dark ? Palette.field : Palette.background }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.onInk)
                .frame(width: 42, height: 42)
                .background(Palette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.stroke.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }
}
