import SwiftUI

// Von der Mac- und der iPhone-App gemeinsam genutzt.

enum SongLinkTarget: String, CaseIterable, Identifiable {
    case appleMusic, shazam
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .appleMusic: "Apple Music"
        case .shazam: "Shazam"
        }
    }
}

enum SettingsKey {
    static let appearance = "appearance"
    static let language = "language"
    static let hideDockIcon = "hideDockIcon"
    static let playOnLaunch = "playOnLaunch"
    static let songLinkTarget = "songLinkTarget"
    static let audioOutput = "audioOutput"
    static let miniPlayerOnTop = "miniPlayerOnTop"
    static let detectSpeech = "detectSpeech"
}
