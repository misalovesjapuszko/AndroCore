import UIKit

/// Quiet branding while Android prepares its first visible frame.
final class BootSplashView: UIView {
    static let canvasColor = UIColor(red: 8/255, green: 13/255, blue: 18/255, alpha: 1)
    static let accentColor = UIColor(red: 138/255, green: 247/255, blue: 176/255, alpha: 1)

    private let glow = CAGradientLayer()
    private let brand = UIView()
    private let logo = UIImageView()
    private let wordmark = UILabel()
    private let status = UILabel()
    private let track = CAShapeLayer()
    private let spinner = CAShapeLayer()
    private var animating = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.canvasColor
        isUserInteractionEnabled = false

        glow.type = .radial
        glow.colors = [Self.accentColor.withAlphaComponent(0.065).cgColor,
                       Self.accentColor.withAlphaComponent(0).cgColor]
        glow.locations = [0, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(glow)

        addSubview(brand)
        if let path = Bundle.main.path(forResource: "AndroCoreLogo", ofType: "png") {
            logo.image = UIImage(contentsOfFile: path)
        }
        logo.contentMode = .scaleAspectFit
        brand.addSubview(logo)
        wordmark.text = "AndroCore"
        wordmark.textColor = UIColor(red: 239/255, green: 245/255, blue: 242/255, alpha: 1)
        wordmark.textAlignment = .center
        brand.addSubview(wordmark)

        status.text = "Starting Android"
        status.textColor = UIColor(red: 139/255, green: 155/255, blue: 150/255, alpha: 1)
        addSubview(status)
        for shape in [track, spinner] {
            shape.fillColor = UIColor.clear.cgColor
            shape.lineWidth = 1.5
            shape.lineCap = .round
            layer.addSublayer(shape)
        }
        track.strokeColor = Self.accentColor.withAlphaComponent(0.12).cgColor
        spinner.strokeColor = Self.accentColor.withAlphaComponent(0.85).cgColor
        spinner.strokeStart = 0
        spinner.strokeEnd = 0.26

        updateFonts()
        isAccessibilityElement = true
        accessibilityLabel = "AndroCore. Starting Android."
        NotificationCenter.default.addObserver(self, selector: #selector(motionPreferenceChanged),
                                              name: UIAccessibility.reduceMotionStatusDidChangeNotification,
                                              object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            updateFonts()
            setNeedsLayout()
        }
    }

    private func updateFonts() {
        wordmark.font = UIFontMetrics(forTextStyle: .title1).scaledFont(
            for: .systemFont(ofSize: 31, weight: .medium), maximumPointSize: 44)
        status.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .regular), maximumPointSize: 20)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let safe = bounds.inset(by: safeAreaInsets)
        let logoSize: CGFloat = min(132, safe.width * 0.34)
        let wordmarkHeight = ceil(wordmark.font.lineHeight)
        let brandHeight = logoSize + 8 + wordmarkHeight
        let centerY = safe.midY - min(36, safe.height * 0.06)
        let statusSize = status.sizeThatFits(CGSize(width: max(0, safe.width - 80), height: 40))
        let rowWidth = statusSize.width + 25
        let rowY = safe.maxY - min(68, safe.height * 0.12) - statusSize.height

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        brand.frame = CGRect(x: safe.minX + 24, y: centerY - brandHeight/2,
                             width: max(0, safe.width - 48), height: brandHeight)
        logo.frame = CGRect(x: (brand.bounds.width - logoSize)/2, y: 0,
                            width: logoSize, height: logoSize)
        wordmark.frame = CGRect(x: 0, y: logoSize + 8,
                                width: brand.bounds.width, height: wordmarkHeight)
        glow.frame = CGRect(x: safe.midX - 220, y: brand.frame.minY + logoSize/2 - 220,
                            width: 440, height: 440)
        status.frame = CGRect(x: safe.midX - rowWidth/2 + 25, y: rowY,
                              width: statusSize.width, height: statusSize.height)
        for shape in [track, spinner] {
            shape.bounds = CGRect(x: 0, y: 0, width: 14, height: 14)
            shape.position = CGPoint(x: safe.midX - rowWidth/2 + 7, y: status.frame.midY)
            shape.path = UIBezierPath(ovalIn: shape.bounds.insetBy(dx: 1, dy: 1)).cgPath
        }
        CATransaction.commit()
    }

    func start() {
        guard !animating else { return }
        animating = true
        startAnimations()
    }

    private func startAnimations() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = -Double.pi / 2
        turn.toValue = Double.pi * 1.5
        turn.duration = 1.2
        turn.repeatCount = .infinity
        spinner.add(turn, forKey: "turn")

        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.45
        breathe.toValue = 1
        breathe.duration = 3
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(breathe, forKey: "breathe")

        let reveal = CABasicAnimation(keyPath: "opacity")
        reveal.fromValue = 0
        reveal.toValue = 1
        reveal.duration = 0.65
        brand.layer.add(reveal, forKey: "reveal")
    }

    @objc private func motionPreferenceChanged() {
        stopAnimations()
        if animating { startAnimations() }
    }

    private func stopAnimations() {
        for item in [spinner, glow, brand.layer] { item.removeAllAnimations() }
    }

    func stop() {
        animating = false
        stopAnimations()
    }
}
