/// „Vor“ und „Zurück“ gehen von Song zu Song, nie an eine beliebige Stelle im Puffer: Dort könnte Werbung laufen.
extension EngineSnapshot {
    /// Ab so vielen Sekunden im Song springt „Zurück“ an dessen Anfang, davor zum vorherigen.
    public static let restartThreshold = 10.0

    /// Wo die Musik eines Songs beginnt: Liegt sein Titel schon über Moderation oder Werbung, erst dahinter.
    /// `nil`, wenn von ihm keine Musik (mehr) im Puffer ist.
    public func musicStart(of song: TitleInfo) -> Double? {
        guard !song.isAd else { return nil }
        let end = titleEvents.first { $0.time > song.time }?.time ?? liveTime
        var start = max(song.time, oldestTime)
        for skip in skips where skip.lowerBound <= start + 1 && skip.upperBound > start { start = skip.upperBound }
        return start < end - 1 ? start : nil
    }

    /// Anfang des nächsten Songs, sofern er schon im Puffer liegt. `skipping`: Titel, die nicht zählen.
    public func nextSong(skipping isSkipped: (TitleInfo) -> Bool) -> Double? {
        guard let now = playTime else { return nil }
        return titleEvents.filter { $0.time > now + 0.5 && !isSkipped($0) }.compactMap(musicStart).first
    }

    /// Ziel für „Zurück“: nach 10 s der Anfang des Songs, davor der vorherige. Gibt es keinen, bleibt es beim Anfang.
    public func previousSong(skipping isSkipped: (TitleInfo) -> Bool) -> Double? {
        guard let now = playTime else { return nil }
        let starts = titleEvents.filter { $0.time <= now && !isSkipped($0) }.compactMap(musicStart)
        guard let current = starts.last else { return nil }
        if now - current > Self.restartThreshold { return current }
        return starts.dropLast().last ?? (now - current > 1 ? current : nil)
    }
}
