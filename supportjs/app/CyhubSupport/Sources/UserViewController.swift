// Cyhub Support -- user mode.
//
// A normal chat client: sign-in screen, then a conversation with support
// rendered in a WKWebView. Messages can be plain text or an `animate-text`
// interactive card (the card's text is rendered verbatim -- the stored-XSS
// footgun lives in CardRenderer, untouched here).

import UIKit
import WebKit

final class UserViewController: UIViewController, UITextFieldDelegate {

    private var api = ApiClient(base: AppConfig.shared.serverURL)
    private var webView: WKWebView!
    private var bridge: EngineBridge!
    private var refreshTimer: Timer?
    private var lastSignature = ""

    // --- auth screen -------------------------------------------------
    private let authContainer = UIView()
    private let userField = ChatTheme.field("Username")
    private let passField = ChatTheme.field("Password", secure: true)
    private let authError = UILabel()
    private let signInButton = ChatTheme.primaryButton("Sign in")
    private var authCenterY: NSLayoutConstraint!

    // --- chat screen -------------------------------------------------
    private let chatContainer = UIView()
    private let composeField = ChatTheme.plainField("Message")
    private let composerBox = UIView()
    private var composerBottom: NSLayoutConstraint!
    private let plusButton = ChatTheme.iconButton("plus", pointSize: 16, tint: ChatTheme.muted)
    private let animateChip = UIButton(type: .system)
    private let sendButton = ChatTheme.iconButton("arrow.up", pointSize: 16, tint: .white,
                                                  background: ChatTheme.accent)
    private var cardMode = false
    private var animateOn = false
    private var keyboardOverlap: CGFloat = 0

    // MARK: lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ChatTheme.bg
        buildAuth()
        buildChat()
        showAuth()

        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardChanged(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardChanged(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)

        // Optional headless auto-login (LOGIN_USER/LOGIN_PASS).
        if let u = AppConfig.shared.loginUsername, let p = AppConfig.shared.loginPassword {
            userField.text = u
            passField.text = p
            authenticate("login")
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if keyboardOverlap == 0 {
            composerBottom.constant = -view.safeAreaInsets.bottom
        }
    }

    // MARK: auth UI

    private func buildAuth() {
        view.addSubview(authContainer)
        authContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            authContainer.topAnchor.constraint(equalTo: view.topAnchor),
            authContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            authContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            authContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        authContainer.addGestureRecognizer(tap)

        let logo = ChatTheme.avatarView(size: 78,
                                        symbol: "bubble.left.and.bubble.right.fill",
                                        tint: .white, background: ChatTheme.accent)
        let logoWrap = UIView()
        logoWrap.translatesAutoresizingMaskIntoConstraints = false
        logoWrap.addSubview(logo)
        NSLayoutConstraint.activate([
            logo.centerXAnchor.constraint(equalTo: logoWrap.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: logoWrap.centerYAnchor),
            logoWrap.heightAnchor.constraint(equalToConstant: 78),
        ])

        let title = UILabel()
        title.text = "Cyhub Support"
        title.font = ChatTheme.roundedTitle(30)
        title.textColor = ChatTheme.text
        title.textAlignment = .center

        let subtitle = UILabel()
        subtitle.text = "How can we help today?"
        subtitle.font = .systemFont(ofSize: 14)
        subtitle.textColor = ChatTheme.muted
        subtitle.textAlignment = .center

        userField.delegate = self
        userField.returnKeyType = .next
        passField.delegate = self
        passField.returnKeyType = .go

        authError.font = .systemFont(ofSize: 13)
        authError.textColor = ChatTheme.danger
        authError.textAlignment = .center
        authError.numberOfLines = 0
        authError.isHidden = true

        signInButton.addTarget(self, action: #selector(doLogin), for: .touchUpInside)
        let createButton = ChatTheme.textButton("Create an account")
        createButton.addTarget(self, action: #selector(doRegister), for: .touchUpInside)

        let footer = UILabel()
        footer.text = "Private conversation with our support team."
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = ChatTheme.muted
        footer.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [
            logoWrap, title, subtitle, userField, passField, authError, signInButton, createButton, footer
        ])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 12
        stack.setCustomSpacing(6, after: title)
        stack.setCustomSpacing(26, after: subtitle)
        stack.setCustomSpacing(18, after: passField)
        stack.setCustomSpacing(14, after: createButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        authContainer.addSubview(stack)

        authCenterY = stack.centerYAnchor.constraint(equalTo: authContainer.centerYAnchor)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: authContainer.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: authContainer.trailingAnchor, constant: -26),
            authCenterY,
        ])
    }

    // MARK: chat UI

