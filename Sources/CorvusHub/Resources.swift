import Foundation

enum HubResources {
    static let bundle: Bundle = {
        if let location = Bundle.main.resourceURL?.appendingPathComponent("CorvusHub_CorvusHub.bundle"),
           let bundle = Bundle(url: location) { return bundle }
        return Bundle.module
    }()
}
