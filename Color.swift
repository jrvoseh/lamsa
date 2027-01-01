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

// Five points at 0, 0.25, 0.5, 0.75, 1; each offset moves its point by up to half the range.
private func curve(_ x: Double, _ offsets: [Double]) -> Double {
    let p = clamp(x) * 4
    let i = min(Int(p), 3)
    let t = p - Double(i)
    return clamp(x + (offsets[i] * (1 - t) + offsets[i + 1] * t) * 0.5)
}

private func hueWeight(_ h: Double, _ center: Double, _ width: Double) -> Double {
    var d = abs(h - center)
    if d > 180 { d = 360 - d }
    return max(0, 1 - d / width)
}

private func saturate(_ c: RGB, _ k: Double) -> RGB {
    let y = luma(c)
    return (y + (c.r - y) * k, y + (c.g - y) * k, y + (c.b - y) * k)
}

private func clip(_ c: RGB) -> RGB { (clamp(c.r), clamp(c.g), clamp(c.b)) }

private func blend(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
    (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
}

private func sCurve(_ x: Double, _ amount: Double) -> Double {
    let v = clamp(x)
    return v + (v * v * (3 - 2 * v) - v) * amount
}

// Colour wheel position to a zero-sum RGB offset.
private func wheel(_ x: Double, _ y: Double) -> RGB {
    let radius = min(sqrt(x * x + y * y), 1)
    if radius < 0.001 { return (0, 0, 0) }
    var h = atan2(y, x) * 180 / .pi
    if h < 0 { h += 360 }
    let c = fromHSL(h, 1, 0.5)
    let mean = (c.r + c.g + c.b) / 3
    return ((c.r - mean) * radius, (c.g - mean) * radius, (c.b - mean) * radius)
}

// Log footage to linear light (transfer curve only).
private func linearFromLog(_ x: Double, _ kind: Int) -> Double {
    switch kind {
    case 1: // Apple Log
        let r0 = -0.05641088, c = 47.28711236, pt = c * pow(0.01 - r0, 2)
        if x >= pt { return pow(2, (x - 0.69336945) / 0.08550479) - 0.00964052 }
        return x >= 0 ? sqrt(x / c) + r0 : r0
    case 2: // S-Log3
        if x >= 171.2102946929 / 1023 { return pow(10, (x * 1023 - 420) / 261.5) * 0.19 - 0.01 }
        return (x * 1023 - 95) * 0.01125 / (171.2102946929 - 95)
    default: // V-Log
        if x < 0.181 { return (x - 0.125) / 5.6 }
        return pow(10, (x - 0.598206) / 0.241514) - 0.00873
    }
}

enum ColorCube {
    static let hueCenters: [Double] = [0, 30, 60, 120, 180, 240, 280, 320]
    private static let lock = NSLock()
    private static var cached: (key: String, cube: CubeLUT)?
    private static let prefixes: Set<String> = [
        "cst", "light", "wheels", "grade", "ranges", "mixer", "separation", "luminance", "filmlook",
        "super8", "density", "filmsat", "dir", "tetra", "split", "bleach", "saturate", "technicolor",
        "greens", "print"
    ]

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

    // Every per-pixel colour tool baked into one cube.
    static func grade(_ a: Adjustments) -> CubeLUT? {
        let used = a.values.filter { entry in
            let prefix = String(entry.key.prefix(while: { $0 != "." }))
            return prefixes.contains(prefix) && entry.value != (Catalog.defaults[entry.key] ?? 0)
        }
        let neutral = Adjustments()
        if used.isEmpty && a.curves == neutral.curves && a.hsl == neutral.hsl && a.mixer == neutral.mixer {
            return nil
        }
        let list = used.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        let key = "\(list)|\(a.curves)\(a.hsl)\(a.mixer)"
        lock.lock()
        defer { lock.unlock() }
        if let c = cached, c.key == key { return c.cube }
        let grader = Grader(a)
        let cube = build { grader.map($0) }
        cached = (key, cube)
        return cube
    }
}

// Reads the settings once, then maps colours without further lookups.
private struct Grader {
    let a: Adjustments
    let v: [String: Double]

    init(_ a: Adjustments) {
        self.a = a
        self.v = Catalog.defaults.merging(a.values) { _, new in new }
    }

    private func g(_ key: String) -> Double { v[key] ?? 0 }

    func map(_ input: RGB) -> RGB {
        var c = transform(input)
        c = light(c)
        c = wheels(c)
        c = curves(c, 0)
        c = colorGrade(c)
        c = ranges(c)
        c = mixer(c)
        c = separation(c)
        c = curves(c, 4)
        c = hsl(c)
        c = luminance(c)
        c = film(c)
        return clip(c)
    }

    private func transform(_ c: RGB) -> RGB {
        let kind = Int(g("cst.input"))
        if kind == 0 { return c }
        let toneMap = g("cst.tonemap") > 0.5
        func convert(_ x: Double) -> Double {
            var l = max(linearFromLog(x, kind), 0)
            if toneMap { l = l * (1 + l / 16) / (1 + l) }
            return pow(clamp(l), 1 / 2.2)
        }
        return (convert(c.r), convert(c.g), convert(c.b))
    }

    private func light(_ c: RGB) -> RGB {
        let exposure = pow(2, g("light.exposure"))
        let contrast = 1 + g("light.contrast") * 0.5
        let film = g("light.film"), toe = g("light.toe")
        let highs = g("light.highlights"), shadows = g("light.shadows")
        let whites = g("light.whites"), blacks = g("light.blacks")
        func tone(_ x: Double) -> Double {
            var y = x * exposure
            y = (y - 0.5) * contrast + 0.5
            y = film >= 0 ? sCurve(y, film) : clamp(y) + (0.5 - clamp(y)) * -film * 0.25
            let t = clamp(y)
            y = t + shadows * 0.35 * t * pow(1 - t, 2) * 4 + highs * 0.35 * t * t * (1 - t) * 4
            y += toe * 0.15 * pow(1 - t, 4)
            y += whites * 0.2 * t * t + blacks * 0.2 * (1 - t) * (1 - t)
            return clamp(y)
        }
        return (tone(c.r), tone(c.g), tone(c.b))
    }

    private func wheels(_ c: RGB) -> RGB {
        func offset(_ name: String) -> RGB {
            let w = wheel(g("wheels.\(name).x"), g("wheels.\(name).y"))
            let m = g("wheels.\(name).m")
            return (w.r + m, w.g + m, w.b + m)
        }
        let lift = offset("lift"), gamma = offset("gamma"), gain = offset("gain"), off = offset("offset")
        func one(_ x: Double, _ l: Double, _ m: Double, _ k: Double, _ o: Double) -> Double {
            var y = x * (1 + k * 0.5) + l * 0.25 * (1 - x)
            y = pow(clamp(y), pow(2, -m))
            return clamp(y + o * 0.25)
        }
        let out: RGB = (one(c.r, lift.r, gamma.r, gain.r, off.r),
                        one(c.g, lift.g, gamma.g, gain.g, off.g),
                        one(c.b, lift.b, gamma.b, gain.b, off.b))
        // Lum Mix at 100 keeps the brightness change, at 0 removes it.
        let keep = g("wheels.lummix")
        if keep >= 1 { return out }
        let shift = (luma(c) - luma(out)) * (1 - keep)
        return (clamp(out.r + shift), clamp(out.g + shift), clamp(out.b + shift))
    }

    private func curves(_ c: RGB, _ base: Int) -> RGB {
        let m = a.curves[base]
        let mid: RGB = (curve(c.r, m), curve(c.g, m), curve(c.b, m))
        return (curve(mid.r, a.curves[base + 1]), curve(mid.g, a.curves[base + 2]), curve(mid.b, a.curves[base + 3]))
    }

    private func colorGrade(_ c: RGB) -> RGB {
        let y = luma(c)
        let pivot = 0.5 - g("grade.balance") * 0.25
        let soft = 1 + g("grade.blending")
        let low = pow(clamp((pivot - y) / pivot), 1 / soft)
        let high = pow(clamp((y - pivot) / (1 - pivot)), 1 / soft)
        let mid = clamp(1 - low - high)
        var out = c
        for (name, weight) in [("shadow", low), ("mid", mid), ("high", high), ("global", 1.0)] {
            let w = wheel(g("grade.\(name).x"), g("grade.\(name).y"))
            let l = g("grade.\(name).m")
            out.r += (w.r * 0.35 + l * 0.2) * weight
            out.g += (w.g * 0.35 + l * 0.2) * weight
            out.b += (w.b * 0.35 + l * 0.2) * weight
        }
        return clip(out)
    }

    private func ranges(_ c: RGB) -> RGB {
        let names = ["red", "skin", "yellow", "green", "cyan", "blue", "magenta"]
        let centers: [Double] = [0, 25, 55, 120, 180, 230, 310]
        var hsl = toHSL(c)
        if hsl.s < 0.02 { return c }
        var dh = 0.0, ds = 0.0, dl = 0.0
        for i in 0..<7 {
            let n = names[i]
            let center = centers[i] + g("ranges.\(n).center") * 30
            let w = hueWeight(hsl.h, center, 35)
            if w == 0 { continue }
            dh += g("ranges.\(n).hue") * 40 * w
            ds += (g("ranges.\(n).saturation") - 1) * w
            dl -= g("ranges.\(n).density") * 0.2 * w
        }
        if dh == 0 && ds == 0 && dl == 0 { return c }
        hsl.h = (hsl.h + dh + 360).truncatingRemainder(dividingBy: 360)
        hsl.s = clamp(hsl.s * (1 + ds))
        hsl.l = clamp(hsl.l + dl * hsl.s)
        return fromHSL(hsl.h, hsl.s, hsl.l)
    }

    private func mixer(_ c: RGB) -> RGB {
        let m = a.mixer
        var out: RGB = (c.r * m[0] + c.g * m[1] + c.b * m[2],
                        c.r * m[3] + c.g * m[4] + c.b * m[5],
                        c.r * m[6] + c.g * m[7] + c.b * m[8])
        if g("mixer.mono") > 0.5 {
            let y = luma(out)
            out = (y, y, y)
        }
        if a.mixer != Adjustments().mixer && g("mixer.preserve") > 0.5 {
            let shift = luma(c) - luma(out)
            out = (out.r + shift, out.g + shift, out.b + shift)
        }
        return clip(out)
    }

    private func separation(_ c: RGB) -> RGB {
        let amount = g("separation.amount")
        if amount == 0 { return c }
        let lean = c.r - c.b + g("separation.pivot") * 0.3
        let push = max(-1, min(1, lean * 4)) * amount * 0.08
        return clip((c.r + push, c.g, c.b - push))
    }

    private func hsl(_ c: RGB) -> RGB {
        if a.hsl.allSatisfy({ $0 == 0 }) { return c }
        var v = toHSL(c)
        if v.s <= 0.001 { return c }
        var dh = 0.0, ds = 0.0, dl = 0.0
        for i in 0..<8 {
            let w = hueWeight(v.h, ColorCube.hueCenters[i], 45)
            dh += a.hsl[i * 3] * w
            ds += a.hsl[i * 3 + 1] * w
            dl += a.hsl[i * 3 + 2] * w
        }
        v.h = (v.h + dh * 30 + 360).truncatingRemainder(dividingBy: 360)
        v.l = clamp(v.l + dl * 0.25 * v.s)
        v.s = clamp(v.s * (1 + ds))
        return fromHSL(v.h, v.s, v.l)
    }

    private func luminance(_ c: RGB) -> RGB {
        let names = ["red", "green", "blue", "cyan", "magenta", "yellow"]
        let centers: [Double] = [0, 120, 240, 180, 300, 60]
        let v = toHSL(c)
        var shift = 0.0
        for i in 0..<6 { shift += g("luminance.\(names[i])") * hueWeight(v.h, centers[i], 60) }
        if shift == 0 { return c }
        let k = shift * 0.25 * v.s
        return clip((c.r + k, c.g + k, c.b + k))
    }

    private func film(_ input: RGB) -> RGB {
        var c = input

        let look = Int(g("filmlook.preset"))
        if look > 0 {
            let recipes: [Recipe] = [
                Recipe(contrast: 0.3, saturation: 1.05, fade: 0.03, shadow: (0.0, 0.01, 0.03), highlight: (0.06, 0.03, -0.04)),
                Recipe(contrast: 0.15, saturation: 0.95, fade: 0.04, shadow: (0.01, 0.02, 0.01), highlight: (0.04, 0.02, -0.02)),
                Recipe(contrast: 0.45, saturation: 1.2, shadow: (0.02, -0.01, 0.02), highlight: (0.05, 0.02, -0.05)),
                Recipe(contrast: 0.25, saturation: 0.85, fade: 0.06, shadow: (-0.03, 0.03, 0.03), highlight: (0.02, 0.01, -0.02))
            ]
            c = blend(c, recipes[min(look, 4) - 1].map(c), g("filmlook.strength"))
        }

        let super8 = g("super8.amount")
        if super8 > 0 {
            let stocks: [Recipe] = [
                Recipe(contrast: 0.4, saturation: 1.2, fade: 0.05, shadow: (0.03, -0.01, -0.01), highlight: (0.08, 0.04, -0.06)),
                Recipe(contrast: 0.35, saturation: 1.25, fade: 0.04, shadow: (-0.02, 0.0, 0.06), highlight: (0.0, 0.02, 0.02)),
                Recipe(contrast: 0.1, saturation: 0.9, fade: 0.09, shadow: (0.01, 0.02, 0.03), highlight: (0.06, 0.03, -0.04))
            ]
            c = blend(c, stocks[min(Int(g("super8.stock")), 2)].map(c), super8)
        }

        let density = g("density.amount")
        if density > 0 {
            let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
            let weight = (c.r * g("density.red") + c.g * g("density.green") + c.b * g("density.blue"))
                / max(c.r + c.g + c.b, 0.001)
            let k = 1 - density * (hi - lo) * 0.45 * weight
            c = (c.r * k, c.g * k, c.b * k)
        }

        let filmSat = g("filmsat.amount"), softness = g("filmsat.softness")
        if filmSat != 1 || softness > 0 {
            let y = luma(c)
            let roll = 1 - softness * clamp(abs(y - g("filmsat.midpoint")) * 2)
            c = clip(saturate(c, 1 + (filmSat - 1) * roll - softness * (1 - roll) * 0.5))
        }

        let dir = g("dir.strength")
        if dir > 0 {
            let mean = (c.r + c.g + c.b) / 3
            let reach = 1 - g("dir.spread") * 0.5
            c = clip((c.r + (c.r - mean) * dir * reach, c.g + (c.g - mean) * dir * reach,
                      c.b + (c.b - mean) * dir * reach))
        }

        c = tetra(c)

        let preset = Int(g("split.preset"))
        let push = g("split.push")
        if preset > 0 {
            let s = g("split.strength")
            let shadow: RGB = preset == 1 ? (-0.03, 0.02, 0.05) : (-0.05, 0.01, 0.08)
            let high: RGB = preset == 1 ? (0.05, 0.02, -0.03) : (0.08, 0.02, -0.07)
            let y = luma(c)
            let sw = pow(1 - y, 2) * s, hw = y * y * s
            c = (c.r + shadow.r * sw + high.r * hw, c.g + shadow.g * sw + high.g * hw,
                 c.b + shadow.b * sw + high.b * hw)
            c = clip(saturate(c, g("split.saturation")))
        }
        if push != 0 {
            c = (sCurve(c.r, push * 0.7), sCurve(c.g, push * 0.7), sCurve(c.b, push * 0.7))
        }

        let bleach = g("bleach.amount")
        if bleach > 0 {
            let y = luma(c)
            func overlay(_ x: Double) -> Double { x < 0.5 ? 2 * x * y : 1 - 2 * (1 - x) * (1 - y) }
            c = blend(c, clip(saturate((overlay(c.r), overlay(c.g), overlay(c.b)), 0.7)), bleach)
        }

        c = saturateByColor(c)

        let techni = g("technicolor.amount")
        if techni > 0 {
            let t: RGB = (clamp(c.r * (1 + c.r - (c.g + c.b) / 2)),
                          clamp(c.g * (1 + c.g - (c.r + c.b) / 2)),
                          clamp(c.b * (1 + c.b - (c.r + c.g) / 2)))
            c = blend(c, t, techni)
        }

        c = foliage(c)
        return printed(c)
    }

    // Tetrahedral interpolation between the eight corners of the colour cube.
    private func tetra(_ c: RGB) -> RGB {
        let names = ["red", "yellow", "green", "cyan", "blue", "magenta"]
        let active = names.contains { n in g("tetra.\(n).r") != 0 || g("tetra.\(n).g") != 0 || g("tetra.\(n).b") != 0 }
        if !active { return c }
        func corner(_ n: String, _ base: RGB) -> RGB {
            (base.r + g("tetra.\(n).r") * 0.3, base.g + g("tetra.\(n).g") * 0.3, base.b + g("tetra.\(n).b") * 0.3)
        }
        let red = corner("red", (1, 0, 0)), yellow = corner("yellow", (1, 1, 0))
        let green = corner("green", (0, 1, 0)), cyan = corner("cyan", (0, 1, 1))
        let blue = corner("blue", (0, 0, 1)), magenta = corner("magenta", (1, 0, 1))
        let black: RGB = (0, 0, 0), white: RGB = (1, 1, 1)
        func path(_ x: Double, _ y: Double, _ z: Double, _ p: RGB, _ q: RGB) -> RGB {
            (black.r + (p.r - black.r) * x + (q.r - p.r) * y + (white.r - q.r) * z,
             black.g + (p.g - black.g) * x + (q.g - p.g) * y + (white.g - q.g) * z,
             black.b + (p.b - black.b) * x + (q.b - p.b) * y + (white.b - q.b) * z)
        }
        let r = c.r, gr = c.g, b = c.b
        let out: RGB
        if r > gr {
            if gr > b { out = path(r, gr, b, red, yellow) }
            else if r > b { out = path(r, b, gr, red, magenta) }
            else { out = path(b, r, gr, blue, magenta) }
        } else {
            if b > gr { out = path(b, gr, r, blue, cyan) }
            else if b > r { out = path(gr, b, r, green, cyan) }
            else { out = path(gr, r, b, green, yellow) }
        }
        return clip(out)
    }

    private func saturateByColor(_ c: RGB) -> RGB {
        let names = ["red", "green", "blue", "cyan", "magenta", "yellow"]
        let centers: [Double] = [0, 120, 240, 180, 330, 55]
        let hsl = toHSL(c)
        var boost = g("saturate.global")
        for i in 0..<6 { boost += g("saturate.\(names[i])") * hueWeight(hsl.h, centers[i], 60) }
        if boost == 0 { return c }
        return clip(saturate(c, 1 + boost))
    }

    private func foliage(_ c: RGB) -> RGB {
        let sat = g("greens.saturation"), tone = g("greens.tone"), range = g("greens.range")
        if sat == 0 && tone == 0 { return c }
        var v = toHSL(c)
        let w = hueWeight(v.h, 105, 55 + range * 30)
        if w == 0 { return c }
        v.h = (v.h + tone * 40 * w + 360).truncatingRemainder(dividingBy: 360)
        v.s = clamp(v.s * (1 + sat * w))
        return fromHSL(v.h, v.s, v.l)
    }

    private func printed(_ input: RGB) -> RGB {
        var c = input
        let roll = g("print.rolloff")
        if roll > 0 {
            func soft(_ x: Double) -> Double {
                let knee = 1 - roll * 0.4
                if x <= knee { return x }
                let span = 1 - knee
                return knee + span * (1 - exp(-(x - knee) / span)) * 0.9
            }
            c = (soft(c.r), soft(c.g), soft(c.b))
        }
        let paper = Int(g("print.paper"))
        if paper > 0 {
            let mix = g("print.intensity")
            let black: [Double] = [0.02, 0.09, 0.0]
            let white: [Double] = [0.97, 0.93, 1.0]
            let i = min(paper, 3) - 1
            func apply(_ x: Double) -> Double { x + (black[i] + x * (white[i] - black[i]) - x) * mix }
            c = (apply(c.r), apply(c.g), apply(c.b))
            if paper == 3 {
                c = (sCurve(c.r, 0.3 * mix), sCurve(c.g, 0.3 * mix), sCurve(c.b, 0.3 * mix))
            }
        }
        let tone = g("print.tone")
        if tone != 0 {
            let y = luma(c)
            c = (c.r + tone * 0.06 * y, c.g + tone * 0.02 * y, c.b - tone * 0.07 * y)
        }
        return clip(c)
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
