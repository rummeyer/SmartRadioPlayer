#if os(macOS)
import Foundation
import Security

// Updates aus den GitHub-Releases von rummeyer/SmartRadioPlayer (wie in macOS-RO): prüfen, ob eine
// neuere Version erschienen ist, ihr Zip laden, prüfen, dass sie vom selben Team signiert ist, und sie
// nach dem Beenden an die Stelle der laufenden App setzen.

/// Eine Version wie „1.2.0“ (ein führendes „v“ wird ignoriert, fehlende Stellen gelten als 0).
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public let parts: [Int]

    public init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4, !parts.contains(nil) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    public var description: String { parts.map(String.init).joined(separator: ".") }
}

/// Ein neueres Release mit einem Zip der App.
public struct AvailableUpdate: Sendable, Equatable {
    public let version: AppVersion
    public let download: URL
    public let page: URL
    public let notes: String
}

public enum Updates {
    public static let latestRelease = URL(string: "https://api.github.com/repos/rummeyer/SmartRadioPlayer/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/rummeyer/SmartRadioPlayer/releases")!
    static let assetPrefix = "SmartRadioPlayer"

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let html_url: URL?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]
    }

    /// Das Update aus GitHubs Antwort zum neuesten Release, falls es neuer als `current` ist
    /// und ein `SmartRadioPlayer-<Version>.zip` hat.
    public static func available(in json: Data, current: AppVersion) throws -> AvailableUpdate? {
        let r = try JSONDecoder().decode(Release.self, from: json)
        guard r.draft != true, r.prerelease != true,
              let version = AppVersion(r.tag_name), current < version else { return nil }
        let wanted = ["\(assetPrefix)-\(version).zip", "\(assetPrefix)-\(r.tag_name.trimmingCharacters(in: .letters)).zip"]
        guard let zip = r.assets.first(where: { wanted.contains($0.name) })
                ?? r.assets.first(where: { $0.name.hasPrefix(assetPrefix) && $0.name.hasSuffix(".zip") })
        else { return nil }
        return AvailableUpdate(version: version, download: zip.browser_download_url,
                               page: r.html_url ?? releasesPage, notes: r.body ?? "")
    }

    /// Fragt GitHub nach dem neuesten Release.
    public static func check(current: AppVersion, session: URLSession = .shared) async throws -> AvailableUpdate? {
        var request = URLRequest(url: latestRelease, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SmartRadioPlayer-updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return nil }  // noch kein Release
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.server((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return try available(in: data, current: current)
    }

    // MARK: Installieren

    /// Lädt das Update und entpackt es in einen neuen temporären Ordner; gibt die mit `verify`
    /// geprüfte neue App und diesen Ordner zurück.
    public static func download(_ update: AvailableUpdate, like running: URL,
                                session: URLSession = .shared) async throws -> (app: URL, folder: URL) {
        let (file, response) = try await session.download(from: update.download)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw UpdateError.server((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SmartRadioPlayer-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: file, to: zip)
        do {
            let app = try unpack(zip, into: dir)
            try verify(app, like: running, version: update.version)
            return (app, dir)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    /// Entpackt ein Zip mit `ditto` und gibt das App-Bundle darin zurück.
    public static func unpack(_ zip: URL, into dir: URL) throws -> URL {
        let out = dir.appendingPathComponent("unpacked")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, out.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError.unpack }
        let apps = (try? FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "app" } ?? []
        guard apps.count == 1 else { throw UpdateError.unpack }
        return apps[0]
    }

    /// Die neue App braucht eine gültige Signatur, dieselbe Bundle-ID und dasselbe Team wie die
    /// laufende und die angekündigte Version.
    public static func verify(_ app: URL, like running: URL, version: AppVersion?) throws {
        guard let new = Bundle(url: app), new.bundleIdentifier == Bundle(url: running)?.bundleIdentifier else {
            throw UpdateError.notThisApp
        }
        if let version {
            guard let v = (new.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init),
                  v == version else { throw UpdateError.wrongVersion }
        }
        guard let team = teamIdentifier(of: running), let id = new.bundleIdentifier else {
            throw UpdateError.unsignedRunning
        }
        // Von Apple für unser Team ausgestellt (ein selbst erstelltes Zertifikat kann jedes Team im OU
        // behaupten, aber keinen Apple-Anker haben), für diese Bundle-ID.
        let requirement = "anchor apple generic and identifier \"\(id)\" "
            + "and certificate leaf[subject.OU] = \"\(team)\""
        guard validSignature(app, requirement: requirement) else { throw UpdateError.badSignature }
    }

    public static func teamIdentifier(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Gültige Signatur, die `requirement` (Code-Requirement-Sprache) erfüllt, falls angegeben.
    public static func validSignature(_ app: URL, requirement: String? = nil) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var req: SecRequirement?
        if let requirement {
            guard SecRequirementCreateWithString(requirement as CFString, [], &req) == errSecSuccess else { return false }
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, req) == errSecSuccess
    }

    /// Shell-Skript: wartet, bis Prozess `pid` beendet ist, setzt `new` an die Stelle von `old`
    /// (die alte bleibt, bis die neue da ist), löscht `cleanup` (den Download-Ordner) und startet
    /// die App mit `open` (außer `relaunch` ist falsch, für Tests).
    public static func swapScript(old: URL, new: URL, pid: Int32, cleanup: URL?, relaunch: Bool = true) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let backup = old.deletingLastPathComponent().appendingPathComponent(".\(old.lastPathComponent).old")
        // Erst fertig danebenlegen, dann nur noch umbenennen: Geht der Mac beim Kopieren aus, ist die alte App noch da.
        let ready = old.deletingLastPathComponent().appendingPathComponent(".\(old.lastPathComponent).new")
        return """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(q(backup.path)) \(q(ready.path))
        if ditto \(q(new.path)) \(q(ready.path)) && mv \(q(old.path)) \(q(backup.path)); then
          if mv \(q(ready.path)) \(q(old.path)); then
            rm -rf \(q(backup.path))
          else
            mv \(q(backup.path)) \(q(old.path))
          fi
        fi
        rm -rf \(q(ready.path))
        \(cleanup.map { "rm -rf \(q($0.path))" } ?? "true")
        \(relaunch ? "open \(q(old.path))" : "true")
        """
    }

    /// Startet das Tausch-Skript losgelöst, damit es die App überlebt; die App beendet sich danach.
    public static func startSwap(old: URL, new: URL, pid: Int32, cleanup: URL?,
                                 relaunch: Bool = true) throws -> Process {
        guard FileManager.default.isWritableFile(atPath: old.deletingLastPathComponent().path) else {
            throw UpdateError.notWritable(old.deletingLastPathComponent().path)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", swapScript(old: old, new: new, pid: pid, cleanup: cleanup, relaunch: relaunch)]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        return p
    }
}

public enum UpdateError: Error, Equatable, LocalizedError {
    case server(Int), unpack, notThisApp, wrongVersion, unsignedRunning, badSignature, notWritable(String)

    public var errorDescription: String? {
        switch self {
        case .server(let code): String(localized: "GitHub antwortete mit Status \(code).")
        case .unpack: String(localized: "Der Download ist kein Zip mit der App.")
        case .notThisApp: String(localized: "Der Download ist nicht Smart Radio Player.")
        case .wrongVersion: String(localized: "Der Download hat eine andere Version als angekündigt.")
        case .unsignedRunning: String(localized: "Diese App ist nicht signiert und kann das Update nicht prüfen. Bitte von Hand installieren.")
        case .badSignature: String(localized: "Der Download ist nicht von Rummeyer Consulting GmbH signiert.")
        case .notWritable(let dir): String(localized: "Die App kann nicht nach \(dir) schreiben. Bitte das Update von Hand installieren.")
        }
    }
}
#endif
