import SwiftUI
import AVFoundation
import CoreImage
import Photos
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers

struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Movie(url: copy)
        }
    }
}

struct ExportOptions: Codable {
    var shortSide = 0       // 0 keeps the source size
    var hevc = true
    var mp4 = true
    var mbps = 0            // 0 lets the system choose
}

@MainActor
final class EditorModel: ObservableObject {
    @Published var adjustments = Adjustments() { didSet { refresh() } }
    @Published var lut: CubeLUT? { didSet { refresh() } }
    @Published var comparing = false { didSet { refresh() } }
    @Published var preview: UIImage?
    @Published var player: AVPlayer?
    @Published var message: String?
    @Published var busy = false
    @Published var presets: [String: Adjustments] = [:]

    @Published var histogram: [[Double]] = []
    @Published var time = 0.0
    @Published var duration = 0.0
    @Published var playing = false
    @Published var muted = false { didSet { player?.isMuted = muted } }
    @Published var thumbnail: UIImage?
    var thumbnailSource: CIImage?
    private var timeObserver: Any?
    var photoData: Data?
    var lutText: String?
    var projectID = UUID()
    private var photo: CIImage?
    private var smallPhoto: CIImage?
    private var asset: AVAsset?
    private var videoSize = CGSize.zero
    @Published var clips: [Clip] = []
    @Published var options = ExportOptions() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: "export") }
    }
    private let context = CIContext()

    var hasMedia: Bool { photo != nil || asset != nil }

    init() {
        if let data = UserDefaults.standard.data(forKey: "export"),
           let saved = try? JSONDecoder().decode(ExportOptions.self, from: data) {
            options = saved
        }
        if let data = UserDefaults.standard.data(forKey: "presets"),
           let saved = try? JSONDecoder().decode([String: Adjustments].self, from: data) {
            presets = saved
        }
    }

    func load(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        if isVideo, let movie = try? await item.loadTransferable(type: Movie.self) {
            photo = nil; smallPhoto = nil; preview = nil; photoData = nil
            clips = []
            projectID = UUID()
            adjustments = Adjustments()
            await addClip(movie.url)
        } else if let data = try? await item.loadTransferable(type: Data.self),
                  let image = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            projectID = UUID()
            adjustments = Adjustments()
            setPhoto(image, data: data)
        } else {
            message = tr("ما قدرت أفتح الملف", "Couldn't open the file")
        }
    }

    private func setPhoto(_ image: CIImage, data: Data) {
        asset = nil; clips = []; detach(); player = nil
        photoData = data
        photo = image
        let s = min(1, 1400 / max(image.extent.width, image.extent.height))
        smallPhoto = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        refresh()
        Task { await makeThumbnail() }
    }

    func open(_ project: Project) async {
        busy = true
        defer { busy = false }
        projectID = project.id
        lut = nil; lutText = nil
        if let file = project.lutFile {
            let url = ProjectStore.url(project.id, file)
            lut = CubeLUT(url: url)
            lutText = try? String(contentsOf: url, encoding: .utf8)
        }
        adjustments = project.adjustments
        if let file = project.photoFile,
           let data = try? Data(contentsOf: ProjectStore.url(project.id, file)),
           let image = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            setPhoto(image, data: data)
        } else {
            photo = nil; smallPhoto = nil; preview = nil; photoData = nil
            clips = project.clips.map {
                Clip(url: ProjectStore.url(project.id, $0.file), duration: $0.duration,
                     start: $0.start, end: $0.end)
            }
            await rebuild()
        }
    }

    private func attach(_ next: AVPlayer) {
        detach()
        next.isMuted = muted
        timeObserver = next.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] now in
            Task { @MainActor in
                guard let self = self else { return }
                self.time = now.seconds
                self.playing = (self.player?.rate ?? 0) > 0
            }
        }
        player = next
        time = 0
        playing = false
    }

    private func detach() {
        if let observer = timeObserver { player?.removeTimeObserver(observer) }
        timeObserver = nil
        player?.pause()
    }

    func togglePlay() {
        guard let player = player else { return }
        if player.rate > 0 {
            player.pause()
            playing = false
        } else {
            if time >= duration - 0.05 { player.seek(to: .zero) }
            player.play()
            playing = true
        }
    }

    func seek(_ seconds: Double) {
        time = seconds
        player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func close() {
        detach()
        player = nil
        photo = nil; smallPhoto = nil; preview = nil; photoData = nil
        asset = nil
        clips = []
        histogram = []
        thumbnail = nil
        thumbnailSource = nil
        comparing = false
    }

    func rotate() { adjustments.crop.turns = (adjustments.crop.turns + 1) % 4 }

    private func makeThumbnail() async {
        guard let frame = await currentFrame(graded: false), !frame.extent.isEmpty else { return }
        let k = 160 / max(frame.extent.width, frame.extent.height)
        let small = frame.transformed(by: CGAffineTransform(scaleX: k, y: k))
        thumbnailSource = small
        if let cg = context.createCGImage(small, from: small.extent) { thumbnail = UIImage(cgImage: cg) }
    }

    func render(_ look: Adjustments) -> UIImage? {
        guard let source = thumbnailSource else { return nil }
        let out = Engine.apply(source, look, lut: lut, time: 0)
        guard let cg = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    func saveProject() {
        do {
            try ProjectStore.save(id: projectID, adjustments: adjustments,
                                  photo: photoData, clips: clips, lutText: lutText)
            message = tr("انحفظ المشروع", "Project saved")
        } catch {
            message = error.localizedDescription
        }
    }

    // The frame on screen, before or after grading.
    private func currentFrame(graded: Bool) async -> CIImage? {
        if let image = smallPhoto {
            return graded ? Engine.apply(image, adjustments, lut: lut, time: 0) : image
        }
        guard let asset = asset, let player = player else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        if graded { generator.videoComposition = composition(for: asset, adjustments, lut, shortSide: 270) }
        guard let cg = try? await generator.image(at: player.currentTime()).image else { return nil }
        return CIImage(cgImage: cg)
    }

    func updateHistogram() async {
        guard let frame = await currentFrame(graded: true) else { histogram = []; return }
        histogram = Histogram.compute(frame, context: context)
    }

    func matchShot(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let reference = CIImage(data: data, options: [.applyOrientationProperty: true]),
              let source = await currentFrame(graded: false),
              let values = ShotMatch.compute(source: source, reference: reference, context: context)
        else { message = tr("ما قدرت أطابق الألوان", "Couldn't match colors"); return }
        adjustments.match = values
    }

    func addClip(_ url: URL) async {
        guard let d = try? await AVURLAsset(url: url).load(.duration).seconds, d > 0 else {
            message = tr("ما قدرت أفتح الفيديو", "Couldn't open the video")
            return
        }
        clips.append(Clip(url: url, duration: d, start: 0, end: d))
        await rebuild()
    }

    func append(_ item: PhotosPickerItem) async {
        busy = true
        defer { busy = false }
        if let movie = try? await item.loadTransferable(type: Movie.self) { await addClip(movie.url) }
    }

    func rebuild() async {
        guard !clips.isEmpty else { asset = nil; detach(); player = nil; return }
        do {
            let built = try await Timeline.build(clips)
            guard let track = try await built.loadTracks(withMediaType: .video).first else { return }
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            let rotated = natural.applying(transform)
            videoSize = CGSize(width: abs(rotated.width), height: abs(rotated.height))
            asset = built
            player?.pause()
            attach(AVPlayer(playerItem: AVPlayerItem(asset: built)))
            duration = built.duration.seconds
            refresh()
            await makeThumbnail()
        } catch {
            message = error.localizedDescription
        }
    }

    func splitAtPlayhead() async {
        guard let t = player?.currentTime().seconds else { return }
        var start = 0.0
        for i in clips.indices {
            let length = clips[i].end - clips[i].start
            if t > start + 0.1 && t < start + length - 0.1 {
                let cut = clips[i].start + (t - start)
                var second = clips[i]
                second.id = UUID()
                second.start = cut
                clips[i].end = cut
                clips.insert(second, at: i + 1)
                break
            }
            start += length
        }
        await rebuild()
    }

    func loadLUT(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let cube = CubeLUT(url: url) {
            lut = cube
            lutText = try? String(contentsOf: url, encoding: .utf8)
            adjustments.lutName = "custom"
        }
        else { message = tr("ملف cube غير مدعوم", "Unsupported cube file") }
    }

    func savePreset() {
        var n = presets.count + 1
        while presets[tr("ستايلي \(n)", "My style \(n)")] != nil { n += 1 }
        presets[tr("ستايلي \(n)", "My style \(n)")] = adjustments
        UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "presets")
    }

    // Keeps crop and masks, which belong to this shot and not to the look.
    func applyLook(_ look: Adjustments) {
        var next = look
        next.crop = adjustments.crop
        next.masks = adjustments.masks
        adjustments = next
    }

    private func composition(for asset: AVAsset, _ a: Adjustments, _ lut: CubeLUT?,
                             shortSide: Int = 0) -> AVMutableVideoComposition {
        let cropped = Geometry.apply(
            CIImage(color: CIColor.black).cropped(to: CGRect(origin: .zero, size: videoSize)), a.crop).extent.size
        let k = shortSide > 0 ? CGFloat(shortSide) / min(cropped.width, cropped.height) : 1
        let size = CGSize(width: (cropped.width * k / 2).rounded(.down) * 2,
                          height: (cropped.height * k / 2).rounded(.down) * 2)
        let comp = AVMutableVideoComposition(asset: asset) { request in
            var out = Engine.apply(request.sourceImage, a, lut: lut,
                                   time: request.compositionTime.seconds)
            out = out.clampedToExtent()
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
                .cropped(to: CGRect(origin: .zero, size: size))
            request.finish(with: out, context: nil)
        }
        comp.renderSize = size
        // Render in Rec.709 so HDR clips are not washed out.
        comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return comp
    }

    private func refresh() {
        let a = comparing ? Adjustments() : adjustments
        let cube = comparing ? nil : lut
        if let image = smallPhoto {
            var shown = a
            if comparing { shown.crop = adjustments.crop }
            let out = Engine.apply(image, shown, lut: cube, time: 0)
            if let cg = context.createCGImage(out, from: out.extent) {
                preview = UIImage(cgImage: cg)
            }
        } else if let asset = asset {
            var shown = a
            if comparing { shown.crop = adjustments.crop }
            player?.currentItem?.videoComposition = composition(for: asset, shown, cube)
        }
    }

    func export() async {
        busy = true
        defer { busy = false }
        player?.pause()
        let destination = SaveDestination.current
        if destination == .photos, await PHPhotoLibrary.requestAuthorization(for: .addOnly) != .authorized {
            message = tr("اسمح للتطبيق يحفظ بالصور من الإعدادات", "Allow saving to Photos in Settings")
            return
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            let output: URL
            var isVideo = false
            if let image = photo {
                let out = Engine.apply(image, adjustments, lut: lut, time: 0)
                output = temp.appendingPathExtension("jpg")
                guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
                      let data = context.jpegRepresentation(of: out, colorSpace: srgb, options: [:])
                else { message = tr("فشل التصدير", "Export failed"); return }
                try data.write(to: output)
            } else if let asset = asset {
                isVideo = true
                output = temp.appendingPathExtension(options.mp4 ? "mp4" : "mov")
                let video = composition(for: asset, adjustments, lut, shortSide: options.shortSide)
                if options.mbps > 0 {
                    try await BitrateExporter.export(asset: asset, composition: video, to: output, options: options)
                } else {
                    let preset = options.hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
                    guard let session = AVAssetExportSession(asset: asset, presetName: preset)
                    else { message = tr("فشل التصدير", "Export failed"); return }
                    session.outputURL = output
                    session.outputFileType = options.mp4 ? .mp4 : .mov
                    session.videoComposition = video
                    await session.export()
                    guard session.status == .completed else {
                        message = session.error?.localizedDescription ?? tr("فشل التصدير", "Export failed")
                        return
                    }
                }
            } else {
                return
            }
            defer { try? FileManager.default.removeItem(at: output) }
            try await destination.save(output, isVideo: isVideo)
            message = destination == .photos ? tr("انحفظ بالصور", "Saved to Photos")
                                             : tr("انحفظ بالمجلد", "Saved to folder")
        } catch {
            message = error.localizedDescription
        }
    }
}
