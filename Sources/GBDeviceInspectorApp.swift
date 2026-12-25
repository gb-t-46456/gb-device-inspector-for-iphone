import SwiftUI
import GBInspectorKit

@main
struct GBDeviceInspectorApp: App {
    @StateObject private var store = InspectorStore()
    @ObservedObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            InspectorRootView()
                .environmentObject(store)
                .environmentObject(settings)
                .environment(\.locale, settings.language.locale)
                .id(settings.language)
        }
    }
}
