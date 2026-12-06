// Cyhub Support -- launch configuration.
//
// The chat server base URL IS baked into the handout (Info.plist
// CyhubServerURL) -- there is no web client, so a player recovers the server
// from the app by reversing it. The secrets (FLAG, AGENT_TOKEN) and the
// agent-mode launch parameters are NEVER baked in: they are provided
// out-of-band at launch (env vars passed by `xcrun simctl launch`, launch
// arguments). SERVER_URL env still overrides the baked URL so the bot and
// hand-driving can repoint it. The reader-bot launch contract uses:
//
//   SUPPORT_MODE=agent        run as the support-agent reader bot
//   SERVER_URL                chat server base URL
//   AGENT_TOKEN               support-side bearer / x-agent-token
//   FLAG                      provisioned into the Keychain at launch
//   SUPPORT_TARGET_CONV       convId to open in render-once agent mode
//   SUPPORT_TARGET_MSG        messageId of the card to render (optional)
//
// Legacy/alias keys (CYHUB_MODE, CYHUB_SERVER, CyhubServerURL in Info.plist)
// are also accepted so the app is drivable by hand.

import Foundation

enum AppMode: String {
    case user
    case agent
}

final class AppConfig {
    static let shared = AppConfig()

    let mode: AppMode
    let serverURL: URL
    let agentToken: String?
    let provisionedFlag: String?
    let targetConvId: String?
    let targetMessageId: String?

    /// Optional auto-login for headless smoke tests of the user/support views:
    /// if both are set the login screen pre-fills them and submits on launch.
    /// Manual typing is unaffected when they are absent.
    let loginUsername: String?
    let loginPassword: String?

    /// Name of the WKScriptMessageHandlerWithReply the animate-text template
    /// (and, via the stored XSS, any script on the card page) posts to.
    let bridgeName = "sjbridge"

    private init() {
        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        let info = Bundle.main.infoDictionary ?? [:]

        // env (any alias) -> launch argument (-Key value) -> Info.plist.
        func value(_ keys: [String], plist: String? = nil) -> String? {
            for k in keys {
                if let v = env[k], !v.isEmpty { return v }
            }
            for k in keys {
                if let v = defaults.string(forKey: k), !v.isEmpty { return v }
            }
            if let p = plist, let v = info[p] as? String, !v.isEmpty { return v }
            return nil
        }

        let modeStr = (value(["SUPPORT_MODE", "CYHUB_MODE"], plist: "CyhubMode") ?? "user").lowercased()
        self.mode = AppMode(rawValue: modeStr) ?? .user

        let urlStr = value(["SERVER_URL", "CYHUB_SERVER"], plist: "CyhubServerURL")
            ?? "http://127.0.0.1:1337"
        self.serverURL = URL(string: urlStr) ?? URL(string: "http://127.0.0.1:1337")!

        self.agentToken     = value(["AGENT_TOKEN"], plist: "CyhubAgentToken")
        self.provisionedFlag = value(["FLAG"])
        self.targetConvId    = value(["SUPPORT_TARGET_CONV"])
        self.targetMessageId = value(["SUPPORT_TARGET_MSG"])
        self.loginUsername   = value(["LOGIN_USER"])
        self.loginPassword   = value(["LOGIN_PASS"])
    }
}
