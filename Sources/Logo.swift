import Cocoa
import QuartzCore

// Codex Buddy has no mascot: Codex's logo (the lilac-to-blue cloud with a `>_` prompt in it) does it all,
// with one animation per mood. It floats, its lobes swell in turn while Codex works, and the `_` blinks
// like a terminal cursor.
// Everything is drawn every frame from the current mood and the time since it started.

enum Mood: String { case idle, working, waiting, done }

struct Scene {
    var mood: Mood
    var t: Double          // seconds since this mood started
    var title: String
    var subtitle: String
    var workSecs: Double = 0   // how long this turn has been going (a tired Codex goes slower)
    var night = false          // late at night: idle becomes sleeping
}

enum Celebration { case normal, commit, push, tests }

private func rgb(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: 1)
}

// Easing (GSAP-style)
private func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
private func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp01((t - a) / (b - a)) }
private func power2Out(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
private func power2InOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
private func fmod(_ a: Double, _ b: Double) -> Double { let r = a.truncatingRemainder(dividingBy: b); return r < 0 ? r + b : r }

enum Renderer {
    /// Set while drawing the menu bar icon, a template image: the logo's insides are cut out.
    static var cutout = false

    /// Draws the scene into `bounds` of a flipped view: the logo, and in the full bar the status text.
    static func draw(_ c: CGContext, bounds: CGRect, scene sc: Scene, compact: Bool) {
        let h = bounds.height
        let centre = compact ? CGPoint(x: bounds.midX, y: bounds.midY) : CGPoint(x: bounds.minX + 12 + h / 2, y: bounds.midY)
        if !compact { drawText(sc, x: bounds.minX + 16 + h + 12, maxX: bounds.maxX - 6, bounds: bounds) }
        drawCodex(c, at: centre, radius: h * 0.38, sc)
    }

    static var workingTitleWidth: CGFloat = 82

    private static func drawText(_ sc: Scene, x: CGFloat, maxX: CGFloat, bounds: CGRect) {
        let title = NSAttributedString(string: sc.title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let sub = NSAttributedString(string: sc.subtitle, attributes: [
            .paragraphStyle: para,
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor(white: 1, alpha: 0.6),
        ])
        let th = title.size().height
        let y = bounds.midY - th / 2
        title.draw(at: NSPoint(x: x, y: y))
        // While working, the subtitle sits after a fixed column (wide enough for the longest
        // spinner verb plus "..."), so it doesn't jump as the words and dots change.
        let titleCol = sc.mood == .working ? workingTitleWidth : title.size().width
        let subX = x + titleCol + 10
        sub.draw(with: NSRect(x: subX, y: y + (th - sub.size().height) / 2 + 0.5, width: max(0, maxX - subX), height: sub.size().height),
                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // Codex's logo, measured from its app icon: six lobes (circles of half the cloud's radius, centred half
    // a radius out, the first one 15° past three o'clock), lilac at the top to blue at the bottom.
    private static let sky = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                        colors: [rgb(0xCDC4FB), rgb(0x8A9BF8), rgb(0x86A0F9), rgb(0x5868F7), rgb(0x3E47F7)] as CFArray,
                                        locations: [0, 0.36, 0.56, 0.8, 1])!
    private static let ink = CGColor(srgbRed: 0.96, green: 0.96, blue: 1, alpha: 1)

    /// The logo with a cloud of radius `R`, centred on the current origin. `swell` grows each lobe
    /// (1 = at rest), `cursor` is how solid the `_` is, and `check` turns the prompt into a ✓ (0 to 1).
    static func drawCodexLogo(_ c: CGContext, radius R: CGFloat, swell: [CGFloat] = [], cursor: CGFloat = 1, check: CGFloat = 0) {
        let cloud = CGMutablePath()
        cloud.addEllipse(in: CGRect(x: -R / 2, y: -R / 2, width: R, height: R))   // the lobes only just meet in the middle
        for k in 0..<6 {
            let a = (15 + 60 * CGFloat(k)) * .pi / 180, r = R / 2 * (k < swell.count ? swell[k] : 1)
            cloud.addEllipse(in: CGRect(x: cos(a) * R / 2 - r, y: sin(a) * R / 2 - r, width: 2 * r, height: 2 * r))
        }
        c.saveGState()
        c.addPath(cloud); c.clip()
        if cutout {
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: -2 * R, y: -2 * R, width: 4 * R, height: 4 * R))
            c.setBlendMode(.clear)
        } else {
            // A little off vertical, as in the icon: the right side is the lighter one.
            c.drawLinearGradient(sky, start: CGPoint(x: R * 0.3, y: -R), end: CGPoint(x: -R * 0.3, y: R), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        c.setLineWidth(R * 0.151); c.setLineCap(.round); c.setLineJoin(.round)
        func stroke(_ pts: [(CGFloat, CGFloat)], _ alpha: CGFloat) {
            guard alpha > 0.01 else { return }
            c.addLines(between: pts.map { CGPoint(x: $0.0 * R, y: $0.1 * R) })
            c.setStrokeColor(ink.copy(alpha: alpha)!); c.strokePath()
        }
        stroke([(-0.452, -0.263), (-0.3, 0.006), (-0.452, 0.276)], 1 - check)   // >
        stroke([(0.066, 0.276), (0.438, 0.276)], (1 - check) * cursor)          // _
        stroke([(-0.36, 0.04), (-0.1, 0.29), (0.38, -0.24)], check)             // ✓
        c.restoreGState()
    }

    static func drawCodex(_ c: CGContext, at centre: CGPoint, radius R: CGFloat, _ sc: Scene) {
        let t = sc.t, u = R / 11   // motion scales with the logo
        var dy = 0.0, scale = 1.0, turn = 0.0, check = 0.0, alpha: CGFloat = 1
        var cursor = fmod(t, 1.2) < 0.6 ? 1.0 : 0.0
        var swell: [CGFloat] = []
        switch sc.mood {
        case .idle:                       // floats, the cursor blinking; at night it dims and the cursor is off
            dy = 0.8 * sin(t * 2 * .pi / 2.8)
            if sc.night { alpha = 0.45; cursor = 0 }
        case .working:                    // a swell runs round the lobes, the cursor blinking fast; a tired Codex goes slower
            let lap = sc.workSecs > 30 * 60 ? 2.7 : 1.8
            let crest = fmod(t, lap) / lap * 6
            swell = (0..<6).map { k in
                let away = abs(fmod(crest - Double(k) + 3, 6) - 3)   // lobes between this one and the crest
                return 1 + 0.16 * CGFloat(pow(max(0, 1 - away / 1.5), 2))
            }
            cursor = fmod(t, lap / 3) < lap / 6 ? 1 : 0
        case .waiting:                    // pops up and wobbles on the 1.6 s beat, the cursor held on
            let v = fmod(t, 1.6)
            let lift = v < 0.14 ? power2Out(v / 0.14) : v < 0.55 ? 1 : 1 - power2InOut(seg(v, 0.55, 0.8))
            dy = -2 * lift; scale = 1 + 0.1 * lift
            turn = v < 0.55 ? 0.12 * sin((v / 0.55) * 4 * .pi) : 0
            cursor = 1
        case .done:                       // a pop, with a ✓ where the prompt was; after 6 s the prompt is back, floating
            let k = power2Out(seg(t, 0, 0.9))
            scale = 1 + 0.15 * sin(k * .pi)
            dy = t < 0.9 ? -1.5 * sin(k * .pi) : 0.8 * sin((t - 0.9) * 2 * .pi / 2.8)
            check = seg(t, 0, 0.15) * (1 - seg(t, 6, 6.4))
        }
        c.saveGState()
        c.translateBy(x: centre.x, y: centre.y + CGFloat(dy) * u)
        c.rotate(by: CGFloat(turn))
        c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        c.setAlpha(alpha)
        c.beginTransparencyLayer(auxiliaryInfo: nil)   // so a dimmed logo dims as one piece
        drawCodexLogo(c, radius: R, swell: swell, cursor: CGFloat(cursor), check: CGFloat(check))
        c.endTransparencyLayer()
        c.restoreGState()
    }
}
