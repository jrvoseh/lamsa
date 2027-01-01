import CoreImage
import Foundation

typealias RGB = (r: Double, g: Double, b: Double)

private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
private func luma(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }

private func toHSL(_ c: RGB) -> (h: Double, s: Double, l: Double) {
    let mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
    let l = (mx + mn) / 2
    if d < 0.00001 { return (0, 0, l) }
    let s = d / max(1 - abs(2 * l - 1), 0.00001)
    var h: Double
    if mx == c.r { h = (c.g - c.b) / d }
    else if mx == c.g { h = (c.b - c.r) / d + 2 }
    else { h = (c.r - c.g) / d + 4 }
    h *= 60
    if h < 0 { h += 360 }
    return (h, min(s, 1), l)
}

private func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGB {
    let c = (1 - abs(2 * l - 1)) * s
    let hp = h.truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let m = l - c / 2
    let v: RGB
    switch Int(hp) {
    case 0: v = (c, x, 0)
    case 1: v = (x, c, 0)
    case 2: v = (0, c, x)
    case 3: v = (0, x, c)
    case 4: v = (x, 0, c)
    default: v = (c, 0, x)
    }
    return (clamp(v.r + m), clamp(v.g + m), clamp(v.b + m))
}

// Piecewise-linear curve: five offsets at 0, 0.25, 0.5, 0.75, 1.
private func curve(_ x: Double, _ offsets: [Double]) -> Double {
    let p = clamp(x) * 4
    let i = min(Int(p), 3)
    let t = p - Double(i)
    return clamp(x + (offsets[i] * (1 - t) + offsets[i + 1] * t) * 0.3)
}

enum ColorCube {
    static let hueCenters: [Double] = [0, 30, 60, 120, 180, 240, 280, 320]
    private static let lock = NSLock()
    private static var cached: (key: String, cube: CubeLUT)?

    static func build(size: Int = 32, _ f: (RGB) -> RGB) -> CubeLUT {
        var values: [Float] = []
        values.reserveCapacity(size * size * size * 4)
        let n = Double(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let o = f((Double(r) / n, Double(g) / n, Double(b) / n))
                    values.append(Float(clamp(o.r)))
                    values.append(Float(clamp(o.g)))
                    values.append(Float(clamp(o.b)))
                    values.append(1)
                }
            }
        }
        return CubeLUT(size: size, data: values.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    // Channel mixer + HSL + curves baked into one cube.
    static func tone(_ a: Adjustments) -> CubeLUT? {
        let neutral = Adjustments()
        if a.curves == neutral.curves && a.hsl == neutral.hsl && a.mixer == neutral.mixer { return nil }
        let key = "\(a.curves)\(a.hsl)\(a.mixer)"
        lock.lock()
        defer { lock.unlock() }
        if let c = cached, c.key == key { return c.cube }
        let m = a.mixer
        let cube = build { input in
            var c: RGB = (
                clamp(input.r * m[0] + input.g * m[1] + input.b * m[2]),
                clamp(input.r * m[3] + input.g * m[4] + input.b * m[5]),
                clamp(input.r * m[6] + input.g * m[7] + input.b * m[8]))
            var (h, s, l) = toHSL(c)
            if s > 0.001 {
                var dh = 0.0, ds = 0.0, dl = 0.0
                for i in 0..<8 {
                    var dist = abs(h - hueCenters[i])
                    if dist > 180 { dist = 360 - dist }
                    let w = max(0, 1 - dist / 45)
                    dh += a.hsl[i * 3] * w
                    ds += a.hsl[i * 3 + 1] * w
                    dl += a.hsl[i * 3 + 2] * w
                }
                h = (h + dh * 30 + 360).truncatingRemainder(dividingBy: 360)
                l = clamp(l + dl * 0.25 * s)
                s = clamp(s * (1 + ds))
                c = fromHSL(h, s, l)
            }
            c = (curve(c.r, a.curves[0]), curve(c.g, a.curves[0]), curve(c.b, a.curves[0]))
            return (curve(c.r, a.curves[1]), curve(c.g, a.curves[2]), curve(c.b, a.curves[3]))
        }
        cached = (key, cube)
        return cube
    }
}

// Original looks generated in code.
struct Recipe {
    var contrast = 0.0
    var saturation = 1.0
    var fade = 0.0
    var shadow: RGB = (0, 0, 0)
    var highlight: RGB = (0, 0, 0)
    var mono = false

