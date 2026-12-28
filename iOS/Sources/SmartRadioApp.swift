import SmartRadioCore
import SwiftUI

@main
struct SmartRadioApp: App {
    /// Nicht beobachten: Sonst baut iOS mit jedem Takt des Players offene Menüs neu auf, und Tippen in dem Moment
    /// lässt die App abstürzen. Die Ansichten und das Menü „Wiedergabe“ beobachten ihn selbst.
    private let radio: RadioController

    init() { radio = AppModel.shared.radio }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(radio)
        }
        .commands { CommandMenu("Wiedergabe") { PlaybackMenu(radio: radio) } }
    }
}

/// iPad: die Oberfläche der Mac-App. iPhone und sehr schmale iPad-Fenster: Reiter und Mini-Player.
struct RootView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showPlayer = LaunchOption.value("screenshotPlayer") == "1"
    @State private var isLandscape = false

    var body: some View {
        content
            .modifier(StationSwitchQuestion())
            .overlay(alignment: .top) { if radio.lostBuffer { LostBufferNote() } }
            .animation(.default, value: radio.lostBuffer)
    }

    @ViewBuilder
    private var content: some View {
        if UIDevice.current.userInterfaceIdiom == .pad && sizeClass == .regular {
            ContentView()
                .showsTips()
                .statusBarHidden()
                .sheet(isPresented: $showPlayer) { PlayerSheet() }
                .onOpenURL { _ in showPlayer = radio.hasStation }
                .environment(\.isLandscape, isLandscape)
                .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
        } else {
            PhoneRootView()
        }
    }
}

/// Kurz nach dem Öffnen, wenn der Puffer von vorhin weg ist. Kein Dialog: Zu entscheiden gibt es nichts.
private struct LostBufferNote: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Text("Die App wurde beendet. Der Puffer beginnt neu.")
            .font(.footnote.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .padding(.horizontal, 20)
            .allowsHitTesting(false)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task {
                try? await Task.sleep(for: .seconds(6))
                radio.lostBuffer = false
            }
    }
}

/// Vier Bereiche wie in der Mac-App, darunter die Mini-Player-Leiste wie in Apple Music.
struct PhoneRootView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View { PhoneTabs(hasStation: radio.hasStation) }
}

/// Beobachtet den Player nicht: Der meldet sich viermal je Sekunde, und jedes Mal baute die Tab-Leiste ihr Zubehör
/// neu. Ein Tippen auf den Mini-Player ging dabei oft verloren.
private struct PhoneTabs: View {
    let hasStation: Bool
    @State private var showPlayer = LaunchOption.value("screenshotPlayer") == "1"
    @State private var tab = Tab(rawValue: LaunchOption.value("screenshotTab") ?? "") ?? .stations

    enum Tab: String { case stations, add, history, noMusic }

    var body: some View {
        // Getippt auf ein Widget.
        content.onOpenURL { _ in showPlayer = hasStation }
    }

    @ViewBuilder
    private var content: some View {
        if #available(iOS 26.1, *) {
            // Wie Apple Music: Mini-Player als Zubehör der Tab-Leiste. Das System rückt Listen
            // korrekt ein, so dass nichts (z. B. die Ordner) unter dem Player verschwindet.
            tabs(inset: false)
                .tabViewBottomAccessory(isEnabled: hasStation) {
                    MiniPlayerBar(inAccessory: true) { showPlayer = true }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .sheet(isPresented: $showPlayer) { PlayerSheet() }
        } else {
            tabs(inset: hasStation)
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
                .tabItem { Label("Sprache", systemImage: "megaphone") }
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
