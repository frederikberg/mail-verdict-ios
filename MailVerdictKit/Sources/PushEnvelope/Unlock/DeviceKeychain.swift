#if canImport(Security)
    import Foundation
    import Security

    /// The Keychain home of the device keys: this device only, readable after the first unlock, in
    /// the access group the app shares with the notification extension. The extension unlocks the
    /// server while the phone is locked, which an item readable only on an unlocked phone would not
    /// allow, and the secret never leaves in a backup or through iCloud.
    ///
    /// The app is the only writer; the extension only reads.
    public struct DeviceKeychain: DeviceKeyStoring {
        private static let service = "mailverdict.device"

        public init() {}

        public func ring(serverOrigin: String) throws -> DeviceKeyRing {
            var query = Self.query(serverOrigin)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return DeviceKeyRing() }
            guard status == errSecSuccess, let data = result as? Data else {
                throw PushKeychain.KeychainError(status: status)
            }
            return try JSONDecoder().decode(DeviceKeyRing.self, from: data)
        }

        /// Updates in place and adds only what is not there, so no moment exists in which the only
        /// copy of a secret is deleted and its successor not yet written.
        public func save(_ ring: DeviceKeyRing, serverOrigin: String) throws {
            let data = try JSONEncoder().encode(ring)
            var status = SecItemUpdate(
                Self.query(serverOrigin) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if status == errSecItemNotFound {
                var item = Self.query(serverOrigin)
                item[kSecValueData as String] = data
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw PushKeychain.KeychainError(status: status) }
        }

        public func allRings() throws -> [DeviceKeyRing] {
            var query = Self.query(nil)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitAll
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return [] }
            guard status == errSecSuccess else { throw PushKeychain.KeychainError(status: status) }
            return ((result as? [Data]) ?? []).compactMap { try? JSONDecoder().decode(DeviceKeyRing.self, from: $0) }
        }

        private static func query(_ serverOrigin: String?) -> [String: Any] {
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccessGroup as String: PushKeychain.accessGroup,
                kSecAttrSynchronizable as String: false,
            ]
            query[kSecAttrAccount as String] = serverOrigin
            return query
        }
    }
#endif
