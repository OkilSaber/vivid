import AppKit

// MARK: - Mises à jour depuis les releases GitHub
//
// Vivid interroge la dernière release de github.com/OkilSaber/vivid. Si sa version
// est plus récente, il télécharge l'archive Vivid.zip jointe à la release, vérifie
// l'app qu'elle contient (identifiant, version, signature), la met à la place de
// l'app actuelle et se relance.

final class Updater {
    static let repo = "OkilSaber/vivid"
    static let assetName = "Vivid.zip"
    static let bundleID = "local.vivid.menubar"
    static let checkInterval: TimeInterval = 6 * 3600

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case installing(String)
        case failed(String)
    }

    struct Release {
        let version: String
        let assetURL: URL
        let pageURL: URL
    }

    private(set) var state: State = .idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    private var latest: Release?
    private var timer: Timer?

    var autoInstall: Bool {
        get { UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoUpdate") }
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.check() }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            self?.check()
        }
    }

    /// Compare deux versions « 1.2.3 » (le « v » initial est ignoré).
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                .split(separator: ".").map { Int($0) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func check(userInitiated: Bool = false) {
        if case .installing = state { return }
        state = .checking
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Vivid-updater", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            DispatchQueue.main.async { self?.handle(data: data, resp: resp, err: err) }
        }.resume()
    }

    private func handle(data: Data?, resp: URLResponse?, err: Error?) {
        guard err == nil, (resp as? HTTPURLResponse)?.statusCode == 200, let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else {
            state = .failed("Impossible de joindre GitHub")
            return
        }
        guard Self.isNewer(tag, than: Self.currentVersion) else {
            state = .upToDate
            return
        }
        let assets = json["assets"] as? [[String: Any]] ?? []
        guard let urlString = assets.first(where: { $0["name"] as? String == Self.assetName })?["browser_download_url"] as? String,
              let url = URL(string: urlString), url.scheme == "https" else {
            state = .failed("Release \(tag) sans \(Self.assetName)")
            return
        }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        latest = Release(version: version, assetURL: url, pageURL: page)
        state = .available(version)
        if autoInstall { install() }
    }

    func openReleasePage() {
        let url = latest?.pageURL ?? URL(string: "https://github.com/\(Self.repo)/releases/latest")!
        NSWorkspace.shared.open(url)
    }

    func install() {
        guard let release = latest else { return }
        state = .installing(release.version)
        URLSession.shared.downloadTask(with: release.assetURL) { [weak self] tmp, resp, err in
            let result: Result<Void, Error>
            if let tmp, err == nil, (resp as? HTTPURLResponse)?.statusCode == 200 {
                result = Result { try Self.replaceApp(withZip: tmp, expectedVersion: release.version) }
            } else {
                result = .failure(UpdateError("téléchargement impossible"))
            }
            DispatchQueue.main.async {
                switch result {
                case .success: Self.relaunch()
                case .failure(let e): self?.state = .failed("Échec de la mise à jour : \(e.localizedDescription)")
                }
            }
        }.resume()
    }

    struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        p.waitUntilExit()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard p.terminationStatus == 0 else { throw UpdateError("\(URL(fileURLWithPath: path).lastPathComponent) : \(text)") }
        return text
    }

    /// Décompresse l'archive, vérifie l'app qu'elle contient puis remplace l'app actuelle.
    static func replaceApp(withZip zip: URL, expectedVersion: String) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("vivid-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let newApp = work.appendingPathComponent("Vivid.app")
        guard let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == expectedVersion else {
            throw UpdateError("l'archive ne contient pas la bonne version de Vivid")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        // Un fichier téléchargé par l'app n'est pas mis en quarantaine, mais on s'en assure.
        _ = try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

        let current = Bundle.main.bundleURL
        _ = try fm.replaceItemAt(current, withItemAt: newApp, backupItemName: nil,
                                 options: [.usingNewMetadataOnly])
    }

    static func relaunch() {
        let path = Bundle.main.bundleURL.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
