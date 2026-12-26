import SwiftUI
import WidgetKit

/// `containerBackground(for: .widget)` is iOS 17; on iOS 16 the widget's background is a plain
/// `.background` under its content.
private struct WidgetBackgroundCompat<Background: View>: ViewModifier {
    let background: Background

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { background }
        } else {
            content.background(background)
        }
    }
}

extension View {
    func fpWidgetBackground<Background: View>(@ViewBuilder _ background: () -> Background) -> some View {
        modifier(WidgetBackgroundCompat(background: background()))
    }
}
