import SwiftUI

@main
struct AlexToolBoxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            RootView(model: model)
        } label: {
            MenuBarIcon.image
                .accessibilityLabel("AlexToolBox")
        }
        .menuBarExtraStyle(.window)
    }
}
