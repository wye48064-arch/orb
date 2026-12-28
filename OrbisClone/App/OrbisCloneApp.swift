import SwiftUI
import AVFoundation

@main
struct OrbisCloneApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var player = AudioPlayer()

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .preferredColorScheme(store.state.theme == "light" ? .light : .dark)
        }
    }
}