    private func buildChat() {
        view.addSubview(chatContainer)
        chatContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            chatContainer.topAnchor.constraint(equalTo: view.topAnchor),
            chatContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            chatContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chatContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let header = UIView()
        header.backgroundColor = ChatTheme.surface
        header.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.addSubview(header)

        let avatar = ChatTheme.avatarView(size: 40, symbol: "headphones",
                                          tint: .white, background: ChatTheme.accent)
        let title = UILabel()
        title.text = "Cyhub Support"
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = ChatTheme.text
        let statusDot = ChatTheme.dot(size: 7, color: ChatTheme.online)
        let status = UILabel()
        status.text = "Online"
        status.font = .systemFont(ofSize: 12)
        status.textColor = ChatTheme.muted
        let statusRow = UIStackView(arrangedSubviews: [statusDot, status])
        statusRow.axis = .horizontal
        statusRow.spacing = 5
        statusRow.alignment = .center
        let titleStack = UIStackView(arrangedSubviews: [title, statusRow])
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.alignment = .leading
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        let signOut = ChatTheme.iconButton("rectangle.portrait.and.arrow.right",
                                           pointSize: 15, tint: ChatTheme.muted)
        signOut.addTarget(self, action: #selector(signOutTapped), for: .touchUpInside)

        [avatar, titleStack, signOut].forEach { header.addSubview($0) }
        let hair = ChatTheme.hairline()
        chatContainer.addSubview(hair)

        let (wv, br) = CardWebView.make(frame: .zero, bridgeName: AppConfig.shared.bridgeName)
        webView = wv
        bridge = br
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        chatContainer.addSubview(wv)

        composerBox.backgroundColor = ChatTheme.surface
        composerBox.translatesAutoresizingMaskIntoConstraints = false
        chatContainer.addSubview(composerBox)
        let compHair = ChatTheme.hairline()
        composerBox.addSubview(compHair)

        plusButton.layer.cornerRadius = 19
        plusButton.backgroundColor = ChatTheme.raised
        plusButton.addTarget(self, action: #selector(toggleCardMode), for: .touchUpInside)
        plusButton.widthAnchor.constraint(equalToConstant: 38).isActive = true
        plusButton.heightAnchor.constraint(equalToConstant: 38).isActive = true

        let fieldBox = UIView()
        fieldBox.backgroundColor = ChatTheme.raised
        fieldBox.layer.cornerRadius = 20
        fieldBox.translatesAutoresizingMaskIntoConstraints = false
        fieldBox.addSubview(composeField)
        composeField.delegate = self
        composeField.returnKeyType = .send
        NSLayoutConstraint.activate([
            composeField.leadingAnchor.constraint(equalTo: fieldBox.leadingAnchor, constant: 14),
            composeField.trailingAnchor.constraint(equalTo: fieldBox.trailingAnchor, constant: -12),
            composeField.topAnchor.constraint(equalTo: fieldBox.topAnchor),
            composeField.bottomAnchor.constraint(equalTo: fieldBox.bottomAnchor),
            fieldBox.heightAnchor.constraint(equalToConstant: 40),
        ])

        animateChip.setTitle("Animate", for: .normal)
        animateChip.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        animateChip.layer.cornerRadius = 14
        animateChip.layer.borderWidth = 1
        animateChip.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        animateChip.addTarget(self, action: #selector(toggleAnimate), for: .touchUpInside)
        animateChip.isHidden = true
        animateChip.translatesAutoresizingMaskIntoConstraints = false

        sendButton.layer.cornerRadius = 21
        sendButton.addTarget(self, action: #selector(doSend), for: .touchUpInside)
        sendButton.widthAnchor.constraint(equalToConstant: 42).isActive = true
        sendButton.heightAnchor.constraint(equalToConstant: 42).isActive = true

        let row = UIStackView(arrangedSubviews: [plusButton, fieldBox, animateChip, sendButton])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        composerBox.addSubview(row)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: chatContainer.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 62),

            avatar.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            avatar.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleStack.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            titleStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            signOut.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            signOut.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            signOut.widthAnchor.constraint(equalToConstant: 36),
            signOut.heightAnchor.constraint(equalToConstant: 36),

            hair.topAnchor.constraint(equalTo: header.bottomAnchor),
            hair.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            hair.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),

            wv.topAnchor.constraint(equalTo: hair.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),
            wv.bottomAnchor.constraint(equalTo: composerBox.topAnchor),

            composerBox.leadingAnchor.constraint(equalTo: chatContainer.leadingAnchor),
            composerBox.trailingAnchor.constraint(equalTo: chatContainer.trailingAnchor),

            compHair.topAnchor.constraint(equalTo: composerBox.topAnchor),
            compHair.leadingAnchor.constraint(equalTo: composerBox.leadingAnchor),
            compHair.trailingAnchor.constraint(equalTo: composerBox.trailingAnchor),

            row.topAnchor.constraint(equalTo: composerBox.topAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: composerBox.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: composerBox.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: composerBox.bottomAnchor, constant: -8),
        ])
        composerBottom = composerBox.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        composerBottom.isActive = true
    }

    // MARK: screen switching

