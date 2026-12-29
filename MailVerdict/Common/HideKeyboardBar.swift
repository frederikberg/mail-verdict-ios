import SwiftUI
import UIKit

extension View {
    /// The one button every keyboard has: it puts the keyboard away and leaves the text.
    func hideKeyboardButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { Keyboard.hide() }
            }
        }
    }
}

@MainActor
enum Keyboard {
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
