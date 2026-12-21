#if MEMO_TESTS
import AppKit
import SwiftUI
import WebKit

/// Finds words on a page that are hard to read: each text's color against what is really behind it, see-through parts
/// included. Returns {checked, bad: ["3.10 .class “words” on rgb"]}.
private let contrastAudit = """
const parse = (s) => { const m = s.match(/[\\d.]+/g).map(Number); return s.startsWith("color(srgb") ? [m[0] * 255, m[1] * 255, m[2] * 255, m[3] ?? 1] : [m[0], m[1], m[2], m[3] ?? 1]; };
const over = (a, b, o = 1) => { const k = a[3] * o; return [0, 1, 2].map((i) => a[i] * k + b[i] * (1 - k)).concat(1); };
const light = (c) => { const [r, g, b] = c.slice(0, 3).map((v) => (v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4); return 0.2126 * r + 0.7152 * g + 0.0722 * b; };
const ratio = (a, b) => { const [x, y] = [light(a), light(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
const bad = new Set(); let checked = 0;
const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
while (walk.nextNode()) {
  const node = walk.currentNode, el = node.parentElement;
  if (!node.data.trim() || el.closest("script, style, .katex-mathml, option") || !el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
  const range = document.createRange(); range.selectNodeContents(node);
  const box = range.getBoundingClientRect();
  if (box.width < 1 || box.height < 1) continue;
  const chain = []; for (let e = el; e; e = e.parentElement) chain.unshift(e);
  // What is behind, from the page up; the words then fade with everything they are in.
  let back = [255, 255, 255, 1], fade = 1;
  const svg = el.closest(".dg-node");
  for (const e of chain) { const s = getComputedStyle(e); fade *= Number(s.opacity); back = over(parse(s.backgroundColor), back, fade); }
  if (svg) back = over(parse(getComputedStyle(svg.firstElementChild).fill), back);
  const style = getComputedStyle(el), words = over(parse(el.closest("svg") ? style.fill : style.color), back, fade), r = ratio(words, back);
  checked++;
  if (r < 4.5) bad.add(r.toFixed(2) + " " + (el.className.baseVal ?? el.className ?? el.tagName) + " “" + node.data.trim().slice(0, 24) + "” on " + back.slice(0, 3).map(Math.round));
}
return { checked, bad: [...bad] };
"""
@MainActor private func audit(_ web: WKWebView) async throws -> (checked: Int, bad: [String]) {
    let result = try await web.callAsyncJavaScript(contrastAudit, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
    return (result?["checked"] as? Int ?? 0, result?["bad"] as? [String] ?? ["the check didn't run"])
}

@MainActor let colorTests: [TestCase] = [
    test("Colors", "anywhere on the slider, the accent stands out and its words can be read, in light and dark") { t in
        for dark in [false, true] {
            var last: RGB?
            for i in 0...200 {
                let place = Double(i) / 200, picked = AccentScale.hex(at: place), theme = Theme(dark: dark, accentHex: picked)
                let shape = RGB(hex: theme.accentShown), ink = RGB(hex: theme.accentInk), text = RGB(hex: theme.textHex), at = "\(dark ? "dark" : "light") \(place) \(picked)"
                for surface in theme.surfaces {
                    t.expect(shape.contrast(surface) >= 3, "\(at): shapes \(shape.contrast(surface)) on \(surface.hex)")
                    t.expect(ink.contrast(surface) >= 4.5, "\(at): words \(ink.contrast(surface)) on \(surface.hex)")
                }
                t.expect(RGB(hex: theme.accentTextHex).contrast(shape) >= 4.5, "\(at): words on a button \(RGB(hex: theme.accentTextHex).contrast(shape))")
                // Not to be mistaken for ordinary text, by lightness and hue together.
                t.expect(ink.difference(text) >= 0.15 && shape.difference(text) >= 0.15, "\(at): next to text \(ink.difference(text)), \(shape.difference(text))")
                // A selected row is tinted with the accent.
                for under in [theme.pageHex, theme.sideHex] {
                    let row = shape.over(RGB(hex: under), theme.selectedOpacity)
                    for words in [theme.textHex, theme.mutedHex] { t.expect(RGB(hex: words).contrast(row) >= 4.5, "\(at): \(words) in a selected row \(RGB(hex: words).contrast(row))") }
                }
                if let last { t.expect(abs(last.lch.l - shape.lch.l) < 0.03 && hypot(last.lch.c * cos(last.lch.h) - shape.lch.c * cos(shape.lch.h), last.lch.c * sin(last.lch.h) - shape.lch.c * sin(shape.lch.h)) < 0.03, "\(at): no jumps") }
                last = shape
            }
            let theme = Theme(dark: dark, accentHex: Settings.accents[0].hex)
            for surface in theme.surfaces { for (name, hex) in [("text", theme.textHex), ("grey", theme.mutedHex), ("errors", theme.errorHex)] {
                t.expect(RGB(hex: hex).contrast(surface) >= 4.5, "\(name) \(RGB(hex: hex).contrast(surface)) on \(surface.hex), dark \(dark)")
            } }
            t.expect(theme.surfaces.allSatisfy { RGB(hex: theme.goodHex).contrast($0) >= 3 }, "checkmarks")
        }
        // A color chosen with the old color wheel is made to stand out too.
        for hex in ["#FFF27A", "#FFFFFF", "#101010", "#203080"] { for dark in [false, true] {
            let theme = Theme(dark: dark, accentHex: hex)
            t.expect(theme.surfaces.allSatisfy { RGB(hex: theme.accentShown).contrast($0) >= 3 && RGB(hex: theme.accentInk).contrast($0) >= 4.5 }, "\(hex), dark \(dark)")
        } }
    },
    test("Colors", "the slider has Memo's eight colors on it, and remembers where it was") { t in
        for (i, stop) in Settings.accents.enumerated() {
            t.equal(AccentScale.hex(at: AccentScale.place(ofStop: i)), stop.hex)
            t.equal(AccentScale.place(of: stop.hex), AccentScale.place(ofStop: i))
            t.equal(AccentScale.name(at: AccentScale.place(ofStop: i)), stop.name)
            t.equal(AccentScale.hex(at: AccentScale.snapped(AccentScale.place(ofStop: i) + 0.01)), stop.hex, "close to \(stop.name) is \(stop.name)")
            t.equal(Theme(dark: true, accentHex: stop.hex).accentShown, stop.hex, "in dark mode it is as it always was")
        }
        for i in 0...100 { let place = Double(i) / 100; t.expect(abs(AccentScale.place(of: AccentScale.hex(at: place)) - place) < 0.012, "\(place) comes back as \(AccentScale.place(of: AccentScale.hex(at: place)))") }
        t.w.settings.value.accent = Settings.accents[0].hex
        final class Picked: ObservableObject { @Published var hex = Settings.accents[0].hex }
        struct Holder: View {
            @ObservedObject var picked: Picked
            var theme: Theme
            var body: some View { AccentSlider(label: "Accent color", theme: theme, hex: $picked.hex).frame(width: 260).padding(20).background(theme.page) }
        }
        for dark in [false, true] {
            let picked = Picked(), host = NSHostingView(rootView: Holder(picked: picked, theme: Theme(dark: dark, accentHex: picked.hex)))
            let window = NSWindow(contentRect: NSRect(x: -20000, y: 0, width: 300, height: 62), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            await t.pause(60)
            @MainActor func mouse(_ type: NSEvent.EventType, _ place: Double) {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: 20 + 10 + 240 * place, y: 31), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
            mouse(.leftMouseDown, 0); mouse(.leftMouseDragged, 0.2); await t.pause(20); mouse(.leftMouseDragged, 0.5); mouse(.leftMouseUp, 0.5)
            await t.pause(60)
            t.equal(picked.hex, AccentScale.hex(at: 0.5), "dragging to the middle")
            mouse(.leftMouseDown, 4.0 / 7 + 0.008); mouse(.leftMouseUp, 4.0 / 7 + 0.008)
            await t.pause(60)
            t.equal(picked.hex, "#E0A030", "clicking a dot gives that color")
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep); t.save(rep, "accent-slider-\(dark ? "dark" : "light")") }
            window.orderOut(nil)
        }
    },
    test("Colors", "every word on a note's page can be read, in light and dark, with each accent") { t in
        let note = """
        # Heading
        Text with **bold**, `code`, ==highlight==, ~~struck~~, [example.com] and $x^2$.
        > a quote
        - item
        1. one
        [x] done
        [-] open

        | a | b |
        | --- | --- |
        | 1 | 2 |

        ```python
        # a comment
        @decorated
        def f(x: int) -> str:
            return "text" + str(1.5) if x else None
        print(f(1)); import sys; print("warned", file=sys.stderr); 1/0
        ```

        ```graph
        a = 1 [0, 5]
        y = a sin(x)
        y = q x
        // a note
        ```

        ```diagram
        one: Blue {blue}
        two: Yellow {yellow}
        three: Red {red}
        four: Plain
        one -> two: label
        ```

        end
        """
        let editor = try await t.open("N", note)
        _ = try await t.runAll(editor)
        for dark in [false, true] {
            t.w.settings.value.appearance = dark ? .dark : .light
            for (i, place) in ([0, 1, 2, 3, 4, 5, 6, 7].map { Double($0) / 7 } + [0.5]).enumerated() {
                t.w.settings.value.accent = AccentScale.hex(at: place)
                // Once formatted, and once with the cursor in a line, which shows its symbols.
                if i % 2 == 0 { await t.blur(editor) } else { await t.cursor(editor, 14) }
                await t.pause(60)
                let found = try await audit(editor.web)
                t.expect(found.checked > 40, "only \(found.checked) texts were found")
                t.expect(found.bad.isEmpty, "\(dark ? "dark" : "light"), \(AccentScale.name(at: place)): \(found.bad.joined(separator: " | "))")
            }
            t.w.settings.value.accent = Settings.accents[0].hex
            await t.pause(80)
            if let p = await t.pagePicture(editor) { t.save(p, "colors-page-\(dark ? "dark" : "light")") }
            if let p = t.windowPicture() { t.save(p, "colors-window-\(dark ? "dark" : "light")") }
        }
    },
    test("Colors", "added, changed and removed parts of an old version can be read") { t in
        let kinds = "a line with $x^2$ and [example.com]\n> a quote\n[x] done\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n```python\n# a comment\nx = \"text\" + 1\n```\n\n```graph\ny = x\n```\n\n```diagram\na: Yellow {yellow}\nb: Plain\na -> b: label\n```\n"
        let shared = "# Plan\nthe quick BROWN fox\n```python\nkept = 1 # why\nn = 2 # OLD\n```\n"
        let editor = try await t.open("N", shared)
        let changed = shared.replacingOccurrences(of: "BROWN", with: "red").replacingOccurrences(of: "OLD", with: "new")
        for (i, text) in [shared, changed + kinds, changed].enumerated() { try t.library.history.save(text, of: "N", at: Date(timeIntervalSinceNow: Double(i - 4) * 3600), limit: 0) }
        t.w.perform(.history)
        try await t.wait("the history") { t.w.history != nil }
        let model = t.w.history!, saved = model.versions.filter { $0.id < Int64(Date(timeIntervalSinceNow: -3600).timeIntervalSince1970 * 1000) }
        t.equal(saved.count, 3)
        for dark in [false, true] { for (i, part) in ["removed", "added"].enumerated() {
            t.w.settings.value.appearance = dark ? .dark : .light
            model.selected = saved[1 - i].id; model.selected = saved[i].id
            await t.pause(400)
            let marked = try await model.web.callAsyncJavaScript("return document.querySelectorAll('.v-\(part)').length + ' ' + document.documentElement.dataset.theme", contentWorld: .page) as? String ?? ""
            t.expect((Int(marked.split(separator: " ")[0]) ?? 0) >= 5 && marked.hasSuffix(dark ? "dark" : "light"), "\(part) parts: \(marked)")
            for stop in Settings.accents.dropFirst() {
                let theme = Theme(dark: dark, accentHex: stop.hex)
                _ = try await model.web.callAsyncJavaScript("document.documentElement.style.setProperty('--accent-ink', '\(theme.accentInk)')", contentWorld: .page)
                let found = try await audit(model.web)
                t.expect(found.bad.isEmpty, "\(dark ? "dark" : "light"), \(part), \(stop.name): \(found.bad.joined(separator: " | "))")
            }
            _ = try await model.web.callAsyncJavaScript("document.documentElement.style.setProperty('--accent-ink', '\(t.w.settings.theme.accentInk)')", contentWorld: .page)
            let found = try await audit(model.web)
            t.expect(found.checked > 25 && found.bad.isEmpty, "\(dark ? "dark" : "light"), \(part), \(found.checked) texts: \(found.bad.joined(separator: " | "))")
            await t.pause(80)
            if let p = t.windowPicture() { t.save(p, "colors-\(part)-\(dark ? "dark" : "light")") }
        } }
    },
]
#endif
