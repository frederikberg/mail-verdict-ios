#if canImport(Security)
    import Foundation
    import PushEnvelope

    /// The one place that says where this phone's ways in are kept.
    public enum MVDeviceKeyStores {
        /// The Keychain, except in a debug build's fixture run (memory) and in a walk whose unsigned
        /// build the Keychain refuses (a file, as for its credential). Neither can happen in a build a
        /// person installs.
        public static func standard() -> any DeviceKeyStoring {
            #if DEBUG
                if MVFixtureLaunch.isEnabled() { return fixture }
                if MVWalkLaunch.isEnabled() { return WalkStore() }
            #endif
            return DeviceKeychain()
        }

        #if DEBUG
            public static let fixture = MemoryDeviceKeyStore()

            private struct WalkStore: DeviceKeyStoring {
                private var file: URL {
                    (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                        ?? FileManager.default.temporaryDirectory)
                        .appendingPathComponent("walk-device-keys.json")
                }

                func ring(serverOrigin: String) throws -> DeviceKeyRing {
                    guard let data = try? Data(contentsOf: file) else { return DeviceKeyRing() }
                    return try JSONDecoder().decode([String: DeviceKeyRing].self, from: data)[serverOrigin]
                        ?? DeviceKeyRing()
                }

                func save(_ ring: DeviceKeyRing, serverOrigin: String) throws {
                    try FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode([serverOrigin: ring]).write(to: file, options: .atomic)
                }

                func allRings() throws -> [DeviceKeyRing] {
                    guard let data = try? Data(contentsOf: file) else { return [] }
                    return Array(try JSONDecoder().decode([String: DeviceKeyRing].self, from: data).values)
                }
            }
        #endif
    }
#endif
