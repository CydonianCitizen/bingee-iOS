import Foundation
import Security

/// Stores the TMDB API Read Access Token in the device-only iOS Keychain,
/// excluded from iCloud backups and device-to-device transfers.
struct KeychainTokenStore: Sendable {
    private let service: String
    private let account: String

    init(
        service: String = "com.cydoniancitizen.bingee.tmdb",
        account: String = "read-access-token"
    ) {
        self.service = service
        self.account = account
    }

    static func sanitizeAndValidateFormat(_ rawToken: String) throws -> String {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw BingeeError.invalidTokenFormat
        }
        // TMDB API Read Access Tokens are JWT Bearer tokens (three dot-separated base64url segments).
        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3,
              segments.allSatisfy({ part in
                  let content = part.prefix { $0 != "=" }
                  let padding = part.dropFirst(content.count)
                  return !content.isEmpty && content.utf8.allSatisfy(isBase64URLByte)
                      && padding.count <= 2 && padding.allSatisfy { $0 == "=" }
              })
        else {
            throw BingeeError.invalidTokenFormat
        }
        return trimmed
    }

    private static func isBase64URLByte(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) // A-Z
            || (byte >= 0x61 && byte <= 0x7A) // a-z
            || (byte >= 0x30 && byte <= 0x39) // 0-9
            || byte == 0x2D // '-'
            || byte == 0x5F // '_'
    }

    func readToken() throws -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrSynchronizable: false,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let token = String(data: data, encoding: .utf8) else {
                return nil
            }
            return token
        case errSecItemNotFound:
            return nil
        default:
            throw BingeeError.keychainFailure(status)
        }
    }

    func saveToken(_ token: String) throws {
        let data = Data(token.utf8)
        let baseQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrSynchronizable: false,
            kSecAttrAccount: account
        ]
        let attributesToUpdate: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        // Update existing entry atomically so a failed write never destroys a previously saved token.
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw BingeeError.keychainFailure(updateStatus)
        }

        var addQuery = baseQuery
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw BingeeError.keychainFailure(addStatus)
        }
    }

    func deleteToken() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrSynchronizable: false,
            kSecAttrAccount: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BingeeError.keychainFailure(status)
        }
    }
}
