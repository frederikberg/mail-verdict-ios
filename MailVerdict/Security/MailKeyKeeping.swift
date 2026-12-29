import AuthenticationServices
import CoreImage.CIFilterBuiltins
import MailVerdictKit
import SwiftUI
import UIKit

/// The Mail Key on show, and the ways to keep it: the password manager, a PDF, a copy. The `Form` around
/// it carries `mailKeyPDFSheet`: a sheet hung on a section goes with its rows.
struct MailKeyKeeping: View {
    let mailKey: MVMailKey
    let account: String
    let serverURL: String
    /// The password manager's sheet is through; it does not tell whether the person saved.
    let onOffered: () -> Void
    @Binding var pdf: MailKeyPDFFile?

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copied = false
    @State private var problem: String?

    /// Whole at every text size: on two lines, broken between two groups, where one is too narrow.
    private var shownKey: String {
        guard typeSize.isAccessibilitySize else { return mailKey.text }
        let groups = mailKey.text.split(separator: "-")
        return groups.prefix(3).joined(separator: "-") + "-\n" + groups.dropFirst(3).joined(separator: "-")
    }

    var body: some View {
        Section {
            Text(shownKey)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .minimumScaleFactor(0.5)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .privacySensitive()
                .accessibilityLabel("Your Mail Key")
                .accessibilityValue(mailKey.compact.map(String.init).joined(separator: " "))
                .accessibilityIdentifier("mail-key-text")
            if #available(iOS 26.2, *), let host = URL(string: serverURL)?.host() {
                Button {
                    Task { await savePassword(host: host) }
                } label: {
                    Label("Save in Passwords", systemImage: "key.fill")
                }
                .accessibilityIdentifier("mail-key-passwords")
            }
            Button {
                do { pdf = try MailKeyPDFFile(mailKey: mailKey, account: account, serverURL: serverURL) } catch {
                    problem = "The PDF could not be made. Try again."
                }
            } label: {
                Label("Save or Print a PDF", systemImage: "doc.richtext")
            }
            .accessibilityIdentifier("mail-key-pdf")
            Button {
                // Off the clipboard again after ten minutes, and never onto another device's.
                UIPasteboard.general.setItems(
                    [[UIPasteboard.typeAutomatic: mailKey.text]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                copied = true
            } label: {
                Label(copied ? "Copied for 10 Minutes" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .accessibilityIdentifier("mail-key-copy")
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    @available(iOS 26.2, *)
    private func savePassword(host: String) async {
        guard let window = UIApplication.shared.mvKeyWindow else { return }
        problem = nil
        do {
            try await ASCredentialDataManager().save(
                password: ASPasswordCredential(user: account, password: mailKey.text),
                for: ASAutoFillURLScope(host: host), title: "MailVerdict Mail Key", anchor: window)
            onOffered()
        } catch {
            problem =
                "Your password app did not take it. Copy the key into the app yourself and fill it in below, or save the PDF."
        }
    }
}

extension MailKeyKeeping {
    /// The ways that lead on from a page with a new Mail Key, as far as this phone has them.
    static var waysOn: String {
        if #available(iOS 26.2, *) { return "Save it in Passwords or as a PDF, or fill it in above, to go on." }
        return "Save it as a PDF, or fill it in above, to go on."
    }
}

extension View {
    /// Offers the PDF through the system's sheet; `onSaved` only when the person went through with it.
    func mailKeyPDFSheet(_ pdf: Binding<MailKeyPDFFile?>, onSaved: @escaping () -> Void) -> some View {
        sheet(item: pdf) { file in
            ShareSheet(url: file.url) { saved in
                file.remove()
                pdf.wrappedValue = nil
                if saved { onSaved() }
            }
        }
    }
}

extension UIApplication {
    var mvKeyWindow: UIWindow? {
        connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }
}

/// One page to print or file away: the key, its code, and what it is for.
struct MailKeyPDFFile: Identifiable {
    let id = UUID()
    let url: URL

    init(mailKey: MVMailKey, account: String, serverURL: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Two pages in one folder are told apart by when each was made: only the newest key opens anything.
        let made = Date()
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH.mm"
        url = folder.appendingPathComponent("MailVerdict Mail Key \(stamp.string(from: made)).pdf")
        // A4, in points.
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let left: CGFloat = 60
            Self.draw("Your Mail Key", at: CGPoint(x: left, y: 70), font: .systemFont(ofSize: 28, weight: .bold))
            Self.draw(
                mailKey.text, at: CGPoint(x: left, y: 130), font: .monospacedSystemFont(ofSize: 20, weight: .semibold))
            if let code = Self.code(mailKey.compact) {
                code.draw(in: CGRect(x: left, y: 180, width: 180, height: 180))
            }
            let words = """
                Your mail on \(serverURL) is encrypted. This key opens it on a new device when no other \
                device of yours is at hand.

                Sign in as \(account), choose "Use your Mail Key", and type it or scan the code.

                Made on \(MVDateFormat.fullDate(made)). A Mail Key made later replaces this one.

                Keep this page where you keep important papers. If it is lost, make a new Mail Key in \
                Settings > Security; this one stops working then.
                """
            (words as NSString).draw(
                in: CGRect(x: left, y: 390, width: page.width - 2 * left, height: 300),
                withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black])
        }
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    private static func draw(_ text: String, at point: CGPoint, font: UIFont) {
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: UIColor.black])
    }

    private static func code(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "Q"
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
            let drawn = CIContext().createCGImage(image, from: image.extent)
        else { return nil }
        return UIImage(cgImage: drawn)
    }
}

/// The system's own sheet: Files, printing, AirDrop. It says whether the person went through with it.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
