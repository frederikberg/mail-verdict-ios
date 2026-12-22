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
            case "k1-offline":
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
            CalendarContactsFixtureCorpus.register()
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
            let mailData = (try? encoder.encode(mailWithLena())) ?? Data()
            MVFixtureURLProtocol.register(method: "GET", path: "/api/search") { mailData }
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

        /// The server refusing a new contact the way it refuses one with nothing to show.
        static func refuseNewContacts() {
            MVFixtureURLProtocol.register(method: "POST", path: "/api/contacts", status: 422) {
                Data(#"{"detail":"A contact needs a name, a company or an email address"}"#.utf8)
            }
        }

        private static func mailWithLena() -> SearchResponse {
            let now = Date()
            func hit(_ n: Int, _ subject: String, _ snippet: String, daysAgo: Int) -> SearchResult {
                SearchResult(
                    id: UUID(uuidString: String(format: "c0a7ac70-0000-4000-8000-%012x", n))!,
                    accountId: UUID(uuidString: "00000000-0000-0000-0000-0000000b0001")!,
                    folderId: UUID(uuidString: "c0a7ac70-0000-4000-8000-0000000000ff")!,
                    threadId: UUID(uuidString: String(format: "c0a7ac70-0000-4000-8000-%012x", n + 100))!,
                    subject: subject, fromAddr: "Lena Hofmann <lena.hofmann@example.com>", toAddrs: nil,
                    receivedAt: now.addingTimeInterval(TimeInterval(-daysAgo * 24 * 60 * 60 - 3600)),
                    snippet: snippet, mirroredAt: now)
            }
            return SearchResponse(
                results: [
                    hit(1, "Climbing on Saturday?", "Hi Sam, the hall is open from 10 on Saturday.", daysAgo: 0),
                    hit(2, "Re: Book club: next date", "Thursday works for me, I can bring the cake.", daysAgo: 4),
                    hit(3, "Photos from the hike", "Here are mine, the one at the dam is my favourite.", daysAgo: 20),
                ],
                hasMore: true, nextCursor: nil, query: "lena.hofmann@example.com", total: 47)
        }
    }

#endif
