import SwiftUI

/// iOS 16 stand-ins for the iOS 17/18 SwiftUI modifiers the app uses. Each is a plain modifier
/// (not a `ViewBuilder` at the call site), so long modifier chains keep their type-checking
/// cost low; inside, it uses SwiftUI's own modifier on the newer OS.

// MARK: - onChange (iOS 17)

extension View {
    func fpOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V, V) -> Void) -> some View {
        modifier(OnChangeTwoModifier(value: value, initial: initial, action: action))
    }

    func fpOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (V) -> Void) -> some View {
        modifier(OnChangeOneModifier(value: value, initial: initial, action: action))
    }

    func fpOnChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View {
        modifier(OnChangeZeroModifier(value: value, initial: initial, action: action))
    }
}

private struct OnChangeTwoModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: (V, V) -> Void
    @State private var old: V
    @State private var didInitial = false

    init(value: V, initial: Bool, action: @escaping (V, V) -> Void) {
        self.value = value
        self.initial = initial
        self.action = action
        _old = State(initialValue: value)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.onChange(of: value, initial: initial) { old, new in action(old, new) }
        } else {
            content
                .onAppear {
                    guard initial, !didInitial else { return }
                    didInitial = true
                    action(value, value)
                }
                .onChange(of: value) { newValue in
                    let previous = old
                    old = newValue
                    action(previous, newValue)
                }
        }
    }
}

private struct OnChangeOneModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: (V) -> Void
    @State private var didInitial = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.onChange(of: value, initial: initial) { _, new in action(new) }
        } else {
            content
                .onAppear {
                    guard initial, !didInitial else { return }
                    didInitial = true
                    action(value)
                }
                .onChange(of: value, perform: action)
        }
    }
}

private struct OnChangeZeroModifier<V: Equatable>: ViewModifier {
    let value: V
    let initial: Bool
    let action: () -> Void
    @State private var didInitial = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.onChange(of: value, initial: initial) { _, _ in action() }
        } else {
            content
                .onAppear {
                    guard initial, !didInitial else { return }
                    didInitial = true
                    action()
                }
                .onChange(of: value) { _ in action() }
        }
    }
}

// MARK: - Geometry changes (iOS 18)

extension View {
    func fpOnGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (GeometryProxy) -> T,
                                          action: @escaping (T) -> Void) -> some View {
        modifier(FPGeometryChangeModifier(transform: transform, action: action))
    }

    func fpOnGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (GeometryProxy) -> T,
                                          action: @escaping (T, T) -> Void) -> some View {
        modifier(FPGeometryChangePairModifier(transform: transform, action: action))
    }
}

private struct FPGeometryChangeModifier<T: Equatable>: ViewModifier {
    let transform: (GeometryProxy) -> T
    let action: (T) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onGeometryChange(for: T.self, of: transform, action: action)
        } else {
            content.background(FPGeometryReporter(transform: transform) { _, new in action(new) })
        }
    }
}

private struct FPGeometryChangePairModifier<T: Equatable>: ViewModifier {
    let transform: (GeometryProxy) -> T
    let action: (T, T) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onGeometryChange(for: T.self, of: transform, action: action)
        } else {
            content.background(FPGeometryReporter(transform: transform, report: action))
        }
    }
}

/// Reports a geometry-derived value from a background `GeometryReader`, as `onGeometryChange` does.
private struct FPGeometryReporter<T: Equatable>: View {
    let transform: (GeometryProxy) -> T
    let report: (T, T) -> Void
    @State private var last: T?

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { update(proxy) }
                .onChange(of: transform(proxy)) { _ in update(proxy) }
        }
        .allowsHitTesting(false)
    }

    private func update(_ proxy: GeometryProxy) {
        let value = transform(proxy)
        guard value != last else { return }
        let old = last
        last = value
        guard let old else { return }
        report(old, value)
    }
}

// MARK: - iOS 17 scroll modifiers

enum FPAnchorRole {
    case initialOffset
    case sizeChanges
    case alignment
}

private struct DefaultScrollAnchorCompat: ViewModifier {
    let anchor: UnitPoint
    let role: FPAnchorRole?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let role {
            if #available(iOS 18.0, *) {
                switch role {
                case .initialOffset: content.defaultScrollAnchor(anchor, for: .initialOffset)
                case .sizeChanges: content.defaultScrollAnchor(anchor, for: .sizeChanges)
                case .alignment: content.defaultScrollAnchor(anchor, for: .alignment)
                }
            } else {
                content
            }
        } else {
            if #available(iOS 17.0, *) {
                content.defaultScrollAnchor(anchor)
            } else {
                content
            }
        }
    }
}

