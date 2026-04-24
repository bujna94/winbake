import SwiftUI

@main
struct WinbakeApp: App {

    @StateObject private var flow = FlowViewModel()

    var body: some Scene {
        WindowGroup("Winbake") {
            ContentView()
                .environmentObject(flow)
                .frame(
                    minWidth: 560, idealWidth: 580, maxWidth: 720,
                    minHeight: 620, idealHeight: 660, maxHeight: 900
                )
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
