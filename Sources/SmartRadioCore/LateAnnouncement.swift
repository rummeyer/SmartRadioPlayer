import Foundation

/// Meldungen des Senders, die zu spät kommen. `recognized`: was Shazam an den Stellen der Titel gehört hat.
extension [TitleInfo] {
    /// Beim Einschalten nannte der Sender noch den vorigen Titel, Shazam hörte aber schon den Song, den er jetzt meldet.
    public static func isStale(_ heard: TitleInfo, before event: TitleInfo, recognized: [Double: RecognizedTrack]) -> Bool {
        guard !heard.recognized, let track = recognized[heard.time], event.announced - heard.time <= TitleDelay.maximum else { return false }
        return track.matches(event.title) && !track.matches(heard.title)
    }

    /// Der Sender meldet den Song erst jetzt, den Shazam schon eingetragen hat: kein weiterer Song.
    public func isLateAnnouncement(_ event: TitleInfo, recognized: [Double: RecognizedTrack]) -> Bool {
        guard !event.isAd, !event.recognized, !event.postponed, event.announced == event.time,
              let heard = last(where: { $0.time < event.time }), !heard.isAd else { return false }
        guard heard.recognized else { return Self.isStale(heard, before: event, recognized: recognized) }
        guard event.announced - heard.time <= TitleDelay.maximum, let track = recognized[heard.time] else { return false }
        return track.matches(event.title)
    }
}
