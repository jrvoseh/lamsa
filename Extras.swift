import SwiftUI
import CoreImage
import PhotosUI

private func bitmap(_ image: CIImage, side: Int, context: CIContext) -> [UInt8] {
    let e = image.extent
    let small = image
        .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        .transformed(by: CGAffineTransform(scaleX: CGFloat(side) / e.width, y: CGFloat(side) / e.height))
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    context.render(small, toBitmap: &pixels, rowBytes: side * 4,
                   bounds: CGRect(x: 0, y: 0, width: side, height: side),
                   format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    return pixels
}

enum Histogram {
    static func compute(_ image: CIImage, context: CIContext) -> [[Double]] {
        let pixels = bitmap(image, side: 96, context: context)
        var bins = Array(repeating: Array(repeating: 0.0, count: 64), count: 3)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for c in 0..<3 { bins[c][Int(pixels[i + c]) / 4] += 1 }
        }
        let top = max(bins.flatMap { $0 }.max() ?? 1, 1)
        return bins.map { channel in channel.map { sqrt($0 / top) } }
    }
}

struct HistogramView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Canvas { context, size in
            for (index, bins) in model.histogram.enumerated() {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins.enumerated() {
                    path.addLine(to: CGPoint(x: size.width * CGFloat(i) / 63,
                                             y: size.height * CGFloat(1 - v)))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                context.fill(path, with: .color([Color.red, .green, .blue][index].opacity(0.45)))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .task {
            while !Task.isCancelled {
                await model.updateHistogram()
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }
}

enum ShotMatch {
    private static func stats(_ image: CIImage, context: CIContext) -> (mean: [Double], dev: [Double]) {
        let pixels = bitmap(image, side: 64, context: context)
        let count = Double(pixels.count / 4)
        var mean = [0.0, 0.0, 0.0], square = [0.0, 0.0, 0.0]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for c in 0..<3 {
                let v = Double(pixels[i + c]) / 255
                mean[c] += v
                square[c] += v * v
            }
        }
        mean = mean.map { $0 / count }
        let dev = (0..<3).map { sqrt(max(square[$0] / count - mean[$0] * mean[$0], 0)) }
        return (mean, dev)
    }

    static func compute(source: CIImage, reference: CIImage, context: CIContext) -> [Double]? {
        guard !source.extent.isEmpty, !reference.extent.isEmpty else { return nil }
        let s = stats(source, context: context), r = stats(reference, context: context)
        let gain = (0..<3).map { min(max(r.dev[$0] / max(s.dev[$0], 0.01), 0.5), 2) }
        let bias = (0..<3).map { r.mean[$0] - s.mean[$0] * gain[$0] }
        return gain + bias
    }

    static func apply(_ img: CIImage, _ m: [Double], mix: Double) -> CIImage {
        if m == [1, 1, 1, 0, 0, 0] || mix <= 0 { return img }
        let g = (0..<3).map { CGFloat(1 + (m[$0] - 1) * mix) }
        let b = (0..<3).map { CGFloat(m[$0 + 3] * mix) }
        return img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: g[0], y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g[1], z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: g[2], w: 0),
            "inputBiasVector": CIVector(x: b[0], y: b[1], z: b[2], w: 0)
        ])
    }
}

enum Paper {
    static func apply(_ img: CIImage, type: Int, mix: Double) -> CIImage {
        guard type > 0, mix > 0 else { return img }
        // black lift, white point, warmth
        let table: [(Double, Double, Double)] = [(0.02, 0.97, 0.01), (0.09, 0.93, 0.02), (0.0, 1.0, 0.0)]
        let (black, white, warm) = table[min(type, 3) - 1]
        let lift = black * mix
        let scale = 1 + (white - 1) * mix - lift
        var out = img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(scale), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: CGFloat(scale), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(scale), w: 0),
            "inputBiasVector": CIVector(x: CGFloat(lift + warm * mix), y: CGFloat(lift), z: CGFloat(lift - warm * mix), w: 0)
        ])
        if type == 3 {
            out = out.applyingFilter("CIColorControls", parameters: [
                "inputContrast": 1 + 0.25 * mix, "inputSaturation": 1 + 0.15 * mix
            ])
        }
        return out
    }
}

enum Textures {
    private static func screen(_ top: CIImage, over base: CIImage) -> CIImage {
        top.applyingFilter("CIScreenBlendMode", parameters: ["inputBackgroundImage": base])
    }

