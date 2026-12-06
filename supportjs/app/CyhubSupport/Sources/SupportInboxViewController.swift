// Cyhub Support -- support-agent inbox (manual, login-based).
//
// Drives the same vulnerable render path as the headless reader bot:
//   - the flag field writes straight into the Keychain the native binding reads;
//   - the live queue loop polls GET /api/agent/queue and renders each card's
//     (attacker-controlled) text through CardRenderer + EngineBridge;
//   - one card per WebView load, so a crashing card does not take the app down.
//
// It is also a manual support client: pick a player's conversation, read the
// thread, and send text replies (POST /api/agent/reply). The bot and a human
// can work side by side; players' apps poll and show the replies.

import UIKit
import WebKit

final class SupportInboxViewController: UIViewController, UITextFieldDelegate {

    private let api: ApiClient
    private var webView: WKWebView!
    private var bridge: EngineBridge!

    // flag
    private let flagField = ChatTheme.plainField("Flag value")
    private let flagStatus = UILabel()

    // card preview
    private let emptyLabel = UILabel()

    // conversation / reply
    private let targetButton = UIButton(type: .system)
    private let transcriptView = UITextView()
    private let replyField = ChatTheme.plainField("Reply to customer…")
    private let sendButton = ChatTheme.iconButton("arrow.up", pointSize: 15,
                                                  tint: .white, background: ChatTheme.accent)
    private var selectedConvId: String?
    private var selectedUsername: String?

    // layout
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let composerBox = UIView()
    private var composerBottom: NSLayoutConstraint!
    private var keyboardOverlap: CGFloat = 0
    private var transcriptTimer: Timer?
    private var seen = Set<String>()

