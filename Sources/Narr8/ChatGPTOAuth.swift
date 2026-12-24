import Foundation
import CryptoKit
import Security

enum ChatGPTError: LocalizedError {
    case browser, timeout, declined, invalid, missing, busy, keychain, remote, service, expired, registration

    var errorDescription: String? {
        switch self {
        case .browser: "Couldn’t start ChatGPT sign-in. Check your default browser."
        case .timeout: "Sign-in timed out. Please try again."
        case .declined: "ChatGPT plan access wasn’t granted. Approve plan usage with an eligible account to use this feature."
        case .invalid: "Narr8 couldn’t verify the ChatGPT sign-in. Please try again."
        case .missing: "Connect a ChatGPT account first."
        case .busy: "A ChatGPT account update is already in progress."
        case .keychain: "Narr8 couldn’t access the ChatGPT entry in your Mac’s Keychain."
        case .remote: "Signed out locally. Open ChatGPT Settings to confirm that Narr8’s access has been revoked."
        case .service: "Couldn’t reach the ChatGPT sign-in service. Please try again."
        case .expired: "The ChatGPT authorization expired. Sign in again."
        case .registration: "This ChatGPT registration is unavailable. Add your account again."
        }
    }
}

private final class AuthTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ChatGPTOAuth {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let registration = "dynamic_agent_client"
    private static let transport = AuthTransport()
    private static let session = URLSession(configuration: .ephemeral)

    struct Credentials: Codable {
        let access: String
        let refresh: String?
        let identity: String
        let expiration: Date
        let scopes: Set<String>
    }

    private struct Response: Decodable {
        var access_token: String
        var refresh_token: String?
        var id_token: String?
        var token_type: String
        var expires_in: TimeInterval
        var scope: String?
    }

    struct Proof {
        let state = random()
        let nonce = random()
        let verifier = random()

        private static func random() -> String {
            SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64URL }
        }

