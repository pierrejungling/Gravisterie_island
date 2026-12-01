// SPDX-License-Identifier: MIT
// The cloud endpoints are Bambu Lab's own, unpublished; their shape follows the MIT-licensed
// ha-bambulab project (github.com/greghesp/ha-bambulab).
import Foundation
import Security

/// A signed-in Bambu account: the token Bambu hands out, never the password.
public struct BambuSession: Codable, Equatable, Sendable {
    var email: String
    var token: String
    /// The name the account goes by on the message broker, "u_123".
    var username: String
}

struct BambuDevice: Equatable, Identifiable, Sendable {
    var id: String  // the serial number
    var name: String
    var model: String
    var online: Bool
    /// The printer's own code, for its camera on the local network. Never written down.
    var accessCode: String?
}

enum BambuError: Error, Equatable {
    case wrongCode, expiredCode, secondFactor, signedOut, blocked
    case failed(Int)

    var message: String {
        switch self {
        case .wrongCode: "Ce code n'est pas le bon. Vérifie-le dans le mail de Bambu Lab."
        case .expiredCode: "Ce code a expiré. Demande-en un nouveau."
        case .secondFactor:
            "Ton compte demande une double vérification que l'île ne gère pas encore."
        case .signedOut: "Bambu Lab ne reconnaît plus la connexion. Reconnecte-toi."
        case .blocked: "Bambu Lab a refusé la demande de l'île (protection anti-robots)."
        case .failed(let status): "Bambu Lab n'a pas répondu comme prévu (erreur \(status))."
        }
    }
}

/// The few calls the island makes to Bambu Lab's cloud. It says who it is, and keeps no cookies.
struct BambuCloud: Sendable {
    static let broker = "us.mqtt.bambulab.com"  // everywhere but China
    private static let base = "https://api.bambulab.com/v1"

    private func call(_ path: String, token: String? = nil, body: [String: String]? = nil) async throws
        -> (status: Int, json: [String: Any])
    {
        var request = URLRequest(url: URL(string: Self.base + path)!)
        request.timeoutInterval = 15
        request.setValue("GravisterieIsland/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 403, json == nil { throw BambuError.blocked }
        if status == 401 || status == 403, token != nil { throw BambuError.signedOut }
        return (status, json ?? [:])
    }

    /// Has Bambu Lab mail a one-time sign-in code.
    func sendCode(to email: String) async throws {
        let reply = try await call("/user-service/user/sendemail/code", body: ["email": email, "type": "codeLogin"])
        guard reply.status == 200 else { throw BambuError.failed(reply.status) }
    }

    func signIn(email: String, code: String) async throws -> BambuSession {
        let reply = try await call("/user-service/user/login", body: ["account": email, "code": code])
        if reply.status == 400 {
            switch reply.json["code"] as? Int {
            case 1: throw BambuError.expiredCode
            case 2: throw BambuError.wrongCode
            default: throw BambuError.failed(400)
            }
        }
        guard reply.status == 200 else { throw BambuError.failed(reply.status) }
        guard let token = reply.json["accessToken"] as? String, !token.isEmpty else {
            throw reply.json["loginType"] as? String == "tfa" ? BambuError.secondFactor : .failed(reply.status)
        }
        var username = Self.username(inToken: token)
        if username == nil {
            let preference = try await call("/design-user-service/my/preference", token: token)
            username = (preference.json["uid"] as? NSNumber).map { "u_\($0)" }
        }
        guard let username else { throw BambuError.failed(reply.status) }
        return BambuSession(email: email, token: token, username: username)
    }

    /// The account's printers, each with its local access code, held in memory only.
    func devices(_ account: BambuSession) async throws -> [BambuDevice] {
        let reply = try await call("/iot-service/api/user/bind", token: account.token)
        guard reply.status == 200, let list = reply.json["devices"] as? [[String: Any]] else {
            throw BambuError.failed(reply.status)
        }
        return list.compactMap { entry in
            guard let id = entry["dev_id"] as? String else { return nil }
            return BambuDevice(
                id: id, name: entry["name"] as? String ?? "Imprimante",
                model: entry["dev_product_name"] as? String ?? "", online: entry["online"] as? Bool ?? false,
                accessCode: entry["dev_access_code"] as? String)
        }
    }

    /// The picture of the printer's latest print job, as Bambu's cloud keeps it.
    func cover(of device: String, _ account: BambuSession) async -> Data? {
        guard let reply = try? await call("/user-service/my/tasks?limit=20", token: account.token),
            let hits = reply.json["hits"] as? [[String: Any]],
            let address = hits.first(where: { $0["deviceId"] as? String == device })?["cover"] as? String,
            let url = URL(string: address), url.scheme == "https"
        else { return nil }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: url),
            (response as? HTTPURLResponse)?.statusCode == 200, data.count < 8_000_000
        else { return nil }
        return data
    }

    static func username(inToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return json["username"] as? String
    }
}

/// Where the session is kept: the Mac's keychain.
public struct BambuSessionStore: Sendable {
    var load: @Sendable () -> BambuSession?
    var save: @Sendable (BambuSession?) -> Void

    public static let keychain: BambuSessionStore = {
        @Sendable func item() -> [CFString: Any] {
            [
                kSecClass: kSecClassGenericPassword, kSecAttrService: "be.gravisterie.island.bambu",
                kSecAttrAccount: "session",
            ]
        }
        return BambuSessionStore(
            load: {
                var query = item()
                query[kSecReturnData] = true
                var result: AnyObject?
                guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
                else { return nil }
                return try? JSONDecoder().decode(BambuSession.self, from: data)
            },
            save: { account in
                SecItemDelete(item() as CFDictionary)
                guard let account, let data = try? JSONEncoder().encode(account) else { return }
                var add = item()
                add[kSecValueData] = data
                SecItemAdd(add as CFDictionary, nil)
            })
    }()
}