    init(token: String) {
        self.api = ApiClient(base: AppConfig.shared.serverURL, token: token)
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = ChatTheme.bg
        buildUI()

        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardChanged(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardChanged(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil)

        if let f = AppConfig.shared.provisionedFlag {
            flagField.text = f
            setFlag()
        }
        startTranscriptTimer()
        Task { await queueLoop() }
    }

    deinit {
        transcriptTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if keyboardOverlap == 0 {
            composerBottom.constant = -view.safeAreaInsets.bottom
        }
    }

    // MARK: UI

    private func buildUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        composerBox.backgroundColor = ChatTheme.surface
        composerBox.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composerBox)
        let topHair = ChatTheme.hairline()
        composerBox.addSubview(topHair)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: composerBox.topAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 18),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -18),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -36),

            composerBox.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerBox.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topHair.topAnchor.constraint(equalTo: composerBox.topAnchor),
            topHair.leadingAnchor.constraint(equalTo: composerBox.leadingAnchor),
            topHair.trailingAnchor.constraint(equalTo: composerBox.trailingAnchor),
        ])
        composerBottom = composerBox.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        composerBottom.isActive = true

        // --- header ---
        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.heightAnchor.constraint(equalToConstant: 46).isActive = true
        contentStack.addArrangedSubview(header)

        let title = UILabel()
        title.text = "Support Inbox"
        title.font = ChatTheme.roundedTitle(22)
        title.textColor = ChatTheme.text
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)

        let subtitle = UILabel()
        subtitle.text = "\(AppConfig.shared.serverURL.host ?? "server") · live queue"
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = ChatTheme.muted
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(subtitle)

        let dot = ChatTheme.dot(size: 7, color: ChatTheme.online)
        let live = UILabel()
        live.text = "Polling"
        live.font = .systemFont(ofSize: 12, weight: .medium)
        live.textColor = ChatTheme.muted
        live.translatesAutoresizingMaskIntoConstraints = false
        let liveRow = UIStackView(arrangedSubviews: [dot, live])
        liveRow.axis = .horizontal
        liveRow.spacing = 5
        liveRow.alignment = .center
        liveRow.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(liveRow)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: header.topAnchor),
            title.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            subtitle.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            liveRow.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            liveRow.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])

        // --- agent flag ---
        let flagCard = ChatTheme.card()
        flagCard.heightAnchor.constraint(equalToConstant: 110).isActive = true
        contentStack.addArrangedSubview(flagCard)

        let flagCap = ChatTheme.sectionLabel("Agent flag")
        flagCard.addSubview(flagCap)

        let flagBox = UIView()
        flagBox.backgroundColor = ChatTheme.raised
        flagBox.layer.cornerRadius = 12
        flagBox.layer.borderWidth = 1
        flagBox.layer.borderColor = ChatTheme.line.cgColor
        flagBox.translatesAutoresizingMaskIntoConstraints = false
        flagBox.addSubview(flagField)
        flagCard.addSubview(flagBox)
        flagField.delegate = self
        flagField.returnKeyType = .done

        let save = UIButton(type: .system)
        save.setTitle("Save", for: .normal)
        save.setTitleColor(.white, for: .normal)
        save.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        save.backgroundColor = ChatTheme.accent
        save.layer.cornerRadius = 12
        save.translatesAutoresizingMaskIntoConstraints = false
        save.addTarget(self, action: #selector(setFlagTapped), for: .touchUpInside)
        flagCard.addSubview(save)

        flagStatus.font = .systemFont(ofSize: 12)
        flagStatus.textColor = ChatTheme.muted
        flagStatus.numberOfLines = 1
        flagStatus.lineBreakMode = .byTruncatingTail
        flagStatus.translatesAutoresizingMaskIntoConstraints = false
        flagCard.addSubview(flagStatus)

        NSLayoutConstraint.activate([
            flagCap.topAnchor.constraint(equalTo: flagCard.topAnchor, constant: 12),
            flagCap.leadingAnchor.constraint(equalTo: flagCard.leadingAnchor, constant: 14),

            flagBox.topAnchor.constraint(equalTo: flagCap.bottomAnchor, constant: 8),
            flagBox.leadingAnchor.constraint(equalTo: flagCard.leadingAnchor, constant: 14),
            flagBox.heightAnchor.constraint(equalToConstant: 42),
            flagBox.trailingAnchor.constraint(equalTo: save.leadingAnchor, constant: -8),

            save.trailingAnchor.constraint(equalTo: flagCard.trailingAnchor, constant: -14),
            save.centerYAnchor.constraint(equalTo: flagBox.centerYAnchor),
            save.widthAnchor.constraint(equalToConstant: 68),
            save.heightAnchor.constraint(equalToConstant: 42),

            flagField.leadingAnchor.constraint(equalTo: flagBox.leadingAnchor, constant: 12),
            flagField.trailingAnchor.constraint(equalTo: flagBox.trailingAnchor, constant: -10),
            flagField.topAnchor.constraint(equalTo: flagBox.topAnchor),
            flagField.bottomAnchor.constraint(equalTo: flagBox.bottomAnchor),

            flagStatus.topAnchor.constraint(equalTo: flagBox.bottomAnchor, constant: 6),
            flagStatus.leadingAnchor.constraint(equalTo: flagCard.leadingAnchor, constant: 14),
            flagStatus.trailingAnchor.constraint(equalTo: flagCard.trailingAnchor, constant: -14),
        ])

        // --- card preview ---
        let previewCap = ChatTheme.sectionLabel("Message preview")
        contentStack.addArrangedSubview(previewCap)
        contentStack.setCustomSpacing(6, after: previewCap)

        let previewCard = UIView()
        previewCard.backgroundColor = ChatTheme.surface
        previewCard.layer.cornerRadius = 16
        previewCard.layer.borderWidth = 1
        previewCard.layer.borderColor = ChatTheme.line.cgColor
        previewCard.clipsToBounds = true
        previewCard.translatesAutoresizingMaskIntoConstraints = false
        previewCard.heightAnchor.constraint(equalToConstant: 140).isActive = true
        contentStack.addArrangedSubview(previewCard)

        let (wv, br) = CardWebView.make(frame: .zero, bridgeName: AppConfig.shared.bridgeName)
        webView = wv
        bridge = br
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        previewCard.addSubview(wv)

        emptyLabel.text = "Waiting for a card…"
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = ChatTheme.muted
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            wv.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 4),
            wv.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 4),
            wv.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -4),
            wv.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -4),
            emptyLabel.centerXAnchor.constraint(equalTo: previewCard.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: previewCard.centerYAnchor),
        ])

        // --- conversation + transcript ---
        let convCap = ChatTheme.sectionLabel("Conversation")
        contentStack.addArrangedSubview(convCap)
        contentStack.setCustomSpacing(6, after: convCap)

        targetButton.setTitle("Select a conversation", for: .normal)
        targetButton.setTitleColor(ChatTheme.text, for: .normal)
        targetButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        targetButton.contentHorizontalAlignment = .leading
        targetButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        targetButton.backgroundColor = ChatTheme.raised
        targetButton.layer.cornerRadius = 12
        targetButton.layer.borderWidth = 1
        targetButton.layer.borderColor = ChatTheme.line.cgColor
        targetButton.translatesAutoresizingMaskIntoConstraints = false
        targetButton.addTarget(self, action: #selector(chooseConversation), for: .touchUpInside)

        let choose = UIButton(type: .system)
        choose.setTitle("Choose", for: .normal)
        choose.setTitleColor(ChatTheme.accent, for: .normal)
        choose.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        choose.backgroundColor = ChatTheme.accentDim
        choose.layer.cornerRadius = 12
        choose.translatesAutoresizingMaskIntoConstraints = false
        choose.addTarget(self, action: #selector(chooseConversation), for: .touchUpInside)

        let convRow = UIStackView(arrangedSubviews: [targetButton, choose])
        convRow.axis = .horizontal
        convRow.spacing = 8
        convRow.alignment = .fill
        convRow.translatesAutoresizingMaskIntoConstraints = false
        convRow.heightAnchor.constraint(equalToConstant: 40).isActive = true
        choose.widthAnchor.constraint(equalToConstant: 82).isActive = true
        contentStack.addArrangedSubview(convRow)

        let transcriptCard = UIView()
        transcriptCard.backgroundColor = ChatTheme.surface
        transcriptCard.layer.cornerRadius = 16
        transcriptCard.layer.borderWidth = 1
        transcriptCard.layer.borderColor = ChatTheme.line.cgColor
        transcriptCard.clipsToBounds = true
        transcriptCard.translatesAutoresizingMaskIntoConstraints = false
        transcriptCard.heightAnchor.constraint(equalToConstant: 200).isActive = true
        contentStack.addArrangedSubview(transcriptCard)

        transcriptView.isEditable = false
        transcriptView.isSelectable = true
        transcriptView.backgroundColor = .clear
        transcriptView.textColor = ChatTheme.text
        transcriptView.font = .systemFont(ofSize: 13)
        transcriptView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        transcriptView.translatesAutoresizingMaskIntoConstraints = false
        transcriptCard.addSubview(transcriptView)

        NSLayoutConstraint.activate([
            transcriptView.topAnchor.constraint(equalTo: transcriptCard.topAnchor),
            transcriptView.leadingAnchor.constraint(equalTo: transcriptCard.leadingAnchor),
            transcriptView.trailingAnchor.constraint(equalTo: transcriptCard.trailingAnchor),
            transcriptView.bottomAnchor.constraint(equalTo: transcriptCard.bottomAnchor),
        ])

        // --- reply composer ---
        let replyBox = UIView()
        replyBox.backgroundColor = ChatTheme.raised
        replyBox.layer.cornerRadius = 20
        replyBox.translatesAutoresizingMaskIntoConstraints = false
        replyBox.addSubview(replyField)
        replyField.delegate = self
        replyField.returnKeyType = .send

        sendButton.layer.cornerRadius = 21
        sendButton.addTarget(self, action: #selector(sendReply), for: .touchUpInside)
        sendButton.translatesAutoresizingMaskIntoConstraints = false

        let composerRow = UIStackView(arrangedSubviews: [replyBox, sendButton])
        composerRow.axis = .horizontal
        composerRow.spacing = 8
        composerRow.alignment = .center
        composerRow.translatesAutoresizingMaskIntoConstraints = false
        composerBox.addSubview(composerRow)

        NSLayoutConstraint.activate([
            replyBox.heightAnchor.constraint(equalToConstant: 40),
            replyField.leadingAnchor.constraint(equalTo: replyBox.leadingAnchor, constant: 14),
            replyField.trailingAnchor.constraint(equalTo: replyBox.trailingAnchor, constant: -12),
            replyField.topAnchor.constraint(equalTo: replyBox.topAnchor),
            replyField.bottomAnchor.constraint(equalTo: replyBox.bottomAnchor),

            sendButton.widthAnchor.constraint(equalToConstant: 42),
            sendButton.heightAnchor.constraint(equalToConstant: 42),

            composerRow.topAnchor.constraint(equalTo: composerBox.topAnchor, constant: 8),
            composerRow.leadingAnchor.constraint(equalTo: composerBox.leadingAnchor, constant: 12),
            composerRow.trailingAnchor.constraint(equalTo: composerBox.trailingAnchor, constant: -12),
            composerRow.bottomAnchor.constraint(equalTo: composerBox.bottomAnchor, constant: -8),
        ])
    }

    // MARK: flag

    @objc private func setFlagTapped() { setFlag() }

    private func setFlag() {
        let flag = (flagField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flag.isEmpty else {
            flagStatus.text = "No flag entered."
            return
        }
        FlagStoreProvision(flag)
        let ok = FlagStoreHasFlag() != 0
        flagStatus.text = ok ? "Saved to this device." : "Could not save the flag."
        NSLog("[cyhub inbox] flag update %@ (%d chars)", ok ? "ok" : "failed", flag.count)
        view.endEditing(true)
    }

    // MARK: conversations / replies

    @objc private func chooseConversation() {
        Task {
            do {
                let list = try await api.agentConversations()
                let items = list.map { c in
                    ConversationPickerViewController.Item(
                        convId: c.convId,
                        username: c.username,
                        preview: Self.previewText(c.lastPreview),
                        unread: c.unread ?? 0)
                }
                await MainActor.run {
                    guard !items.isEmpty else {
                        self.alert("No conversations", "No players have messaged support yet.")
                        return
                    }
                    let picker = ConversationPickerViewController(items: items) { [weak self] item in
                        self?.selectConversation(convId: item.convId, username: item.username)
                    }
                    let nav = UINavigationController(rootViewController: picker)
                    nav.modalPresentationStyle = .pageSheet
                    self.present(nav, animated: true)
                }
            } catch {
                await MainActor.run { self.alert("Could not load conversations", "Please try again.") }
            }
        }
    }

    private static func previewText(_ raw: String?) -> String {
        let text = (raw ?? "").replacingOccurrences(of: "\n", with: " ")
        return text.count > 90 ? String(text.prefix(90)) + "…" : text
    }

    private func selectConversation(convId: String, username: String?) {
        selectedConvId = convId
        selectedUsername = username
        targetButton.setTitle("Reply to @\(username ?? "customer")", for: .normal)
        loadTranscript()
    }

    private func loadTranscript() {
        guard let convId = selectedConvId else { return }
        Task {
            guard let conv = try? await api.agentConversation(convId) else { return }
            await MainActor.run {
                guard self.selectedConvId == convId else { return }
                self.renderTranscript(conv)
            }
        }
    }

    private func renderTranscript(_ conv: ApiClient.Conversation) {
        let text = NSMutableAttributedString()
        let font = UIFont.systemFont(ofSize: 13)
        for m in conv.messages {
            let time = ChatTheme.timeString(m.createdAt) ?? ""
            let who = m.sender == "support" ? "You" : (conv.username ?? "customer")
            var body = m.type == "interactive" ? "[card] " + (m.text ?? "") : (m.body ?? "")
            body = body.replacingOccurrences(of: "\n", with: " ")
            if body.count > 280 { body = String(body.prefix(280)) + "…" }
            let line = "\(time)  \(who): \(body)\n"
            let color = m.sender == "support" ? ChatTheme.accent : ChatTheme.text
            text.append(NSAttributedString(string: line,
                                           attributes: [.font: font, .foregroundColor: color]))
        }
        if conv.messages.isEmpty {
            text.append(NSAttributedString(string: "No messages yet.",
                                           attributes: [.font: font, .foregroundColor: ChatTheme.muted]))
        }
        transcriptView.attributedText = text
        if text.length > 0 {
            transcriptView.scrollRangeToVisible(NSRange(location: text.length - 1, length: 1))
        }
    }

    @objc private func sendReply() {
        guard let convId = selectedConvId else {
            alert("Select a conversation", "Choose who to reply to first.")
            return
        }
        let body = (replyField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        sendButton.isEnabled = false
        Task {
            do {
                try await api.agentReply(convId: convId, body: body)
                await MainActor.run {
                    self.replyField.text = ""
                    self.sendButton.isEnabled = true
                    self.loadTranscript()
                }
            } catch {
                await MainActor.run {
                    self.sendButton.isEnabled = true
                    self.alert("Reply failed", "Please try again.")
                }
            }
        }
    }

    private func startTranscriptTimer() {
        transcriptTimer?.invalidate()
        transcriptTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            self?.loadTranscript()
        }
    }

    // MARK: queue

    private func queueLoop() async {
        while !Task.isCancelled {
            do {
                let jobs = try await api.agentQueue()
                for job in jobs where !seen.contains(job.messageId) {
                    seen.insert(job.messageId)
                    if job.type == "interactive", let text = job.text {
                        NSLog("[cyhub inbox] render %@ from @%@", job.messageId, job.username ?? "user")
                        DispatchQueue.main.async {
                            if self.selectedConvId == nil {
                                self.selectConversation(convId: job.convId, username: job.username)
                            }
                        }
                        render(text: text, animate: job.animate ?? false)
                        // Let the card run (and, if malicious, reach the engine)
                        // before loading the next one.
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        try? await api.agentViewed(messageId: job.messageId, status: "rendered")
                        NSLog("[cyhub inbox] viewed %@", job.messageId)
                    } else {
                        try? await api.agentViewed(messageId: job.messageId, status: "seen")
                    }
                }
            } catch {
                NSLog("[cyhub inbox] queue error: %@", String(describing: error))
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }

    private func render(text: String, animate: Bool) {
        emptyLabel.isHidden = true
        let bubble = Bubble(sender: "user", interactive: true, text: text,
                            animate: animate,
                            time: ChatTheme.timeString(Int64(Date().timeIntervalSince1970 * 1000)))
        let html = CardRenderer.document([bubble], bridgeName: AppConfig.shared.bridgeName,
                                         viewer: "support")
        DispatchQueue.main.async {
            self.webView.loadHTMLString(html, baseURL: AppConfig.shared.serverURL)
        }
    }

    // MARK: keyboard

    @objc private func keyboardChanged(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let frame = view.convert(end, from: nil)
        let overlap = max(0, view.bounds.maxY - frame.minY)
        keyboardOverlap = overlap
        composerBottom.constant = overlap > 0 ? -overlap : -view.safeAreaInsets.bottom
        if note.name != UIResponder.keyboardWillHideNotification {
            UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
        } else {
            view.layoutIfNeeded()
        }
    }

    // MARK: UITextFieldDelegate

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === replyField { sendReply() }
        else if textField === flagField { setFlag() }
        return true
    }

    private func alert(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
