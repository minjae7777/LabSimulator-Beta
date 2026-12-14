import CryptoKit
import Foundation
import OSLog
import RealityKit

/// One active release supplies the flask and, when present, the baseline experiment.
@Observable final class FlaskReleaseCache {
    static let modelID = "Erlenmeyer250mL"
    static let requiredNodes = ["GlassBody", "FlaskLiquid", "DropPoint"]
    static let shared = FlaskReleaseCache.configured()
    static let bundled = FlaskReleaseCache(configuration: nil, root: contentRoot)
    private static let contentRoot = URL.applicationSupportDirectory.appending(path: "LabSimulator/Content", directoryHint: .isDirectory)
    private static let maxModelBytes = 20 * 1024 * 1024
    private static let maxJSONBytes = 65_536
    private static let log = Logger(subsystem: "com.example.labsim", category: "ContentRelease")

    struct Configuration {
        let endpoint: URL
        let publicKey: String
        var accessToken: String
        let owner: UUID
        let channel: String
        let build: Int
    }

    struct Snapshot: Codable, Equatable {
        let releaseID: UUID
        let generation: Int
        let minAppBuild: Int
        let sha256: String
        let byteCount: Int
        let khpFiles: KHPFiles?
    }

    struct KHPFiles: Codable, Equatable {
        let package: Object
        let template: Object
    }

    private struct Release: Decodable {
        let releaseId: UUID
        let generation: Int
        let schemaVersion: Int
        let minAppBuild: Int
        let engineRequirements: [String: Int]
        let manifestPath: String
        let manifestSha256: String
    }

    private struct Manifest: Decodable {
        let releaseId: UUID
        let schemaVersion: Int
        let objects: [Object]
    }

    struct Object: Codable, Equatable {
        let logicalId: String
        let kind: String
        let storagePath: String
        let byteCount: Int
        let sha256: String
        let requiredNodes: [String]
    }

    enum ValidationError: String, Error {
        case incompatibleRelease, invalidManifest, invalidModel, invalidPackage, invalidResponse
    }

    typealias Download = (URLRequest, Int) async throws -> Data

    private var configuration: Configuration?
    private let directory: URL
    private let download: Download
    private var refreshing = false
    private(set) var snapshot: Snapshot?
    private(set) var khp: PublishedKHP?
    var modelURL: URL? { snapshot.map { modelURL(for: $0.sha256) } }
    var enabled: Bool { configuration != nil }

    init(configuration: Configuration?, root: URL, download: @escaping Download = LabHTTP.download) {
        self.configuration = configuration
        self.download = download
        let scope = configuration.map { "\($0.endpoint.absoluteString)|\($0.channel)|\($0.owner.uuidString)" } ?? ""
        directory = root.appending(path: Self.hash(Data(scope.utf8)), directoryHint: .isDirectory)
        if let configuration,
           let data = try? Data(contentsOf: directory.appending(path: "active.json")),
           let cached = try? JSONDecoder().decode(Snapshot.self, from: data),
           cached.generation > 0, cached.minAppBuild > 0, cached.minAppBuild <= configuration.build,
           validModelData(at: modelURL(for: cached.sha256), sha256: cached.sha256, count: cached.byteCount) {
            if let files = cached.khpFiles {
                guard let package = cachedJSON(files.package, id: "khp-naoh", kind: "experiment-package"),
                      let template = cachedJSON(files.template, id: "templates", kind: "templates"),
                      let validated = try? KHPPackage.validate(package, templateData: template, releaseID: cached.releaseID) else { return }
                khp = validated
            }
            snapshot = cached
        }
    }

    static func staging(endpoint: URL, publicKey: String, accessToken: String, owner: UUID) -> FlaskReleaseCache {
        guard let build = appBuild else { return bundled }
        let configuration = Configuration(endpoint: endpoint, publicKey: publicKey, accessToken: accessToken,
                                          owner: owner, channel: "staging", build: build)
        return FlaskReleaseCache(configuration: configuration, root: contentRoot)
    }

    func updateAccessToken(_ token: String) {
        configuration?.accessToken = token
    }

