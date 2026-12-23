/// The one answer to "does this person get the calendar and contacts areas". A pushed screen of
/// either area, a restored path and the bottom bar all ask here, so the rule has one home.
public enum MVCalendarContactsGate {
    /// What `GET /api/me` lists in `features` when the server carries every route the two areas
    /// call and its PostIMAP mirrors calendars and contacts.
    public static let serverFeature = "calendar_contacts"

    /// Whether the app offers the two areas at all: the bar to a person with a calendar server,
    /// the set-up row and page to a person without one. Only a server that lists the feature
    /// offers them; an older one, which lists nothing, keeps the mail app as it is.
    public static func areasAreOffered(serverFeatures: [String]) -> Bool {
        serverFeatures.contains(serverFeature)
    }

    /// The areas show where they are offered and the person has at least one calendar server. A
    /// person without one keeps the app as it is plus the row that sets one up.
    public static func areasAreReachable(offered: Bool, hasCalendarServer: Bool) -> Bool {
        offered && hasCalendarServer
    }

    /// Whether a pushed destination may draw its screen. A destination outside the two areas
    /// always may; the set-up page wherever the areas are offered, since it is how a person without
    /// a calendar server gets one; every other one of theirs only while the areas are reachable,
    /// or in a fixture run, which is how their screens are looked at before they ship. A released
    /// build has no fixture runs.
    public static func allowsDestination(
        _ route: Route, areasAreReachable: Bool, areasAreOffered: Bool, fixtureMode: Bool
    ) -> Bool {
        guard route.isCalendarOrContacts, !fixtureMode else { return true }
        if route == .calendarSetup { return areasAreOffered }
        return areasAreReachable
    }
}
