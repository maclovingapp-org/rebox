import Foundation
@testable import ReboxCore
import ReboxUI
import Testing

@Suite struct TextTests {
    @Test func addresses() {
        #expect(MailAddress("Ada Lovelace <ada@example.org>").name == "Ada Lovelace")
        #expect(MailAddress("\"Lovelace, Ada\" <ada@example.org>").name == "Lovelace, Ada")
        #expect(MailAddress("ada@example.org").displayName == "ada@example.org")
        #expect(MailAddress("Ada Lovelace <ada@example.org>").initials == "AL")
        #expect(MailAddress("").initials == "?")
    }

    @Test(arguments: ["a@b.co", "Ada <a+b@mail.example.org>"]) func valid(_ raw: String) { #expect(MailAddress(raw).isValid) }
    @Test(arguments: ["", "a", "a@b", "a b@c.de", "a@b.", "<>", "a@@b.co"]) func invalid(_ raw: String) { #expect(!MailAddress(raw).isValid) }

    @Test func recipientField() {
        #expect(MailAddress.list("a@b.co, \"Doe, J\" <j@d.co>; c@d.co\n, ") == ["a@b.co", "\"Doe, J\" <j@d.co>", "c@d.co"])
    }

    @Test func dates() throws {
        let expected = try Date.ISO8601FormatStyle().parse("2026-04-03T22:13:42Z")
        for raw in ["2026-04-03T22:13:42Z", "2026-04-03 22:13:42+00", "2026-04-03T22:13:42+00:00", "2026-04-04 00:13:42+0200"] {
            #expect(MailText.date(raw) == expected, "\(raw)")
        }
        let fraction = try #require(MailText.date("2026-04-03 22:13:42.674981+00"))
        #expect(abs(fraction.timeIntervalSince(expected) - 0.674981) < 0.001)
        #expect(MailText.date("tomorrow") == nil)
    }

    @Test func plainText() {
        #expect(MailText.plainText(html: "<style>p{}</style><p>Hi <b>Ada</b></p><p>1 &lt; 2 &amp;lt; 3</p><script>x()</script>") == "Hi Ada\n1 < 2 &lt; 3")
        #expect(MailText.snippet(text: "  \n", html: "<p>Hello</p>") == "Hello")
        #expect(MailText.snippet(text: nil, html: nil) == nil)
    }

    @Test func htmlEscapesWhatWasTyped() {
        #expect(MailText.html(plain: "<script>&\"\n\nsee https://a.co/x?y=1&z=2.") == "<p>&lt;script&gt;&amp;&quot;</p><p>see <a href=\"https://a.co/x?y=1&amp;z=2\">https://a.co/x?y=1&amp;z=2</a>.</p>")
    }

    @Test func subjects() {
        #expect(MailText.replySubject("Hello") == "Re: Hello")
        #expect(MailText.replySubject("RE: Hello") == "RE: Hello")
        #expect(MailText.forwardSubject(nil) == "Fwd:")
    }

    @Test func emailPageBlocksScriptsAndRemoteContent() {
        let page = EmailHTML.page("<base href='https://x.co'><meta http-equiv=refresh content='0;url=https://x.co'><link rel=preload href='https://x.co/a'><p>Hi</p>", allowsRemote: false)
        #expect(!page.contains("x.co"))
        #expect(page.contains("default-src 'none'"))
        #expect(!page.contains("img-src data: https:"))
        #expect(EmailHTML.page("", allowsRemote: true).contains("img-src data: https:"))
        #expect(!EmailHTML.page("", allowsRemote: true).contains("script-src"))
    }

    @Test func remoteContentDetection() {
        #expect(EmailHTML.hasRemoteContent("<img src=\"https://a.co/p.png\">"))
        #expect(EmailHTML.hasRemoteContent("<td style=\"background:url('http://a.co/b.png')\">"))
        #expect(!EmailHTML.hasRemoteContent("<a href=\"https://a.co\">link</a><img src=\"data:image/png;base64,AA\">"))
    }

    @Test func tidySnippetsHaveNoWebAddresses() {
        #expect(MailText.tidy("Put them to work. Apollo ( https://app.example/?utm=1 ) Log in") == "Put them to work. Apollo Log in")
        #expect(MailText.tidy("See https://a.example/x, then reply") == "See then reply")
        #expect(MailText.tidy("Cut off <https://a.example/lo") == "Cut off")
        #expect(MailText.tidy("Cost (about $5) [draft]") == "Cost (about $5) [draft]")
    }
}