    private static var appBuild: Int? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let build = Int(version), build > 0 else { return nil }
        return build
    }

    private static func configured() -> FlaskReleaseCache {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let rawURL = env["LAB_CONTENT_URL"], let endpoint = URL(string: rawURL),
           endpoint.scheme == "http", endpoint.host == "127.0.0.1", endpoint.port == 55441,
           (endpoint.path.isEmpty || endpoint.path == "/"),
           endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil,
           let key = env["LAB_CONTENT_PUBLIC_KEY"], key.hasPrefix("sb_publishable_"),
           let token = env["LAB_CONTENT_ACCESS_TOKEN"], let owner = developmentOwner(from: token),
           let build = appBuild {
            let configuration = Configuration(endpoint: endpoint, publicKey: key, accessToken: token,
                                              owner: owner, channel: "development", build: build)
            return FlaskReleaseCache(configuration: configuration, root: contentRoot)
        }
        #endif
        return bundled
    }

    #if DEBUG
    private static func developmentOwner(from token: String) -> UUID? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty }), segments[1].utf8.count <= 8192 else { return nil }
        var payload = segments[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.utf8.count % 4) % 4)
        // Claims select the local cache scope. Supabase verifies the token for every request.
        guard let bytes = Data(base64Encoded: payload),
              let claims = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              claims["role"] as? String == "authenticated", let subject = claims["sub"] as? String else { return nil }
        return UUID(uuidString: subject)
    }
    #endif

    func refresh() async {
        guard let configuration, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await fetchRelease(configuration)
        } catch is CancellationError {
            return
        } catch let error as ValidationError {
            Self.log.notice("Content update rejected: \(error.rawValue, privacy: .public)")
        } catch {
            Self.log.notice("Content update unavailable")
        }
    }

    private func fetchRelease(_ configuration: Configuration) async throws {
        var rpc = request("rest/v1/rpc/get_active_release", using: configuration)
        rpc.httpMethod = "POST"
        rpc.setValue("api", forHTTPHeaderField: "Content-Profile")
        rpc.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rpc.httpBody = try JSONEncoder().encode(["p_channel": configuration.channel])
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let releases = try decoder.decode([Release].self, from: await download(rpc, 16_384))
        if releases.isEmpty { return }
        guard releases.count == 1, let release = releases.first,
              release.generation > 0, release.schemaVersion == 1,
              release.minAppBuild > 0, release.minAppBuild <= configuration.build,
              release.engineRequirements.isEmpty || release.engineRequirements == KHPPackage.engineRequirements else {
            throw ValidationError.incompatibleRelease
        }
        if let snapshot, release.generation <= snapshot.generation { return }

        let manifestPath = "releases/\(release.releaseId.uuidString.lowercased())/manifest.json"
        guard release.manifestPath == manifestPath, Self.isHash(release.manifestSha256) else {
            throw ValidationError.invalidManifest
        }
        let manifestData = try await object(manifestPath, limit: 65_536, using: configuration)
        guard Self.hash(manifestData) == release.manifestSha256 else { throw ValidationError.invalidManifest }
        let manifest = try decoder.decode(Manifest.self, from: manifestData)
        guard manifest.releaseId == release.releaseId, manifest.schemaVersion == 1,
              manifest.objects.count == (release.engineRequirements.isEmpty ? 1 : 3),
              let entry = manifest.objects.first(where: { $0.logicalId == Self.modelID }),
              entry.kind == "model", Self.isHash(entry.sha256),
              (1...Self.maxModelBytes).contains(entry.byteCount),
              entry.requiredNodes.count == Self.requiredNodes.count,
              Set(entry.requiredNodes) == Set(Self.requiredNodes) else { throw ValidationError.invalidManifest }

        let path = "objects/\(entry.sha256)/\(Self.modelID).usdz"
        guard entry.storagePath == path else { throw ValidationError.invalidManifest }
        var files: KHPFiles?
        var experiment: PublishedKHP?
        if !release.engineRequirements.isEmpty {
            guard let package = manifest.objects.first(where: { matchesJSON($0, id: "khp-naoh", kind: "experiment-package") }),
                  let template = manifest.objects.first(where: { matchesJSON($0, id: "templates", kind: "templates") }) else {
                throw ValidationError.invalidManifest
            }
            let packageData = try await fetchJSON(package, using: configuration)
            let templateData = try await fetchJSON(template, using: configuration)
            experiment = try KHPPackage.validate(packageData, templateData: templateData, releaseID: release.releaseId)
            files = KHPFiles(package: package, template: template)
        }
        let destination = modelURL(for: entry.sha256)
        if !validModelData(at: destination, sha256: entry.sha256, count: entry.byteCount) {
            let bytes = try await object(path, limit: entry.byteCount, using: configuration)
            guard bytes.count == entry.byteCount, Self.hash(bytes) == entry.sha256 else {
                throw ValidationError.invalidModel
            }
            try await stage(bytes, at: destination)
        } else {
            _ = try await Self.loadModel(at: destination)
        }

        try Task.checkCancellation()
        let next = Snapshot(releaseID: release.releaseId, generation: release.generation,
                            minAppBuild: release.minAppBuild, sha256: entry.sha256, byteCount: entry.byteCount, khpFiles: files)
        try JSONEncoder().encode(next).write(to: directory.appending(path: "active.json"), options: .atomic)
        khp = experiment
        snapshot = next
    }

    private func matchesJSON(_ entry: Object, id: String, kind: String) -> Bool {
        entry.logicalId == id && entry.kind == kind && Self.isHash(entry.sha256)
            && (1...Self.maxJSONBytes).contains(entry.byteCount) && entry.requiredNodes.isEmpty
            && entry.storagePath == "objects/\(entry.sha256)/\(id).json"
    }

    private func jsonURL(_ entry: Object) -> URL {
        directory.appending(path: entry.sha256, directoryHint: .isDirectory).appending(path: "\(entry.logicalId).json")
    }

    private func cachedJSON(_ entry: Object, id: String, kind: String) -> Data? {
        guard matchesJSON(entry, id: id, kind: kind) else { return nil }
        return verifiedData(at: jsonURL(entry), sha256: entry.sha256, count: entry.byteCount)
    }

    private func fetchJSON(_ entry: Object, using configuration: Configuration) async throws -> Data {
        let url = jsonURL(entry)
        if let data = verifiedData(at: url, sha256: entry.sha256, count: entry.byteCount) { return data }
        let data = try await object(entry.storagePath, limit: entry.byteCount, using: configuration)
        guard data.count == entry.byteCount, Self.hash(data) == entry.sha256 else { throw ValidationError.invalidPackage }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return data
    }

    private func stage(_ bytes: Data, at destination: URL) async throws {
        let files = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: "\(UUID()).usdz")
        defer { try? files.removeItem(at: staging) }
        try bytes.write(to: staging, options: .atomic)
        _ = try await Self.loadModel(at: staging)
        try Task.checkCancellation()
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: destination)
        }
    }

    static func loadModel(at url: URL) async throws -> Entity {
        let entity = try await Entity(contentsOf: url)
        let size = entity.visualBounds(relativeTo: nil).extents
        guard requiredNodes.allSatisfy({ entity.findEntity(named: $0) != nil }),
              [size.x, size.y, size.z].allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw ValidationError.invalidModel
        }
        return entity
    }

    private func validModelData(at url: URL, sha256: String, count: Int) -> Bool {
        Self.isHash(sha256) && (1...Self.maxModelBytes).contains(count) && verifiedData(at: url, sha256: sha256, count: count) != nil
    }

    private func verifiedData(at url: URL, sha256: String, count: Int) -> Data? {
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == count,
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe), bytes.count == count, Self.hash(bytes) == sha256 else { return nil }
        return bytes
    }

    private func modelURL(for hash: String) -> URL {
        directory.appending(path: hash, directoryHint: .isDirectory).appending(path: "\(Self.modelID).usdz")
    }

    private func object(_ path: String, limit: Int, using configuration: Configuration) async throws -> Data {
        try await download(request("storage/v1/object/authenticated/lab-content/\(path)", using: configuration), limit)
    }

    private func request(_ path: String, using configuration: Configuration) -> URLRequest {
        var request = URLRequest(url: configuration.endpoint.appending(path: path),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(configuration.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(configuration.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    nonisolated static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

nonisolated final class LabHTTP: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 30
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: LabHTTP(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func download(_ request: URLRequest, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else { throw FlaskReleaseCache.ValidationError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw FlaskReleaseCache.ValidationError.invalidResponse }
            data.append(byte)
        }
        return data
    }
}
