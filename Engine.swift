import CoreImage
import Foundation

struct Adjustments: Codable, Equatable {
    var values: [String: Double] = [:]
    var curves = Array(repeating: Array(repeating: 0.0, count: 5), count: 8) // 0-3 Curves, 4-7 RGB Curves
    var hsl = Array(repeating: 0.0, count: 24)
    var mixer: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    var lutName: String?
    var masks: [Mask] = []
    var crop = Crop()
    var match: [Double] = [1, 1, 1, 0, 0, 0]

    subscript(_ key: String) -> Double {
        get { values[key] ?? Catalog.defaults[key] ?? 0 }
        set { values[key] = newValue }
    }
}

struct CubeLUT {
    let size: Int
    let data: Data

    init(size: Int, data: Data) {
        self.size = size
        self.data = data
    }

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var size = 0
        var floats: [Float] = []
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { continue }
            if first == "LUT_3D_SIZE", parts.count > 1 {
                size = Int(parts[1]) ?? 0
            } else if parts.count == 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                floats.append(contentsOf: [r, g, b, 1])
            }
        }
        guard size >= 2, size <= 64, floats.count == size * size * size * 4 else { return nil }
        self.size = size
        self.data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

extension CIImage {
    func matrix(r: Double, g: Double, b: Double) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(r), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(g), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(b), w: 0)
        ])
    }

    func screened(over base: CIImage) -> CIImage {
        applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": base])
    }

    func mixed(with other: CIImage, amount: Double) -> CIImage {
        applyingFilter("CIDissolveTransition", parameters: ["inputTargetImage": other, "inputTime": amount])
    }

    func blurred(_ radius: Double) -> CIImage {
        clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
    }

    // Bright areas only, ready to blur and screen back.
    func highlights(above threshold: Double) -> CIImage {
        let k = 1 / max(1 - threshold, 0.05)
        return applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(k), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(k), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(k), w: 0),
            "inputBiasVector": CIVector(x: CGFloat(-threshold * k), y: CGFloat(-threshold * k),
                                        z: CGFloat(-threshold * k), w: 0)
        ]).applyingFilter("CIColorClamp")
    }
}

enum Engine {
    static func apply(_ source: CIImage, _ a: Adjustments, lut custom: CubeLUT?, time: Double) -> CIImage {
        var img = Geometry.apply(source, a.crop)
        let extent = img.extent
        let scale = Double(min(extent.width, extent.height)) / 1080
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)

        img = ShotMatch.apply(img, a.match, mix: a["match.mix"])

