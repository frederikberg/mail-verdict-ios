import Foundation

/// Cold launch restores `[Mailboxes, last List]`, never a reader — the same shape Apple Mail
/// itself restores to (a Back chevron to Mailboxes from the list, never from deeper). The root
/// (Mailboxes) is never itself a `Route` case, so the persisted array is everything pushed
/// *after* it.
public enum MVPersistedPath {
    private static let key = "navigationPath"

    /// Already sanitized for cold launch — a caller never needs to repeat the reader-stripping
    /// rule itself. `areasAreReachable` is what the shell remembers from the last run, so a path
    /// into the calendar or contacts comes back only to a person who still has them.
    public static func load(from defaults: UserDefaults, areasAreReachable: Bool) -> [Route] {
        guard let data = defaults.data(forKey: key),
            let routes = try? JSONDecoder().decode([Route].self, from: data)
        else {
            return []
        }
        return sanitizedForColdLaunch(routes, areasAreReachable: areasAreReachable)
    }

    /// Saves the sanitized form, so a relaunch mid-session (a crash, a background eviction) finds
    /// exactly what a deliberate quit-and-relaunch would have.
    public static func save(_ routes: [Route], areasAreReachable: Bool, to defaults: UserDefaults) {
        let sanitized = sanitizedForColdLaunch(routes, areasAreReachable: areasAreReachable)
        guard let data = try? JSONEncoder().encode(sanitized) else { return }
        defaults.set(data, forKey: key)
    }

    /// Internal, not private, so the "never a reader" rule itself has its own direct test rather
    /// than only being exercised through `UserDefaults` round-tripping. A path is cut at the first
    /// destination of an area that is not reachable, so a person without the calendar and
    /// contacts areas never has one restored.
    static func sanitizedForColdLaunch(_ routes: [Route], areasAreReachable: Bool) -> [Route] {
        let cutIndex = routes.firstIndex(where: {
            if case .reader = $0 { return true }
            return !areasAreReachable && $0.isCalendarOrContacts
        })
        return cutIndex.map { Array(routes[..<$0]) } ?? routes
    }
}