    // White specks cut out of random noise; stretched vertically they become scratches.
    private static func specks(_ extent: CGRect, threshold: CGFloat, sx: CGFloat, sy: CGFloat,
                               shift: CGPoint, amount: CGFloat) -> CIImage? {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return nil }
        let k: CGFloat = 40
        let row = CIVector(x: k, y: 0, z: 0, w: 0)
        let bias = -k * threshold
        return noise
            .transformed(by: CGAffineTransform(translationX: shift.x, y: shift.y))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": row, "inputGVector": row, "inputBVector": row,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1)
            ])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: amount, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: amount, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: amount, w: 0)
            ])
            .cropped(to: extent)
    }

    static func apply(_ input: CIImage, _ a: Adjustments, time: Double, scale: Double) -> CIImage {
        var img = input
        let extent = input.extent
        let frame = Int(time * 24)
        let s = CGFloat(max(scale, 0.3))
        if a[.dust] > 0, let d = specks(extent, threshold: 0.9985, sx: 4 * s, sy: 4 * s,
                                        shift: CGPoint(x: (frame * 53) % 887, y: (frame * 97) % 883),
                                        amount: CGFloat(a[.dust])) {
            img = screen(d, over: img)
        }
        if a[.scratches] > 0, let d = specks(extent, threshold: 0.998, sx: 1.5 * s, sy: extent.height,
                                             shift: CGPoint(x: (frame * 211) % 877, y: 2),
                                             amount: CGFloat(a[.scratches] * 0.7)) {
            img = screen(d, over: img)
        }
        if a[.leak] > 0 {
            let k = CGFloat(a[.leak])
            let drift = CGFloat(sin(time * 0.8)) * extent.height * 0.1
            let leak = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: extent.minX, y: extent.midY + drift),
                "inputRadius0": 0,
                "inputRadius1": extent.width * 0.9,
                "inputColor0": CIColor(red: k, green: k * 0.4, blue: k * 0.1),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0)
            ])?.outputImage?.cropped(to: extent)
            if let leak = leak { img = screen(leak, over: img) }
        }
        return img
    }
}

// Colour-based estimate: blue or bright cloudy pixels in the upper part of the frame.
enum SkyMask {
    private static let cube = ColorCube.build { c in
        let y = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        let blue = min(max((c.b - c.r) * 4, 0), 1) * (c.b >= c.g * 0.95 ? 1 : 0)
        let cloud = min(max((y - 0.65) * 5, 0), 1) * (c.b >= c.r * 0.95 ? 1 : 0)
        let m = max(blue, cloud)
        return (m, m, m)
    }

    static func make(_ img: CIImage, invert: Bool) -> CIImage? {
        let e = img.extent
        let colors = img.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": cube.size, "inputCubeData": cube.data
        ])
        guard let top = CIFilter(name: "CISmoothLinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: e.height * 0.3),
            "inputPoint1": CIVector(x: 0, y: e.height * 0.6),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0),
            "inputColor1": CIColor(red: 1, green: 1, blue: 1)
        ])?.outputImage?.cropped(to: e) else { return nil }
        var mask = colors.applyingFilter("CIMultiplyCompositing", parameters: ["inputBackgroundImage": top])
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(min(e.width, e.height)) / 300)
            .cropped(to: e)
        if invert { mask = mask.applyingFilter("CIColorInvert") }
        return mask
    }
}

struct MatchPanel: View {
    @ObservedObject var model: EditorModel
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(tr("اختار صورة مرجعية", "Choose reference photo"), selection: $item, matching: .images)
            .buttonStyle(.bordered)
            .onChange(of: item) { new in
                if let new = new { Task { await model.matchShot(new) } }
            }
        if model.adjustments.match != Adjustments().match {
            Row(title: tr("قوة المطابقة", "Match strength"), value: Binding(
                get: { model.adjustments[.matchMix] },
                set: { model.adjustments[.matchMix] = $0 }), range: 0...1)
            Button(tr("إلغاء المطابقة", "Clear match"), role: .destructive) { model.adjustments.match = Adjustments().match }
        }
    }
}

struct PaperPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Text(tr("ورق الطباعة", "Print paper")).font(.headline)
        Picker("", selection: $model.adjustments.paper) {
            Text(tr("بدون", "None")).tag(0)
            Text(tr("محايد", "Neutral")).tag(1)
            Text(tr("مطفي", "Matte")).tag(2)
            Text(tr("لامع", "Glossy")).tag(3)
        }
        .pickerStyle(.segmented)
        if model.adjustments.paper > 0 {
            Row(title: tr("قوة الورق", "Paper strength"), value: Binding(
                get: { model.adjustments[.paperMix] },
                set: { model.adjustments[.paperMix] = $0 }), range: 0...1)
        }
    }
}
