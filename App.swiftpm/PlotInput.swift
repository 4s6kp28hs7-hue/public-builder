import SwiftUI
import UIKit

// MARK: - Puntatore, rotella, trackpad, tocco e tastiera sopra un grafico
// SwiftUI non dà la rotella né distingue mouse e dito: qui ogni gesto ha il suo riconoscitore.
//   passaggio e dito: cursore · trascinare col mouse: seleziona · rotella e pizzico: zoom
//   ⇧ rotella, scorrimento orizzontale o due dita: sposta · doppio clic: giro intero
//   clic destro o tocco prolungato: il nostro menu (DeskMenu)

struct PlotInput: UIViewRepresentable {
    var onCursor: (CGFloat) -> Void
    var onSelect: (CGFloat, CGFloat, Bool) -> Void          // inizio, fine, finito
    var onZoom: (CGFloat, CGFloat) -> Void                  // fattore, punto
    var onPan: (CGFloat) -> Void                            // punti verso destra
    var onReset: () -> Void
    var onStep: (Int) -> Void                               // frecce
    var onMenu: (CGFloat, CGPoint) -> Void                  // punto nel grafico, punto nella finestra
    var onPress: () -> Void = {}                            // clic: il pannello diventa quello attivo

    func makeUIView(context: Context) -> PlotInputView {
        let v = PlotInputView()
        v.owner = self
        return v
    }

    func updateUIView(_ v: PlotInputView, context: Context) { v.owner = self }
}

final class PlotInputView: UIView, UIGestureRecognizerDelegate {
    var owner: PlotInput?
    private var dragStart: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover(_:))))

        let mouse = UIPanGestureRecognizer(target: self, action: #selector(mouseDrag(_:)))
        mouse.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        mouse.delegate = self
        addGestureRecognizer(mouse)

        let finger = UIPanGestureRecognizer(target: self, action: #selector(fingerDrag(_:)))
        finger.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                    NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        finger.maximumNumberOfTouches = 1
        addGestureRecognizer(finger)

        let twoFingers = UIPanGestureRecognizer(target: self, action: #selector(twoFingerDrag(_:)))
        twoFingers.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoFingers.minimumNumberOfTouches = 2
        twoFingers.delegate = self
        addGestureRecognizer(twoFingers)

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        addGestureRecognizer(double)
        // Il clic singolo non aspetta il doppio: porta solo il cursore
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))

        let right = UITapGestureRecognizer(target: self, action: #selector(rightClicked(_:)))
        SecondaryClick.prepare(right)
        addGestureRecognizer(right)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        HoldPress.prepare(hold)
        addGestureRecognizer(hold)
    }

    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
            || (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
    }

    @objc private func hover(_ g: UIHoverGestureRecognizer) {
        if g.state == .began || g.state == .changed { owner?.onCursor(g.location(in: self).x) }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        owner?.onPress()
        becomeFirstResponder()
        owner?.onCursor(g.location(in: self).x)
    }

    @objc private func doubleTapped() { owner?.onReset() }

    @objc private func mouseDrag(_ g: UIPanGestureRecognizer) {
        let x = g.location(in: self).x
        switch g.state {
        case .began:
            owner?.onPress()
            becomeFirstResponder()
            dragStart = x - g.translation(in: self).x
            owner?.onSelect(dragStart ?? x, x, false)
        case .changed:
            if let s = dragStart { owner?.onSelect(s, x, false) }
        case .ended:
            if let s = dragStart { owner?.onSelect(s, x, true) }
            dragStart = nil
        default:
            if let s = dragStart { owner?.onSelect(s, s, true) }        // annullato: nessun tratto
            dragStart = nil
        }
    }

    @objc private func fingerDrag(_ g: UIPanGestureRecognizer) {
        if g.state == .began || g.state == .changed { owner?.onCursor(g.location(in: self).x) }
    }

    @objc private func twoFingerDrag(_ g: UIPanGestureRecognizer) {
        guard g.state == .changed else { return }
        owner?.onPan(g.translation(in: self).x)
        g.setTranslation(.zero, in: self)
    }

    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        if g.modifierFlags.contains(.shift) || abs(t.x) > abs(t.y) {
            owner?.onPan(abs(t.x) > abs(t.y) ? t.x : t.y)
        } else if t.y != 0 {
            owner?.onZoom(exp(-t.y * 0.006), g.location(in: self).x)
        }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard g.state == .changed, g.scale > 0 else { return }
        owner?.onZoom(1 / g.scale, g.location(in: self).x)
        g.scale = 1
    }

    @objc private func rightClicked(_ g: UITapGestureRecognizer) { if g.state == .ended { menu(g) } }

    @objc private func held(_ g: UILongPressGestureRecognizer) { if g.state == .began { menu(g) } }

    private func menu(_ g: UIGestureRecognizer) {
        owner?.onPress()
        let x: CGFloat = g.location(in: self).x
        owner?.onCursor(x)
        owner?.onMenu(x, g.location(in: nil))
    }

    /// Trascinare col pulsante destro non seleziona un tratto.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        !event.buttonMask.contains(.secondary)
    }

    // Frecce: solo dopo un clic sul grafico, così non rubano i tasti ai campi di testo
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        let keys: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, []), (UIKeyCommand.inputRightArrow, []),
            (UIKeyCommand.inputLeftArrow, .shift), (UIKeyCommand.inputRightArrow, .shift),
            (UIKeyCommand.inputEscape, []),
        ]
        return keys.map { key, flags in
            let c = UIKeyCommand(input: key, modifierFlags: flags, action: #selector(pressed(_:)))
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }

    @objc private func pressed(_ c: UIKeyCommand) {
        let n = c.modifierFlags.contains(.shift) ? 10 : 1
        switch c.input {
        case UIKeyCommand.inputLeftArrow: owner?.onStep(-n)
        case UIKeyCommand.inputRightArrow: owner?.onStep(n)
        default: owner?.onReset()
        }
    }
}
