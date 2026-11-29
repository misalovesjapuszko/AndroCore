import UIKit

/// Always reachable while Android is running, including when its display is off.
final class GuestControlsButton: UIButton {
    private var dragOrigin = CGPoint.zero
    override init(frame: CGRect) {
        super.init(frame: frame)
        var style = UIButton.Configuration.filled()
        style.image = UIImage(systemName: "slider.horizontal.3")
        style.baseBackgroundColor = BootSplashView.canvasColor.withAlphaComponent(0.9)
        style.baseForegroundColor = BootSplashView.accentColor
        style.cornerStyle = .capsule
        configuration = style
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.15).cgColor
        accessibilityLabel = "Android controls"
        accessibilityHint = "Volume, power and navigation buttons"
        showsMenuAsPrimaryAction = true
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
        let keys: [(String, String, Int32)] = [
            ("Volume up", "speaker.wave.2.fill", 115),
            ("Volume down", "speaker.wave.1.fill", 114),
            ("Power / wake", "power", 116),
            ("Home", "house", 172),
            ("Back", "chevron.backward", 158),
            ("Recents", "rectangle.stack", 580),
        ]
        menu = UIMenu(title: "Android controls", children: keys.map { title, symbol, code in
            UIAction(title: title, image: UIImage(systemName: symbol)) { _ in
                let result = indroid_neo_key(code, 1)
                guard result == 0 else {
                    LogStore.shared.append("[input] Android key request failed: \(result)\n")
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    _ = indroid_neo_key(code, 0)
                }
            }
        })
    }
    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        guard let container = superview else { return }
        if gesture.state == .began { dragOrigin = CGPoint(x: transform.tx, y: transform.ty) }
        let delta = gesture.translation(in: container)
        let safe = container.bounds.inset(by: container.safeAreaInsets).insetBy(dx: 8, dy: 8)
        let x = min(max(center.x + dragOrigin.x + delta.x, safe.minX + bounds.width/2), safe.maxX - bounds.width/2)
        let y = min(max(center.y + dragOrigin.y + delta.y, safe.minY + bounds.height/2), safe.maxY - bounds.height/2)
        transform = CGAffineTransform(translationX: x - center.x, y: y - center.y)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
