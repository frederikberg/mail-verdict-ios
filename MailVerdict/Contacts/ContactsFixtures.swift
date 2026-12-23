import Foundation
import MailVerdictKit
import UIKit

#if DEBUG

    /// The contacts screens' fixture data: the corpus's address book through the real API client and
    /// the fixture table, plus the server states the table cannot express (a first read under way,
    /// a server that cannot be reached, one that refuses, an empty book), chosen by the screenshot
    /// id this launch was asked for, before the screen first reads anything.
    enum ContactsFixtures {
        /// Set by each screen's own `.task`, so a screenshot's `prepare` finds the instance on screen.
        @MainActor static weak var activePersonStore: MVPersonStore?
        @MainActor static weak var activeFormStore: MVContactFormStore?
        @MainActor static weak var activeSelection: MVContactsSelection?

        static let lenaId = CalendarContactsFixtureCorpus.lenaContactId
        static let readOnlyId = CalendarContactsFixtureCorpus.sharedContactId
        static let tomEmail = "tom.webster@example.co.uk"

        @MainActor
        static func backendAndStorage(apiClient: MVApiClient) -> (any MVContactsBackend, any MVContactsCopyStorage) {
            let corpus = CalendarContactsFixtureCorpus.make()
            // Every state draws the contact with a photo, so its picture is served in each.
            registerPhoto()
            let saved = MVContactsCopy(
                contacts: corpus.contacts, groups: corpus.groups, addressbooks: corpus.addressbooks,
                completedAt: Date().addingTimeInterval(-2 * 60 * 60))
            switch MVFixtureLaunch.targetScreenId() {
            case "k1-loading":
                return (
                    MVContactsFixtureBackend(corpus: corpus, behaviour: .firstPageThenWaiting(pageSize: 7)),
                    MVMemoryContactsCopy()
                )
            case "k1-offline", "s1-contacts-offline":
                return (MVContactsFixtureBackend(corpus: corpus, behaviour: .unreachable), MVMemoryContactsCopy(saved))
            case "k1-failed":
                return (MVContactsFixtureBackend(corpus: corpus, behaviour: .failing), MVMemoryContactsCopy(saved))
            case "k4-4":
                return (MVContactsFixtureBackend(corpus: corpus, behaviour: .empty), MVMemoryContactsCopy())
            default:
                registerRoutes()
                return (apiClient, MVMemoryContactsCopy())
            }
        }

        /// The corpus's contact routes, the recent correspondents a search for "web" finds, and the
        /// newest mail with a person.
        static func registerRoutes() {
            CalendarContactsFixtureCorpus.register(now: CalendarFixtures.now)
            let encoder = JSONEncoder.mvDefault
            let recent = [
                ContactSearchHitOut(
                    contactId: nil, name: "Webhosting Nordwind", email: "billing@nordwind.example.com",
                    source: "recent",
                    lastExchangedAt: Date().addingTimeInterval(-50 * 24 * 60 * 60)),
                ContactSearchHitOut(
                    contactId: nil, name: "Tom Webster", email: tomEmail, source: "recent",
                    lastExchangedAt: Date().addingTimeInterval(-9 * 24 * 60 * 60)),
            ]
            let recentData = (try? encoder.encode(recent)) ?? Data()
            MVFixtureURLProtocol.register(method: "GET", path: "/api/contacts/search") { recentData }
            // Each person's page shows their own mail: Lena's two addresses each find theirs, and
            // anyone else's finds none.
            let mailByAddress = mailWithLena().mapValues { (try? encoder.encode($0)) ?? Data() }
            let noMail = (try? encoder.encode(searchResponse([], query: "", total: 0))) ?? Data()
            MVFixtureURLProtocol.registerAnswering(method: "GET", path: "/api/search") { url in
                queryValues(url, "q").lazy.compactMap { mailByAddress[$0.lowercased()] }.first ?? noMail
            }
            // The row of faces: the contacts last mailed with, newest first.
            let corpus = CalendarContactsFixtureCorpus.make()
            let recentIds = [
                lenaId, CalendarContactsFixtureCorpus.photoContactId, CalendarContactsFixtureCorpus.claraContactId,
                CalendarContactsFixtureCorpus.felixContactId,
            ]
            let recentContacts = RecentContactsResponse(
                contacts: recentIds.enumerated().compactMap { index, id in
                    corpus.contacts.first { $0.id == id }.map {
                        RecentContactOut(
                            contact: $0, lastExchangedAt: Date().addingTimeInterval(TimeInterval(-index * 7200)))
                    }
                })
            let recentContactsData = (try? encoder.encode(recentContacts)) ?? Data()
            MVFixtureURLProtocol.register(method: "GET", path: "/api/contacts/recent") { recentContactsData }
            let eventsData = (try? encoder.encode(eventsWithLena(corpus))) ?? Data()
            let noEvents = (try? encoder.encode(EventSearchResponse(hits: []))) ?? Data()
            MVFixtureURLProtocol.registerAnswering(method: "GET", path: "/api/calendar/events/search") { url in
                let asked = Set(queryValues(url, "attendee").map { $0.lowercased() })
                return asked.isDisjoint(with: lenasAddresses) ? noEvents : eventsData
            }
        }

        static let lenasAddresses: Set<String> = ["lena.hofmann@example.com", "lena@studio-kaltwasser.example.org"]

        /// Every value of one query parameter of a request.
        private static func queryValues(_ url: URL?, _ name: String) -> [String] {
            guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
                return []
            }
            return items.filter { $0.name == name }.compactMap(\.value)
        }

        /// The person's next events as the server's search finds them: a lunch tomorrow and the
        /// climbing hall on the coming Saturday, with one ended event the page leaves out.
        private static func eventsWithLena(_ corpus: CalendarContactsFixtureCorpus.Corpus) -> EventSearchResponse {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            }
            let saturday = (7 - calendar.component(.weekday, from: today)) % 7
            let lena = EventSearchMatch(field: "guest", text: "Lena Hofmann <lena.hofmann@example.com>")
            func hit(
                _ n: Int, _ summary: String, calendar index: Int, start: Date, minutes: Int, place: String,
                upcoming: Bool
            )
                -> EventSearchHit
            {
                let calendarId = corpus.calendars[min(index, corpus.calendars.count - 1)].id
                let id = UUID(uuidString: String(format: "e7e70000-0000-4000-8000-%012x", n))!
                return EventSearchHit(
                    objectId: id, recurrenceId: nil, calendarId: calendarId, uid: "\(id)@example.com",
                    summary: summary, dtstart: start, dtend: start.addingTimeInterval(TimeInterval(minutes * 60)),
                    tz: calendar.timeZone.identifier, allDay: false, location: place, status: .confirmed, rrule: nil,
                    isRecurring: false, organizer: nil, partstat: .accepted, upcoming: upcoming, calendarHidden: false,
                    match: lena)
            }
            return EventSearchResponse(hits: [
                hit(
                    1, "Lunch with Lena", calendar: 0, start: at(1, 12, 30), minutes: 60, place: "Pizzeria Roma",
                    upcoming: true),
                hit(
                    2, "Climbing with Lena", calendar: 2, start: at(saturday == 0 ? 7 : saturday, 10), minutes: 150,
                    place: "Kletterhalle Aachen", upcoming: true),
                hit(
                    3, "Book club", calendar: 0, start: at(-12, 19), minutes: 120, place: "Café Kittel", upcoming: false
                ),
            ])
        }

        /// The picture of the contact with a photo: a drawn portrait, so the sweep needs no image file.
        static func registerPhoto() {
            let data = portrait()
            MVFixtureURLProtocol.register(method: "GET", path: CalendarContactsFixtureCorpus.contactPhotoPath) { data }
        }

        private static func portrait() -> Data {
            let size = CGSize(width: 256, height: 256)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                let cg = context.cgContext
                let colours = [
                    UIColor(red: 0.96, green: 0.72, blue: 0.45, alpha: 1).cgColor,
                    UIColor(red: 0.85, green: 0.42, blue: 0.38, alpha: 1).cgColor,
                ]
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1])
                {
                    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
                }
                UIColor(red: 0.36, green: 0.22, blue: 0.16, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: 40, y: 170, width: 176, height: 150))
                UIColor(red: 0.55, green: 0.36, blue: 0.26, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: 82, y: 56, width: 92, height: 108))
                UIColor(red: 0.16, green: 0.11, blue: 0.09, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: 74, y: 40, width: 108, height: 62))
            }
            return image.jpegData(compressionQuality: 0.85) ?? Data()
        }

        /// The server refusing a new contact the way it can refuse one the form lets through: its
        /// address book became read-only meanwhile.
        static func refuseNewContacts() {
            MVFixtureURLProtocol.register(method: "POST", path: "/api/contacts", status: 400) {
                Data(#"{"detail":"Address book is read-only"}"#.utf8)
            }
        }

        /// Lena's mail by address: her private address finds three conversations, her studio
        /// address two, each with the server's own count for that address.
        private static func mailWithLena() -> [String: SearchResponse] {
            let now = Date()
            func hit(_ n: Int, _ subject: String, _ snippet: String, from: String, daysAgo: Int) -> SearchResult {
                SearchResult(
                    id: UUID(uuidString: String(format: "c0a7ac70-0000-4000-8000-%012x", n))!,
                    accountId: UUID(uuidString: "00000000-0000-0000-0000-0000000b0001")!,
                    folderId: UUID(uuidString: "c0a7ac70-0000-4000-8000-0000000000ff")!,
                    threadId: UUID(uuidString: String(format: "c0a7ac70-0000-4000-8000-%012x", n + 100))!,
                    subject: subject, fromAddr: "Lena Hofmann <\(from)>", toAddrs: nil,
                    receivedAt: now.addingTimeInterval(TimeInterval(-daysAgo * 24 * 60 * 60 - 3600)),
                    snippet: snippet, mirroredAt: now)
            }
            let home = "lena.hofmann@example.com"
            let studio = "lena@studio-kaltwasser.example.org"
            return [
                home: searchResponse(
                    [
                        hit(
                            1, "Climbing on Saturday?", "Hi Sam, the hall is open from 10 on Saturday.", from: home,
                            daysAgo: 0),
                        hit(
                            2, "Re: Book club: next date", "Thursday works for me, I can bring the cake.", from: home,
                            daysAgo: 4),
                        hit(
                            3, "Photos from the hike", "Here are mine, the one at the dam is my favourite.", from: home,
                            daysAgo: 20),
                    ], query: home, total: 30),
                studio: searchResponse(
                    [
                        hit(
                            4, "Moodboard for the shop", "The second direction is in the folder now.", from: studio,
                            daysAgo: 2),
                        hit(
                            5, "Re: Logo sketches", "Round two attached, the green one is my pick.", from: studio,
                            daysAgo: 9),
                    ], query: studio, total: 17),
            ]
        }

        private static func searchResponse(_ results: [SearchResult], query: String, total: Int) -> SearchResponse {
            SearchResponse(
                results: results, hasMore: total > results.count, nextCursor: nil, query: query, total: total)
        }
    }

#endif
