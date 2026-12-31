import AppKit
import Combine

/// Asks GitHub whether a newer release exists. It only reports and links:
/// nothing is ever downloaded or installed. No request is made unless the
/// user presses Check or opts in to automatic checks.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum Status: Equatable {
        case idle, checking, upToDate
        case available(version: String, url: URL)
        case failed(String)
    }

    static let releasesURL = URL(string: "https://github.com/is-harshul/mac-gesture/releases")!
    private static let latestURL = URL(string: "https://api.github.com/repos/is-harshul/mac-gesture/releases/latest")!
    private static let autoKey = "updateCheckAuto"
    private static let lastCheckedKey = "updateLastChecked"
    private static let interval: TimeInterval = 24 * 60 * 60

    @Published private(set) var status: Status = .idle
    @Published private(set) var lastChecked: Date? {
        didSet { defaults.set(lastChecked, forKey: Self.lastCheckedKey) }
    }

    /// Off by default: the app promises no network access unless the user opts in.
    var checkAutomatically: Bool {
        get { defaults.bool(forKey: Self.autoKey) }
        set {
            defaults.set(newValue, forKey: Self.autoKey)
            if newValue { startSchedule() } else { stopSchedule() }
        }
    }

    private var timer: Timer?

    private init() {
        lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date
    }

    var statusText: String {
        switch status {
        case .idle: return ""
        case .checking: return "Checking…"
        case .upToDate: return "You're up to date."
        case .available(let version, _): return "Version \(version) is available."
        case .failed(let reason): return "Couldn't check: \(reason)"
        }
    }

    /// Call once at launch. Checks if a day has passed since the last check,
    /// then keeps looking hourly for when the next day is due, which also
    /// copes with the Mac sleeping through a plain 24 h timer.
    func startSchedule() {
        guard checkAutomatically else { return }
        checkIfDue()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
        timer.tolerance = 5 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopSchedule() {
        timer?.invalidate()
        timer = nil
    }

    private func checkIfDue() {
        guard checkAutomatically, status != .checking else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < Self.interval { return }
        checkNow()
    }

    func openReleases() {
        if case .available(_, let url) = status {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(Self.releasesURL)
        }
    }

    func checkNow() {
        let run = { [weak self] in
            guard let self = self, self.status != .checking else { return }
            self.status = .checking
            self.fetch()
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.async(execute: run) }
    }

    private func fetch() {
        var request = URLRequest(url: Self.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacGesture", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result = Self.interpret(data: data, response: response, error: error)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.status = result
                if case .failed = result {} else { self.lastChecked = Date() }
            }
        }.resume()
    }

    private static func interpret(data: Data?, response: URLResponse?, error: Error?) -> Status {
        if let error = error { return .failed(error.localizedDescription) }
        guard let http = response as? HTTPURLResponse else { return .failed("No response from GitHub") }
        switch http.statusCode {
        case 200: break
        case 403, 429: return .failed("GitHub rate limit, try later")
        case 404: return .failed("No releases found")
        default: return .failed("GitHub returned \(http.statusCode)")
        }
        guard let data = data,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = json["tag_name"] as? String else {
            return .failed("Unexpected reply from GitHub")
        }
        let remote = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesURL
        // A build without a version (a dev build) has nothing to compare against.
        guard let local = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !local.isEmpty, local != "dev" else { return .upToDate }
        return isNewer(remote, than: local) ? .available(version: remote, url: page) : .upToDate
    }

    /// Compares dotted versions numerically: 4.10.0 is newer than 4.9.1, and
    /// missing components count as 0, so 4.2 equals 4.2.0.
    static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ version: String) -> [Int] {
            let trimmed = version.hasPrefix("v") || version.hasPrefix("V") ? String(version.dropFirst()) : version
            return trimmed.split(separator: ".").map { component in
                // "3-beta" counts as 3.
                Int(component.prefix { $0.isNumber }) ?? 0
            }
        }
        let a = parts(remote), b = parts(local)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
