import Foundation
import Observation

/// Picking an event's guests: every pick and every removal reaches the event at once, so however
/// the person leaves (Done, Back, a swipe down) what they picked is on it. A removed guest comes
/// back with Undo, and an address still in the field when Done is pressed is added, not dropped.
/// Nothing is mailed here: that is asked when the event is saved.
@Observable
@MainActor
public final class MVGuestPicker {
    /// A guest just removed and where they stood.
    public struct Removed: Equatable, Sendable {
        public let guest: MVEventForm.Guest
        public let index: Int
    }

    public private(set) var guests: [MVEventForm.Guest]
    public private(set) var removed: Removed?
    private let onChange: ([MVEventForm.Guest]) -> Void

    public init(guests: [MVEventForm.Guest], onChange: @escaping ([MVEventForm.Guest]) -> Void) {
        self.guests = guests
        self.onChange = onChange
    }

    /// What was typed, when it reads as an address none of `known` (the suggestions shown) holds.
    public static func typedAddress(_ query: String, known: [String]) -> String? {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.contains("@"), text.contains("."), !text.contains(" "),
            !known.contains(where: { $0.lowercased() == text.lowercased() })
        else { return nil }
        return text
    }

    public func add(_ guest: MVEventForm.Guest) {
        removed = nil
        guard !guests.contains(where: { $0.id == guest.id }) else { return }
        guests.append(guest)
        onChange(guests)
    }

    public func remove(_ guest: MVEventForm.Guest) {
        guard let index = guests.firstIndex(where: { $0.id == guest.id }) else { return }
        guests.remove(at: index)
        removed = Removed(guest: guest, index: index)
        onChange(guests)
    }

    public func undoRemoval() {
        guard let removed else { return }
        self.removed = nil
        guard !guests.contains(where: { $0.id == removed.guest.id }) else { return }
        guests.insert(removed.guest, at: min(removed.index, guests.count))
        onChange(guests)
    }

    /// Done: an address still in the field is added before the picker goes. Answers whether it
    /// was, so the field can be emptied.
    @discardableResult
    public func finish(query: String, known: [String]) -> Bool {
        guard let typed = Self.typedAddress(query, known: known) else { return false }
        add(MVEventForm.Guest(email: typed))
        return true
    }
}
