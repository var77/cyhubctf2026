// Cyhub Support -- native interactive-message bridge.
//
// The animate-text card posts a script to window.webkit.messageHandlers.sjbridge;
// this handler runs it through the sandboxed QuickJS engine (sj_eval_interactive)
// and returns the completion value back to JS via the reply handler. The bridge
// trusts its input: only the built-in template is *supposed* to reach it. The
// stored XSS in a card's text can post the exploit payload here instead -- the
// engine runs it, GetFlag returns the Keychain flag, and the result flows back
// to the page where the XSS fetch()es it out.

import Foundation
import WebKit

final class EngineBridge: NSObject, WKScriptMessageHandlerWithReply {

    // Interactive-message evaluations are serialized: the engine maps its arena
    // at a FIXED base (sj_arena.c) and allows only one runtime at a time, so
    // concurrent evals would collide on the fixed mapping and lose the heap
    // determinism the exploit relies on.
    private static let evalQueue = DispatchQueue(label: "com.cyhub.support.sjengine")

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let script = message.body as? String else {
            replyHandler(nil, "bridge: expected a script string")
            return
        }
        EngineBridge.evalQueue.async {
            var out = [CChar](repeating: 0, count: 1 << 16)   // 64 KiB, matches harness
            _ = script.withCString { src in
                sj_eval_interactive(src, &out, out.count)
            }
            let result = String(cString: out)
            // Return the completion value whether the script completed or threw
            // (benign animation gets its schedule; a thrown script gets the
            // error text) -- exactly how the harness surfaces it.
            DispatchQueue.main.async { replyHandler(result, nil) }
        }
    }
}

enum CardWebView {
    /// Build a WKWebView whose page world can reach the interactive-message
    /// bridge. `.page` content world is required so scripts on the card page
    /// (including injected XSS) can post to the handler.
    static func make(frame: CGRect, bridgeName: String) -> (WKWebView, EngineBridge) {
        let cfg = WKWebViewConfiguration()
        let bridge = EngineBridge()
        cfg.userContentController.addScriptMessageHandler(bridge,
                                                          contentWorld: .page,
                                                          name: bridgeName)
        let webView = WKWebView(frame: frame, configuration: cfg)
        webView.isInspectable = true
        return (webView, bridge)
    }
}
