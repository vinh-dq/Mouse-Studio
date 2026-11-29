import AppKit

/// What asking for a site's logo came back with.
enum FaviconAnswer: Sendable {
    case found(Data)
    /// The service has no logo for the site.
    case missing
    /// No answer (offline, too slow): not remembered, so the next opening tries again.
    case failed
}

/// The logos of websites, for the tabs list. Each site is asked for once and the logo is kept in the Caches folder, so
/// after the first time it appears at once and no network is used. Only the site's name is sent, never an address.
@MainActor
final class FaviconStore {
    static let shared = FaviconStore()

    private var images: [String: NSImage] = [:]
    private var inFlight: Set<String> = []
    private let directory: URL
    private let fetcher: @Sendable (String) async -> FaviconAnswer
    /// A site with no logo is asked about again after this long.
    private let missLife: TimeInterval = 3 * 24 * 3600
    private let concurrency = 6

    init(directory: URL? = nil, fetcher: @escaping @Sendable (String) async -> FaviconAnswer = FaviconStore.askService) {
        self.directory = directory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.mousestudio.app", isDirectory: true)
            .appendingPathComponent("favicons", isDirectory: true)
        self.fetcher = fetcher
    }

    /// A real site name; not an address on this Mac or the local network, which no service knows.
    nonisolated static func canFetch(host: String) -> Bool {
        let name = host.lowercased()
        guard name.contains("."), !name.hasSuffix(".local"), !name.hasSuffix(".localhost"), !name.hasSuffix(".internal"),
              !name.hasSuffix(".lan"), !name.hasSuffix(".home.arpa") else { return false }
        // An address of numbers (192.168.0.2, [::1]) is not a site.
        return name.contains { $0.isLetter } && !name.hasPrefix("[")
    }

    /// The logo already in memory.
    func cached(_ host: String) -> NSImage? { images[host] }

    /// Brings the logos of these sites: from memory, from the cache folder, else from the service, a few at a time.
    /// `deliver` is called for each one as it arrives.
    func load(_ hosts: [String], deliver: @escaping @MainActor (String, NSImage) -> Void) {
        let wanted = Array(Set(hosts)).filter { Self.canFetch(host: $0) }
        for host in wanted { if let image = images[host] { deliver(host, image) } }
        let todo = wanted.filter { images[$0] == nil && !inFlight.contains($0) }
        guard !todo.isEmpty else { return }
        inFlight.formUnion(todo)
        let directory = self.directory, fetcher = self.fetcher, life = missLife, width = concurrency
        Task { [weak self] in
            await withTaskGroup(of: (String, Data?).self) { group in
                var next = todo.makeIterator()
                func addNext() {
                    guard let host = next.next() else { return }
                    group.addTask { (host, await Self.data(for: host, in: directory, fetcher: fetcher, missLife: life)) }
                }
                for _ in 0..<width { addNext() }
                for await (host, data) in group {
                    if let data, let image = NSImage(data: data), image.size.width >= 8 {
                        self?.images[host] = image
                        deliver(host, image)
                    }
                    self?.inFlight.remove(host)
                    addNext()
                }
            }
        }
    }

    // MARK: Disk and network

    nonisolated private static func name(of host: String) -> String {
        String(host.lowercased().map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" })
    }

    nonisolated private static func data(for host: String, in directory: URL, fetcher: @Sendable (String) async -> FaviconAnswer, missLife: TimeInterval) async -> Data? {
        let file = directory.appendingPathComponent(name(of: host) + ".png")
        let miss = directory.appendingPathComponent(name(of: host) + ".miss")
        if let data = try? Data(contentsOf: file), !data.isEmpty { return data }
        if let date = (try? miss.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
           Date().timeIntervalSince(date) < missLife { return nil }
        switch await fetcher(host) {
        case .found(let data):
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            try? FileManager.default.removeItem(at: miss)
            return data
        case .missing:
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? Data().write(to: miss, options: .atomic)
            return nil
        case .failed:
            return nil
        }
    }

    /// Google's favicon service: it answers with the site's logo, or 404 when it has none. Only the site's name is sent.
    @Sendable nonisolated static func askService(_ host: String) async -> FaviconAnswer {
        var components = URLComponents(string: "https://t1.gstatic.com/faviconV2")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "SOCIAL"), URLQueryItem(name: "type", value: "FAVICON"),
            URLQueryItem(name: "fallback_opts", value: "TYPE,SIZE,URL"), URLQueryItem(name: "url", value: "https://" + host),
            URLQueryItem(name: "size", value: "64"),
        ]
        guard let url = components.url else { return .failed }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { return .failed }
        switch http.statusCode {
        case 200: return data.isEmpty ? .failed : .found(data)
        case 404: return .missing
        default: return .failed
        }
    }
}