        let temperature = a["balance.temperature"], tint = a["balance.tint"]
        if temperature != 0 || tint != 0 {
            img = img.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(6500 + temperature * 2500), y: CGFloat(tint * 80)),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }

        if let cube = ColorCube.grade(a), let space = srgb {
            img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": cube.size, "inputCubeData": cube.data, "inputColorSpace": space
            ])
        }

        let lut = a.lutName == "custom" ? custom : a.lutName.flatMap { LUTLibrary.cube(named: $0) }
        if let lut = lut, let space = srgb {
            let graded = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": lut.size, "inputCubeData": lut.data, "inputColorSpace": space
            ])
            img = img.mixed(with: graded, amount: a["lut.mix"])
        }

        img = details(img, a, scale: scale)
        for mask in a.masks { img = mask.apply(to: img) }
        img = lens(img, a)
        img = glow(img, a, scale: scale)
        img = finish(img, a, time: time, scale: scale)
        return img.cropped(to: extent)
    }

    private static func details(_ input: CIImage, _ a: Adjustments, scale: Double) -> CIImage {
        var img = input
        let extent = input.extent
        func unsharp(_ radius: Double, _ amount: Double) {
            img = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                "inputRadius": radius * scale, "inputIntensity": amount
            ]).cropped(to: extent)
        }
        if a["details.clarity"] != 0 { unsharp(30, a["details.clarity"] * 0.8) }
        if a["details.structure"] != 0 { unsharp(6, a["details.structure"] * 0.9) }
        if a["details.sharpness"] > 0 {
            img = img.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": a["details.sharpness"]
            ]).cropped(to: extent)
        }
        let haze = a["details.dehaze"]
        if haze != 0 {
            img = img.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + haze * 0.3, "inputSaturation": 1 + haze * 0.25,
                "inputBrightness": -haze * 0.05
            ])
        }
        return img
    }

    private static func fringe(_ img: CIImage, _ strength: Double) -> CIImage {
        let extent = img.extent
        func channel(_ r: Double, _ g: Double, _ b: Double, _ zoom: CGFloat) -> CIImage {
            let t = CGAffineTransform(translationX: extent.midX, y: extent.midY)
                .scaledBy(x: zoom, y: zoom)
                .translatedBy(x: -extent.midX, y: -extent.midY)
            return img.clampedToExtent().transformed(by: t).matrix(r: r, g: g, b: b).cropped(to: extent)
        }
        let amount = CGFloat(strength * 0.012)
        return channel(1, 0, 0, 1 + amount)
            .applyingFilter("CIMaximumCompositing", parameters: ["inputBackgroundImage": channel(0, 1, 0, 1)])
            .applyingFilter("CIMaximumCompositing", parameters: ["inputBackgroundImage": channel(0, 0, 1, 1 - amount)])
            .cropped(to: extent)
    }

    private static func bump(_ img: CIImage, _ amount: Double) -> CIImage {
        let e = img.extent
        return img.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
            "inputCenter": CIVector(x: e.midX, y: e.midY),
            "inputRadius": Double(max(e.width, e.height)) * 0.75,
            "inputScale": amount
        ]).cropped(to: e)
    }

    private static func zoomed(_ img: CIImage, _ zoom: Double) -> CIImage {
        let e = img.extent
        let t = CGAffineTransform(translationX: e.midX, y: e.midY)
            .scaledBy(x: CGFloat(zoom), y: CGFloat(zoom))
            .translatedBy(x: -e.midX, y: -e.midY)
        return img.clampedToExtent().transformed(by: t).cropped(to: e)
    }

    private static func lens(_ input: CIImage, _ a: Adjustments) -> CIImage {
        var img = input
        if a["lens.distortion"] != 0 { img = bump(img, a["lens.distortion"] * 0.5) }
        if a["lens.cubic"] != 0 { img = bump(img, a["lens.cubic"] * -0.25) }
        if a["lens.scale"] != 1 { img = zoomed(img, a["lens.scale"]) }
        let amount = a["chroma.amount"] + a["lens.fringing"] + a["crt.aberration"] * a["crt.blend"]
        if amount > 0 { img = fringe(img, min(amount, 1.5)) }
        return img
    }

    private static func glow(_ input: CIImage, _ a: Adjustments, scale: Double) -> CIImage {
        var img = input
        let extent = input.extent
        if a["halation.intensity"] > 0 {
            let k = a["halation.intensity"] * 1.6
            let halo = img.highlights(above: a["halation.limit"])
                .blurred(a["halation.size"] * 2.5 * scale)
                .matrix(r: k, g: k * 0.25, b: 0)
            img = halo.screened(over: img)
        }
        if a["diffusion.strength"] > 0 {
            let type = Int(a["diffusion.type"])
            let strength = a["diffusion.strength"]
            let warmth = a["diffusion.warmth"]
            let source = type == 1 ? img.highlights(above: 0.45) : img.highlights(above: type == 0 ? 0.6 : 0.25)
            let mist = source.blurred((type == 0 ? 8 : 22) * scale)
                .matrix(r: strength * (1 + warmth * 0.3), g: strength, b: strength * (1 - warmth * 0.3))
            img = mist.screened(over: img)
            if type == 1 {
                img = img.applyingFilter("CIColorControls", parameters: ["inputContrast": 1 - strength * 0.08])
            }
        }
        if a["bloom.intensity"] > 0 {
            let k = a["bloom.intensity"]
            let w = a["bloom.warmth"]
            let light = img.highlights(above: a["bloom.threshold"])
                .blurred((5 + a["bloom.radius"] * 60) * scale)
                .matrix(r: k * (1 + w * 0.4), g: k, b: k * (1 - w * 0.4))
            img = light.screened(over: img).cropped(to: extent)
        }
        return img
    }

    private static func finish(_ input: CIImage, _ a: Adjustments, time: Double, scale: Double) -> CIImage {
        var img = input
        let extent = input.extent
        img = Textures.apply(img, a, time: time, scale: scale)

        if a["vignette.amount"] != 0 {
            let amount = a["vignette.amount"]
            let long = max(extent.width, extent.height)
            let inner = long * CGFloat(0.15 + a["vignette.midpoint"] * 0.5)
            let level = CGFloat(min(abs(amount), 1))
            let shade: CGFloat = 1 - level
            let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: extent.midX, y: extent.midY),
                "inputRadius0": inner,
                "inputRadius1": inner + long * CGFloat(0.05 + a["vignette.feather"] * 0.6),
                "inputColor0": CIColor(red: 1, green: 1, blue: 1),
                "inputColor1": CIColor(red: shade, green: shade, blue: shade)
            ])?.outputImage?.cropped(to: extent)
            if let g = gradient {
                if amount > 0 {
                    img = g.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": img])
                } else {
                    // Negative amounts fade the edges towards white.
                    let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: extent)
                    img = img.applyingFilter("CIBlendWithMask", parameters: [
                        "inputBackgroundImage": white, "inputMaskImage": g
                    ])
                }
            }
        }

        if a["grain.amount"] > 0, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let frame = Int(time * 24)
            let s = CGFloat(max(1, (1 + a["grain.size"] * 3) * scale))
            let k = CGFloat(a["grain.amount"] * (0.3 + a["grain.roughness"] * 0.5))
            let grey = CIVector(x: k, y: 0, z: 0, w: 0)
            let base = 0.5 - k / 2
            let grain = noise
                .transformed(by: CGAffineTransform(translationX: CGFloat((frame * 137) % 997),
                                                   y: CGFloat((frame * 271) % 991)))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": grey, "inputGVector": grey, "inputBVector": grey,
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: base, y: base, z: base, w: 1)
                ])
                .cropped(to: extent)
            img = grain.applyingFilter("CISoftLightBlendMode", parameters: ["inputBackgroundImage": img])
        }

        if a["crt.blend"] > 0 {
            var crt = a["crt.curve"] > 0 ? bump(img, a["crt.curve"] * 0.35) : img
            if let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputColor0": CIColor(red: 1, green: 1, blue: 1),
                "inputColor1": CIColor(red: 0.45, green: 0.45, blue: 0.45),
                "inputWidth": max(2, 3 * scale), "inputSharpness": 0.5
            ])?.outputImage {
                let lines = stripes.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: extent)
                let lined = lines.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": crt])
                crt = crt.mixed(with: lined, amount: a["crt.scanlines"])
            }
            img = img.mixed(with: crt, amount: a["crt.blend"]).cropped(to: extent)
        }

        let weave = a["weave.amount"], jitter = a["weave.jitter"]
        if (weave > 0 || jitter > 0) && time > 0 {
            let speed = 2 + a["weave.speed"] * 20
            let random = Double((Int(time * 24) * 7919) % 13) / 13 - 0.5
            let dx = (sin(time * speed) * weave * 6 + random * jitter * 8) * scale
            let dy = (cos(time * speed * 0.7) * weave * 4 - random * jitter * 5) * scale
            img = zoomed(img, 1.02).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: CGFloat(dx), y: CGFloat(dy)))
                .cropped(to: extent)
        }

        let frameChoice = Int(a["frame.aspect"])
        if frameChoice > 0 {
            let ratios: [CGFloat] = [2.39, 1.85, 4.0 / 3.0, 1]
            let ratio = ratios[min(frameChoice, 4) - 1]
            var w = extent.width, h = extent.height
            if w / h > ratio { w = h * ratio } else { h = w / ratio }
            let window = CGRect(x: extent.midX - w / 2, y: extent.midY - h / 2, width: w, height: h)
            let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: extent)
            let boxed = img.cropped(to: window).composited(over: black)
            img = img.mixed(with: boxed, amount: a["frame.opacity"])
        }
        return img
    }
}
