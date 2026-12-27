import SwiftUI

/// iOS 16 stand-ins for SwiftUI's `Path.union(_:)` / `subtracting(_:)` (iOS 17), which go
/// through CoreGraphics' own boolean operations there.
extension Path {
    func fpUnion(_ other: Path) -> Path {
        if #available(iOS 17.0, *) { return union(other) }
        return Path(cgPath.union(other.cgPath, using: .winding))
    }

    func fpSubtracting(_ other: Path) -> Path {
        if #available(iOS 17.0, *) { return subtracting(other) }
        return Path(cgPath.subtracting(other.cgPath, using: .winding))
    }
}