private struct ContainerRelativeVerticalCompat: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerRelativeFrame(.vertical)
        } else {
            content.frame(minHeight: UIScreen.main.bounds.height)
        }
    }
}

private struct PresentationCornerRadiusCompat: ViewModifier {
    let radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCornerRadius(radius)
        } else {
            content
        }
    }
}

extension View {
    func fpDefaultScrollAnchor(_ anchor: UnitPoint) -> some View {
        modifier(DefaultScrollAnchorCompat(anchor: anchor, role: nil))
    }

    func fpDefaultScrollAnchor(_ anchor: UnitPoint, for role: FPAnchorRole) -> some View {
        modifier(DefaultScrollAnchorCompat(anchor: anchor, role: role))
    }

    /// `containerRelativeFrame(.vertical)` is iOS 17; on 16 the page's own height stands in.
    func fpContainerRelativeVertical() -> some View {
        modifier(ContainerRelativeVerticalCompat())
    }

    /// `presentationCornerRadius` is iOS 16.4; before it the sheet keeps the system's corners.
    func fpPresentationCornerRadius(_ radius: CGFloat) -> some View {
        modifier(PresentationCornerRadiusCompat(radius: radius))
    }
}

// MARK: - GeometryProxy scroll bounds (iOS 17)

extension GeometryProxy {
    /// The enclosing scroll view's visible rect, as `bounds(of: .scrollView)` (iOS 17) reports it.
    /// On iOS 16 it is nil, and callers fall back to the window's height.
    var fpScrollViewBounds: CGRect? {
        if #available(iOS 17.0, *) {
            return bounds(of: .scrollView)
        }
        return nil
    }
}

private struct ScrollIndicatorsFlashCompat: ViewModifier {
    let onAppear: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.scrollIndicatorsFlash(onAppear: onAppear)
        } else {
            content
        }
    }
}

extension View {
    func fpScrollIndicatorsFlash(onAppear: Bool) -> some View {
        modifier(ScrollIndicatorsFlashCompat(onAppear: onAppear))
    }
}

private struct PresentationCompactPopoverCompat: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content
        }
    }
}

extension View {
    /// `presentationCompactAdaptation(.popover)` is iOS 16.4; before it the sheet stays a sheet.
    func fpPresentationCompactPopover() -> some View {
        modifier(PresentationCompactPopoverCompat())
    }
}

// MARK: - iOS 17 titles and margins

enum FPToolbarTitleDisplayMode {
    case automatic
    case inline
    case large
}

private struct ToolbarTitleDisplayModeCompat: ViewModifier {
    let mode: FPToolbarTitleDisplayMode

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            switch mode {
            case .automatic: content.toolbarTitleDisplayMode(.automatic)
            case .inline: content.toolbarTitleDisplayMode(.inline)
            case .large: content.toolbarTitleDisplayMode(.large)
            }
        } else {
            switch mode {
            case .automatic: content.navigationBarTitleDisplayMode(.automatic)
            case .inline: content.navigationBarTitleDisplayMode(.inline)
            case .large: content.navigationBarTitleDisplayMode(.large)
            }
        }
    }
}

private struct ContentMarginsCompat: ViewModifier {
    let length: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.contentMargins(.horizontal, length, for: .scrollContent)
        } else {
            content.padding(.horizontal, length)
        }
    }
}

extension View {
    func fpToolbarTitleDisplayMode(_ mode: FPToolbarTitleDisplayMode) -> some View {
        modifier(ToolbarTitleDisplayModeCompat(mode: mode))
    }

    func fpContentMargins(horizontal length: CGFloat) -> some View {
        modifier(ContentMarginsCompat(length: length))
    }
}

// MARK: - coordinateSpace (iOS 17)

private struct CoordinateSpaceCompat: ViewModifier {
    let name: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.coordinateSpace(.named(name))
        } else {
            content.coordinateSpace(name: name)
        }
    }
}

extension View {
    func fpCoordinateSpace(_ name: String) -> some View {
        modifier(CoordinateSpaceCompat(name: name))
    }
}

// MARK: - iOS 16.4 presentation modifiers

private struct PresentationBackgroundCompat<S: ShapeStyle>: ViewModifier {
    let style: S

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationBackground(style)
        } else {
            content.background(style)
        }
    }
}

enum FPPresentationBackgroundInteraction {
    case disabled
    case enabled
    case enabledUpThroughHeight(CGFloat)
}

