/// The one answer to "does this person get the calendar and contacts areas". A pushed screen of
/// either area, a restored path and the bottom bar all ask here, so the rule has one home.
public enum MVCalendarContactsGate {
    /// The build switch. While it is off the app is exactly the app without the two areas: no
    /// destination of either is reachable from the shell, a shortcut, a push or a restored path.
    public static let isOn = false

    /// The areas show when this build has them on, the server carries every route they call, and
    /// the person has at least one calendar server. A person without one keeps the app as it is
    /// plus the row that sets one up.
    public static func areasAreReachable(
        switchIsOn: Bool = isOn, serverSupportsAreas: Bool, hasCalendarServer: Bool
    ) -> Bool {
        switchIsOn && serverSupportsAreas && hasCalendarServer
    }
}
