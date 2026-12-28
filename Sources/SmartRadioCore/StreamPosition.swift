import Foundation

/// Wohin ein gerade gehörter Song im Verlauf gehört (neueste zuerst): unter alle, die im Stream nach ihm kamen.
/// `nil` steht für Einträge anderer Sender oder früherer Sitzungen; ihre Streamzeiten sind nicht vergleichbar.
public func streamPosition(of time: Double, newestFirst times: [Double?]) -> Int {
    (times.lastIndex { $0.map { $0 > time } ?? false } ?? -1) + 1
}

/// Wohin ein Song im Verlauf kommt.
public enum HistoryPlace: Equatable {
    /// Den Eintrag gibt es schon: derselbe Song direkt daneben, etwa in zwei Teilen gesendet oder nach einem Neustart.
    case existing(Int)
    case new(Int, date: Date)
}

/// `time` ist die Streamzeit eines Eintrags dieser Sitzung (sonst `nil`), `date` seine Uhrzeit. In derselben Sitzung zählt
/// der Abstand im Stream: Wer später zurückspringt, bekäme den ersten Teil eines Songs nach der Uhr noch einmal.
/// Rückt ein Song unter andere, bekommt er höchstens deren Uhrzeit: So laufen die Zeiten in der Liste nie rückwärts.
public func historyPlace(of time: Double, now: Date, newestFirst entries: [(time: Double?, date: Date)],
                         isSameSong: (Int) -> Bool) -> HistoryPlace {
    let position = streamPosition(of: time, newestFirst: entries.map(\.time))
    for i in [position, position - 1] where entries.indices.contains(i) && isSameSong(i) {
        let distance = entries[i].time.map { abs($0 - time) } ?? now.timeIntervalSince(entries[i].date)
        if distance < 15 * 60 { return .existing(i) }
    }
    return .new(position, date: position > 0 ? min(now, entries[position - 1].date) : now)
}
