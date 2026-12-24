import Foundation
import MailVerdictKit

#if DEBUG

    /// Creating and changing events: the quick sheet typing (c4-1; with notifications off for the
    /// app, the line under the preview that says the reminder will not show, c4-1-obstacle), after
    /// an add on a selected day
    /// that is not today (c4-2), German words (c4-3), the time chip's picker in place of the
    /// keyboard (c4-4), "New event with Lena" (c4-5), an earlier draft offered (c4-earlier), saved
    /// on the phone offline (c4-offline), and guests offline kept as a draft (c4-offline-guests).
    /// The full form editing the design review (c5-1; scrolled to its reminders with
    /// notifications off for the app, c5-1-obstacle), new from the quick sheet's line (c5-2),
    /// with Ends before Starts (c5-3), its Repeat list (c5-4), an all-day event's reminders
    /// (c5-5), reopened over a kept draft (c5-6), and a save the server refused (c5-refused). The
    /// one question: a changed repeating event with guests (c7-2), deleting it (c7-3), a new event
    /// with guests (c7-4).
    ///
    /// And the states a still picture otherwise misses: Starts' time wheel open under its row
    /// (c5-time), the event switched to all-day with its reminder fitted and Undo (c5-allday), the
    /// restored draft discarded with Undo (c5-discarded), More opening over an older draft of a new
    /// event (c5-earlier), Repeat set to Never on one occurrence of a series with guests (c7-series),
    /// and the guest picker over the quick sheet (c4-guests). An add three days ahead from a sheet
    /// opened on today, the List behind it on that day with its heading over the new row
    /// (c4-added-other-day); the same add with the sheet closed, its Undo standing as a toast
    /// (c4-closed-undo); and an add from the full form, said as the sheet says it with Undo
    /// (c5-added).
    ///
    /// Which server each state meets is chosen when the store is made
    /// (`CalendarFixtures.backendAndStorage`), and which drafts it starts with by
    /// `CalendarFixtures.drafts`.
    enum CalendarEditingScreenshots {
        static let entries: [MVScreenshotEntry] = [
            quick("c4-1") { sheet in sheet.setLine("Lunch with Lena tomorrow 12:30 at Pizzeria Roma") },
            quick("c4-1-obstacle") { sheet in
                sheet.setLine("Lunch with Lena tomorrow 12:30 at Pizzeria Roma")
                sheet.pickReminders([MVEventForm.Reminder(offsetMinutes: -15)])
            },
            quick("c4-2", day: 1) { sheet in
                sheet.setLine("Lunch with Lena 12:30 at Pizzeria Roma")
                await sheet.add()
            },
            quick("c4-3") { sheet in sheet.setLine("Zahnarzt Mi 15 Uhr 45min") },
            quick("c4-4") { sheet in
                sheet.setLine("Dentist wed")
                sheet.pickTime(minute: 15 * 60)
                sheet.pickLength(minutes: 45)
                sheet.activeChip = .time
            },
            quick("c4-5", person: MVEventForm.Guest(email: "lena.hofmann@example.com", name: "Lena Hofmann")) { sheet in
                sheet.setLine("Climbing with Lena")
            },
            quick("c4-earlier", person: MVEventForm.Guest(email: "lena.hofmann@example.com", name: "Lena Hofmann")) {
                _ in
            },
            quick("c4-offline") { sheet in
                sheet.setLine("Call the landlord 20:30")
                await sheet.add()
            },
            quick("c4-offline-guests") { sheet in
                sheet.setLine("Workshop tomorrow 10:00 /work")
                sheet.setGuests(guests)
                await sheet.add()
                await sheet.answer(mail: true)
            },
            form("c5-1", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { _ in },
            form("c5-1-obstacle", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId)))
            {
                form in
                if form.form.reminders.isEmpty {
                    form.update { $0.reminders = [MVEventForm.Reminder(offsetMinutes: -15)] }
                }
                CalendarEditing.shared.formScrollsToReminders = true
            },
            quick("c5-2") { sheet in
                sheet.setLine("Lunch with Lena tomorrow 12:30 at Pizzeria Roma")
                CalendarEditing.shared.activeFormStore = nil
                // The sheet slides up before More opens the form over it.
                try? await Task.sleep(for: .milliseconds(700))
                CalendarEditing.shared.quickOpensMore = true
                _ = await CalendarScreenshots.poll {
                    CalendarEditing.shared.activeFormStore?.isOpen == true ? true : nil
                }
            },
            form("c5-3", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { form in
                form.update { $0.setEnd(day: $0.startDay, minute: $0.startMinute - 30) }
            },
            form("c5-4", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { _ in
                CalendarEditing.shared.formShowsRepeat = true
            },
            form("c5-5", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { form in
                form.setAllDay(true)
                form.update {
                    $0.reminders = [
                        MVEventForm.Reminder(offsetMinutes: 9 * 60), MVEventForm.Reminder(offsetMinutes: -6 * 60),
                    ]
                }
            },
            form("c5-6", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { _ in },
            form("c5-refused", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.nextObjectId))) { form in
                form.update { $0.title = "Dentist, bring the X-rays" }
                _ = await form.save()
            },
            form("c7-2", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { form in
                form.update { $0.setStart(day: $0.startDay, minute: $0.startMinute + 60) }
                _ = await form.save()
            },
            MVScreenshotEntry(
                id: "c7-3",
                destination: .route(
                    .calendarEvent(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))),
                prepare: { _, _ in
                    await settlePage()
                    CalendarEditing.shared.pageAsksDelete = true
                    try? await Task.sleep(for: .milliseconds(900))
                }),
            quick("c7-4") { sheet in
                sheet.setLine("Workshop tomorrow 10:00 /work")
                sheet.setGuests(guests)
                await sheet.add()
            },
            form("c5-time", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) { _ in
                CalendarEditing.shared.formOpensStartTime = true
            },
            form("c5-allday", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) {
                form in
                form.setAllDay(true)
            },
            form("c5-discarded", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) {
                form in
                form.discardRestored()
            },
            quick("c5-earlier") { sheet in
                sheet.setLine("Lunch with Lena tomorrow 12:30 at Pizzeria Roma")
                CalendarEditing.shared.activeFormStore = nil
                try? await Task.sleep(for: .milliseconds(700))
                CalendarEditing.shared.quickOpensMore = true
                _ = await CalendarScreenshots.poll {
                    CalendarEditing.shared.activeFormStore?.isOpen == true ? true : nil
                }
            },
            form("c7-series", .edit(CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId))) {
                form in
                form.update { $0.rrule = nil }
                _ = await form.save()
            },
            quick("c4-added-other-day") { sheet in
                sheet.setLine("Gym 19:00")
                sheet.pickDay(sheet.defaultDay.adding(days: 3))
                await sheet.add()
            },
            quick("c4-closed-undo") { sheet in
                sheet.setLine("Gym 19:00")
                sheet.pickDay(sheet.defaultDay.adding(days: 3))
                await sheet.add()
                // The sheet slides up before it is closed again.
                try? await Task.sleep(for: .milliseconds(700))
                CalendarEditing.shared.quickSheet = nil
            },
            MVScreenshotEntry(
                id: "c5-added", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await CalendarScreenshots.settled(env, conn)
                    await CalendarScreenshots.landed(store)
                    CalendarEditing.shared.openQuick(
                        MVQuickEventStore.Context(day: store.today), connection: conn, serverURL: env.backendURL)
                    guard let sheet = CalendarEditing.shared.quickSheet?.store else { return }
                    _ = await CalendarScreenshots.poll { sheet.isOpen ? true : nil }
                    sheet.setLine("Haircut 17:30")
                    sheet.pickDay(store.today.adding(days: 2))
                    CalendarEditing.shared.activeFormStore = nil
                    try? await Task.sleep(for: .milliseconds(700))
                    CalendarEditing.shared.quickOpensMore = true
                    guard
                        let form = await CalendarScreenshots.poll({
                            CalendarEditing.shared.activeFormStore?.isOpen == true
                                ? CalendarEditing.shared.activeFormStore : nil
                        }), let outcome = await form.save()
                    else { return }
                    // What the form's Save does when it closes over the sheet.
                    await sheet.formSaved()
                    EventFormToast.show(outcome, calendarStore: store, toasts: env.toasts)
                    CalendarEditing.shared.quickSheet = nil
                    try? await Task.sleep(for: .milliseconds(900))
                }),
            quick("c4-guests") { sheet in
                sheet.setLine("Workshop tomorrow 10:00 /work")
                CalendarEditing.shared.quickShowsGuests = true
                try? await Task.sleep(for: .milliseconds(700))
            },
        ]

        private static let guests = [
            MVEventForm.Guest(email: "mira.klein@example.com", name: "Mira Klein"),
            MVEventForm.Guest(email: "ben@example.com", name: "Ben Fischer"),
            MVEventForm.Guest(email: "ada@example.org", name: "Ada Lovelace"),
        ]

        /// The quick sheet over the List, opened on today plus `day` (or for a person), then
        /// typed into by `fill`.
        private static func quick(
            _ id: String, day: Int = 0, person: MVEventForm.Guest? = nil,
            fill: @escaping @MainActor @Sendable (MVQuickEventStore) async -> Void
        ) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await CalendarScreenshots.settled(env, conn)
                    await CalendarScreenshots.landed(store)
                    let selected = store.today.adding(days: day)
                    if day != 0 { store.open(selected) }
                    CalendarEditing.shared.openQuick(
                        MVQuickEventStore.Context(day: selected, person: person), connection: conn,
                        serverURL: env.backendURL)
                    guard let sheet = CalendarEditing.shared.quickSheet?.store else { return }
                    _ = await CalendarScreenshots.poll { sheet.isOpen ? true : nil }
                    await fill(sheet)
                    CalendarEditDebugState.shared.record(sheet)
                    // The sheet finishes sliding up.
                    try? await Task.sleep(for: .milliseconds(900))
                })
        }

        /// The full form over an event's page, opened by Edit, then changed by `fill`.
        private static func form(
            _ id: String, _ mode: MVEventFormStore.Mode,
            fill: @escaping @MainActor @Sendable (MVEventFormStore) async -> Void
        ) -> MVScreenshotEntry {
            var key = CalendarScreenshots.event(CalendarContactsFixtureCorpus.designReviewObjectId)
            if case .edit(let edited) = mode { key = edited }
            return MVScreenshotEntry(
                id: id, destination: .route(.calendarEvent(key)),
                prepare: { _, _ in
                    await settlePage()
                    CalendarEditing.shared.activeFormStore = nil
                    CalendarEditing.shared.pageRequest = .form(EventFormRequest(mode: mode))
                    guard let form = await openedForm() else { return }
                    await fill(form)
                    CalendarEditDebugState.shared.record(nil)
                    // The sheet finishes sliding up, and a question over it too.
                    try? await Task.sleep(for: .milliseconds(1200))
                })
        }

        @MainActor
        private static func openedForm() async -> MVEventFormStore? {
            await CalendarScreenshots.poll {
                guard let form = CalendarEditing.shared.activeFormStore, form.isOpen else { return nil }
                return form
            }
        }

        @MainActor
        private static func settlePage() async {
            _ = await CalendarScreenshots.poll {
                let phase = CalendarEventDebugState.shared.snapshot().phase
                return phase == "none" || phase == "loading" ? nil : true
            }
        }
    }

#endif
