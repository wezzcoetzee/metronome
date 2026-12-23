import MetronomeCore
import SwiftUI

@main
struct MetronomeApp: App {
    @State private var store = MetronomeStore()

    init() {
        DispatchQueue.main.async { MainActor.assumeIsolated { Snapshot.renderIfRequested() } }
    }

    var body: some Scene {
        Window("Metronome", id: "main") {
            MetronomeView().environment(store)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView().environment(store)
        }
    }
}
