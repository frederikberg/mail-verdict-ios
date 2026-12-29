import Foundation

#if DEBUG

    /// An assistant chat holding one item of every kind, and one of a kind no app knows yet, for a
    /// fixture-mode run to draw. Invented mail, names and dates. `AssistantFixtureCorpusTests`
    /// decodes it, so a shape change shows there before a screenshot is taken of nothing.
    public enum AssistantFixtureCorpus {
        public static let chatId = UUID(uuidString: "a5515700-0000-4000-8000-000000000001")!
        public static let eventId = UUID(uuidString: "a5515700-0000-4000-8000-0000000000e1")!
        public static let contactId = UUID(uuidString: "a5515700-0000-4000-8000-0000000000c1")!
        public static let messageId = UUID(uuidString: "a5515700-0000-4000-8000-0000000000a1")!
        static let accountId = "a5515700-0000-4000-8000-0000000000b1"

        private static func item(_ kind: String, _ n: Int, _ body: String, fallback: String = "An item") -> String {
            """
            {"id":"a5515700-0000-4000-8000-\(String(format: "%012d", n))","chat_id":"\(chatId.uuidString)",
            "seq":\(n),"version":\(n),"run_id":null,"created_at":"2026-12-11T09:0\(n % 10):00Z",
            "updated_at":"2026-12-11T09:0\(n % 10):00Z","fallback_text":"\(fallback)","kind":"\(kind)",\(body)}
            """
        }

        private static let mailChip =
            #"{"kind":"mail","id":"\#(messageId.uuidString)","label":"Invoice 4411 from Heizung Krause","account_id":"\#(accountId)","folder_id":"a5515700-0000-4000-8000-0000000000f1","date":"2026-12-09T08:12:00Z"}"#
        private static let eventChip =
            ##"{"kind":"event","id":"\##(eventId.uuidString)","label":"Heater service, Thu 14:00","color":"#2f80ed","starts_at":"2026-12-17T13:00:00Z","ends_at":"2026-12-17T14:00:00Z","all_day":false}"##
        private static let contactChip =
            #"{"kind":"contact","id":"\#(contactId.uuidString)","label":"Jonas Krause","address":"jonas@heizung-krause.example"}"#

        public static var items: [String] {
            [
                item(
                    "user_message", 1,
                    #""text":"Did the heater company send the invoice yet? This is their last letter.","chips":[],"attachments":[{"id":"a5515700-0000-4000-8000-0000000000f2","filename":"letter.pdf","content_type":"application/pdf","size_bytes":48211}]"#
                ),
                item(
                    "activity", 2,
                    #""state":"done","summary":"Looked at 12 mails and your calendar","steps":[{"id":"s1","sentence":"Searching your mail for heater","state":"done","chips":[]},{"id":"s2","sentence":"Reading 3 mails","state":"done","chips":[\#(mailChip)]}]"#
                ),
                item(
                    "assistant_text", 3,
                    #""text":"Yes: **[[chip:0]]** arrived on Tuesday. The service visit is [[chip:1]], and *Jonas* wrote from [[chip:2]].\n\n- Amount: 214,80 €\n- Due: 23 December","chips":[\#(mailChip),\#(eventChip),\#(contactChip)],"sources":[\#(mailChip)],"streaming":false"#
                ),
                item(
                    "receipt", 4,
                    #""rows":[{"id":"a5515700-0000-4000-8000-000000000401","icon":"move","sentence":"Moved Invoice 4411 to Receipts","chips":[\#(mailChip)],"status":"ok","at":"2026-12-11T09:04:00Z","can_undo":true},{"id":"a5515700-0000-4000-8000-000000000402","icon":"move","sentence":"Could not move the reminder to Receipts","status":"failed","error":"The folder Receipts no longer exists.","at":"2026-12-11T09:04:00Z"}]"#
                ),
                item(
                    "confirmation", 5,
                    #""state":"open","title":"Move 4 mails to Archive","selectable":true,"rows":[{"id":"a5515700-0000-4000-8000-000000000501","sentence":"Move 3 newsletters from shop.example to Archive","chips":[\#(mailChip)],"total_count":3},{"id":"a5515700-0000-4000-8000-000000000502","sentence":"Change Heater service","changes":[{"label":"Time","before":"Thu 14:00","after":"Fri 10:00"}],"chips":[\#(eventChip)]}],"actions":[{"id":"approve","label":"Do all 2","style":"primary"},{"id":"approve_selected","label":"Do the ticked ones"},{"id":"decline","label":"None"}],"expires_at":"2026-12-12T09:05:00Z""#
                ),
                item(
                    "send_preview", 6,
                    #""state":"open","account_id":"\#(accountId)","draft_message_id":"a5515700-0000-4000-8000-0000000000d1","from_identity":{"identity_id":"a5515700-0000-4000-8000-0000000000d2","account_id":"\#(accountId)","address":"anna@example.org","name":"Anna Berg"},"from_options":[],"to":[{"address":"jonas@heizung-krause.example","name":"Jonas Krause","known":true},{"address":"billing@unknown-forwarder.example","known":false}],"subject":"Re: Invoice 4411","body_text":"Hello Jonas,\n\nthank you, I will transfer the amount this week.\n\nAnna","warnings":[{"code":"unknown_recipient","level":"caution","text":"You have never written to billing@unknown-forwarder.example."}],"actions":[{"id":"send","label":"Send","style":"primary"},{"id":"edit","label":"Edit"},{"id":"keep","label":"Keep as Draft"},{"id":"decline","label":"Don't Send","style":"destructive"}]"#
                ),
                item(
                    "rule_proposal", 7,
                    #""state":"open","title":"New rule: Newsletter from shop.example","rules":[{"change":"added","stage_id":"r1","name":"Newsletter from shop.example","sentence_after":"If sender domain is shop.example, delete it permanently"}],"accounts":[],"test":{"sample_size":100,"matched_before":0,"matched_after":7,"examples":[\#(mailChip)],"catches_origin":true},"warnings":[{"code":"permanent_delete","level":"danger","text":"This rule deletes matching mail for good. It cannot be undone.","stage_id":"r1"},{"code":"too_broad","level":"caution","text":"Would have caught 7 of your last 100 mails."}],"actions":[{"id":"accept","label":"Accept","style":"primary"},{"id":"decline","label":"Decline"}]"#
                ),
                item(
                    "secret_request", 8,
                    #""state":"open","prompt":"Enter the app password you just made","secret_name":"password","field_label":"App password","help_url":"https://support.google.com/accounts/answer/185833","help_label":"How Google app passwords work","actions":[{"id":"cancel","label":"Cancel"}]"#
                ),
                item(
                    "connection_test", 9,
                    #""state":"passed","title":"Testing anna@gmail.com","rows":[{"id":"incoming","label":"Incoming mail","host":"imap.gmail.com","status":"ok","text":"Signed in"},{"id":"outgoing","label":"Outgoing mail","host":"smtp.gmail.com","status":"ok","text":"Signed in"},{"id":"folders","label":"Folders","status":"ok","text":"12 folders found, 3 of 12 loaded"}],"account":{"kind":"account","id":"\#(accountId)","label":"Gmail","address":"anna@gmail.com"},"folders_synced":3,"folders_total":12"#
                ),
                item(
                    "summary_divider", 10,
                    #""text":"Earlier messages were summarised to keep this chat quick.","note":"The assistant may ask again about details from before this point.","summary":"Anna asked about the heater invoice; it was moved to Receipts.""#
                ),
                item(
                    "notice", 11,
                    #""level":"info","code":"step_limit","text":"This is taking long. Continue?","actions":[{"id":"continue","label":"Continue","style":"primary"},{"id":"stop","label":"Stop"}]"#
                ),
                item(
                    "calendar_poll", 12, #""options":["Mon","Tue"]"#,
                    fallback: "A poll about the service visit, with 2 options"),
            ]
        }

        public static var itemsPage: String {
            #"{"items":[\#(items.joined(separator: ","))],"version":12,"has_more":false}"#
        }

        public static var chatSummary: String {
            #"{"id":"\#(chatId.uuidString)","title":"Heater invoice","title_is_auto":true,"starter_kind":"blank","status":"waiting","waiting_item_id":null,"preview":"This is taking long. Continue?","version":12,"created_at":"2026-12-11T09:00:00Z","updated_at":"2026-12-11T09:11:00Z"}"#
        }

        public static var chatList: String {
            let setup =
                #"{"id":"a5515700-0000-4000-8000-000000000002","title":"Set up anna@gmail.com","title_is_auto":true,"starter_kind":"setup_mail","status":"idle","waiting_item_id":null,"preview":"Your account works.","version":4,"created_at":"2026-12-08T09:00:00Z","updated_at":"2026-12-08T09:10:00Z"}"#
            let rule =
                #"{"id":"a5515700-0000-4000-8000-000000000003","title":"Newsletter rule","title_is_auto":false,"starter_kind":"rule","status":"running","waiting_item_id":null,"preview":"Looking at 8 similar mails","version":3,"created_at":"2026-11-20T09:00:00Z","updated_at":"2026-11-20T09:10:00Z"}"#
            return #"{"chats":[\#(chatSummary),\#(setup),\#(rule)],"next_cursor":null}"#
        }

        public static var chatDetail: String {
            #"{"id":"\#(chatId.uuidString)","title":"Heater invoice","title_is_auto":true,"starter_kind":"blank","status":"waiting","waiting_item_id":null,"preview":"","version":12,"created_at":"2026-12-11T09:00:00Z","updated_at":"2026-12-11T09:11:00Z","starter":{"kind":"blank"},"origin":null,"secrets":[],"context_tokens":62000,"compact_at_tokens":100000}"#
        }

        public static var state: String {
            #"{"available":true,"unavailable_reason":null,"provider":"Example AI","provider_notice_pending":false,"web_lookup":false,"allowance":{"limited":true,"used_fraction":0.3,"exhausted":false,"resets_at":"2027-01-01T00:00:00Z","used_eur":0.42},"own_key":{"configured":false,"hint":null,"used_eur":null},"waiting_chats":1,"max_attachment_bytes":10000000,"attachment_content_types":["image/png","application/pdf"]}"#
        }

        public static var settings: String {
            #"{"ask_before_changes":false,"show_technical_details":true}"#
        }

        public static var contact: String {
            #"{"id":"\#(contactId.uuidString)","addressbook_id":"a5515700-0000-4000-8000-0000000000c2","addressbook_name":"Personal","read_only":false,"summary":"Jonas Krause","emails":[{"email":"jonas@heizung-krause.example","type":"work"}],"organization":"Heizung Krause","title":null,"phones":[{"number":"+49 241 555 0100","type":"work"}],"addresses":[{"label":"work","text":"Beispielweg 4, 52062 Aachen"}],"birthday":null,"urls":["https://heizung-krause.example"],"notes":null,"categories":[],"photo":null}"#
        }

        public static var notes: String {
            #"{"body":"The work calendar is read-only: never add events to it.\nReplies to the heater company go out in German.","updated_at":"2026-12-10T18:00:00Z"}"#
        }

        /// `state` for a person who has not agreed to the assistant's provider.
        public static var stateWaitingForAgreement: String {
            state.replacingOccurrences(
                of: #""provider_notice_pending":false"#, with: #""provider_notice_pending":true"#)
        }

        /// Answers every route the assistant's screens ask in a fixture run.
        public static func register() {
            let routes: [(String, String, String)] = [
                ("GET", "/api/assistant", state),
                ("GET", "/api/settings/assistant", settings),
                ("POST", "/api/assistant/chats/list", chatList),
                ("GET", "/api/assistant/chats/\(chatId.uuidString)", chatDetail),
                ("GET", "/api/assistant/chats/\(chatId.uuidString)/items", itemsPage),
                ("GET", "/api/contacts/\(contactId.uuidString)", contact),
                ("GET", "/api/assistant/notes", notes),
            ]
            for (method, path, body) in routes {
                let data = Data(body.utf8)
                MVFixtureURLProtocol.register(method: method, path: path) { data }
            }
        }
    }

#endif
