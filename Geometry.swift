import CoreImage
import AVFoundation

struct Crop: Codable, Equatable {
    var aspect = 0.0      // width / height, 0 keeps the original
    var turns = 0
    var flip = false
    var angle = 0.0       // degrees
    var squeeze = 1.0     // anamorphic desqueeze factor
}

enum Geometry {
    static func apply(_ input: CIImage, _ crop: Crop) -> CIImage {
        func atOrigin(_ i: CIImage) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
        }
        var img = atOrigin(input)
        if crop.turns % 4 != 0 {
            img = atOrigin(img.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(crop.turns % 4) * .pi / 2)))
        }
        if crop.flip {
            img = atOrigin(img.transformed(by: CGAffineTransform(scaleX: -1, y: 1)))
        }
        if crop.squeeze != 1 {
            img = img.transformed(by: CGAffineTransform(scaleX: CGFloat(crop.squeeze), y: 1))
        }
        let base = img.extent.integral
        var width = base.width, height = base.height
        if crop.angle != 0 {
            let rad = CGFloat(crop.angle) * .pi / 180
            let t = CGAffineTransform(translationX: base.midX, y: base.midY)
                .rotated(by: -rad)
                .translatedBy(x: -base.midX, y: -base.midY)
            img = img.transformed(by: t)
            // Shrink so no empty corners show.
            let c = abs(cos(rad)), s = abs(sin(rad))
            let k = min(width / (width * c + height * s), height / (width * s + height * c))
            width *= k
            height *= k
        }
        if crop.aspect > 0 {
            let target = CGFloat(crop.aspect)
            if width / height > target { width = height * target } else { height = width / target }
        }
        let rect = CGRect(x: base.midX - width / 2, y: base.midY - height / 2,
                          width: width, height: height).integral
        return atOrigin(img.cropped(to: rect))
    }
}

struct Mask: Codable, Equatable, Identifiable {
    var id = UUID()
    var radial = true
    var sky = false
    var x = 0.5, y = 0.5, size = 0.35, feather = 0.3
    var invert = false
    var exposure = 0.0, temperature = 0.0, saturation = 0.0

    func apply(to img: CIImage) -> CIImage {
        let e = img.extent
        let inside = CIColor(red: 1, green: 1, blue: 1)
        let outside = CIColor(red: 0, green: 0, blue: 0)
        let c0 = invert ? outside : inside
        let c1 = invert ? inside : outside
        let gradient: CIImage?
        if sky {
            gradient = SkyMask.make(img, invert: invert)
        } else if radial {
            let r = max(e.width, e.height) * CGFloat(size)
            gradient = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: e.width * CGFloat(x), y: e.height * CGFloat(1 - y)),
                "inputRadius0": r * CGFloat(1 - feather),
                "inputRadius1": r * CGFloat(1 + feather),
                "inputColor0": c0, "inputColor1": c1
            ])?.outputImage
        } else {
            let mid = e.height * CGFloat(1 - y)
            let half = e.height * CGFloat(feather) / 2 + 1
            gradient = CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: mid + half),
                "inputPoint1": CIVector(x: 0, y: mid - half),
                "inputColor0": c0, "inputColor1": c1
            ])?.outputImage
        }
        guard let mask = gradient?.cropped(to: e) else { return img }
        let adjusted = img
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": exposure * 2])
            .applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: CGFloat(6500 + temperature * 2500), y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1 + saturation])
        return adjusted.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": img, "inputMaskImage": mask
        ])
    }
}

struct Clip: Identifiable, Equatable {
    var id = UUID()
    let url: URL
    let duration: Double
    var start: Double
    var end: Double
}

enum Timeline {
    static func build(_ input: [Clip]) async throws -> AVMutableComposition {
        let clips = try await Normalizer.normalize(input)
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return composition }
        let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        for (index, clip) in clips.enumerated() {
            let asset = AVURLAsset(url: clip.url)
            let range = CMTimeRange(start: CMTime(seconds: clip.start, preferredTimescale: 600),
                                    end: CMTime(seconds: clip.end, preferredTimescale: 600))
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { continue }
            try video.insertTimeRange(range, of: source, at: cursor)
            if index == 0 {
                video.preferredTransform = try await source.load(.preferredTransform)
            }
            if let sound = try await asset.loadTracks(withMediaType: .audio).first {
                try? audio?.insertTimeRange(range, of: sound, at: cursor)
            }
            cursor = cursor + range.duration
        }
        return composition
    }
}
