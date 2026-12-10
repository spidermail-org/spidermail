import AppKit
import SpiderSync
import SwiftUI
import WebKit

/// Renders already-sanitised email HTML. Second layer of defence behind MailHTMLPipeline:
/// JavaScript off, no persistent website data, every network load blocked by a content rule
/// list unless the user chose "Load Images", and link clicks handed to the default browser.
struct MessageWebView: NSViewRepresentable {
    let html: String
    /// True only after "Load Images"; the HTML then contains remote image URLs (never trackers).
    let allowRemote: Bool
    /// Images embedded in the message, served for `cid:` URLs without touching the network.
    let inlineImages: [String: InlineImage]
    /// Called with the rendered content height, for embedding a message in a conversation.
    var onContentHeight: ((CGFloat) -> Void)? = nil
    /// Message text size from Settings > Appearance. Read here, when the parent builds this
    /// view, so the parent redraws (and passes the new value) when the setting changes.
    var zoom: CGFloat = Theme.messageScale

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(context.coordinator.cidHandler, forURLScheme: "cid")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.cidHandler.images = inlineImages
        context.coordinator.onContentHeight = onContentHeight
        if view.pageZoom != zoom {
            view.pageZoom = zoom
            context.coordinator.reportHeight(of: view)  // same page, new height
        }
        let document = Self.wrap(html)
        let state = Coordinator.Loaded(document: document, allowRemote: allowRemote)
        guard context.coordinator.loaded != state else { return }
        context.coordinator.loaded = state
        Task { @MainActor in
            let controller = view.configuration.userContentController
            controller.removeAllContentRuleLists()
            // Fail closed: without its rule list the page is not shown at all. (Until 2026-12-01 a
            // rule WebKit rejected was ignored here, which left the pipeline as the only layer.)
            guard let rules = await Self.rules(allowImages: allowRemote) else {
                view.loadHTMLString(Self.wrap("<p>This message cannot be shown: network blocking could not be set up.</p>"), baseURL: nil)
                return
            }
            controller.add(rules)
            view.loadHTMLString(document, baseURL: nil)
        }
    }

    /// Designed mail is drawn on a white sheet, as its sender built it.
    static func wrap(_ html: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><meta name="color-scheme" content="light">
        <style>html{background:#fff}body{margin:16px;font:14px -apple-system,sans-serif;color:#141414;word-wrap:break-word}img{max-width:100%;height:auto}</style>
        </head><body>\(html)</body></html>
        """
    }

    /// WebKit's rule syntax has no alternation ("(a|b)" does not compile), so each list is a
    /// block-everything rule followed by exceptions. Checked in a live web view on 2026-12-01:
    /// `blockAll` lets through only `cid:`; `imagesOnly` lets through images and nothing else
    /// (no frames, style sheets, fonts, media, scripts or fetches).
    static let blockAllJSON = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^cid:"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}]
        """
    static let imagesOnlyJSON = """
        [{"trigger":{"url-filter":".*","resource-type":["document","style-sheet","script","font","raw","svg-document","media","popup","ping","fetch","websocket","other"]},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}}]
        """

    @MainActor static var cachedRules: [Bool: WKContentRuleList] = [:]

    @MainActor static func rules(allowImages: Bool) async -> WKContentRuleList? {
        if let cached = cachedRules[allowImages] { return cached }
        do {
            let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: allowImages ? "spider-images-only-v2" : "spider-block-all-v2",
                encodedContentRuleList: allowImages ? imagesOnlyJSON : blockAllJSON)
            cachedRules[allowImages] = rules
            return rules
        } catch {
            FileHandle.standardError.write(Data("[spider-mail] content rule list failed to compile: \(error)\n".utf8))
            return nil
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        struct Loaded: Equatable { var document: String; var allowRemote: Bool }
        var loaded: Loaded?
        let cidHandler = CidSchemeHandler()
        var onContentHeight: ((CGFloat) -> Void)?

        /// Measures the page with an app-side script in an isolated world; the email's own
        /// JavaScript stays disabled.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            reportHeight(of: webView)
        }

        /// The page measures itself in its own units; a zoomed page takes that much more room.
        func reportHeight(of webView: WKWebView) {
            guard let report = onContentHeight else { return }
            let zoom = webView.pageZoom
            webView.evaluateJavaScript("document.documentElement.scrollHeight", in: nil, in: .defaultClient) { result in
                if case .success(let value) = result, let height = value as? Double { report(CGFloat(height) * zoom) }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            // The initial loadHTMLString is allowed; anything else (link clicks, redirects) is not.
            if action.navigationType == .linkActivated, let url = action.request.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                MainActor.assumeIsolated { BrowserHandoff.open(url, reason: "Link clicked in a message") }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
}

/// Answers `cid:` requests from the current message's own inline images. Unknown IDs fail;
/// nothing is ever fetched from the network.
final class CidSchemeHandler: NSObject, WKURLSchemeHandler {
    var images: [String: InlineImage] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let id = InlineImages.contentID(from: url), let image = images[id] else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: image.mimeType, expectedContentLength: image.data.count, textEncodingName: nil))
        task.didReceive(image.data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
