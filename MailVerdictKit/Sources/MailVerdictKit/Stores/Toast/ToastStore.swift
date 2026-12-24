import Foundation
import Observation

public enum MVToastVariant: Sendable, Equatable {
    case info, success, warning, error
}

/// One toast — `duration == 0` means persistent, dismissed only by its own ✕ or an explicit
/// `dismiss(id:)` call. `action`/`actionTitle` are both `nil` or both set; there is at most one
/// action button.
public struct MVToast: Identifiable, Sendable {
    public let id: UUID
    public let variant: MVToastVariant
    public let message: String
    public let duration: TimeInterval
    public let actionTitle: String?
    public let action: (@Sendable () -> Void)?
    /// When what the toast tells of happened, `nil` for the moment it is shown. The duration is
    /// counted from then: a toast shown late (once a sheet that said it first has closed, or after
    /// a refusal it waited behind) stands only for the time left, and not at all once that passed.
    public let at: Date?

    public init(
        id: UUID = UUID(), variant: MVToastVariant, message: String, duration: TimeInterval = 5,
        actionTitle: String? = nil, action: (@Sendable () -> Void)? = nil, at: Date? = nil
    ) {
        self.id = id
        self.variant = variant
        self.message = message
        self.duration = duration
        self.actionTitle = actionTitle
        self.action = action
        self.at = at
    }

    /// How long Undo is offered after an action that can be taken back, counted from the action:
    /// an add, a move, an answer or "Not now" in the invitations list, a line added to a contact.
    public static let undoSeconds: TimeInterval = 10

    /// A warning or an error the person closes themselves: a refusal, which a lesser toast never
    /// replaces.
    public var isRefusal: Bool { duration == 0 && (variant == .warning || variant == .error) }

    /// What VoiceOver says as the toast appears: the message, then its button's word, as the
    /// Android client's screen reader reads a message and its action ("Event deleted. Undo.").
    public var spoken: String {
        guard let actionTitle else { return message }
        let ending = message.hasSuffix(".") ? "" : "."
        return "\(message)\(ending) \(actionTitle)."
    }
}

/// The root toast host's state — one current toast at a time, the latest call replacing whatever
/// was showing, except that a refusal stays until it is closed: a toast that is not a refusal,
/// arriving meanwhile, waits behind it (the latest such one) and shows once it is closed, for
/// what is left of its time. `Observation`, not `Combine`: part of the Swift toolchain rather
/// than an Apple SDK, so this compiles and is tested on Linux the same as every other store in
/// this package.
@Observable
@MainActor
public final class MVToastStore {
    public private(set) var current: MVToast?

    private var dismissTask: Task<Void, Never>?
    /// The toast waiting behind a refusal, with the moment it counts from.
    private var waiting: (toast: MVToast, at: Date)?
    private let now: () -> Date

    /// VoiceOver is running: a toast with an action stands `assistiveStretch` times as long, since
    /// reaching its button by swiping takes far longer than a tap. Set by the app.
    public var assistiveTechnologyRunning = false
    public static let assistiveStretch: Double = 3
    @ObservationIgnored private var announced: UUID?

    public init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    public func show(_ toast: MVToast) {
        let at = toast.at ?? now()
        if let current, current.isRefusal, !toast.isRefusal {
            waiting = (toast, at)
            return
        }
        present(toast, from: at)
    }

    /// Shows `toast` for what is left of its duration counted from `at`; a toast whose time has
    /// passed is not shown and replaces nothing.
    private func present(_ toast: MVToast, from at: Date) {
        let stretch = assistiveTechnologyRunning && toast.action != nil ? Self.assistiveStretch : 1
        let left = toast.duration * stretch - now().timeIntervalSince(at)
        guard toast.duration == 0 || left > 0 else { return }
        dismissTask?.cancel()
        current = toast
        guard toast.duration > 0 else { return }

        let id = toast.id
        let nanoseconds = UInt64(left * 1_000_000_000)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.dismiss(id: id)
        }
    }

    /// Whether the toast `id` is still to be said aloud: true once per toast, so several overlays
    /// over one store (one under a sheet, one on it) say it once.
    public func claimAnnouncement(_ id: UUID) -> Bool {
        guard announced != id else { return false }
        announced = id
        return true
    }

    /// A no-op if a different (newer) toast is already showing — a delayed timer firing for a
    /// toast that was already replaced must never dismiss the one that replaced it. A toast that
    /// waited behind the one closed shows now.
    public func dismiss(id: UUID) {
        if waiting?.toast.id == id { waiting = nil }
        guard current?.id == id else { return }
        dismissTask?.cancel()
        dismissTask = nil
        current = nil
        guard let next = waiting else { return }
        waiting = nil
        present(next.toast, from: next.at)
    }
}
