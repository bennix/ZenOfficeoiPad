import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["ZENOFFICE_DEVELOPMENT_AI_SETTINGS"], let data = raw.data(using: .utf8), let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            do { try SecureSettings.write(settings) } catch { NSLog("ZenOffice: unable to store development AI settings: %@", error.localizedDescription) }
        }
        if let key = ProcessInfo.processInfo.environment["ZENOFFICE_PREFILL_ZENMUX_KEY"], !key.isEmpty {
            var settings = SecureSettings.read()
            var providers = settings["providers"] as? [String: [String: Any]] ?? [:]
            var config = providers["zenmux"] ?? [:]
            if URL(string: config["baseUrl"] as? String ?? AIModelDefaults.baseURL)?.host == "zenmux.ai" {
                config["apiKey"] = key
                providers["zenmux"] = config
                settings["providers"] = providers
                do { try SecureSettings.write(settings) }
                catch { NSLog("ZenOffice: failed to prefill the ZenMux credential") }
            }
        }
        #endif
        return true
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { .landscape }
    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        (window?.rootViewController as? WorkspaceController)?.importDocument(url)
        return true
    }
}
