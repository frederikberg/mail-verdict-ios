import MailVerdictKit
import SwiftUI
import VisionKit

/// Where a saved Mail Key is filled in: by the password manager, pasted, typed or scanned from the PDF.
struct MailKeyField: View {
    /// The name the password manager files it under.
    let account: String
    @Binding var text: String
    let submit: () -> Void

    @State private var scanning = false

    var body: some View {
        // A password manager offers an entry only for a pair of a name and a password.
        TextField("Email", text: .constant(account))
            .textContentType(.username)
            .disabled(true)
            .foregroundStyle(.secondary)
        AssistantSecretField(
            label: "Mail Key", value: $text, capitals: true, identifier: "mail-key-field", submit: submit)
        if DataScannerViewController.isSupported {
            Button {
                scanning = true
            } label: {
                Label("Scan the Code", systemImage: "qrcode.viewfinder")
            }
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    CodeScanner { found in
                        scanning = false
                        text = found
                        submit()
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Scan the Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanning = false } }
                    }
                }
            }
        }
    }
}

/// The Mail Key on show, filled in once where it was kept: what makes it count, wherever that was. The
/// right key is taken as soon as it is whole.
struct MailKeyProof: View {
    let account: String
    let shown: MVMailKey
    let isProven: Bool
    @Binding var text: String
    let check: () -> Void

    var body: some View {
        Section {
            if isProven {
                Label("Saved and checked", systemImage: "checkmark.circle.fill").foregroundStyle(
                    MVPalette.calendarAccepted)
            } else {
                MailKeyField(account: account, text: $text, submit: check)
                    .onChange(of: text) { _, typed in
                        if (try? MVMailKey(typed: typed)) == shown { check() }
                    }
                if !text.isEmpty { Button("Check", action: check) }
            }
        } header: {
            Text("Fill It In Here Once")
        } footer: {
            if !isProven {
                Text("From wherever you kept it: your password app, the PDF, a note. Then you know it was saved.")
            }
        }
    }
}

/// Takes the first code that reads as a Mail Key, so another code on the desk changes nothing.
private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var found: ((String) -> Void)?

        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(
            _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in addedItems {
                guard let text = code.payloadStringValue, let key = try? MVMailKey(typed: text) else { continue }
                found?(key.text)
                found = nil
                return
            }
        }
    }
}
