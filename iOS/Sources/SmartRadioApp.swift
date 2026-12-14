import SmartRadioCore
import SwiftUI

@main
struct SmartRadioApp: App {
    @StateObject private var radio = RadioController()
    @State private var audio: AudioSupport?

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(radio)
                .onAppear { if audio == nil { audio = AudioSupport(radio: radio) } }
        }
    }
}

/// Vier Bereiche wie in der Mac-App, darunter die Mini-Player-Leiste wie in Apple Music.
struct RootView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showPlayer = false

    var body: some View {
        TabView {
            StationsView()
                .miniPlayer(show: $showPlayer)
                .tabItem { Label("Sender", systemImage: "radio") }
            SearchStationsView()
                .miniPlayer(show: $showPlayer)
                .tabItem { Label("Hinzufügen", systemImage: "magnifyingglass") }
            HistoryView()
                .miniPlayer(show: $showPlayer)
                .tabItem { Label("Verlauf", systemImage: "clock") }
            NoMusicView()
                .miniPlayer(show: $showPlayer)
                .tabItem { Label("Keine Musik", systemImage: "megaphone") }
        }
        .sheet(isPresented: $showPlayer) {
            PlayerView()
                .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func miniPlayer(show: Binding<Bool>) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar { show.wrappedValue = true }
        }
    }
}
