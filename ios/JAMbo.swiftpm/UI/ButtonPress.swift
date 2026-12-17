import Core
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Нажатие кнопки начинается при касании. Другой палец может в это время держать соседнюю кнопку или крутить ручку.
struct ButtonPress: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let pressed: () -> Void
    let released: (_ cancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        return Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> PressRecognizer {
        let recognizer = PressRecognizer()
        recognizer.isEnabled = enabled
        recognizer.delegate = context.coordinator
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: PressRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: PressRecognizer, context: Context) {
        switch recognizer.state {
        case .began: pressed()
        case .ended: released(false)
        case .cancelled: released(true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            return true
        }
    }
}

final class PressRecognizer: UIGestureRecognizer {
    private var finger: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, let touch = touches.first else { return }
        finger = touch
        state = .began
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let finger, touches.contains(finger) { state = .ended }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let finger, touches.contains(finger) { state = .cancelled }
    }

    override func reset() {
        super.reset()
        finger = nil
    }
}
