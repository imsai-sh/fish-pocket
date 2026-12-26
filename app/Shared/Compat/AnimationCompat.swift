import SwiftUI

/// iOS 16 stand-ins for SwiftUI's iOS 17 animations (`.snappy`, `.smooth`, `Spring(duration:bounce:)`).
extension Animation {
    static func fpSnappy(duration: Double = 0.5, extraBounce: Double = 0) -> Animation {
        if #available(iOS 17.0, *) {
            return .snappy(duration: duration, extraBounce: extraBounce)
        }
        return .spring(response: max(duration, 0.05) * 1.15, dampingFraction: max(0.1, 0.85 - extraBounce))
    }

    static var fpSnappy: Animation { fpSnappy() }

    static func fpSmooth(duration: Double = 0.5) -> Animation {
        if #available(iOS 17.0, *) {
            return .smooth(duration: duration)
        }
        return .easeInOut(duration: duration)
    }

    static var fpSmooth: Animation { fpSmooth() }
}

/// `withAnimation(_:_:completion:)` is iOS 17; on 16 the completion runs once the animation's
/// duration has passed.
@MainActor
func fpWithAnimationCompletion(_ animation: Animation?, duration: Double,
                               _ body: @escaping @MainActor () -> Void,
                               completion: @escaping @MainActor () -> Void) {
    if #available(iOS 17.0, *) {
        withAnimation(animation) {
            body()
        } completion: {
            completion()
        }
    } else {
        withAnimation(animation) {
            body()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            Task { @MainActor in completion() }
        }
    }
}

/// A SwiftUI `Spring` (iOS 17) written so it can be built on iOS 16 from its duration and bounce.
struct FPSpring {
    let duration: Double
    let bounce: Double

    private var omega: Double { 2 * .pi / max(duration, 0.01) }

    /// SwiftUI's spring: critically damped at bounce 0, overshooting as bounce rises.
    private var dampingFraction: Double { max(0.05, 1 - max(0, bounce) / 2) }

    var animation: Animation {
        if #available(iOS 17.0, *) {
            return .spring(SwiftUI.Spring(duration: duration, bounce: bounce))
        }
        return .spring(response: duration, dampingFraction: dampingFraction)
    }

    func animation(initialVelocity: Double) -> Animation {
        if #available(iOS 17.0, *) {
            return .interpolatingSpring(SwiftUI.Spring(duration: duration, bounce: bounce), initialVelocity: initialVelocity)
        }
        return .interpolatingSpring(mass: 1, stiffness: omega * omega,
                                    damping: 2 * omega * dampingFraction, initialVelocity: initialVelocity)
    }
}
