import WebKit

/// Named website data stores are iOS 17 (`WKWebsiteDataStore(forIdentifier:)`); on iOS 16 the
/// default store stands in, and removing one app's store has nothing to remove.
enum FPWebsiteDataStores {
    static func named(_ id: UUID) -> WKWebsiteDataStore {
        if #available(iOS 17.0, *) {
            return WKWebsiteDataStore(forIdentifier: id)
        }
        return .default()
    }

    static func remove(_ id: UUID) async {
        if #available(iOS 17.0, *) {
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }
}
