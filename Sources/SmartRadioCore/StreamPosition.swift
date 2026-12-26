/// Wohin ein gerade gehörter Song im Verlauf gehört (neueste zuerst): unter alle, die im Stream nach ihm kamen.
/// `nil` steht für Einträge anderer Sender oder früherer Sitzungen; ihre Streamzeiten sind nicht vergleichbar.
public func streamPosition(of time: Double, newestFirst times: [Double?]) -> Int {
    (times.lastIndex { $0.map { $0 > time } ?? false } ?? -1) + 1
}
