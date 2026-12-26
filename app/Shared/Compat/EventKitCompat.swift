import EventKit

/// Calendar access, the same on iOS 16 (`EKAuthorizationStatus.authorized`) and iOS 17+
/// (`fullAccess` / `writeOnly`).
enum CalendarAccessState {
    case full, writeOnly, denied, undetermined
}

enum CalendarPermission {
    static var state: CalendarAccessState {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(iOS 17.0, *) {
            if status == .fullAccess { return .full }
            if status == .writeOnly { return .writeOnly }
        } else if status == .authorized {
            // iOS 16 has no write-only level: `authorized` is full access.
            return .full
        }
        switch status {
        case .denied, .restricted: return .denied
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    /// Asks for calendar access. `writeOnly` asks only to add events (iOS 17+); iOS 16 has only
    /// the one full-access prompt.
    static func request(writeOnly: Bool) async -> Bool {
        if #available(iOS 17.0, *) {
            let store = EKEventStore()
            if writeOnly {
                return (try? await store.requestWriteOnlyAccessToEvents()) ?? false
            }
            return (try? await store.requestFullAccessToEvents()) ?? false
        }
        return await withCheckedContinuation { continuation in
            EKEventStore().requestAccess(to: .event) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }
}
