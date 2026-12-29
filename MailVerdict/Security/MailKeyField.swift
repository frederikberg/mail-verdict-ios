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
        SecureField("Mail Key", text: $text)
            .textContentType(.password)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(submit)
            .accessibilityIdentifier("mail-key-field")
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
