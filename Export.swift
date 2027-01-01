import AVFoundation
import CoreImage

// Reader/writer export, used when a specific bit rate is wanted.
enum BitrateExporter {
    static func export(asset: AVAsset, composition: AVVideoComposition, to url: URL,
                       options: ExportOptions) async throws {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: options.mp4 ? .mp4 : .mov)

        let videoOut = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        videoOut.videoComposition = composition
        reader.add(videoOut)
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: options.hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(composition.renderSize.width),
            AVVideoHeightKey: Int(composition.renderSize.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: options.mbps * 1_000_000]
        ])
        videoIn.expectsMediaDataInRealTime = false
        writer.add(videoIn)
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(videoOut, videoIn)]

        if !audioTracks.isEmpty {
            let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM
            ])
            reader.add(audioOut)
            let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44100, AVEncoderBitRateKey: 192_000
            ])
            audioIn.expectsMediaDataInRealTime = false
            writer.add(audioIn)
            pairs.append((audioOut, audioIn))
        }

        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        await withTaskGroup(of: Void.self) { group in
            for (index, pair) in pairs.enumerated() {
                group.addTask { await pump(pair.0, into: pair.1, label: "export\(index)") }
            }
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error ?? CocoaError(.fileReadUnknown)
        }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func pump(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, label: String) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: DispatchQueue(label: label)) {
                while !finished && input.isReadyForMoreMediaData {
                    if let buffer = output.copyNextSampleBuffer(), input.append(buffer) { continue }
                    finished = true
                    input.markAsFinished()
                    done.resume()
                }
            }
        }
    }
}

// Re-renders clips of a different size or orientation onto one canvas so they can be joined.
enum Normalizer {
    static func normalize(_ clips: [Clip]) async throws -> [Clip] {
        guard clips.count > 1 else { return clips }
        var infos: [(size: CGSize, transform: CGAffineTransform)] = []
        for clip in clips {
            guard let track = try await AVURLAsset(url: clip.url).loadTracks(withMediaType: .video).first
            else { return clips }
            let (natural, t) = try await track.load(.naturalSize, .preferredTransform)
            let r = natural.applying(t)
            infos.append((CGSize(width: abs(r.width), height: abs(r.height)), t))
        }
        let first = infos[0]
        if infos.allSatisfy({ $0.size == first.size && $0.transform.a == first.transform.a
            && $0.transform.b == first.transform.b }) { return clips }

        var result = clips
        for i in clips.indices {
            let canvas = first.size
            if infos[i].size == canvas && infos[i].transform.isIdentity { continue }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "fit-\(clips[i].url.lastPathComponent)-\(Int(canvas.width))x\(Int(canvas.height)).mov")
            if !FileManager.default.fileExists(atPath: url.path) {
                try await render(clips[i].url, canvas: canvas, to: url)
            }
            var fitted = Clip(url: url, duration: clips[i].duration, start: clips[i].start, end: clips[i].end)
            fitted.id = clips[i].id
            result[i] = fitted
        }
        return result
    }

    private static func render(_ source: URL, canvas: CGSize, to url: URL) async throws {
        let asset = AVURLAsset(url: source)
        let comp = AVMutableVideoComposition(asset: asset) { request in
            let image = request.sourceImage
            let e = image.extent
            let k = min(canvas.width / e.width, canvas.height / e.height)
            let fitted = image
                .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: k, y: k))
                .transformed(by: CGAffineTransform(translationX: (canvas.width - e.width * k) / 2,
                                                   y: (canvas.height - e.height * k) / 2))
            let black = CIImage(color: CIColor.black).cropped(to: CGRect(origin: .zero, size: canvas))
            request.finish(with: fitted.composited(over: black), context: nil)
        }
        comp.renderSize = canvas
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality)
        else { throw CocoaError(.fileWriteUnknown) }
        session.outputURL = url
        session.outputFileType = .mov
        session.videoComposition = comp
        await session.export()
        if session.status != .completed {
            try? FileManager.default.removeItem(at: url)
            throw session.error ?? CocoaError(.fileWriteUnknown)
        }
    }
}
