import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Zeigt, was der Player von iOS nicht kann: den nächsten Song, den Abstand zu Live und den Sleep-Timer.
struct RadioLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RadioActivity.self) { context in
            LockScreenActivity(state: context.state).padding(14)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Cover(name: state.cover, size: 52).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.center) {
                    SongText(state: state).frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        PlayButton(state: state, size: 38)
                        NextButton(state: state, size: 38)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        SongBar(state: state)
                        Details(state: state)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Cover(name: state.cover, size: 24)
            } compactTrailing: {
                Image(systemName: state.symbol).foregroundStyle(.red)
            } minimal: {
                // Daneben zeigt iOS schon den eigenen Player mit dem Cover.
                if state.sleepEnd != nil {
                    Image(systemName: "moon.fill").foregroundStyle(.indigo)
                } else {
                    Cover(name: state.logo, size: 22)
                }
            }
        }
    }
}

private extension RadioState {
    var symbol: String { !isPlaying ? "pause.fill" : isWaiting ? "hourglass" : "waveform" }
}

private struct LockScreenActivity: View {
    let state: RadioState

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Cover(name: state.cover, size: 52)
                SongText(state: state)
                Spacer(minLength: 0)
                PlayButton(state: state, size: 40)
                NextButton(state: state, size: 40)
            }
            SongBar(state: state)
            Details(state: state)
        }
    }
}

/// Läuft ohne Zutun der App weiter.
private struct SongBar: View {
    let state: RadioState

    var body: some View {
        if let start = state.songStart, let end = state.songEnd, end > start {
            ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .tint(.primary)
        } else if let position = state.position {
            ProgressView(value: min(1, max(0, position))).tint(.primary)
        }
    }
}

private struct Details: View {
    let state: RadioState

    var body: some View {
        HStack(spacing: 10) {
            if let next = state.next {
                Text("Danach: \(next)").lineLimit(1)
            }
            Spacer(minLength: 0)
            if let end = state.sleepEnd, end > .now {
                Label { Text(timerInterval: .now...end, countsDown: true).monospacedDigit().frame(maxWidth: 48) } icon: { Image(systemName: "moon.fill") }
            }
            if let behind = state.behind {
                Text(verbatim: behind == 0 ? "LIVE" : "−\(behind / 60):" + String(format: "%02d", behind % 60))
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(TightLabel())
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