        func authorizationURL(host: String, client: String?, hint: String?, redirect: String) throws -> URL {
            var values = [
                "client_id": client ?? registration, "ext_agent_host_id": host,
                "response_type": "code", "redirect_uri": redirect, "resource": resource,
                "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
                "state": state, "nonce": nonce, "code_challenge_method": "S256",
                "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
            ]
            if client == nil { values["agent_name_hint"] = "Narr8" }
            else if let hint { values["id_token_hint"] = hint }
            guard let url = URL(string: issuer + "/api/accounts/authorize?" + form(values)) else {
                throw ChatGPTError.browser
            }
            return url
        }
    }

    static func exchange(_ grant: [String: String], client: String, previous: Credentials? = nil) async throws -> Credentials {
        var values = grant
        values["client_id"] = client
        values["resource"] = resource
        let data = try await request(issuer + "/api/accounts/oauth/token", fields: values)
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              !response.access_token.isEmpty, response.token_type.lowercased() == "bearer",
              response.expires_in > 0, let id = previous?.identity ?? response.id_token else {
            throw ChatGPTError.invalid
        }
        // A refresh keeps the verified identity from the initial code exchange.
        let scopes = response.scope.map { Set($0.split(separator: " ").map(String.init)) } ?? previous?.scopes ?? []
        guard scopes.contains("chatgpt.tokens.use.direct"), scopes.contains("resource.invoke") else {
            throw ChatGPTError.declined
        }
        return Credentials(access: response.access_token, refresh: response.refresh_token ?? previous?.refresh,
                           identity: id, expiration: Date().addingTimeInterval(response.expires_in), scopes: scopes)
    }

    static func revoke(_ refresh: String, client: String) async throws {
        struct Discovery: Decodable {
            let issuer: String
            let revocation_endpoint: String
        }
        for attempt in 0...1 {
            do {
                let data = try await request(issuer + "/.well-known/openid-configuration")
                let discovery = try JSONDecoder().decode(Discovery.self, from: data)
                guard discovery.issuer == issuer else { throw ChatGPTError.invalid }
                _ = try await request(discovery.revocation_endpoint, fields: [
                    "token": refresh, "token_type_hint": "refresh_token", "client_id": client
                ])
                return
            } catch {
                guard attempt == 0 else { throw ChatGPTError.remote }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func form(_ fields: [String: String]) -> String {
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    private static func request(_ endpoint: String, fields: [String: String]? = nil) async throws -> Data {
        guard let url = URL(string: endpoint), url.scheme == "https", url.host == "auth.openai.com",
              url.port == nil, url.user == nil, url.password == nil else { throw ChatGPTError.invalid }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        if let fields {
            request.httpMethod = "POST"
            request.httpBody = Data(form(fields).utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request, delegate: transport)
        guard data.count < 1_048_576, let response = response as? HTTPURLResponse else { throw ChatGPTError.invalid }
        guard response.statusCode == 200 else {
            let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            switch error {
            case "invalid_grant": throw ChatGPTError.expired
            case "invalid_client": throw ChatGPTError.registration
            case "access_denied": throw ChatGPTError.declined
            default: throw ChatGPTError.service
            }
        }
        return data
    }

    static func verify(_ token: String, client: String, nonce: String) async throws -> (subject: String, email: String?) {
        let jwks = try await request(issuer + "/.well-known/jwks.json")
        return try verify(token, client: client, nonce: nonce, jwks: jwks)
    }

    static func verify(_ token: String, client: String, nonce: String, jwks: Data) throws -> (subject: String, email: String?) {
        struct Header: Decodable { let alg, kid: String }
        struct JWK: Decodable {
            let kid, kty: String
            let n, e, alg, use: String?
            let key_ops: [String]?
        }
        struct KeySet: Decodable { let keys: [JWK] }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        let decoder = JSONDecoder()
        guard token.utf8.count <= 65_536, parts.count == 3,
              let raw = Data(base64URL: parts[0]), let header = try? decoder.decode(Header.self, from: raw),
              header.alg == "RS256", !header.kid.isEmpty,
              let matches = try? decoder.decode(KeySet.self, from: jwks).keys.filter({ $0.kid == header.kid }),
              matches.count == 1, let key = matches.first, key.kty == "RSA",
              key.alg == nil || key.alg == "RS256", key.use == nil || key.use == "sig",
              key.key_ops?.contains("verify") != false,
              let n = key.n, let e = key.e, let modulus = Data(base64URL: n), let exponent = Data(base64URL: e),
              let publicKey = rsaKey(modulus, exponent), let signature = Data(base64URL: parts[2]),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data(parts.prefix(2).joined(separator: ".").utf8) as CFData, signature as CFData, nil),
              let payload = Data(base64URL: parts[1]),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { throw ChatGPTError.invalid }

        let now = Date().timeIntervalSince1970
        let audience = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard claims["iss"] as? String == issuer, audience.contains(client),
              (audience.count == 1 && claims["azp"] == nil) || claims["azp"] as? String == client,
              let exp = claims["exp"] as? Double, let iat = claims["iat"] as? Double,
              exp > now - 5, iat <= now + 5, iat < exp,
              claims["nbf"] == nil || (claims["nbf"] as? Double ?? .infinity) <= now + 5,
              !nonce.isEmpty, claims["nonce"] as? String == nonce,
              let subject = claims["sub"] as? String, !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw ChatGPTError.invalid }
        return (subject, claims["email_verified"] as? Bool == true ? claims["email"] as? String : nil)
    }

    // Security.framework imports an RSA public key as a PKCS#1 DER sequence.
    private static func rsaKey(_ n: Data, _ e: Data) -> SecKey? {
        guard (256...1024).contains(n.count), n.first! >= 128, (1...4).contains(e.count) else { return nil }
        let exponent = e.reduce(0) { ($0 << 8) + Int($1) }
        guard (3...Int(Int32.max)).contains(exponent), !exponent.isMultiple(of: 2) else { return nil }
        func wrap(_ tag: UInt8, _ data: Data) -> Data {
            let size = data.count
            if size < 128 { return Data([tag, UInt8(size)]) + data }
            return Data([tag, 0x82, UInt8(size >> 8), UInt8(size & 0xff)]) + data
        }
        let der = wrap(0x30, wrap(0x02, Data([0]) + n) + wrap(0x02, e.first! >= 128 ? Data([0]) + e : e))
        let attributes = [kSecAttrKeyClass: kSecAttrKeyClassPublic, kSecAttrKeyType: kSecAttrKeyTypeRSA]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL: some StringProtocol) {
        let string = String(base64URL).replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
        self.init(base64Encoded: string + String(repeating: "=", count: (4 - string.count % 4) % 4))
    }
}
