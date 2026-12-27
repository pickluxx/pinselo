import AppKit
import SwiftUI

/// Prüft auf Wunsch, ob es bei GitHub eine neuere Version gibt. Das ist die einzige Netzverbindung der App.
/// Sie fragt nur die öffentliche Versionsnummer ab und lädt oder installiert nichts von selbst.
final class Updates: ObservableObject {
    enum State: Equatable { case idle, checking, current, available(String), failed }
    static let project = URL(string: "https://github.com/pickluxx/pinselo")!
    static let releases = URL(string: "https://github.com/pickluxx/pinselo/releases")!
    static let latest = URL(string: "https://github.com/pickluxx/pinselo/releases/latest")!
    static let issues = URL(string: "https://github.com/pickluxx/pinselo/issues")!
    private static let source = URL(string: "https://api.github.com/repos/pickluxx/pinselo/releases/latest")!
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0" }

    typealias Fetch = (URLRequest, @escaping (Data?, Int) -> Void) -> Void
    @Published private(set) var state = State.idle
    /// Aus, bis man es selbst einschaltet.
    @Published var automatic: Bool { didSet { store.set(automatic, forKey: "UpdatesAutomatic") } }
    private let store: UserDefaults, installed: String, fetch: Fetch

    init(store: UserDefaults = .standard, installed: String = Updates.version, fetch: @escaping Fetch = Updates.load) {
        self.store = store; self.installed = installed; self.fetch = fetch
        automatic = store.bool(forKey: "UpdatesAutomatic")
    }

    private static func load(_ request: URLRequest, _ done: @escaping (Data?, Int) -> Void) {
        let settings = URLSessionConfiguration.ephemeral        // keine Cookies, kein Zwischenspeicher
        settings.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: settings)
        session.dataTask(with: request) { data, response, _ in done(data, (response as? HTTPURLResponse)?.statusCode ?? 0) }.resume()
        session.finishTasksAndInvalidate()
    }

    func check(then done: ((State) -> Void)? = nil) {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: Self.source)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Pinselo", forHTTPHeaderField: "User-Agent")
        fetch(request) { [weak self] data, status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.state = Self.judge(data, status, installed: self.installed)
                if self.state != .failed { self.store.set(Date(), forKey: "UpdatesChecked") }
                done?(self.state)
            }
        }
    }

    /// Beim Start, höchstens einmal am Tag und nur, wenn eingeschaltet. Meldet jede neue Version einmal.
    func checkQuietly(found: @escaping () -> Void) {
        if let last = store.object(forKey: "UpdatesChecked") as? Date, abs(last.timeIntervalSinceNow) < 86_400 { return }
        guard automatic else { return }
        check { [weak self] state in
            guard let self, case .available(let version) = state, self.store.string(forKey: "UpdatesReported") != version else { return }
            self.store.set(version, forKey: "UpdatesReported")
            found()
        }
    }

    static func judge(_ data: Data?, _ status: Int, installed: String) -> State {
        if status == 404 { return .current }        // noch keine fertige Version veröffentlicht
        guard status == 200, let data, let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = info["tag_name"] as? String, let new = numbers(tag), let own = numbers(installed) else { return .failed }
        if info["draft"] as? Bool == true || info["prerelease"] as? Bool == true { return .current }
        return own.lexicographicallyPrecedes(new) ? .available(new.map(String.init).joined(separator: ".")) : .current
    }

    /// „v1.2“ → [1, 2, 0]. Alles andere als Zahlen mit Punkten ist ungültig, auch Vorabversionen.
    static func numbers(_ text: String) -> [Int]? {
        let parts = (text.hasPrefix("v") ? String(text.dropFirst()) : text).split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { $0.count < 7 && $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        guard (1...3).contains(parts.count), values.count == parts.count else { return nil }
        return values + Array(repeating: 0, count: 3 - values.count)
    }
}

/// „Über Pinselo“: Version, Links, Datenschutz und Update-Prüfung.
struct AboutView: View {
    @ObservedObject var updates: Updates
    @ObservedObject private var language = Language.shared

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            VStack(spacing: 3) {
                Text("Pinselo").font(.title.weight(.semibold))
                Text(L(.versionNumber, Updates.version)).foregroundColor(.secondary).textSelection(.enabled)
            }
            Text(L(.aboutText)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Link("GitHub", destination: Updates.project).help(Updates.project.absoluteString)
                Link(L(.releaseNotes), destination: Updates.releases)
                Link(L(.reportIssue), destination: Updates.issues)
            }
            Text(verbatim: "github.com/pickluxx/pinselo").font(.callout).foregroundColor(.secondary).textSelection(.enabled)
            Divider()
            HStack(spacing: 8) { status }.frame(minHeight: 26)
            Toggle(L(.updatesAutomatic), isOn: $updates.automatic)
            Text(L(.updatesPrivacy)).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 4) {
                Text(L(.madeWith)).foregroundColor(.secondary)
                if let notices = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                    Button(L(.licenses)) { NSWorkspace.shared.open([notices], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: .init()) }.buttonStyle(.link)
                }
            }.font(.caption)
        }
        .padding(24).frame(width: 440)
    }

    @ViewBuilder private var status: some View {
        switch updates.state {
        case .idle: Button(L(.checkUpdates)) { updates.check() }
        case .checking: ProgressView().controlSize(.small); Text(L(.updatesChecking))
        case .current: Image(systemName: "checkmark.circle.fill").foregroundColor(.green); Text(L(.updatesCurrent))
        case .available(let version):
            Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
            Text(L(.updatesAvailable, version))
            Button(L(.updatesDownload)) { NSWorkspace.shared.open(Updates.latest) }.buttonStyle(.borderedProminent)
        case .failed:
            Image(systemName: "wifi.exclamationmark").foregroundColor(.orange); Text(L(.updatesFailed))
            Button(L(.updatesRetry)) { updates.check() }
        }
    }
}
