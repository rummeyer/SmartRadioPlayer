import Foundation

extension URL {
    /// Größere Variante bekannter Bildquellen (Apple-Music-Cover, TuneIn-Logos), sonst dieselbe Adresse.
    public var largeArtwork: URL {
        var s = absoluteString
        if s.contains("mzstatic.com"),
           let r = s.range(of: #"/\d+x\d+[a-z]*\.(jpg|png|webp)$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "/1200x1200bb.jpg")
        } else if s.contains("radiotime-logos"), let r = s.range(of: #"q\.png$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "g.png")
        }
        return URL(string: s) ?? self
    }
}
