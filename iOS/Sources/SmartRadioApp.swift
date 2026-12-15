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
    @State private var showPlayer = Self.launchOption("screenshotPlayer") == "1"
    @State private var tab = Tab(rawValue: Self.launchOption("screenshotTab") ?? "") ?? .stations

    enum Tab: String { case stations, add, history, noMusic }

    /// Nur im Debug-Build: Startansicht per Startargument (`-screenshotTab history`), für die README-Screenshots.
    private static func launchOption(_ key: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: key)
        #else
        nil
        #endif
    }

    var body: some View {
        if #available(iOS 26.1, *) {
            // Wie Apple Music: Mini-Player als Zubehör der Tab-Leiste. Das System rückt Listen
            // korrekt ein, so dass nichts (z. B. die Ordner) unter dem Player verschwindet.
            tabs(inset: false)
                .tabViewBottomAccessory(isEnabled: radio.hasStation) {
                    MiniPlayerBar(inAccessory: true) { showPlayer = true }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .sheet(isPresented: $showPlayer) { player }
        } else {
            tabs(inset: radio.hasStation)
                .sheet(isPresented: $showPlayer) { player }
        }
    }

    private var player: some View {
        PlayerView().presentationDragIndicator(.visible).modifier(LargeSheet())
    }

    private func tabs(inset: Bool) -> some View {
        TabView(selection: $tab) {
            StationsView { tab = .add }
                .miniPlayer(show: $showPlayer, enabled: inset)
                .tabItem { Label("Sender", systemImage: "radio") }
                .tag(Tab.stations)
            SearchStationsView()
                .miniPlayer(show: $showPlayer, enabled: inset)
                .tabItem { Label("Hinzufügen", systemImage: "magnifyingglass") }
                .tag(Tab.add)
            HistoryView()
                .miniPlayer(show: $showPlayer, enabled: inset)
                .tabItem { Label("Verlauf", systemImage: "clock") }
                .tag(Tab.history)
            NoMusicView()
                .miniPlayer(show: $showPlayer, enabled: inset)
                .tabItem { Label("Keine Musik", systemImage: "megaphone") }
                .tag(Tab.noMusic)
        }
    }
}

/// Auf dem iPad so groß wie eine Seite statt der kleinen Standardgröße.
private struct LargeSheet: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.presentationSizing(.page) } else { content }
    }
}

extension View {
    /// Vor iOS 26.1: Mini-Player über der Tab-Leiste als Einschub unten.
    @ViewBuilder
    func miniPlayer(show: Binding<Bool>, enabled: Bool) -> some View {
        if enabled {
            safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar { show.wrappedValue = true }
            }
        } else {
            self
        }
    }
}