    func map(_ c: RGB) -> RGB {
        func s(_ x: Double) -> Double {
            let curved = x * x * (3 - 2 * x)
            return x + (curved - x) * contrast
        }
        var o: RGB = (s(c.r), s(c.g), s(c.b))
        let y = luma(o)
        let sat = mono ? 0 : saturation
        o = (y + (o.r - y) * sat, y + (o.g - y) * sat, y + (o.b - y) * sat)
        let sw = (1 - y) * (1 - y), hw = y * y
        o = (o.r + shadow.r * sw + highlight.r * hw,
             o.g + shadow.g * sw + highlight.g * hw,
             o.b + shadow.b * sw + highlight.b * hw)
        return (fade + o.r * (1 - fade), fade + o.g * (1 - fade), fade + o.b * (1 - fade))
    }
}

enum LUTLibrary {
    static let all: [(name: String, recipe: Recipe)] = [
        ("Teal & Orange", Recipe(contrast: 0.35, saturation: 1.1, shadow: (-0.08, 0.03, 0.10), highlight: (0.10, 0.02, -0.09))),
        ("ذهبي دافي", Recipe(contrast: 0.2, saturation: 1.05, fade: 0.03, shadow: (0.03, 0.01, -0.03), highlight: (0.09, 0.05, -0.06))),
        ("بورتريه ناعم", Recipe(contrast: 0.05, saturation: 0.92, fade: 0.05, shadow: (0.02, 0.0, 0.02), highlight: (0.05, 0.02, -0.01))),
        ("أخضر الفيلم", Recipe(contrast: 0.2, saturation: 0.88, fade: 0.04, shadow: (-0.03, 0.05, 0.01), highlight: (0.02, 0.02, -0.04))),
        ("سلايد مشبع", Recipe(contrast: 0.5, saturation: 1.3)),
        ("Bleach Bypass", Recipe(contrast: 0.7, saturation: 0.45)),
        ("ليل نيون", Recipe(contrast: 0.3, saturation: 1.2, shadow: (0.04, -0.04, 0.14), highlight: (0.06, -0.03, 0.05))),
        ("Matrix", Recipe(contrast: 0.35, saturation: 0.7, shadow: (-0.05, 0.08, -0.03), highlight: (-0.04, 0.05, -0.04))),
        ("صحراء", Recipe(contrast: 0.25, saturation: 0.85, shadow: (0.05, 0.01, -0.04), highlight: (0.08, 0.03, -0.08))),
        ("شتا", Recipe(contrast: 0.15, saturation: 0.8, fade: 0.03, shadow: (-0.04, 0.0, 0.07), highlight: (-0.04, 0.0, 0.05))),
        ("ريترو باهت", Recipe(contrast: 0.1, saturation: 0.8, fade: 0.12, shadow: (0.0, 0.02, 0.05), highlight: (0.06, 0.03, -0.07))),
        ("سينما غامق", Recipe(contrast: 0.6, saturation: 0.9, shadow: (-0.03, 0.0, 0.04), highlight: (0.03, 0.01, -0.02))),
        ("أبيض وأسود ناعم", Recipe(contrast: 0.15, fade: 0.05, mono: true)),
        ("أبيض وأسود قوي", Recipe(contrast: 0.8, mono: true))
    ]

    static func title(_ name: String) -> String {
        let english = ["ذهبي دافي": "Warm gold", "بورتريه ناعم": "Soft portrait", "أخضر الفيلم": "Film green",
                       "سلايد مشبع": "Vivid slide", "ليل نيون": "Neon night", "صحراء": "Desert", "شتا": "Winter",
                       "ريترو باهت": "Faded retro", "سينما غامق": "Deep cinema",
                       "أبيض وأسود ناعم": "Soft mono", "أبيض وأسود قوي": "Hard mono"]
        return L.arabic ? name : (english[name] ?? name)
    }

    private static let lock = NSLock()
    private static var cache: [String: CubeLUT] = [:]

    static func cube(named name: String) -> CubeLUT? {
        lock.lock()
        defer { lock.unlock() }
        if let c = cache[name] { return c }
        guard let entry = all.first(where: { $0.name == name }) else { return nil }
        let c = ColorCube.build(entry.recipe.map)
        cache[name] = c
        return c
    }
}
