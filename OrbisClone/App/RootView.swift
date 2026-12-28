import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var locked = false

    private var pal: OrbisPalette {
        OrbisTheme.palette(theme: store.state.theme, accentHex: store.state.accentHex, monet: store.state.monet)
    }

    private var hasPin: Bool { !store.state.pin.isEmpty }

    private var isCovered: Bool {
        if hasPin && locked { return true }
        if store.state.privacyBlur && scenePhase != .active { return true }
        return false
    }

    var body: some View {
        ZStack {
            HomeView()
                .environment(\.orbis, pal)
                .tint(pal.accent)

            if isCovered {
                PrivacyVeil(locked: hasPin && locked, onUnlock: { locked = false })
                    .environmentObject(store)
                    .environment(\.orbis, pal)
                    .transition(.opacity)
                    .zIndex(5)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isCovered)
        .onAppear {
            if hasPin { locked = true }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                if hasPin { locked = true }
            }
        }
        .onChange(of: store.state.pin) { newValue in
            if newValue.isEmpty { locked = false }
        }
    }
}