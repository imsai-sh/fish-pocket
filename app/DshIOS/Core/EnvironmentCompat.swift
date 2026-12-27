import SwiftUI

/// iOS 16 has no `@Environment(Type.self)` (iOS 17+): a view that could be drawn without the
/// model (over the startup screen, in an image renderer) read it as an optional. The same is
/// done here with environment keys that `fpEnvironment` fills next to `environmentObject`.

private struct AppModelEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppModel? = nil
}

private struct BottomDocksEnvironmentKey: EnvironmentKey {
    static let defaultValue: BottomDocks? = nil
}

extension EnvironmentValues {
    var appModelOrNil: AppModel? {
        get { self[AppModelEnvironmentKey.self] }
        set { self[AppModelEnvironmentKey.self] = newValue }
    }

    var bottomDocksOrNil: BottomDocks? {
        get { self[BottomDocksEnvironmentKey.self] }
        set { self[BottomDocksEnvironmentKey.self] = newValue }
    }
}

extension View {
    /// Injects the app model for both `@EnvironmentObject` readers and the optional lookups.
    func fpEnvironment(_ app: AppModel) -> some View {
        environmentObject(app).environment(\.appModelOrNil, app)
    }

    @ViewBuilder
    func fpEnvironment(_ app: AppModel?) -> some View {
        if let app {
            environmentObject(app).environment(\.appModelOrNil, app)
        } else {
            self
        }
    }

    func fpEnvironment(_ docks: BottomDocks) -> some View {
        environmentObject(docks).environment(\.bottomDocksOrNil, docks)
    }

    @ViewBuilder
    func fpEnvironment(_ docks: BottomDocks?) -> some View {
        if let docks {
            environmentObject(docks).environment(\.bottomDocksOrNil, docks)
        } else {
            self
        }
    }
}

/// `scrollBounceBehavior` is iOS 16.4; below it the scroll view keeps its default bounce.
enum FPBounce {
    case basedOnSize
    case always
}

private struct ScrollBounceCompat: ViewModifier {
    let behavior: FPBounce
    let axes: Axis.Set

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            switch behavior {
            case .basedOnSize: content.scrollBounceBehavior(.basedOnSize, axes: axes)
            case .always: content.scrollBounceBehavior(.always, axes: axes)
            }
        } else {
            content
        }
    }
}

extension View {
    func fpScrollBounceBehavior(_ behavior: FPBounce, axes: Axis.Set = .vertical) -> some View {
        modifier(ScrollBounceCompat(behavior: behavior, axes: axes))
    }
}
