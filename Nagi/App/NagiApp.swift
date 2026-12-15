import SwiftUI
import BackgroundTasks

@main
@MainActor
struct NagiApp: App {
    @StateObject private var protection = Protection.shared

    var body: some Scene {
        WindowGroup { Dashboard().environmentObject(protection) }
        #if !NAGI_LOCAL
        .backgroundTask(.appRefresh(Protection.refreshID)) {
            await Protection.shared.refresh(background: true)
        }
        #endif
    }
}
