import CoreImage
import Foundation

struct Adjustments: Codable, Equatable {
    var values: [String: Double] = [:]
    var curves = Array(repeating: Array(repeating: 0.0, count: 5), count: 4) // master, R, G, B
    var hsl = Array(repeating: 0.0, count: 24)                               // 8 hues x (H, S, L)
    var mixer: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    var lutName: String?
    var masks: [Mask] = []
    var crop = Crop()
    var match: [Double] = [1, 1, 1, 0, 0, 0]   // per-channel gain and offset from Shot Match
    var paper = 0                              // 0 off, 1 neutral, 2 matte, 3 glossy
    subscript(_ p: Param) -> Double {
        get { values[p.rawValue] ?? p.neutral }
        set { values[p.rawValue] = newValue }
    }
}

enum Param: String, CaseIterable, Identifiable {
    case exposure, contrast, highlights, shadows, fade
    case temperature, tint, saturation, vibrance
    case liftR, liftG, liftB, gamma, gainR, gainG, gainB
    case clarity, sharpness
    case grain, grainSize, halation, bloom, vignette, lutMix
    case aberration, distortion, weave
    case dust, scratches, leak, paperMix, matchMix

    var id: String { rawValue }
    var neutral: Double {
        switch self {
        case .lutMix, .matchMix: return 1
        case .grainSize: return 0.3
        case .paperMix: return 0.5
        default: return 0
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .fade, .clarity, .sharpness, .grain, .grainSize, .halation, .bloom, .vignette, .lutMix, .aberration, .weave, .dust, .scratches, .leak, .paperMix, .matchMix:
            return 0...1
        default:
            return -1...1
        }
    }
    var title: String {
        switch self {
        case .exposure: return tr("التعريض", "Exposure")
        case .contrast: return tr("التباين", "Contrast")
        case .highlights: return tr("الإضاءات", "Highlights")
        case .shadows: return tr("الظلال", "Shadows")
        case .fade: return tr("بهتان الأسود", "Fade")
        case .temperature: return tr("الحرارة", "Temperature")
        case .tint: return tr("الصبغة", "Tint")
        case .saturation: return tr("التشبع", "Saturation")
        case .vibrance: return tr("الحيوية", "Vibrance")
        case .liftR: return tr("ظلال أحمر", "Lift red")
        case .liftG: return tr("ظلال أخضر", "Lift green")
        case .liftB: return tr("ظلال أزرق", "Lift blue")
        case .gamma: return tr("المنتصف", "Gamma")
        case .gainR: return tr("إضاءة أحمر", "Gain red")
        case .gainG: return tr("إضاءة أخضر", "Gain green")
        case .gainB: return tr("إضاءة أزرق", "Gain blue")
        case .clarity: return tr("الوضوح", "Clarity")
        case .sharpness: return tr("الحدة", "Sharpness")
        case .grain: return tr("حبيبات الفيلم", "Film grain")
        case .grainSize: return tr("حجم الحبيبات", "Grain size")
        case .halation: return tr("الهالة الحمراء", "Halation")
        case .bloom: return tr("التوهج", "Bloom")
        case .vignette: return tr("تعتيم الأطراف", "Vignette")
        case .lutMix: return tr("قوة الـ LUT", "LUT strength")
        case .aberration: return tr("الانحراف اللوني", "Chromatic aberration")
        case .distortion: return tr("تشويه العدسة", "Lens distortion")
        case .weave: return tr("اهتزاز الفيلم", "Gate weave")
        case .dust: return tr("غبار", "Dust")
        case .scratches: return tr("خدوش", "Scratches")
        case .leak: return tr("تسريب ضوء", "Light leak")
        case .paperMix: return tr("قوة الورق", "Paper strength")
        case .matchMix: return tr("قوة المطابقة", "Match strength")
        }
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

enum Engine {
    static func apply(_ source: CIImage, _ a: Adjustments, lut custom: CubeLUT?, time: Double) -> CIImage {
        let input = Geometry.apply(source, a.crop)
        let lut = a.lutName == "custom" ? custom : a.lutName.flatMap { LUTLibrary.cube(named: $0) }
        let extent = input.extent
        // Spatial effects scale with image size so preview matches export.
        let scale = Double(min(extent.width, extent.height)) / 1080
        var img = input

        img = ShotMatch.apply(img, a.match, mix: a[.matchMix])
        img = img.applyingFilter("CIExposureAdjust", parameters: ["inputEV": a[.exposure] * 2])
        img = img.applyingFilter("CITemperatureAndTint", parameters: [
            "inputNeutral": CIVector(x: CGFloat(6500 + a[.temperature] * 2500), y: CGFloat(a[.tint] * 80)),
            "inputTargetNeutral": CIVector(x: 6500, y: 0)
        ])
        img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputHighlightAmount": 1 + min(a[.highlights], 0),
            "inputShadowAmount": a[.shadows]
        ])
        img = img.applyingFilter("CIColorControls", parameters: [
            "inputContrast": 1 + a[.contrast] * 0.35,
            "inputSaturation": 1 + a[.saturation]
        ])
        img = img.applyingFilter("CIVibrance", parameters: ["inputAmount": a[.vibrance]])

        let lift = [a[.liftR], a[.liftG], a[.liftB]].map { CGFloat($0 * 0.15) }
        let boost = CGFloat(max(a[.highlights], 0) * 0.15)
        let gain = [a[.gainR], a[.gainG], a[.gainB]].map { CGFloat(1 + $0 * 0.3) + boost }
        let fade = CGFloat(a[.fade] * 0.15)
        img = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain[0] - lift[0] - fade, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gain[1] - lift[1] - fade, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gain[2] - lift[2] - fade, w: 0),
            "inputBiasVector": CIVector(x: lift[0] + fade, y: lift[1] + fade, z: lift[2] + fade, w: 0)
        ])
        img = img.applyingFilter("CIGammaAdjust", parameters: ["inputPower": pow(2, -a[.gamma])])

        if let tone = ColorCube.tone(a), let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            img = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": tone.size, "inputCubeData": tone.data, "inputColorSpace": srgb
            ])
        }

        if let lut = lut, a[.lutMix] > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            let graded = img.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": lut.size,
                "inputCubeData": lut.data,
                "inputColorSpace": srgb
            ])
            img = img.applyingFilter("CIDissolveTransition", parameters: [
                "inputTargetImage": graded,
                "inputTime": a[.lutMix]
            ])
        }

        for mask in a.masks { img = mask.apply(to: img) }

        if a[.distortion] != 0 {
            img = img.clampedToExtent().applyingFilter("CIBumpDistortion", parameters: [
                "inputCenter": CIVector(x: extent.midX, y: extent.midY),
                "inputRadius": Double(max(extent.width, extent.height)) * 0.75,
                "inputScale": a[.distortion] * 0.5
            ]).cropped(to: extent)
        }
        if a[.aberration] > 0 {
            let amount = CGFloat(a[.aberration] * 0.012)
            func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ zoom: CGFloat) -> CIImage {
                let t = CGAffineTransform(translationX: extent.midX, y: extent.midY)
                    .scaledBy(x: zoom, y: zoom)
                    .translatedBy(x: -extent.midX, y: -extent.midY)
                return img.clampedToExtent().transformed(by: t).applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)
                ]).cropped(to: extent)
            }
            img = channel(1, 0, 0, 1 + amount)
                .applyingFilter("CIMaximumCompositing", parameters: ["inputBackgroundImage": channel(0, 1, 0, 1)])
                .applyingFilter("CIMaximumCompositing", parameters: ["inputBackgroundImage": channel(0, 0, 1, 1 - amount)])
                .cropped(to: extent)
        }

        if a[.clarity] > 0 {
            img = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                "inputRadius": 25 * scale, "inputIntensity": a[.clarity] * 0.8
            ]).cropped(to: extent)
        }
        if a[.sharpness] > 0 {
            img = img.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": a[.sharpness]
            ]).cropped(to: extent)
        }
        if a[.bloom] > 0 {
            img = img.clampedToExtent().applyingFilter("CIBloom", parameters: [
                "inputRadius": 20 * scale, "inputIntensity": a[.bloom]
            ]).cropped(to: extent)
        }
        if a[.halation] > 0 {
            let k = CGFloat(a[.halation] * 3)
            // Keep only the brightest areas, blur them, tint red, screen back on top.
            let glow = img
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: k * 0.25, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: -0.7 * k, y: -0.175 * k, z: 0, w: 0)
                ])
                .applyingFilter("CIColorClamp")
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 10 * scale)
                .cropped(to: extent)
            img = glow.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": img])
        }
        if a[.vignette] > 0 {
            img = img.applyingFilter("CIVignette", parameters: [
                "inputIntensity": a[.vignette] * 2, "inputRadius": 2
            ])
        }
        if a[.grain] > 0, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let frame = Int(time * 24)
            let dx = CGFloat((frame * 137) % 997)
            let dy = CGFloat((frame * 271) % 991)
            let s = CGFloat(max(1, (1 + a[.grainSize] * 3) * scale))
            let k = CGFloat(a[.grain] * 0.5)
            // Grey noise centred on 0.5, so soft light leaves overall brightness alone.
            let grey = CIVector(x: k, y: 0, z: 0, w: 0)
            let grain = noise
                .transformed(by: CGAffineTransform(translationX: dx, y: dy))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": grey, "inputGVector": grey, "inputBVector": grey,
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 0.5 - k / 2, y: 0.5 - k / 2, z: 0.5 - k / 2, w: 1)
                ])
                .cropped(to: extent)
            img = grain.applyingFilter("CISoftLightBlendMode", parameters: ["inputBackgroundImage": img])
        }
        img = Paper.apply(img, type: a.paper, mix: a[.paperMix])
        img = Textures.apply(img, a, time: time, scale: scale)
        if a[.weave] > 0 && time > 0 {
            let d = a[.weave] * 6 * scale
            img = img.clampedToExtent().transformed(by: CGAffineTransform(
                translationX: CGFloat(sin(time * 11) * d), y: CGFloat(cos(time * 7) * d)))
        }
        return img.cropped(to: extent)
    }
}
