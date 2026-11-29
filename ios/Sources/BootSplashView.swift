import UIKit

/// A native launch animation while Android prepares its first visible frame.
final class BootSplashView: UIView {
    private let logo = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let ring = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let halo = CAShapeLayer()
    private let dots = (0..<3).map { _ in CALayer() }
    private var animating = false
    private let green = UIColor(red: 138/255, green: 247/255, blue: 176/255, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 11/255, green: 22/255, blue: 38/255, alpha: 1)
        isUserInteractionEnabled = false
        halo.fillColor = green.withAlphaComponent(0.06).cgColor
        halo.shadowColor = green.cgColor
        halo.shadowOpacity = 0.22
        halo.shadowRadius = 36
        halo.shadowOffset = .zero
        layer.addSublayer(halo)
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = green.withAlphaComponent(0.12).cgColor
        ring.lineWidth = 1
        layer.addSublayer(ring)
        arc.fillColor = UIColor.clear.cgColor
        arc.strokeColor = green.withAlphaComponent(0.8).cgColor
        arc.lineWidth = 2
        arc.lineCap = .round
        arc.strokeEnd = 0.18
        layer.addSublayer(arc)
        if let path = Bundle.main.path(forResource: "AndroCoreLogo", ofType: "png") {
            logo.image = UIImage(contentsOfFile: path)
        }
        logo.contentMode = .scaleAspectFit
        addSubview(logo)
        title.attributedText = NSAttributedString(string: "AndroCore", attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: 27, weight: .semibold),
            .foregroundColor: UIColor.white,
            .kern: 1.2,
        ])
        title.textAlignment = .center
        addSubview(title)
        subtitle.text = "Starting Android 13"
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.textColor = UIColor.white.withAlphaComponent(0.5)
        subtitle.textAlignment = .center
        addSubview(subtitle)
        for dot in dots {
            dot.backgroundColor = green.cgColor
            dot.cornerRadius = 3
            dot.opacity = 0.25
            layer.addSublayer(dot)
        }
        isAccessibilityElement = true
        accessibilityLabel = "AndroCore. Starting Android 13."
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = min(bounds.width * 0.6, 280)
        let center = CGPoint(x: bounds.midX, y: bounds.midY - 62)
        let orbit = size * 0.48
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        logo.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        logo.center = center
        for shape in [halo, ring, arc] {
            shape.bounds = CGRect(x: 0, y: 0, width: orbit * 2, height: orbit * 2)
            shape.position = center
            shape.path = UIBezierPath(ovalIn: shape.bounds.insetBy(dx: 3, dy: 3)).cgPath
        }
        title.frame = CGRect(x: 20, y: center.y + size/2 + 24, width: bounds.width - 40, height: 38)
        subtitle.frame = CGRect(x: 20, y: title.frame.maxY + 6, width: bounds.width - 40, height: 24)
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: bounds.midX + CGFloat(index - 1) * 16 - 3,
                               y: subtitle.frame.maxY + 24, width: 6, height: 6)
        }
        CATransaction.commit()
    }

    func start() {
        guard !animating else { return }
        animating = true
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = -Double.pi / 2
        turn.toValue = Double.pi * 1.5
        turn.duration = 3.5
        turn.repeatCount = .infinity
        arc.add(turn, forKey: "orbit")
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.97
        breathe.toValue = 1.03
        breathe.duration = 1.5
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        logo.layer.add(breathe, forKey: "breathe")
        let glow = CABasicAnimation(keyPath: "opacity")
        glow.fromValue = 0.35
        glow.toValue = 1
        glow.duration = 1.5
        glow.autoreverses = true
        glow.repeatCount = .infinity
        halo.add(glow, forKey: "glow")
        for (index, dot) in dots.enumerated() {
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0.25, 1, 0.25]
            pulse.keyTimes = [0, 0.5, 1]
            pulse.duration = 1.35
            pulse.beginTime = CACurrentMediaTime() + Double(index) * 0.15
            pulse.repeatCount = .infinity
            dot.add(pulse, forKey: "pulse")
        }
    }

    func stop() {
        animating = false
        for item in [arc, halo, logo.layer] + dots { item.removeAllAnimations() }
    }
}
