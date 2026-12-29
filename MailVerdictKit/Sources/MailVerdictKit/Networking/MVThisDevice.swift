import Foundation

/// What this phone is called wherever devices are listed: Security, the notification devices and the
/// server's sign-ins. One name for all of them, begun with the model: iOS tells an app only "iPhone",
/// and two of those in one list cannot be told apart.
public enum MVThisDevice {
    private static let key = "thisDeviceName"

    /// The hardware's own name for itself ("iPhone18,1"); a simulator says which one it stands for.
    public static let hardware: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()

    public static func name(identifier: String = hardware, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: key) ?? model(identifier)
    }

    /// The person gave it another name, in whichever list.
    public static func remember(_ name: String, defaults: UserDefaults = .standard) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { defaults.set(name, forKey: key) }
    }

    static func model(_ identifier: String) -> String {
        if let known = models[identifier] { return known }
        return identifier.hasPrefix("iPad") ? "iPad" : "iPhone"
    }

    private static let models = [
        "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd generation)", "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max", "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13", "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,6": "iPhone SE (3rd generation)", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e", "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
    ]
}

extension MVApiClient {
    /// This phone's row in Security, for a name given in another list.
    public func renameThisSetUpDevice(to name: String) async throws {
        guard let own = try await listSetUpDevices().first(where: \.current), own.label != name else { return }
        try await renameSetUpDevice(id: own.id, label: name)
    }
}
