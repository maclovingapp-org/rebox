import ReboxCore
import SwiftUI
import WebKit

/// Wraps an email's HTML so it can be shown safely: no scripts, no forms, no frames, and nothing fetched from
/// the internet unless the person asks for images.
public enum EmailHTML {
    public static func page(_ html: String, allowsRemote: Bool) -> String {
        // <link> can make connections (dns-prefetch, preload) that a content policy doesn't cover.
        // <base> and <meta> refreshes could redirect the page.
        let cleaned = withoutTags(["link", "base", "meta"], in: html)
        let remote = allowsRemote ? " https:" : ""
        let policy = "default-src 'none'; img-src data:\(remote); style-src 'unsafe-inline'\(remote); font-src data:\(remote); form-action 'none'; frame-src 'none'; base-uri 'none'"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="referrer" content="no-referrer">
        <style>
        :root { color-scheme: light; }
        html, body { margin: 0; height: auto !important; min-height: 0 !important; background: #fff; overflow-y: hidden; }
        body { padding: 16px !important; font: 13px/1.5 -apple-system, system-ui, sans-serif; color: #1d1d1f; overflow-wrap: break-word; box-sizing: border-box; }
        img { max-width: 100%; height: auto; }
        pre { white-space: pre-wrap; }
        blockquote { margin: 0 0 0 4px; padding-left: 12px; border-left: 2px solid #d2d2d7; color: #6e6e73; }
        </style></head><body>\(cleaned)</body></html>
        """
    }

    /// The HTML without the start tags of these elements. Each leaves a space, or the text on both sides could join
    /// into the very tag that was taken out (`<li<link>nk rel=preconnect …>`).
    static func withoutTags(_ names: [String], in html: String) -> String {
        let bytes = Array(html.utf8)
        let names = names.map { Array($0.utf8) }
        func isName(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7A || b >= 0x30 && b <= 0x39 || b == 0x2D }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x3C, let name = names.first(where: { name in
                i + name.count < bytes.count && zip(name, bytes[(i + 1)...]).allSatisfy { $0 == $1 | 0x20 }
                    && (i + 1 + name.count == bytes.count || !isName(bytes[i + 1 + name.count]))
            }) {
                i += 1 + name.count
                while i < bytes.count, bytes[i] != 0x3E { i += 1 }
                i += 1
                out.append(0x20)
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    public static func hasRemoteContent(_ html: String) -> Bool {
        html.range(of: "(src|srcset|background)\\s*=\\s*[\"']?\\s*https?:|url\\(\\s*[\"']?https?:|<link\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

struct HTMLView: NSViewRepresentable {
    let html: String
    let allowsRemote: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = PassthroughWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsMagnification = false
        view.allowsLinkPreview = false
        view.postsFrameChangedNotifications = true
        context.coordinator.watch(view)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.height = $height
        context.coordinator.load(html, allowsRemote: allowsRemote, in: view)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        view.stopLoading()
        view.navigationDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        private var loaded: (String, Bool)?
        private var width: CGFloat = 0
        private var observer: NSObjectProtocol?
        private var measuring: Task<Void, Never>?

        init(height: Binding<CGFloat>) { self.height = height }

        func load(_ html: String, allowsRemote: Bool, in view: WKWebView) {
            if let loaded, loaded == (html, allowsRemote) { return }
            loaded = (html, allowsRemote)
            view.loadHTMLString(EmailHTML.page(html, allowsRemote: allowsRemote), baseURL: nil)
        }

        func watch(_ view: WKWebView) {
            observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, let view, abs(view.frame.width - self.width) > 0.5 else { return }
                    self.width = view.frame.width
                    self.measure(view, after: [.milliseconds(60)])
                }
            }
        }

        func stop() {
            measuring?.cancel()
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        private func measure(_ view: WKWebView, after delays: [Duration]) {
            measuring?.cancel()
            measuring = Task { [weak self, weak view] in
                for delay in delays {
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, let self, let view else { return }
                    // Rebox's own script; the email's scripts stay off.
                    let result = try? await view.evaluateJavaScript("Math.ceil(document.body.getBoundingClientRect().height)")
                    guard let value = (result as? NSNumber)?.doubleValue, value > 0 else { continue }
                    let height = min(max(value, 40), 30000)
                    if abs(self.height.wrappedValue - height) > 1 { self.height.wrappedValue = height }
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Images can change the height after the page itself is done.
            measure(webView, after: [.zero, .milliseconds(300), .seconds(1), .seconds(3)])
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .linkActivated {
                if let url = action.request.url, let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                    NSWorkspace.shared.open(url)
                }
                return .cancel
            }
            // Only the message itself may load. No redirects, frames or forms.
            return action.navigationType == .other && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}

/// Lets the conversation scroll when the pointer is over a message.
private final class PassthroughWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) }
    }
}

/// One message's body: HTML on a white page, or plain text.
struct BodyView: View {
    let html: String?
    let text: String?
    @AppStorage(Prefs.remoteImages) private var alwaysLoadsImages = false
    @State private var loadsImages = false
    @State private var height: CGFloat = 80
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if let html, !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isSnapshot {
            VStack(alignment: .leading, spacing: 10) {
                if EmailHTML.hasRemoteContent(html), !alwaysLoadsImages, !loadsImages {
                    HStack(spacing: 8) {
                        Image(systemName: "photo").foregroundStyle(Palette.tertiary).accessibilityHidden(true)
                        Text("Remote images are off, so the sender can’t tell you opened this.").font(.small).foregroundStyle(Palette.secondary)
                        Spacer(minLength: 8)
                        Button("Load Images") { loadsImages = true }.buttonStyle(.flat)
                    }
                }
                HTMLView(html: html, allowsRemote: alwaysLoadsImages || loadsImages, height: $height)
                    .frame(height: height)
                    .background(Palette.paper)
                    .clipShape(RoundedRectangle(cornerRadius: Metrics.radius))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radius).strokeBorder(Palette.hairline).allowsHitTesting(false))
            }
        } else {
            let plain = text ?? html.map(MailText.plainText(html:)) ?? ""
            if plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("This message has no text.").font(.regular).foregroundStyle(Palette.secondary)
            } else {
                Text(Self.linked(plain))
                    .font(.message)
                    .lineSpacing(4)
                    .tint(Palette.accentText)
                    .textSelection(.enabled)
                    .frame(maxWidth: 680, alignment: .leading)
            }
        }
    }

    private static func linked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, ["http", "https", "mailto"].contains(url.scheme ?? ""),
                  let range = Range(match.range, in: text), let target = Range(range, in: result) else { continue }
            result[target].link = url
        }
        return result
    }
}

extension EnvironmentValues {
    /// Offscreen pictures can't contain web views.
    @Entry var isSnapshot = false
}

public extension View {
    func snapshotMode() -> some View { environment(\.isSnapshot, true) }
}
