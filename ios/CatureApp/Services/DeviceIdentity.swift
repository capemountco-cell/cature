import Foundation
import Security

/// The private identity this iPhone uses for shared albums, so no email address is needed.
///
/// A random UUID and a 32-byte secret, made once and kept in the Keychain on this device only.
/// They are never shown. The server knows the device by `<uuid>@device.cature.invalid`, an address
/// that cannot receive mail, and the secret is its password.
struct DeviceIdentity: Equatable {
    static let domain = "device.cature.invalid"
    private static let service = "com.cature.camera.device-identity"
    private static let account = "shared-albums"

    let id: UUID
    let secret: String

    var email: String { "\(id.uuidString.lowercased())@\(DeviceIdentity.domain)" }

    static func isDeviceAddress(_ email: String?) -> Bool {
        email?.lowercased().hasSuffix("@" + domain) ?? false
    }

    /// The stored identity, or a new one saved now.
    static func loadOrCreate() throws -> DeviceIdentity {
        if let existing = load() { return existing }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw BackendError.message("This iPhone couldn't create a secure identity. Try again.")
        }
        let secret = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let identity = DeviceIdentity(id: UUID(), secret: secret)
        try save(identity)
        return identity
    }

    static func load() -> DeviceIdentity? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = UUID(uuidString: parts[0]), parts[1].count == 43 else { return nil }
        return DeviceIdentity(id: id, secret: parts[1])
    }

    /// Forgets the identity, after the account behind it has been deleted.
    static func remove() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private static func save(_ identity: DeviceIdentity) throws {
        SecItemDelete(baseQuery as CFDictionary)
        var item = baseQuery
        item[kSecValueData as String] = Data("\(identity.id.uuidString)|\(identity.secret)".utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw BackendError.message("This iPhone couldn't save its sharing identity. Try again.")
        }
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