    private func showAuth() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        lastSignature = ""
        chatContainer.isHidden = true
        authContainer.isHidden = false
        view.endEditing(true)
    }

    private func showChat() {
        authContainer.isHidden = true
        chatContainer.isHidden = false
        lastSignature = ""
        startRefreshing()
    }

    private func showSupportInbox(token: String) {
        let inbox = SupportInboxViewController(token: token)
        if let window = view.window {
            window.rootViewController = inbox
        } else {
            inbox.modalPresentationStyle = .fullScreen
            present(inbox, animated: false)
        }
    }

    // MARK: auth

    @objc private func doRegister() { authenticate("register") }
    @objc private func doLogin() { authenticate("login") }

    private func authenticate(_ kind: String) {
        let u = (userField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let p = passField.text ?? ""
        guard !u.isEmpty, !p.isEmpty else {
            showAuthError("Enter a username and password.")
            return
        }
        signInButton.isEnabled = false
        signInButton.alpha = 0.6
        authError.isHidden = true
        Task {
            do {
                try await api.auth(kind, username: u, password: p)
                let who = try await api.me()
                await MainActor.run {
                    self.signInButton.isEnabled = true
                    self.signInButton.alpha = 1
                    if who.role == "support" {
                        self.showSupportInbox(token: self.api.token ?? "")
                    } else {
                        self.showChat()
                    }
                }
            } catch {
                await MainActor.run {
                    self.signInButton.isEnabled = true
                    self.signInButton.alpha = 1
                    self.showAuthError("Could not sign in. Check your details.")
                }
            }
        }
    }

    private func showAuthError(_ message: String) {
        authError.text = message
        authError.isHidden = false
    }

    @objc private func signOutTapped() {
        api.token = nil
        webView?.stopLoading()
        showAuth()
    }

    // MARK: composing

    @objc private func toggleCardMode() {
        cardMode.toggle()
        updateComposerMode()
    }

    @objc private func toggleAnimate() {
        animateOn.toggle()
        updateAnimateChip()
    }

    private func updateComposerMode() {
        composeField.placeholder = cardMode ? "Card text" : "Message"
        composeField.attributedPlaceholder = NSAttributedString(
            string: composeField.placeholder ?? "",
            attributes: [.foregroundColor: ChatTheme.muted])
        animateChip.isHidden = !cardMode
        plusButton.tintColor = cardMode ? ChatTheme.accent : ChatTheme.muted
        plusButton.backgroundColor = cardMode ? ChatTheme.accentDim : ChatTheme.raised
        updateAnimateChip()
    }

    private func updateAnimateChip() {
        animateChip.setTitleColor(animateOn ? ChatTheme.accent : ChatTheme.muted, for: .normal)
        animateChip.layer.borderColor = (animateOn ? ChatTheme.accent : ChatTheme.line).cgColor
        animateChip.backgroundColor = animateOn ? ChatTheme.accentDim : .clear
    }

    @objc private func doSend() {
        let text = composeField.text ?? ""
        guard !text.isEmpty else { return }
        let asCard = cardMode
        let animate = animateOn
        composeField.text = ""
        view.endEditing(true)
        Task {
            do {
                if asCard { try await api.sendCard(text: text, animate: animate) }
                else { try await api.sendText(text) }
                await refresh()
            } catch {
                await MainActor.run { self.alert("Send failed", "Please try again.") }
            }
        }
    }

    // MARK: refresh

    private func startRefreshing() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
        Task { await refresh() }
    }

    private func refresh() async {
        guard let msgs = try? await api.messages() else { return }
        let signature = msgs.map { $0.id }.joined(separator: "|")
        guard signature != lastSignature else { return }
        lastSignature = signature

        let bubbles = msgs.map { m -> Bubble in
            let time = ChatTheme.timeString(m.createdAt)
            if m.type == "interactive" {
                return Bubble(sender: m.sender, interactive: true, text: m.text ?? "",
                              animate: m.animate ?? false, time: time)
            }
            return Bubble(sender: m.sender, interactive: false, text: m.body ?? "",
                          animate: false, time: time)
        }
        let html = CardRenderer.document(bubbles, bridgeName: AppConfig.shared.bridgeName,
                                         viewer: "user")
        await MainActor.run {
            self.webView.loadHTMLString(html, baseURL: AppConfig.shared.serverURL)
        }
    }

    // MARK: keyboard

    @objc private func keyboardChanged(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frame = view.convert(end, from: nil)
        let overlap = max(0, view.bounds.maxY - frame.minY)
        keyboardOverlap = overlap
        let animate = note.name != UIResponder.keyboardWillHideNotification
        if !chatContainer.isHidden {
            composerBottom.constant = overlap > 0 ? -overlap : -view.safeAreaInsets.bottom
        }
        if !authContainer.isHidden {
            authCenterY.constant = overlap > 0 ? -min(overlap, 320) * 0.5 : 0
        }
        if animate {
            UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
        } else {
            view.layoutIfNeeded()
        }
    }

    @objc private func dismissKeyboard() { view.endEditing(true) }

    // MARK: UITextFieldDelegate

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === userField {
            passField.becomeFirstResponder()
        } else if textField === passField {
            doLogin()
        } else if textField === composeField {
            doSend()
        }
        return true
    }

    private func alert(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
