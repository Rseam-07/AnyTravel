import Foundation

struct AssistantSettingsStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isConfigured: Bool { !managedServiceURLText().isEmpty }

    func managedServiceURLText() -> String {
        #if DEBUG
        if let url = defaults.string(forKey: PricingBackendClient.serviceURLDefaultsKey), !url.isEmpty { return url }
        #endif
        return EmbeddedServiceConfiguration.serviceURL
    }
}
