import AppIntents
import Foundation
import MailVerdictKit
import UIKit

// New Message, New Assistant Chat and Open Tickets, and `land(on:)` every action here uses, are in `SharedIntents/`.

struct OpenSearchIntent: AppIntent {
    static var title: LocalizedStringResource { "Search Mail" }
    static var description: IntentDescription { IntentDescription("Open search in MailVerdict.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .search)
    }
}

struct OpenOrdersAndTicketsIntent: AppIntent {
    static var title: LocalizedStringResource { "Orders & Tickets" }
    static var description: IntentDescription { IntentDescription("Show all orders and tickets.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .orders(OrderViewState()))
    }
}

struct OpenTicketsIntent: AppIntent {
    static var title: LocalizedStringResource { "Tickets" }
    static var description: IntentDescription { IntentDescription("Show the ticket timeline at today.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .orders(OrderViewState(kind: .tickets)))
    }
}

struct OpenOpenOrdersIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Orders" }
    static var description: IntentDescription { IntentDescription("Show only the orders still open.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .orders(OrderViewState(kind: .orders, open: true)))
    }
}

// The calendar and contacts shortcuts. An app's App Shortcuts are fixed at build time, so New
// Event and New Contact are listed for everyone; where the areas do not show, a run opens the
// set-up page or says the server does not offer them (`MVShell.areaShortcutFallback`). Open
// Calendar stays out of the Shortcuts app and Spotlight (`isDiscoverable`), within Apple's ten.

struct NewEventIntent: AppIntent {
    static var title: LocalizedStringResource { "New Event" }
    static var description: IntentDescription { IntentDescription("Add an event to your calendar.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .newEvent)
    }
}

struct OpenCalendarIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Calendar" }
    static var description: IntentDescription { IntentDescription("Show your calendar.") }
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .openCalendar)
    }
}

struct NewContactIntent: AppIntent {
    static var title: LocalizedStringResource { "New Contact" }
    static var description: IntentDescription { IntentDescription("Add someone to your contacts.") }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .newContact)
    }
}

/// One unified view, chosen when the shortcut is built.
struct OpenUnifiedViewIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Unified View" }
    static var description: IntentDescription { IntentDescription("Open a unified mail view.") }

    @Parameter(title: "Unified View")
    var view: UnifiedViewEntity

    init() {}

    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        land(on: .list(.unified(viewId: view.id, name: view.name)))
    }
}

/// A unified view as the Shortcuts app sees it.
struct UnifiedViewEntity: AppEntity, Identifiable, Hashable {
    let id: UUID
    let name: String
    let emoji: String?

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Unified View" }
    static var defaultQuery: UnifiedViewEntityQuery { UnifiedViewEntityQuery() }

    var displayRepresentation: DisplayRepresentation {
        let label = [emoji, name].compactMap { $0 }.joined(separator: " ")
        return DisplayRepresentation(title: "\(label)")
    }
}

/// Reads through its own client: Shortcuts asks while the app's connection may not exist.
struct UnifiedViewEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [UnifiedViewEntity] {
        let wanted = Set(identifiers)
        return await allViews().filter { wanted.contains($0.id) }
    }

    func suggestedEntities() async throws -> [UnifiedViewEntity] {
        await allViews()
    }

    @MainActor
    private func allViews() async -> [UnifiedViewEntity] {
        guard let client = MVKeychainCredentialStore().signedInClient(deviceName: UIDevice.current.name),
            let views = try? await client.listUnifiedFolders()
        else { return [] }
        return views.map { UnifiedViewEntity(id: $0.id, name: $0.unifiedName, emoji: $0.emoji) }
    }
}

/// What Siri, Spotlight and the Shortcuts app offer without the user building anything first.
/// Every phrase has to contain `\(.applicationName)`; one without it is rejected at build time on
/// Apple hardware only.
struct MailVerdictShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NewMessageIntent(),
            phrases: ["New message in \(.applicationName)", "New \(.applicationName) message"],
            shortTitle: "New Message", systemImageName: "square.and.pencil")
        AppShortcut(
            intent: NewAssistantChatIntent(),
            phrases: ["New assistant chat in \(.applicationName)", "New \(.applicationName) assistant chat"],
            shortTitle: "New Assistant Chat", systemImageName: "sparkles")
        AppShortcut(
            intent: OpenOpenTicketsIntent(),
            phrases: ["Open tickets in \(.applicationName)", "\(.applicationName) open tickets"],
            shortTitle: "Open Tickets", systemImageName: "ticket")
        AppShortcut(
            intent: OpenTicketsIntent(),
            phrases: ["Tickets in \(.applicationName)", "\(.applicationName) tickets"],
            shortTitle: "Tickets", systemImageName: "calendar")
        AppShortcut(
            intent: OpenOpenOrdersIntent(),
            phrases: ["Open orders in \(.applicationName)", "\(.applicationName) open orders"],
            shortTitle: "Open Orders", systemImageName: "shippingbox")
        AppShortcut(
            intent: OpenOrdersAndTicketsIntent(),
            phrases: ["Orders and tickets in \(.applicationName)", "\(.applicationName) orders and tickets"],
            shortTitle: "Orders & Tickets", systemImageName: "tray.full")
        AppShortcut(
            intent: OpenUnifiedViewIntent(),
            phrases: ["Open a unified view in \(.applicationName)", "\(.applicationName) unified view"],
            shortTitle: "Unified View", systemImageName: "tray.2")
        AppShortcut(
            intent: OpenSearchIntent(),
            phrases: ["Search \(.applicationName)", "\(.applicationName) search"],
            shortTitle: "Search Mail", systemImageName: "magnifyingglass")
        AppShortcut(
            intent: NewEventIntent(),
            phrases: ["New event in \(.applicationName)", "New \(.applicationName) event"],
            shortTitle: "New Event", systemImageName: "calendar.badge.plus")
        AppShortcut(
            intent: NewContactIntent(),
            phrases: ["New contact in \(.applicationName)", "New \(.applicationName) contact"],
            shortTitle: "New Contact", systemImageName: "person.crop.circle.badge.plus")
    }
}
