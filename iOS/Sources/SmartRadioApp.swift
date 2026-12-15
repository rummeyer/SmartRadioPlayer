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
        .commands { CommandMenu("Wiedergabe") { PlaybackMenu(radio: radio) } }
    }
}

/// iPad: die Oberfläche der Mac-App. iPhone und sehr schmale iPad-Fenster: Reiter und Mini-Player.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showPlayer = LaunchOption.value("screenshotPlayer") == "1"

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad && sizeClass == .regular {
            ContentView(tab: startTab)
                .sheet(isPresented: $showPlayer) { PlayerSheet() }
        } else {
            PhoneRootView()
        }
    }

    private var startTab: MainTab {
        switch LaunchOption.value("screenshotTab") {
        case "add": .add
        case "history": .history
        case "noMusic": .ads
        default: .home
        }
    }
}

enum LaunchOption {
    /// Nur im Debug-Build: Startansicht per Startargument (`-screenshotTab history`), für die README-Screenshots.
    static func value(_ key: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: key)
        #else
        nil
        #endif
    }
}

/// Vier Bereiche wie in der Mac-App, darunter die Mini-Player-Leiste wie in Apple Music.
struct PhoneRootView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showPlayer = LaunchOption.value("screenshotPlayer") == "1"
    @State private var tab = Tab(rawValue: LaunchOption.value("screenshotTab") ?? "") ?? .stations

    enum Tab: String { case stations, add, history, noMusic }

    var body: some View {
        if #available(iOS 26.1, *) {
            // Wie Apple Music: Mini-Player als Zubehör der Tab-Leiste. Das System rückt Listen
            // korrekt ein, so dass nichts (z. B. die Ordner) unter dem Player verschwindet.
            tabs(inset: false)
                .tabViewBottomAccessory(isEnabled: radio.hasStation) {
                    MiniPlayerBar(inAccessory: true) { showPlayer = true }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .sheet(isPresented: $showPlayer) { PlayerSheet() }
        } else {
            tabs(inset: radio.hasStation)
                .sheet(isPresented: $showPlayer) { PlayerSheet() }
        }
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
            PhoneHistoryView()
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
