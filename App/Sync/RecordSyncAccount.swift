import Foundation
import Network
import Security
import SwiftData

struct RecordSyncClient {
    let endpoint: URL
    let publicKey: String
    let isStaging: Bool
    private let keychainService: String

    init?(endpoint: String, publicKey: String, keychainService: String = "LabSimulator.LocalRecordSync",
          staging: Bool = false) {
        let allowed = staging
            ? endpoint.wholeMatch(of: /https:\/\/[a-z0-9]{20}\.supabase\.co/) != nil
            : ["http://127.0.0.1:55441", "http://127.0.0.1:55541"].contains(endpoint)
        guard allowed, let url = URL(string: endpoint),
              publicKey.wholeMatch(of: /sb_publishable_[A-Za-z0-9_-]+/) != nil else { return nil }
        self.endpoint = url
        self.publicKey = publicKey
        self.keychainService = keychainService
        isStaging = staging
    }

    static var configured: Self? {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if let endpoint = env["LAB_RECORD_SYNC_URL"], let key = env["LAB_RECORD_SYNC_PUBLIC_KEY"] {
            return Self(endpoint: endpoint, publicKey: key)
        }
        if let endpoint = Bundle.main.object(forInfoDictionaryKey: "LabStagingURL") as? String,
           let key = Bundle.main.object(forInfoDictionaryKey: "LabStagingPublishableKey") as? String {
            return Self(endpoint: endpoint, publicKey: key, staging: true)
        }
        #endif
        return nil
    }

    enum Failure: Error {
        case authentication, response, keychain
    }

    struct Session: Codable {
        struct User: Codable { let id: UUID; let email: String? }

        let access_token: String
        let refresh_token: String
        let user: User
    }

    func signIn(email: String, password: String) async throws -> Session {
        try await authenticate(grant: "password", fields: ["email": email, "password": password])
    }

    func refresh(_ session: Session) async throws -> Session {
        let updated = try await authenticate(grant: "refresh_token", fields: ["refresh_token": session.refresh_token])
        guard updated.user.id == session.user.id else { throw Failure.authentication }
        return updated
    }

    private func authenticate(grant: String, fields: [String: String]) async throws -> Session {
        let tokenURL = endpoint.appending(path: "auth/v1/token").appending(queryItems: [URLQueryItem(name: "grant_type", value: grant)])
        let data = try await post(tokenURL, body: SyncRecord.json(fields), token: nil, auth: true, limit: 64 * 1024)
        return try JSONDecoder().decode(Session.self, from: data)
    }

    func rpc(_ name: String, body: Data, session: Session) async throws -> Data {
        try await post(endpoint.appending(path: "rest/v1/rpc/\(name)"),
                       body: body, token: session.access_token, auth: false, limit: 8 * 1024 * 1024)
    }

    private func post(_ url: URL, body: Data, token: String?, auth: Bool, limit: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if !auth { request.setValue("api", forHTTPHeaderField: "Content-Profile") }

        let (bytes, response) = try await LabHTTP.session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.response }
        if [401, 403].contains(http.statusCode) || (auth && [400, 422].contains(http.statusCode)) {
            throw Failure.authentication
        }
        guard http.statusCode == 200, http.expectedContentLength <= Int64(limit) else { throw Failure.response }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.response }
            data.append(byte)
        }
        return data
    }

    private var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: endpoint.absoluteString]
    }

    func savedSession() throws -> Session? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.keychain }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    func save(_ session: Session) throws {
        let values = [kSecValueData as String: try JSONEncoder().encode(session)]
        var status = SecItemUpdate(keychainQuery as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = keychainQuery.merging(values) { _, new in new }
            #if !os(macOS)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain }
    }

    func forgetSession() throws {
        let status = SecItemDelete(keychainQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain }
    }

    func storeURL(for owner: UUID, in directory: URL) -> URL {
        let scope = isStaging ? FlaskReleaseCache.hash(Data(endpoint.absoluteString.utf8)) : String(endpoint.port ?? 0)
        return directory.appending(path: scope, directoryHint: .isDirectory)
            .appending(path: owner.uuidString.lowercased() + ".store")
    }
}

