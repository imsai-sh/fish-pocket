import Combine

/// iOS 16 stand-in for Observation's `withObservationTracking` (iOS 17+), which the app used
/// before its models became `ObservableObject`s. `watch` registers a one-shot subscription to
/// the given models' change publishers: the first change any of them publishes runs `onChange`
/// once, as the original does, and the caller re-arms by calling `watch` again from `onChange`.
@MainActor
final class ObservationToken {
    private var subscriptions: Set<AnyCancellable> = []

    func cancel() {
        subscriptions.removeAll()
    }

    func watch(_ publishers: [ObservableObjectPublisher], onChange: @escaping @MainActor () -> Void) {
        cancel()
        var fired = false
        for publisher in publishers {
            publisher
                .sink { [weak self] _ in
                    guard !fired else { return }
                    fired = true
                    self?.cancel()
                    onChange()
                }
                .store(in: &subscriptions)
        }
    }
}
