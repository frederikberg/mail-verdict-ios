/// The one answer to "does this person get the calendar and contacts areas". A pushed screen of
/// either area, a restored path and the bottom bar all ask here, so the rule has one home.
public enum MVCalendarContactsGate {
    /// The build switch. While it is off the app is exactly the app without the two areas: no
    /// destination of either is reachable from the shell, a shortcut, a push or a restored path.
    public static let isOn = false

    /// Whether this app offers the two areas at all: the bar to a person with a calendar server,
    /// the set-up row and page to a person without one. The server-version check joins here, so
    /// every caller keeps asking this one function.
    public static func areasAreOffered(switchIsOn: Bool = isOn) -> Bool {
        switchIsOn
    }

    /// The areas show when this build has them on, the server carries every route they call, and
    /// the person has at least one calendar server. A person without one keeps the app as it is
    /// plus the row that sets one up.
    public static func areasAreReachable(
        switchIsOn: Bool = isOn, serverSupportsAreas: Bool, hasCalendarServer: Bool
    ) -> Bool {
        switchIsOn && serverSupportsAreas && hasCalendarServer
    }

    /// The same rule for a caller that already asked `areasAreOffered`.
    public static func areasAreReachable(offered: Bool, hasCalendarServer: Bool) -> Bool {
        offered && hasCalendarServer
    }

    /// Whether a pushed destination may draw its screen. A destination outside the two areas
    /// always may; the set-up page wherever the areas are offered, since it is how a person without
    /// a calendar server gets one; every other one of theirs only while the areas are reachable,
    /// or in a fixture run, which is how their screens are looked at before they ship. A released
    /// build has no fixture runs.
    public static func allowsDestination(
        _ route: Route, areasAreReachable: Bool = isOn, areasAreOffered: Bool = isOn, fixtureMode: Bool
    ) -> Bool {
        guard route.isCalendarOrContacts, !fixtureMode else { return true }
        if route == .calendarSetup { return areasAreOffered }
        return areasAreReachable
    }
}