@Observable @MainActor final class RecordSyncAccount {
    enum Status {
        case idle, working, synced, retrying, signInRequired, storageError
    }

    private let client: RecordSyncClient?
    private let directory: URL
    @ObservationIgnored private var session: RecordSyncClient.Session?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var nextAttempt = Date.distantPast
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var activeSync: UUID?
    private(set) var store: RecordSyncStore?
    private(set) var content = FlaskReleaseCache.shared
    private(set) var owner: UUID?
    private(set) var email: String?
    private(set) var status: Status = .idle
    private(set) var signingIn = false
    var enabled: Bool { client != nil }

    init(client: RecordSyncClient? = RecordSyncClient.configured,
         directory: URL = URL.applicationSupportDirectory.appending(path: "LabSimulator/LocalRecordSync")) {
        self.client = client
        self.directory = directory
        guard let client else { return }
        if client.isStaging { content = .bundled }
        do {
            if let saved = try client.savedSession() {
                let store = try open(saved, client: client)
                activate(saved, store: store)
            }
        } catch {
            status = .storageError
        }
    }

    private func open(_ session: RecordSyncClient.Session, client: RecordSyncClient) throws -> RecordSyncStore {
        if owner == session.user.id, let store { return store }
        return RecordSyncStore(try RecordSyncStore.accountContainer(at: client.storeURL(for: session.user.id, in: directory)))
    }

    private func activate(_ session: RecordSyncClient.Session, store: RecordSyncStore) {
        self.session = session
        if let client, client.isStaging {
            if owner == session.user.id, content.enabled {
                content.updateAccessToken(session.access_token)
            } else {
                content = .staging(endpoint: client.endpoint, publicKey: client.publicKey,
                                   accessToken: session.access_token, owner: session.user.id)
            }
        }
        self.store = store
        owner = session.user.id
        email = session.user.email
        status = .idle
        nextAttempt = .distantPast
        failures = 0
    }

    func signIn(email: String, password: String) async throws {
        guard let client, !signingIn else { return }
        signingIn = true
        defer { signingIn = false }
        let signed = try await client.signIn(email: email, password: password)
        try Task.checkCancellation()
        let store = try open(signed, client: client)
        try client.save(signed)
        activate(signed, store: store)
    }

    func signOut() throws {
        try client?.forgetSession()
        session = nil
        if client?.isStaging == true { content = .bundled }
        store = nil
        owner = nil
        email = nil
        activeSync = nil
        status = .idle
    }

    func monitorConnection() {
        guard enabled, monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in await self?.synchronize(force: true) }
        }
        monitor.start(queue: DispatchQueue(label: "LabSimulator.RecordSync.Network"))
    }

    func synchronize(force: Bool = false) async {
        guard let client, let store, session != nil, activeSync == nil, !signingIn,
              status != .signInRequired, force || nextAttempt <= .now else { return }
        let call = UUID()
        activeSync = call
        status = .working
        defer {
            if activeSync == call { activeSync = nil }
        }
        do {
            try await store.synchronize { name, body in
                guard self.activeSync == call, let current = self.session else { throw CancellationError() }
                do {
                    return try await client.rpc(name, body: body, session: current)
                } catch RecordSyncClient.Failure.authentication {
                    let refreshed = try await client.refresh(current)
                    try Task.checkCancellation()
                    guard self.activeSync == call else { throw CancellationError() }
                    try client.save(refreshed)
                    self.session = refreshed
                    if client.isStaging { self.content.updateAccessToken(refreshed.access_token) }
                    return try await client.rpc(name, body: body, session: refreshed)
                }
            }
            guard activeSync == call else { return }
            failures = 0
            nextAttempt = .distantPast
            status = .synced
        } catch {
            guard activeSync == call else { return }
            if Task.isCancelled || error is CancellationError {
                status = .idle
            } else if case RecordSyncClient.Failure.authentication = error {
                status = .signInRequired
            } else {
                failures = min(failures + 1, 6)
                nextAttempt = .now.addingTimeInterval(min(60, pow(2, Double(failures))))
                status = .retrying
            }
        }
    }
}
