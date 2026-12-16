import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.start() }
    }
}

struct MenuIcon: View {
    @ObservedObject var m: AppModel
    var body: some View { Image(systemName: m.menuIcon) }
}

@main
struct DuskApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(m: AppModel.shared)
        } label: {
            MenuIcon(m: AppModel.shared)
        }
        .menuBarExtraStyle(.window)
    }
}
