// Cyhub Support -- agent (reader-bot) mode.
//
// Launch contract (reader bot drives the app one card per process):
//   SUPPORT_MODE=agent, SERVER_URL, AGENT_TOKEN, FLAG,
//   SUPPORT_TARGET_CONV (convId), SUPPORT_TARGET_MSG (messageId, optional).
//
// On launch we:
//   1. provision FLAG into the Keychain (so sj_host_get_flag / GetFlag works),
//   2. fetch GET {SERVER_URL}/api/agent/conversation/{conv} with x-agent-token,
//   3. find the target interactive (animate-text) message,
//   4. render it in the WKWebView -- triggering the XSS -> bridge -> QuickJS path,
//   5. stay alive. The bot kills the process and calls /api/agent/viewed itself.
//
// If SUPPORT_TARGET_CONV is not set we fall back to a self-driven queue loop
// (poll /api/agent/queue, render each interactive card, mark it viewed).

import UIKit
import WebKit

final class AgentViewController: UIViewController {

    private var webView: WKWebView!
    private var bridge: EngineBridge!
    private var api: ApiClient!
    private let status = UILabel()
    private var seen = Set<String>()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let cfg = AppConfig.shared
        let (wv, br) = CardWebView.make(frame: view.bounds, bridgeName: cfg.bridgeName)
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.isOpaque = false
        webView = wv
        bridge = br
        view.addSubview(wv)

        status.frame = CGRect(x: 10, y: 48, width: view.bounds.width - 20, height: 20)
        status.autoresizingMask = [.flexibleWidth, .flexibleBottomMargin]
        status.font = .systemFont(ofSize: 11)
        status.textColor = .systemGray
        view.addSubview(status)

        // Provision the flag into the Keychain from the launch environment.
        if let flag = cfg.provisionedFlag {
            FlagStoreProvision(flag)
        }

        api = ApiClient(base: cfg.serverURL, agentToken: cfg.agentToken)

        if let conv = cfg.targetConvId {
            setStatus("agent: render-once conv=\(conv)")
            Task { await self.renderOnce(convId: conv, messageId: cfg.targetMessageId) }
        } else {
            setStatus("agent: queue loop @ \(cfg.serverURL.absoluteString)")
            Task { await self.queueLoop() }
        }
    }

    private func setStatus(_ s: String) {
        DispatchQueue.main.async { self.status.text = s }
        NSLog("[cyhub] %@", s)
    }

    // --- primary path: render a single card from the conversation ------
    private func renderOnce(convId: String, messageId: String?) async {
        do {
            let conv = try await api.agentConversation(convId)
            // Target the named message if given, else the last interactive card.
            let msg: ChatMessage? = {
                if let id = messageId { return conv.messages.first { $0.id == id } }
                return conv.messages.last { $0.type == "interactive" }
            }()
            guard let m = msg, m.type == "interactive", let text = m.text else {
                setStatus("agent: no interactive card to render in \(convId)")
                return
            }
            render(Bubble(sender: "user", interactive: true, text: text, animate: m.animate ?? false))
            setStatus("agent: rendered \(m.id)")
        } catch {
            setStatus("agent: fetch failed: \(error)")
        }
    }

    // --- fallback: self-driven queue loop ------------------------------
    private func queueLoop() async {
        while true {
            do {
                let jobs = try await api.agentQueue()
                for job in jobs where !seen.contains(job.messageId) {
                    seen.insert(job.messageId)
                    if job.type == "interactive", let text = job.text {
                        render(Bubble(sender: "user", interactive: true,
                                      text: text, animate: job.animate ?? false))
                        setStatus("agent: previewing \(job.messageId)")
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                    }
                    try? await api.agentViewed(messageId: job.messageId)
                }
            } catch {
                setStatus("agent: queue error: \(error)")
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }

    private func render(_ bubble: Bubble) {
        let html = CardRenderer.document([bubble], bridgeName: AppConfig.shared.bridgeName)
        // baseURL gives the card page a real http origin so the exploit's
        // exfil fetch() behaves like a normal cross-origin request (ATS allows
        // arbitrary loads in web content).
        DispatchQueue.main.async {
            self.webView.loadHTMLString(html, baseURL: AppConfig.shared.serverURL)
        }
    }
}
