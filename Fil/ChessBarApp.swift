import SwiftUI

@main
struct FilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(account: appDelegate.model.account)
        }
    }
}
