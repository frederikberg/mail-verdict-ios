#if canImport(SwiftUI)

    import SwiftUI

    /// Every colour token a SwiftUI screen in this app uses — views never write a colour literal,
    /// they read a case here. Chrome uses iOS system semantics directly (`.primary`,
    /// `.secondaryLabel`, Liquid Glass bars); this type is only for MailVerdict's own marks, the
    /// ones the web carries its own tokens for.
    ///
    /// `messageCanvas` and the find-highlight colours are the reader's own CSS-level tokens
    /// (`emailStyles`/`mark.search-match`), not `Color` values — they stay in `Reader/`'s own
    /// files, since nothing here ever renders inside the message `WKWebView`.
    public enum MVPalette {
        /// The web's primary is a neutral near-black; a neutral tint here would make buttons
        /// read as plain text rather than controls, so this follows iOS Mail instead.
        public static let tint = Color.blue

        /// The reader's page and the canvas under every message (`EmailStyles.canvasLight`/`canvasDark`):
        /// one colour, so a message in the dark theme is not a lighter band on a black page. The rest
        /// of the app keeps the system backgrounds.
        public static let readerCanvas = Color(light: EmailStyles.canvasLight, dark: EmailStyles.canvasDark)

        public static let unreadDot = Color(light: "#0ea5e9", dark: "#38bdf8")

        /// The IMAP `\Flagged` bit, labelled "Star" on iOS rather than the web's "Flag" wording —
        /// same bit, different name and colour than either the web's own yellow star or iOS
        /// Mail's orange flag idiom.
        public static let star = Color.yellow

        public static let destructive = Color.red
        public static let spamMark = Color.red
        public static let actionFailed = Color.red

        public static let imageBannerBackground = Color(light: "#f59e0b", dark: "#fbbf24").opacity(0.1)
        public static let imageBannerText = Color(light: "#b45309", dark: "#fbbf24")

        public static let deadBannerBackground = Color.red.opacity(0.1)
        public static let deadBannerText = Color.red

        /// Behind the words a contacts search found, in a name or the line under it.
        public static let searchMatch = Color(light: "#f59e0b", dark: "#fbbf24").opacity(0.3)
        /// A birthday today (red) and one in the coming week (blue): the list's two pill colours.
        public static let birthdayToday = Color.red
        public static let birthdaySoon = Color.blue

        /// The calendar's marks, one meaning each: red is now (the running event's pill, the now
        /// line, today), blue is later today, amber is something waiting for the person (an
        /// answer, the invitations line). A calendar's own colour is never one of these marks.
        public static let calendarNow = Color.red
        public static let calendarSoon = Color.blue
        public static let calendarWaits = Color(light: "#b45309", dark: "#fbbf24")
        /// The thin outline around every amber container ("waits for you"): amber stays fixed, and
        /// on a warm background the outline is what still tells the container apart.
        public static let calendarWaitsOutline = calendarWaits.opacity(0.4)
        /// A guest's answer on an event's page: Accepted is green, Tentative amber, Declined red.
        public static let calendarAccepted = Color(light: "#15803d", dark: "#4ade80")

        /// A calendar's colour, as `CalendarColor.resolve` names it.
        public static func calendarColor(hex: String) -> Color {
            Color(hex: hex)
        }

        /// `avatarColorHex(for:)` (Formatting/SenderFormatting.swift) is the source of truth for
        /// which of the twelve palette colours a given identity gets — this only turns that hex
        /// string into a `Color` for a view to use.
        public static func avatarColor(for identity: String) -> Color {
            Color(hex: avatarColorHex(for: identity))
        }

        /// The initials' ink on the avatar's pale fill, readable in light and dark
        /// (`avatarInkHex(for:dark:)`).
        public static func avatarInk(for identity: String) -> Color {
            Color(light: avatarInkHex(for: identity, dark: false), dark: avatarInkHex(for: identity, dark: true))
        }

        /// Which system colour an order's own `icon` value tints its tile with -- mirrors the
        /// web's identical table (`order-icon.tsx`); an unrecognized value falls back to
        /// `receipt`'s own colour, the same fallback the server itself uses.
        public static func orderTint(_ icon: String) -> Color {
            switch icon {
            case "package": return .brown
            case "ticket": return .purple
            case "train": return .red
            case "plane": return .blue
            case "bus": return .green
            case "car": return .teal
            case "bed": return .indigo
            case "food": return .orange
            case "download": return .cyan
            case "wrench": return .gray
            default: return .gray
            }
        }
    }

    #if canImport(UIKit)
        extension MVPalette {
            /// `readerCanvas` for the UIKit views that sit behind the reader's web content.
            public static var readerCanvasUIColor: UIColor {
                UIColor { traits in
                    UIColor(hex: traits.userInterfaceStyle == .dark ? EmailStyles.canvasDark : EmailStyles.canvasLight)
                        ?? .clear
                }
            }
        }
    #endif

    extension Color {
        /// A light/dark pair expressed as hex, resolved via `UITraitCollection` rather than two
        /// asset-catalog entries — this package has no asset catalog of its own to put them in.
        init(light: String, dark: String) {
            #if canImport(UIKit)
                self = Color(
                    uiColor: UIColor { traits in
                        UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light) ?? .clear
                    }
                )
            #else
                self = Color(hex: light)
            #endif
        }

        /// `"#rrggbb"`, the avatar palette and image-banner tokens' own shape — parsed by hand
        /// rather than pulled in a dependency for six lines of arithmetic.
        init(hex: String) {
            let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            var value: UInt64 = 0
            Scanner(string: trimmed).scanHexInt64(&value)
            let r = Double((value >> 16) & 0xFF) / 255
            let g = Double((value >> 8) & 0xFF) / 255
            let b = Double(value & 0xFF) / 255
            self = Color(red: r, green: g, blue: b)
        }
    }

    #if canImport(UIKit)
        import UIKit

        extension UIColor {
            convenience init?(hex: String) {
                let trimmed = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                var value: UInt64 = 0
                guard Scanner(string: trimmed).scanHexInt64(&value) else { return nil }
                self.init(
                    red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                    blue: CGFloat(value & 0xFF) / 255, alpha: 1
                )
            }
        }
    #endif

#endif