private struct PresentationBackgroundInteractionCompat: ViewModifier {
    let interaction: FPPresentationBackgroundInteraction

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            switch interaction {
            case .disabled: content.presentationBackgroundInteraction(.disabled)
            case .enabled: content.presentationBackgroundInteraction(.enabled)
            case let .enabledUpThroughHeight(height):
                content.presentationBackgroundInteraction(.enabled(upThrough: .height(height)))
            }
        } else {
            content
        }
    }
}

extension View {
    func fpPresentationBackground<S: ShapeStyle>(_ style: S) -> some View {
        modifier(PresentationBackgroundCompat(style: style))
    }

    func fpPresentationBackgroundInteraction(_ interaction: FPPresentationBackgroundInteraction) -> some View {
        modifier(PresentationBackgroundInteractionCompat(interaction: interaction))
    }
}

// MARK: - navigationDestination(item:) (iOS 17)

extension View {
    func fpNavigationDestination<Item: Hashable, Destination: View>(item: Binding<Item?>,
                                                                    @ViewBuilder destination: @escaping (Item) -> Destination) -> some View {
        modifier(NavigationDestinationItemCompat(item: item, destination: destination))
    }
}

private struct NavigationDestinationItemCompat<Item: Hashable, Destination: View>: ViewModifier {
    let item: Binding<Item?>
    let destination: (Item) -> Destination

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.navigationDestination(item: item, destination: destination)
        } else {
            let shown = Binding<Bool>(get: { item.wrappedValue != nil },
                                      set: { if !$0 { item.wrappedValue = nil } })
            content.navigationDestination(isPresented: shown) {
                if let value = item.wrappedValue { destination(value) }
            }
        }
    }
}

// MARK: - iOS 17 search and scroll clip

private struct ScrollClipDisabledCompat: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.scrollClipDisabled()
        } else {
            content
        }
    }
}

extension View {
    func fpScrollClipDisabled() -> some View {
        modifier(ScrollClipDisabledCompat())
    }

    @ViewBuilder
    func fpSearchable(text: Binding<String>, isPresented: Binding<Bool>, prompt: LocalizedStringKey) -> some View {
        if #available(iOS 17.0, *) {
            searchable(text: text, isPresented: isPresented, prompt: prompt)
        } else {
            searchable(text: text, prompt: prompt)
        }
    }

    @ViewBuilder
    func fpSearchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement,
                      prompt: LocalizedStringKey) -> some View {
        if #available(iOS 17.0, *) {
            searchable(text: text, isPresented: isPresented, placement: placement, prompt: prompt)
        } else {
            searchable(text: text, placement: placement, prompt: prompt)
        }
    }

    @ViewBuilder
    func fpSearchable(text: Binding<String>, isPresented: Binding<Bool>, prompt: Text) -> some View {
        if #available(iOS 17.0, *) {
            searchable(text: text, isPresented: isPresented, prompt: prompt)
        } else {
            searchable(text: text, prompt: prompt)
        }
    }

    @ViewBuilder
    func fpSearchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement,
                      prompt: Text) -> some View {
        if #available(iOS 17.0, *) {
            searchable(text: text, isPresented: isPresented, placement: placement, prompt: prompt)
        } else {
            searchable(text: text, placement: placement, prompt: prompt)
        }
    }
}

// MARK: - Symbol effects (iOS 17)

private struct SymbolCompatModifier: ViewModifier {
    enum Kind {
        case replace
        case bounce(Void)
        case variableColor(isActive: Bool, dimInactiveLayers: Bool)
    }

    let kind: Kind

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            switch kind {
            case .replace: content.contentTransition(.symbolEffect(.replace))
            case .bounce: content
            case let .variableColor(isActive, dimInactiveLayers):
                if dimInactiveLayers {
                    content.symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: isActive)
                } else {
                    content.symbolEffect(.variableColor.iterative, isActive: isActive)
                }
            }
        } else {
            content
        }
    }
}

private struct SymbolBounceCompatModifier<V: Equatable>: ViewModifier {
    let value: V

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.symbolEffect(.bounce, value: value)
        } else {
            content
        }
    }
}

extension View {
    func fpSymbolReplace() -> some View {
        modifier(SymbolCompatModifier(kind: .replace))
    }

    func fpSymbolBounce<V: Equatable>(value: V) -> some View {
        modifier(SymbolBounceCompatModifier(value: value))
    }

    func fpSymbolVariableColor(isActive: Bool, dimInactiveLayers: Bool = false) -> some View {
        modifier(SymbolCompatModifier(kind: .variableColor(isActive: isActive, dimInactiveLayers: dimInactiveLayers)))
    }
}
