import DesignSystem
import SharedStorage
import SwiftUI

@main
struct WristApp: App {
    @State private var model = PhoneModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .tint(Color(Tokens.primaryText))
                .preferredColorScheme(model.preferences.theme.colorScheme)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
    }
}

extension Preferences.Theme {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
