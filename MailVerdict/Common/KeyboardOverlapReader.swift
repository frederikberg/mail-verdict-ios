import SwiftUI
import UIKit

/// How much of this view's height the on-screen keyboard covers, read from UIKit's keyboard
/// layout guide, for a screen that sets `.ignoresSafeArea(.keyboard)` and makes room itself.
///
/// SwiftUI's own keyboard avoidance can keep the keyboard's inset after the keyboard has gone (a
/// sheet closed with a field focused, Reduce Motion with cross-fade transitions, returning to a
/// screen), leaving the bottom of the screen empty with nothing to bring it back. The layout guide
/// follows the keyboard itself, an interactive dismissal included, and reads zero once it is
/// gone.
struct KeyboardOverlapReader: UIViewRepresentable {
    /// The covered height in points and the duration of the keyboard animation that moved it,
    /// zero while a finger drags the keyboard.
    let onChange: @MainActor (CGFloat, TimeInterval) -> Void

    func makeUIView(context: Context) -> KeyboardOverlapView {
        let view = KeyboardOverlapView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: KeyboardOverlapView, context: Context) {
        view.onChange = onChange
    }
}

final class KeyboardOverlapView: UIView {
    var onChange: (@MainActor (CGFloat, TimeInterval) -> Void)?
    private var reported: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        // Away, the keyboard's guide sits at the bottom edge rather than above the home
        // indicator, so the reading is zero whatever safe area this view is given.
        keyboardLayoutGuide.usesBottomSafeArea = false
        // A marker on the guide, so every move of the keyboard lays this view out again.
        let marker = UIView()
        marker.translatesAutoresizingMaskIntoConstraints = false
        marker.isHidden = true
        addSubview(marker)
        NSLayoutConstraint.activate([
            marker.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            marker.leadingAnchor.constraint(equalTo: leadingAnchor),
            marker.widthAnchor.constraint(equalToConstant: 0),
            marker.heightAnchor.constraint(equalToConstant: 0),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The keyboard may have come or gone while this screen was off the window.
        reported = nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil else { return }
        let overlap = max(0, bounds.height - keyboardLayoutGuide.layoutFrame.minY)
        if let reported, abs(reported - overlap) < 0.5 { return }
        reported = overlap
        let duration = UIView.inheritedAnimationDuration
        // Reported after this layout pass: SwiftUI may be the one laying this view out.
        Task { @MainActor [weak self] in self?.onChange?(overlap, duration) }
    }
}
