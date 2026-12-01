import Foundation
import Testing
@testable import SpiderPrivacy

@Suite struct MailHTMLPipelineTests {
    let pipeline = MailHTMLPipeline()

    func run(_ html: String, allowRemote: Bool = true) throws -> MailHTMLPipeline.Result {
        try pipeline.process(html: html, allowRemoteContent: allowRemote)
    }

    // MARK: Trackers (cases carried over from the regex spike)

    @Test func removesKnownTrackerHostAndNamesService() throws {
        let r = try run(#"<p>Hi</p><img src="https://papier.us1.list-manage.com/track/open.php?u=8f3a" alt=""><p>Bye</p>"#)
        #expect(!r.html.contains("list-manage"))
        #expect(r.html.contains("<p>Hi</p><p>Bye</p>"))
        #expect(r.removedTrackers == [.init(url: "https://papier.us1.list-manage.com/track/open.php?u=8f3a", reason: .knownTracker, service: "list-manage.com")])
    }

    @Test func removesTinyAndHiddenPixelsFromUnknownHosts() throws {
        let r = try run("""
            <img width="1" height="1" src="https://anyone.example/o/a.gif">
            <img src="https://x.example/p.gif" style="width: 1px; height: 1px; border:0">
            <img src='https://x.example/q.gif' style="display:none">
            """)
        #expect(r.removedTrackers.map(\.reason) == [.tinyImage, .tinyImage, .hiddenImage])
        #expect(!r.html.contains("<img"))
    }

    @Test func keepsRealImagesAndLookalikeHosts() throws {
        let r = try run(#"<img src="https://cdn.papier.example/notebook.jpg" width="600" height="400" alt="Notebook"><img src="https://evil-list-manage.com/a.png" width="300" height="200">"#)
        #expect(r.removedTrackers.isEmpty)
        #expect(r.html.contains("notebook.jpg"))
        #expect(r.html.contains("evil-list-manage.com"))
    }

    // MARK: Cases the regex spike could not handle

    @Test func handlesGreaterThanInsideAttributes() throws {
        let r = try run(#"<img alt="a > b" src="https://t.yesware.com/t/abc" width="400">"#)
        #expect(r.removedTrackers.map(\.service) == ["t.yesware.com"])
        #expect(!r.html.contains("yesware"))
    }

    @Test func uppercaseAndUnquotedAttributes() throws {
        let r = try run("<IMG SRC=https://open.example/x.gif WIDTH=1 HEIGHT=1>")
        #expect(r.removedTrackers.map(\.reason) == [.tinyImage])
    }

    @Test func imagesInsideCommentsAreDroppedNotCounted() throws {
        let r = try run(#"<!-- <img src="https://list-manage.com/o.gif"> --><p>x</p>"#)
        #expect(r.removedTrackers.isEmpty)
        #expect(!r.html.contains("list-manage"))
    }

    @Test func trackersInSrcsetBackgroundAndCSS() throws {
        let r = try run("""
            <img src="https://cdn.example/hero.jpg" srcset="https://cdn.example/hero@2x.jpg 2x, https://ct.sendgrid.net/wf/open?u=1 3x" width="600">
            <table background="https://awstrack.me/open/1"><tr><td style="background-image: url('https://klaviyomail.com/open/2')">x</td></tr></table>
            <style>.a { background: url(https://pstmrk.it/open/3) }</style>
            """)
        #expect(Set(r.removedTrackers.compactMap(\.service)) == ["ct.sendgrid.net", "awstrack.me", "klaviyomail.com", "pstmrk.it"])
        for host in ["sendgrid", "awstrack", "klaviyomail", "pstmrk"] { #expect(!r.html.contains(host), "\(host) survived") }
        #expect(r.html.contains("hero@2x.jpg 2x"))
    }

    @Test func malformedHTMLStillParses() throws {
        let r = try run(#"<table><tr><td><p>Unclosed <b>bold<img src="https://mailtrack.io/trace/x" width=1 height=1></table>"#)
        #expect(r.removedTrackers.count == 1)
        #expect(r.html.contains("Unclosed"))
    }

    // MARK: Sanitising

    @Test func removesScriptsFramesHandlersAndJavascriptURLs() throws {
        let r = try run("""
            <script>alert(1)</script><iframe src="https://x.example"></iframe><object data="x.swf"></object>
            <img src="https://cdn.example/a.jpg" width="100" onerror="steal()">
            <a href=" java\tscript:alert(1)">click</a><a href="data:text/html;base64,PHNjcmlwdD4=">d</a>
            <svg><script>alert(2)</script></svg><div onclick="x()">ok</div>
            """)
        for bad in ["<script", "<iframe", "<object", "onerror", "onclick", "javascript", "data:text/html"] {
            #expect(!r.html.lowercased().contains(bad), "\(bad) survived")
        }
        #expect(r.html.contains("click"))
        #expect(r.html.contains("ok"))
    }

    @Test func removesExternalStylesheetsMetaRefreshAndForms() throws {
        let r = try run("""
            <head><link rel="stylesheet" href="https://track.example/s.css"><meta http-equiv="refresh" content="0;url=https://evil.example"><meta charset="utf-8"></head>
            <body><form action="https://phish.example/login"><input name="password"><p>Inside form</p></form>
            <style>@import url("https://track.example/i.css"); p { color: red }</style></body>
            """)
        for bad in ["<link", "http-equiv", "<form", "phish.example", "@import"] { #expect(!r.html.contains(bad), "\(bad) survived") }
        #expect(r.html.contains("Inside form"))
        #expect(r.html.contains("color: red"))
    }

    @Test func keepsInlineAndCidImages() throws {
        let r = try run(#"<img src="cid:logo@papier" width="1" height="1"><img src="data:image/png;base64,iVBORw0KGgo=">"#, allowRemote: false)
        #expect(r.html.contains("cid:logo@papier"))
        #expect(r.html.contains("data:image/png"))
        #expect(r.blockedRemoteCount == 0)
        #expect(r.removedTrackers.isEmpty)
    }

    // MARK: Remote content gating

    @Test func blocksRemoteContentUntilAllowed() throws {
        let html = #"<img src="https://cdn.example/a.jpg" width="600"><table><tr><td style="background:url(https://cdn.example/bg.png)">x</td></tr></table>"#
        let blocked = try run(html, allowRemote: false)
        #expect(blocked.blockedRemoteCount == 2)
        #expect(blocked.html.contains(#"data-spider-blocked-src="https://cdn.example/a.jpg""#))
        #expect(!blocked.html.contains(#" src="https://"#))
        #expect(!blocked.html.contains("bg.png"))

        let allowed = try run(html, allowRemote: true)
        #expect(allowed.blockedRemoteCount == 0)
        #expect(allowed.html.contains(#"src="https://cdn.example/a.jpg""#))
    }

    @Test func trackersStayRemovedEvenWhenRemoteContentIsAllowed() throws {
        let r = try run(#"<img src="https://list-manage.com/o.gif"><img src="https://cdn.example/a.jpg" width="600">"#, allowRemote: true)
        #expect(r.removedTrackers.count == 1)
        #expect(!r.html.contains("list-manage"))
        #expect(r.html.contains("cdn.example/a.jpg"))
    }

    // MARK: Links

    @Test func cleansTrackingParametersInLinks() throws {
        let r = try run(#"<a href="https://papier.example/autumn?utm_source=nl&amp;mc_eid=8f3a&amp;id=7">Shop</a><a href="mailto:x@y.example?subject=utm_source">m</a>"#)
        #expect(r.cleanedLinkCount == 1)
        #expect(r.html.contains(#"href="https://papier.example/autumn?id=7""#))
        #expect(r.html.contains("mailto:x@y.example"))
    }

    @Test func plainTextSeparatesBlocks() throws {
        let text = try MailHTMLPipeline.plainText(fromHTML: "<p>Notebooks</p><img src=x><a href=y>Shop</a><div>Line<br>break</div><style>p{}</style>")
        #expect(text == "Notebooks Shop Line break")
    }

    // MARK: Performance

    @Test func largeNewsletterIsFastEnough() throws {
        let row = #"<tr><td style="padding:8px"><a href="https://shop.example/p?utm_source=nl&amp;id=1"><img src="https://cdn.example/p.jpg" width="120" height="120" alt="Product"></a><p>Some product copy that is long enough to look real.</p></td></tr>"#
        let html = "<table>" + String(repeating: row, count: 2_000) + #"<img src="https://list-manage.com/o.gif"></table>"#
        let clock = ContinuousClock()
        let start = clock.now
        let r = try run(html, allowRemote: false)
        let elapsed = clock.now - start
        print("Pipeline on \(html.utf8.count / 1024) KiB: \(elapsed)")
        #expect(r.cleanedLinkCount == 2_000)
        #expect(r.blockedRemoteCount == 2_000)
        #expect(r.removedTrackers.count == 1)
        #expect(elapsed < .seconds(2))
    }
}

@Suite struct LinkWarningTests {
    func process(_ body: String) throws -> String {
        try MailHTMLPipeline().process(html: "<html><body>\(body)</body></html>", allowRemoteContent: false).html
    }

    @Test func hoverShowsTheRealDestination() throws {
        let html = try process(#"<p><a href="https://shop.example/sale?utm_source=nl&id=7">Winter sale</a></p>"#)
        // The host first, then the cleaned URL as it will be opened.
        #expect(html.contains("title=\"Goes to shop.example\nhttps://shop.example/sale?id=7\""))
        #expect(!html.contains("[goes to"))                                    // ordinary text link: no warning
    }

    @Test func textThatNamesAnotherSiteIsFlagged() throws {
        let html = try process(#"<p><a href="https://paypal.com.account-check.example/login">www.paypal.com</a></p>"#)
        #expect(html.contains("[goes to paypal.com.account-check.example]"))
        #expect(try process(#"<a href="http://evil.example/x">https://mybank.example/secure</a>"#).contains("[goes to evil.example]"))
    }

    @Test func sameSiteIsNotFlagged() throws {
        for (href, text) in [("https://northwind.example/invoice", "northwind.example"), ("https://www.northwind.example/", "northwind.example"),
                             ("https://northwind.example/", "www.northwind.example/invoice/4411"), ("https://app.northwind.example/x", "northwind.example"),
                             ("https://northwind.example/x", "Click here to view your invoice"), ("mailto:elin@northwind.example", "elin@northwind.example")] {
            #expect(!(try process("<a href=\"\(href)\">\(text)</a>")).contains("goes to"), "\(href) / \(text)")
        }
    }
}

/// Inputs from the security review: each one got a remote request, or a disguised link, past
/// the earlier pipeline.
@Suite struct PipelineHardeningTests {
    let pipeline = MailHTMLPipeline()

    func blocked(_ html: String) throws -> String { try pipeline.process(html: html, allowRemoteContent: false).html }
    func allowed(_ html: String) throws -> String { try pipeline.process(html: html, allowRemoteContent: true).html }

    /// No URL that a browser would fetch may be left anywhere outside our parking attributes and links.
    func expectNoFetch(_ html: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        var out = try blocked(html)
        out = out.replacing(try Regex(#"data-spider-blocked-[a-z:-]+="[^"]*""#), with: "")
        out = out.replacing(try Regex(#"(?s)<a [^>]*>"#), with: "")
        #expect(!out.lowercased().contains("evil.example"), "left in: \(out)", sourceLocation: sourceLocation)
    }

    @Test func svgAndMathAreRemovedWithTheirContents() throws {
        try expectNoFetch(#"<p>hi</p><svg><image href="https://evil.example/a.png"/><use xlink:href="https://evil.example/b.svg#x"/></svg>"#)
        try expectNoFetch(#"<svg><style><img src="https://evil.example/c.png"></style></svg>"#)
        try expectNoFetch(#"<math><style><img src="https://evil.example/d.png"></style></math>"#)
        try expectNoFetch(#"<svg><rect fill="url(https://evil.example/e.svg#p)"/></svg>"#)
        try expectNoFetch(#"<xmp><img src="https://evil.example/f.png"></xmp><noembed><img src="https://evil.example/g.png"></noembed>"#)
    }

    @Test func tabsAndControlCharactersInURLs() throws {
        try expectNoFetch("<img src=\"ht\ttps://evil.example/a.png\">")
        try expectNoFetch("<img src=\"\u{01}https://evil.example/a.png\">")
        try expectNoFetch("<img src=\"h\nttp://evil.example/a.png\">")
        try expectNoFetch("<table background=\"\\\\evil.example/a.png\"><tr><td>x</td></tr></table>")
        // A tracker host split by a tab is still a tracker once the browser joins it.
        let result = try pipeline.process(html: "<img src=\"https://list-man\tage.com/open.gif\" width=\"200\" height=\"100\">", allowRemoteContent: true)
        #expect(result.removedTrackers.count == 1)
        #expect(!result.html.contains("open.gif"))
    }

    @Test func otherSchemesAreNeverLoaded() throws {
        for html in [#"<img src="ftp://evil.example/a.png">"#, #"<img src="file:///etc/hosts">"#, #"<img src="x-evil://evil.example/">"#] {
            let out = try allowed(html)
            #expect(!out.contains("src="), "\(out)")
        }
        #expect(try allowed(#"<img src="cid:logo@x">"#).contains("cid:logo@x"))
        #expect(try allowed(#"<img src="data:image/png;base64,AAAA">"#).contains("data:image/png"))
    }

    @Test func unknownURLAttributesAreGatedToo() throws {
        try expectNoFetch(#"<img imagesrcset="https://evil.example/a.png 1x" alt="x">"#)
        try expectNoFetch(#"<div whatever="https://evil.example/a.png">x</div>"#)
        try expectNoFetch(#"<p href="https://evil.example/a">x</p>"#)
        // Text attributes are not URLs.
        #expect(try blocked(#"<img alt="see https://ok.example" src="cid:a">"#).contains(#"alt="see https://ok.example""#))
    }

    @Test func cssEscapesCannotSpellALoader() throws {
        try expectNoFetch(#"<div style="background:\75rl(https://evil.example/a.png)">x</div>"#)
        try expectNoFetch(#"<div style="background:u\72 l(https://evil.example/a.png)">x</div>"#)
        try expectNoFetch(#"<style>@\69mport 'https://evil.example/a.css';</style>"#)
        try expectNoFetch(#"<div style="background:url('https://ev\69l.example/a.png')">x</div>"#)
    }

    @Test func cssLoadersWithoutTheUsualShape() throws {
        try expectNoFetch(#"<style>@import"https://evil.example/a.css";</style>"#)
        try expectNoFetch(#"<style>@import url(https://evil.example/a.css)</style>"#)
        try expectNoFetch(#"<div style="background:image-set('https://evil.example/a.png' 1x)">x</div>"#)
        try expectNoFetch(#"<div style="background:-webkit-image-set(url(https://evil.example/a.png) 1x)">x</div>"#)
        // Left open at the end: a browser closes it for us.
        try expectNoFetch(#"<div style="background:url(https://evil.example/a.png">x</div>"#)
        try expectNoFetch(#"<div style="background:url( 'https://evil.example/a.png'">x</div>"#)
        try expectNoFetch(#"<div style="background:u/**/rl(https://evil.example/a.png);list-style:url(/**/https://evil.example/b.png)">x</div>"#)
        try expectNoFetch(#"<div style="background:URL(//evil.example/a.png)">x</div>"#)
    }

    @Test func ordinaryCSSSurvives() throws {
        let html = #"<style>.a\:b{color:red} p{font-family:"Helvetica Neue",Arial;content:"\201C"}</style><p style="color:#333;background:url(cid:bg@x)">x</p>"#
        let out = try blocked(html)
        #expect(out.contains(#".a\:b{color:red}"#))
        #expect(out.contains("Helvetica Neue"))
        #expect(out.contains("url(cid:bg@x)"))
        let loaded = try allowed(#"<p style="background:url(https://img.example/a.png)">x</p>"#)
        #expect(loaded.contains("https://img.example/a.png"))
    }

    @Test func remoteHostsAreWhatWillLoadNotLinksOrTrackers() throws {
        let html = """
            <a href="https://link.example/x">shop</a><img src="https://img.example/a.png" width="300" height="100">
            <div style="background:url(https://css.example/b.png)">x</div>
            <img src="https://list-manage.com/open.gif" width="1" height="1">
            """
        let result = try pipeline.process(html: html, allowRemoteContent: false)
        #expect(result.remoteHosts == ["css.example", "img.example"])
        let shown = try pipeline.process(html: html, allowRemoteContent: true)
        #expect(pipeline.remoteHosts(inProcessedHTML: shown.html) == ["css.example", "img.example"])
    }

    @Test func disguisedLinksAreMarked() throws {
        func warned(_ html: String) throws -> Bool { try blocked(html).contains("data-spider-link-warning") }
        #expect(try warned(#"<a href="https://evil.example/">paypal.com</a>"#))
        #expect(try warned(#"<a href="https://evil.example/">paypal.com sign in</a>"#))
        #expect(try warned("<a href=\"https://evil.example/\">pay\u{200B}pal.com</a>"))
        #expect(try warned(#"<a href="https://evil.example/">Sign in at https://paypal.com/login now</a>"#))
        #expect(try warned(#"<a href="https://paypal.com@evil.example/">Sign in</a>"#))
        #expect(try !warned(#"<a href="https://www.paypal.com/x">paypal.com</a>"#))
        #expect(try !warned(#"<a href="https://files.example/x">report.pdf</a>"#))
        #expect(try !warned(#"<a href="https://shop.example/x">Read more</a>"#))
        // The host leads the tooltip, whatever the URL looks like.
        let long = "https://evil.example/" + String(repeating: "a", count: 400)
        #expect(try blocked("<a href=\"\(long)\">x</a>").contains("title=\"Goes to evil.example"))
    }
}
