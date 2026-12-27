import SwiftUI

/// iOS 16 stand-in for SwiftUI's `ContentUnavailableView` (iOS 17+). Same initializers the app
/// calls; the layout is the system's: a big secondary icon or label, a title, a description and
/// the action buttons, centred with some padding.
struct ContentUnavailableView: View {
    private let label: AnyView
    private let description: AnyView?
    private let actions: AnyView?
    private let titleText: LocalizedStringKey?
    private let showsIcon: Bool

    private init(label: AnyView, description: AnyView? = nil, actions: AnyView? = nil,
                 titleText: LocalizedStringKey? = nil, showsIcon: Bool) {
        self.label = label
        self.description = description
        self.actions = actions
        self.titleText = titleText
        self.showsIcon = showsIcon
    }

    init(_ title: LocalizedStringKey, systemImage: String, description: Text? = nil) {
        self.init(label: AnyView(Image(systemName: systemImage).font(.system(size: 44))),
                  description: description.map { AnyView($0) }, titleText: title, showsIcon: true)
    }

    init<S: StringProtocol>(_ title: S, systemImage: String, description: Text? = nil) {
        self.init(label: AnyView(Image(systemName: systemImage).font(.system(size: 44))),
                  description: description.map { AnyView($0) }, titleText: LocalizedStringKey(String(title)), showsIcon: true)
    }

    init<L: View>(@ViewBuilder label: () -> L) {
        self.init(label: AnyView(label()), showsIcon: false)
    }

    init<L: View, A: View>(@ViewBuilder label: () -> L, @ViewBuilder actions: () -> A) {
        self.init(label: AnyView(label()), actions: AnyView(actions()), showsIcon: false)
    }

    init<L: View, D: View>(@ViewBuilder label: () -> L, @ViewBuilder description: () -> D) {
        self.init(label: AnyView(label()), description: AnyView(description()), showsIcon: false)
    }

    init<L: View, D: View, A: View>(@ViewBuilder label: () -> L, @ViewBuilder description: () -> D, @ViewBuilder actions: () -> A) {
        self.init(label: AnyView(label()), description: AnyView(description()), actions: AnyView(actions()), showsIcon: false)
    }

    static func search(text: String) -> ContentUnavailableView {
        Self(label: AnyView(Text("No Results").font(.title3.weight(.semibold))),
             description: AnyView(Text("No results for “\(text)”")), showsIcon: false)
    }

    var body: some View {
        VStack(spacing: 8) {
            if showsIcon {
                label.foregroundStyle(.secondary)
            } else {
                label
            }
            if let titleText {
                Text(titleText)
                    .font(.title3.weight(.semibold))
            }
            if let description {
                description
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let actions {
                actions.padding(.top, 12)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
