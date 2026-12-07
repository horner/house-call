import SwiftUI
import UIKit

struct TVRemoteActivityObserver: UIViewRepresentable {
    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ObserverView, context: Context) {}

    final class ObserverView: UIView, UIGestureRecognizerDelegate {
        private var lastInput: TimeInterval?
        private lazy var input: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer()
            let buttons: [UIPress.PressType] = [.upArrow, .downArrow, .leftArrow, .rightArrow, .select, .menu, .playPause, .pageUp, .pageDown]
            recognizer.allowedPressTypes = buttons.map { NSNumber(value: $0.rawValue) }
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            recognizer.delegate = self
            return recognizer
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            input.view?.removeGestureRecognizer(input)
            window?.addGestureRecognizer(input)
        }

        // Observe the input on the window, including over sheets. Decline it so tvOS
        // continues to deliver the original button or swipe to the focused control.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            handleRemoteInput(at: press.timestamp, menu: press.type == .menu)
            return false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            handleRemoteInput(at: touch.timestamp, menu: false)
            return false
        }

        private func handleRemoteInput(at timestamp: TimeInterval, menu: Bool) {
            guard window?.windowScene?.activationState == .foregroundActive else { return }
            let afterIdle = lastInput.map { timestamp - $0 >= 30 } ?? true
            lastInput = timestamp
            let app = UIApplication.shared
            guard !app.isIdleTimerDisabled || menu || afterIdle else { return }

            // Renew the foreground idle-timer request even if UIKit still reports it as set.
            if app.isIdleTimerDisabled { app.isIdleTimerDisabled = false }
            app.isIdleTimerDisabled = true
        }
    }
}
