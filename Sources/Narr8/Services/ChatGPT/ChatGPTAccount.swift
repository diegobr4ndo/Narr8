import Foundation
import Observation
import Security

/// OpenAI's public client flow for local and open-source apps. The returned
/// credentials are scoped to Responses API usage, never sent to a voice service.
@MainActor @Observable
final class ChatGPTAccount {
    struct Profile: Identifiable {
        let id: String
        let label: String
    }

    private struct Registration: Codable {
        let id: String
        var subject: String?
        var email: String?
        var tokens: ChatGPTOAuth.Credentials?
    }

    private struct Book: Codable {
        var entries: [Registration] = []
        var activeID: String?

        var active: Registration? {
            entries.first { $0.id == activeID }
        }

        mutating func choose(_ profile: Registration) {
            if let index = entries.firstIndex(where: { $0.id == profile.id }) {
                entries[index] = profile
            } else {
                entries.append(profile)
            }
            activeID = profile.id
        }
    }

    private var book = Book()
    private var needsReload = false
    private var callback: ChatGPTCallback?
    private var refreshing: Task<String, Error>?
    private(set) var busy = false
    var activeID: String? { book.activeID }
    var connected: Bool { book.active?.tokens != nil }
    var email: String? { book.active?.email }
    var profiles: [Profile] {
        book.entries.enumerated().map { index, item in
            Profile(id: item.id, label: "\(index + 1) · \(item.email ?? "ChatGPT account")")
        }
    }

    init() {
        do { book = try Self.load() }
        catch { needsReload = true }
    }

    func select(id: String) throws {
        try prepare()
        guard let entry = book.entries.first(where: { $0.id == id }) else { throw ChatGPTError.missing }
        try save(entry)
    }

    func cancelSignIn() { callback?.cancel() }

    func signIn() async throws {
        try prepare()
        try await authorize(book.active)
    }

    func addAccount() async throws {
        try prepare()
        try await authorize(nil)
    }

    private func prepare() throws {
        guard !busy, refreshing == nil else { throw ChatGPTError.busy }
        if needsReload {
            book = try Self.load()
            needsReload = false
        }
    }

    private func authorize(_ existing: Registration?) async throws {
        busy = true
        defer { busy = false; callback = nil }
        let host = Self.hostID()
        let proof = ChatGPTOAuth.Proof()
        let browser = ChatGPTCallback()
        callback = browser
        let response = try await browser.open(state: proof.state) { redirect in
            try proof.authorizationURL(host: host, client: existing?.id, hint: existing?.tokens?.identity, redirect: redirect)
        }
        callback = nil
        guard let client = response.clientID ?? existing?.id, !client.isEmpty,
              client != ChatGPTOAuth.registration, existing == nil || client == existing?.id else {
            throw ChatGPTError.invalid
        }
        var entry = book.entries.first { $0.id == client } ?? Registration(id: client)
        // Preserve a new registration for a retry if its short-lived code has expired.
        // A pending registration never displaces a previously selected profile.
        if !book.entries.contains(where: { $0.id == client }) {
            var updated = book
            updated.entries.append(entry)
            if updated.activeID == nil { updated.activeID = client }
            try persist(updated)
        }
        let tokens = try await ChatGPTOAuth.exchange([
            "grant_type": "authorization_code", "code": response.code,
            "code_verifier": proof.verifier, "redirect_uri": response.redirectURI
        ], client: client)
        let identity = try await ChatGPTOAuth.verify(tokens.identity, client: client, nonce: proof.nonce)
        guard entry.subject == nil || entry.subject == identity.subject else { throw ChatGPTError.invalid }
        try Task.checkCancellation()
        entry.subject = identity.subject
        entry.email = identity.email
        entry.tokens = tokens
        try save(entry)
    }

    func accessToken() async throws -> String {
        if let refreshing { return try await refreshing.value }
        try prepare()
        guard var entry = book.active, let tokens = entry.tokens else { throw ChatGPTError.missing }
        if tokens.expiration.timeIntervalSinceNow > 60 { return tokens.access }
        guard let refresh = tokens.refresh else {
            entry.tokens = nil
            try save(entry)
            throw ChatGPTError.expired
        }
        // All callers join one in-flight refresh so the same token is never rotated twice.
        let task = Task<String, Error> {
            do {
                let updated = try await ChatGPTOAuth.exchange([
                    "grant_type": "refresh_token", "refresh_token": refresh
                ], client: entry.id, previous: tokens)
                entry.tokens = updated
                try save(entry)
                return updated.access
            } catch let error as ChatGPTError {
                switch error {
                case .expired, .declined, .registration:
                    entry.tokens = nil
                    try save(entry)
                default: break
                }
                throw error
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    func signOut() async throws {
        if let refreshing { _ = try? await refreshing.value }
        try prepare()
        guard var entry = book.active else { return }
        busy = true
        defer { busy = false }
        var confirmed = true
        if let refresh = entry.tokens?.refresh {
            do { try await ChatGPTOAuth.revoke(refresh, client: entry.id) }
            catch { confirmed = false }
        }
        entry.tokens = nil
        try save(entry)
        if !confirmed { throw ChatGPTError.remote }
    }

    private static func hostID() -> String {
        let defaults = UserDefaults.standard
        let key = "chatGPT.installation"
        if let value = defaults.string(forKey: key) { return value }
        let value = "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(value, forKey: key)
        return value
    }

    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "Narr8.ChatGPT",
        kSecAttrAccount as String: "registrations"
    ]

    private static func load() throws -> Book {
        var query = item
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return Book() }
        guard status == errSecSuccess, let data = result as? Data,
              let book = try? JSONDecoder().decode(Book.self, from: data) else { throw ChatGPTError.keychain }
        return book
    }

    private func save(_ entry: Registration) throws {
        var updated = book
        updated.choose(entry)
        try persist(updated)
    }

    private func persist(_ updated: Book) throws {
        let data = try JSONEncoder().encode(updated)
        let fields = [kSecValueData as String: data]
        let status = SecItemUpdate(Self.item as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            var item = Self.item
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Narr8 · ChatGPT"
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ChatGPTError.keychain }
        } else if status != errSecSuccess { throw ChatGPTError.keychain }
        book = updated
    }
}
