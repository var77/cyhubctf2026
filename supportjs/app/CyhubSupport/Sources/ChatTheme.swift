// ChatTheme -- small design system shared by the chat and the support inbox.
//
// Everything here is presentation only; the message/bridge plumbing and the
// interactive-card rendering live elsewhere.

import UIKit

enum ChatTheme {

    // Palette (deep navy + electric blue, matching the card HTML).
    static let bg        = UIColor(red: 11/255,  green: 14/255,  blue: 19/255,  alpha: 1)
    static let surface   = UIColor(red: 21/255,  green: 26/255,  blue: 34/255,  alpha: 1)
    static let raised    = UIColor(red: 27/255,  green: 34/255,  blue: 48/255,  alpha: 1)
    static let line      = UIColor(red: 36/255,  green: 44/255,  blue: 58/255,  alpha: 1)
    static let text      = UIColor(red: 232/255, green: 237/255, blue: 244/255, alpha: 1)
    static let muted     = UIColor(red: 138/255, green: 148/255, blue: 166/255, alpha: 1)
    static let accent    = UIColor(red: 59/255,  green: 130/255, blue: 246/255, alpha: 1)
    static let accentDim = UIColor(red: 59/255,  green: 130/255, blue: 246/255, alpha: 0.16)
    static let online    = UIColor(red: 52/255,  green: 211/255, blue: 153/255, alpha: 1)
    static let danger    = UIColor(red: 248/255, green: 113/255, blue: 113/255, alpha: 1)

    // MARK: type

    static func roundedTitle(_ size: CGFloat,
                             _ weight: UIFont.Weight = .bold) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: d, size: size)
        }
        return base
    }

    // MARK: controls

    /// Filled input with a rounded raised background.
    static func field(_ placeholder: String, secure: Bool = false,
                      height: CGFloat = 52) -> UITextField {
        let f = UITextField()
        configure(f, placeholder: placeholder, secure: secure)
        f.backgroundColor = raised
        f.layer.cornerRadius = 14
        f.layer.borderWidth = 1
        f.layer.borderColor = line.cgColor
        f.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        f.leftViewMode = .always
        f.translatesAutoresizingMaskIntoConstraints = false
        f.heightAnchor.constraint(equalToConstant: height).isActive = true
        return f
    }

    /// Bare input to drop inside a rounded composer container.
    static func plainField(_ placeholder: String) -> UITextField {
        let f = UITextField()
        configure(f, placeholder: placeholder, secure: false)
        f.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 4, height: 1))
        f.leftViewMode = .always
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }

    private static func configure(_ f: UITextField, placeholder: String, secure: Bool) {
        f.placeholder = placeholder
        f.isSecureTextEntry = secure
        f.autocapitalizationType = .none
        f.autocorrectionType = .no
        f.spellCheckingType = .no
        f.font = .systemFont(ofSize: 16)
        f.textColor = text
        f.tintColor = accent
        f.attributedPlaceholder = NSAttributedString(
            string: placeholder, attributes: [.foregroundColor: muted])
    }

    static func primaryButton(_ title: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.backgroundColor = accent
        b.layer.cornerRadius = 14
        b.translatesAutoresizingMaskIntoConstraints = false
        b.heightAnchor.constraint(equalToConstant: 52).isActive = true
        return b
    }

    static func textButton(_ title: String) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(accent, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    static func iconButton(_ symbol: String, pointSize: CGFloat,
                           tint: UIColor, background: UIColor? = nil) -> UIButton {
        let b = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        b.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        b.tintColor = tint
        if let background = background { b.backgroundColor = background }
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    static func avatarView(size: CGFloat, symbol: String,
                           tint: UIColor = .white,
                           background: UIColor = accent) -> UIView {
        let v = UIView()
        v.backgroundColor = background
        v.layer.cornerRadius = size / 2
        v.clipsToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        let iv = UIImageView(image: UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.46, weight: .semibold)))
        iv.tintColor = tint
        iv.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(iv)
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: size),
            v.heightAnchor.constraint(equalToConstant: size),
            iv.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: v.centerYAnchor),
        ])
        return v
    }

    static func dot(size: CGFloat, color: UIColor) -> UIView {
        let v = UIView()
        v.backgroundColor = color
        v.layer.cornerRadius = size / 2
        v.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: size),
            v.heightAnchor.constraint(equalToConstant: size),
        ])
        return v
    }

    static func card() -> UIView {
        let v = UIView()
        v.backgroundColor = surface
        v.layer.cornerRadius = 16
        v.layer.borderWidth = 1
        v.layer.borderColor = line.cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }

    static func hairline() -> UIView {
        let v = UIView()
        v.backgroundColor = line
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return v
    }

    static func sectionLabel(_ title: String) -> UILabel {
        let l = UILabel()
        l.text = title.uppercased()
        l.font = .systemFont(ofSize: 11, weight: .semibold)
        l.textColor = muted
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }

    // MARK: time

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static func timeString(_ millis: Int64?) -> String? {
        guard let millis = millis else { return nil }
        return clock.string(from: Date(timeIntervalSince1970: Double(millis) / 1000))
    }
}
