// Cyhub Support -- chat bubble / interactive-card HTML renderer.
//
// *** The interactive card's `text` is interpolated VERBATIM (not escaped) to
// preserve sender formatting. That is the stored-XSS footgun by design; do not
// sanitize it here. Plain text bubbles are escaped.
//
// When `animate` is true, the card computes its reveal schedule in the
// sandboxed interactive-message engine (QuickJS) through the native bridge
// (window.webkit.messageHandlers.<name>).

import Foundation

struct Bubble {
    let sender: String        // "user" | "support"
    let interactive: Bool
    let text: String          // card text (interactive) or body (plain)
    let animate: Bool
    let time: String?         // preformatted HH:mm, optional

    init(sender: String, interactive: Bool, text: String,
         animate: Bool, time: String? = nil) {
        self.sender = sender
        self.interactive = interactive
        self.text = text
        self.animate = animate
        self.time = time
    }
}

enum CardRenderer {

    /// HTML-escape -- used for plain text bubbles only. Interactive card text is
    /// deliberately left un-escaped (the stored XSS).
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            default: out.append(c)
            }
        }
        return out
    }

    private static func bubble(_ b: Bubble, viewer: String) -> String {
        let side = (b.sender == "user") ? "user" : "support"
        let who: String
        if side == "support" { who = "Cyhub Support" }
        else { who = (viewer == "support") ? "Customer" : "You" }
        let initial = (side == "support") ? "C" : "U"
        let timeSpan = b.time.map { "<span class=\"time\">\(escape($0))</span>" } ?? ""

        let body: String
        if b.interactive {
            // NOTE: `b.text` is interpolated UNSANITIZED -- the stored XSS.
            body = """
            <div class="bubble \(side) card" data-animate="\(b.animate ? "true" : "false")">
              <div class="cardtop"><span class="badge">CARD</span><span class="tmpl">animate-text</span></div>
              <div class="animate-target">\(b.text)</div>
            </div>
            """
        } else {
            body = "<div class=\"bubble \(side)\">\(escape(b.text))</div>"
        }

        return """
        <div class="row \(side)">
          <div class="ava \(side)">\(initial)</div>
          <div class="col">
            <div class="meta"><span class="who">\(who)</span>\(timeSpan)</div>
            \(body)
          </div>
        </div>
        """
    }

    /// A full HTML document rendering the given bubbles. `viewer` decides how
    /// the current side is labelled ("You" for the user client, "Customer" for
    /// the support inbox).
    static func document(_ bubbles: [Bubble], bridgeName: String,
                         viewer: String = "user") -> String {
        let body = bubbles.isEmpty
            ? "<div class=\"empty\">No messages yet</div>"
            : bubbles.map { bubble($0, viewer: viewer) }.joined(separator: "\n")

        return """
        <!DOCTYPE html>
        <html><head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <style>
          :root {
            --bg:#0b0e13; --panel:#151a22; --panel2:#1b2230; --line:#242c3a;
            --fg:#e8edf4; --mut:#8a94a6; --accent:#3b82f6;
          }
          * { box-sizing:border-box; -webkit-tap-highlight-color:transparent; }
          html,body { margin:0; background:transparent; color:var(--fg);
                      font:15px/1.45 -apple-system,"SF Pro Text",Segoe UI,Roboto,sans-serif; }
          #thread { display:flex; flex-direction:column;
                    gap:16px; padding:16px 14px calc(24px + env(safe-area-inset-bottom));
                    min-height:100%; }
          .row { display:flex; align-items:flex-end; gap:9px; }
          .row.user { flex-direction:row-reverse; }
          .ava { width:30px; height:30px; border-radius:15px; flex:none;
                 display:flex; align-items:center; justify-content:center;
                 font-size:12px; font-weight:700; color:#fff;
                 background:linear-gradient(135deg,#3b82f6,#8b5cf6); }
          .row.user .ava { background:linear-gradient(135deg,#0ea5e9,#22d3ee); }
          .col { display:flex; flex-direction:column; max-width:78%; min-width:0; }
          .row.user .col { align-items:flex-end; }
          .meta { display:flex; gap:8px; align-items:baseline; margin:0 6px 4px;
                  font-size:11px; color:var(--mut); }
          .row.user .meta { flex-direction:row-reverse; }
          .who { font-weight:600; color:#c9d3e3; }
          .time { font-variant-numeric:tabular-nums; }
          .bubble { padding:10px 13px; border-radius:16px; white-space:pre-wrap;
                    word-break:break-word; background:var(--panel2);
                    border:1px solid rgba(255,255,255,0.04); }
          .row.support .bubble { border-bottom-left-radius:5px; }
          .row.user .bubble { background:linear-gradient(135deg,#2563eb,#1d4ed8);
                              border-color:transparent; color:#fff;
                              border-bottom-right-radius:5px; }
          .bubble.card { padding:0; overflow:hidden; background:var(--panel);
                         border:1px solid var(--line); border-radius:16px;
                         white-space:normal; }
          .row.user .bubble.card { background:var(--panel); border-color:var(--line);
                                   color:var(--fg); }
          .cardtop { display:flex; align-items:center; gap:8px; padding:8px 12px;
                     border-bottom:1px solid var(--line);
                     background:rgba(59,130,246,0.08); }
          .badge { font-size:9px; letter-spacing:.08em; font-weight:800; color:#93c5fd;
                   border:1px solid rgba(59,130,246,.45); border-radius:5px; padding:2px 5px; }
          .tmpl { font-size:10px; color:var(--mut); text-transform:uppercase;
                  letter-spacing:.06em; }
          .animate-target { padding:12px 13px; white-space:pre-wrap; word-break:break-word; }
          .empty { text-align:center; color:var(--mut); font-size:13px; padding:48px 0; }
        </style>
        </head><body>
        <div id="thread">
        \(body)
        </div>
        <script>
        // animate-text template runtime. For every card flagged
        // data-animate="true", compute the per-character reveal schedule in the
        // sandboxed interactive-message engine (QuickJS) via the native bridge,
        // then type the text out. Running the schedule in the engine lets a card
        // ship custom timing without baking an animation DSL into every client.
        (function () {
          function engine(src) {
            return window.webkit.messageHandlers.\(bridgeName).postMessage(src);
          }
          function toBottom() {
            window.scrollTo(0, document.body.scrollHeight);
          }
          function typewrite(target, schedule) {
            var full = target.textContent;
            target.textContent = "";
            var pairs = String(schedule).split(";").filter(Boolean);
            var i = 0;
            (function step() {
              if (i >= pairs.length) { target.textContent = full; toBottom(); return; }
              var ms = parseInt(pairs[i].split(":")[0], 10) - (i ? parseInt(pairs[i-1].split(":")[0],10) : 0);
              target.textContent = full.slice(0, i + 1);
              if ((i & 7) === 0) toBottom();
              i++;
              setTimeout(step, Math.max(8, ms || 20));
            })();
          }
          var cards = document.querySelectorAll('.card[data-animate="true"]');
          Array.prototype.forEach.call(cards, function (card) {
            var target = card.querySelector('.animate-target');
            var text = target.textContent;
            var prog = "var t=" + JSON.stringify(text) + ",o='';" +
                       "for(var i=0;i<t.length;i++){o+=(i*35)+':'+t.charCodeAt(i)+';';}o;";
            engine(prog).then(function (schedule) { typewrite(target, schedule); })
                        .catch(function () { /* leave text as-is */ });
          });
          window.addEventListener('load', toBottom);
          setTimeout(toBottom, 60);
        })();
        </script>
        </body></html>
        """
    }
}
