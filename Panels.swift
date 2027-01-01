import SwiftUI
import PhotosUI

struct Row: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -1...1

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value * 100).rounded()))").monospacedDigit().foregroundColor(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .font(.subheadline)
            Slider(value: $value, in: range)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

struct CurvesPanel: View {
    @ObservedObject var model: EditorModel
    @State private var channel = 0
    private let points = [tr("أسود", "Blacks"), tr("ظلال", "Shadows"), tr("منتصف", "Mids"), tr("إضاءات", "Highlights"), tr("أبيض", "Whites")]

    var body: some View {
        Picker("", selection: $channel) {
            Text(tr("الكل", "All")).tag(0)
            Text(tr("أحمر", "Red")).tag(1)
            Text(tr("أخضر", "Green")).tag(2)
            Text(tr("أزرق", "Blue")).tag(3)
        }
        .pickerStyle(.segmented)
        ForEach(0..<5, id: \.self) { i in
            Row(title: points[i], value: $model.adjustments.curves[channel][i])
        }
    }
}

struct HSLPanel: View {
    @ObservedObject var model: EditorModel
    @State private var hue = 0

    var body: some View {
        HStack {
            ForEach(0..<8, id: \.self) { i in
                Circle()
                    .fill(Color(hue: ColorCube.hueCenters[i] / 360, saturation: 0.9, brightness: 0.9))
                    .frame(width: 28, height: 28)
                    .overlay(Circle().stroke(Color.white, lineWidth: hue == i ? 3 : 0))
                    .onTapGesture { hue = i }
            }
        }
        Row(title: tr("تدرج اللون", "Hue"), value: $model.adjustments.hsl[hue * 3])
        Row(title: tr("التشبع", "Saturation"), value: $model.adjustments.hsl[hue * 3 + 1])
        Row(title: tr("السطوع", "Luminance"), value: $model.adjustments.hsl[hue * 3 + 2])
    }
}

struct MixerPanel: View {
    @ObservedObject var model: EditorModel
    private let names = [tr("أحمر", "Red"), tr("أخضر", "Green"), tr("أزرق", "Blue")]

    var body: some View {
        ForEach(0..<3, id: \.self) { out in
            Text(tr("مخرج \(names[out])", "\(names[out]) output")).font(.headline)
            ForEach(0..<3, id: \.self) { source in
                Row(title: tr("من \(names[source])", "From \(names[source])"), value: $model.adjustments.mixer[out * 3 + source], range: -2...2)
            }
        }
        Button(tr("إرجاع", "Reset")) { model.adjustments.mixer = Adjustments().mixer }
    }
}

struct MasksPanel: View {
    @ObservedObject var model: EditorModel
    @State private var selected: UUID?

    var body: some View {
        HStack {
            Button(tr("+ دائري", "+ Radial")) { add(radial: true) }
            Button(tr("+ خطي", "+ Linear")) { add(radial: false) }
            Button(tr("+ سما", "+ Sky")) { add(radial: false, sky: true) }
        }
        .buttonStyle(.bordered)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(model.adjustments.masks.enumerated()), id: \.element.id) { i, mask in
                    Button(tr("ماسك \(i + 1)", "Mask \(i + 1)")) { selected = mask.id }
                        .tint(selected == mask.id ? .orange : .gray)
                }
            }
            .buttonStyle(.bordered)
        }
        if let id = selected, let mask = model.adjustments.masks.first(where: { $0.id == id }) {
            if !mask.sky {
            if mask.radial {
                Row(title: tr("أفقي", "Horizontal"), value: bind(id, \.x), range: 0...1)
            }
            Row(title: tr("عمودي", "Vertical"), value: bind(id, \.y), range: 0...1)
            if mask.radial {
                Row(title: tr("الحجم", "Size"), value: bind(id, \.size), range: 0.05...1)
            }
            Row(title: tr("النعومة", "Feather"), value: bind(id, \.feather), range: 0...1)
            }
            Toggle(tr("عكس", "Invert"), isOn: Binding(
                get: { mask.invert },
                set: { v in update(id) { $0.invert = v } }))
            Row(title: tr("التعريض", "Exposure"), value: bind(id, \.exposure))
            Row(title: tr("الحرارة", "Temperature"), value: bind(id, \.temperature))
            Row(title: tr("التشبع", "Saturation"), value: bind(id, \.saturation))
            Button(tr("حذف الماسك", "Delete mask"), role: .destructive) {
                model.adjustments.masks.removeAll { $0.id == id }
            }
        }
    }

    private func add(radial: Bool, sky: Bool = false) {
        var mask = Mask()
        mask.sky = sky
        mask.radial = radial
        mask.exposure = 0.3
        model.adjustments.masks.append(mask)
        selected = mask.id
    }

    private func update(_ id: UUID, _ change: (inout Mask) -> Void) {
        if let i = model.adjustments.masks.firstIndex(where: { $0.id == id }) {
            change(&model.adjustments.masks[i])
        }
    }

    private func bind(_ id: UUID, _ key: WritableKeyPath<Mask, Double>) -> Binding<Double> {
        Binding(
            get: { model.adjustments.masks.first(where: { $0.id == id })?[keyPath: key] ?? 0 },
            set: { v in update(id) { $0[keyPath: key] = v } })
    }
}

struct CropPanel: View {
    @ObservedObject var model: EditorModel
    private let ratios: [(String, Double)] = [
        (tr("أصلي", "Original"), 0), ("1:1", 1), ("4:5", 0.8), ("9:16", 9.0 / 16), ("16:9", 16.0 / 9), ("2.39:1", 2.39)
    ]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(ratios, id: \.0) { r in
                    Button(r.0) { model.adjustments.crop.aspect = r.1 }
                        .tint(model.adjustments.crop.aspect == r.1 ? .orange : .gray)
                }
            }
            .buttonStyle(.bordered)
        }
        Row(title: tr("تعديل الميلان", "Straighten"), value: Binding(
            get: { model.adjustments.crop.angle / 100 },
            set: { model.adjustments.crop.angle = $0 * 100 }), range: -0.45...0.45)
        HStack {
            Button(tr("تدوير", "Rotate")) { model.adjustments.crop.turns = (model.adjustments.crop.turns + 1) % 4 }
            Button(tr("قلب", "Flip")) { model.adjustments.crop.flip.toggle() }
            Button(tr("إرجاع", "Reset")) { model.adjustments.crop = Crop() }
        }
        .buttonStyle(.bordered)
    }
}

struct TimelinePanel: View {
    @ObservedObject var model: EditorModel
    @State private var item: PhotosPickerItem?

    var body: some View {
        if model.clips.isEmpty {
            Text(tr("التايملاين للفيديو بس", "Timeline is for video only")).foregroundColor(.secondary)
        } else {
            HStack {
                PhotosPicker(tr("+ مقطع", "+ Clip"), selection: $item, matching: .videos)
                Button(tr("قص عند المؤشر", "Split at playhead")) { Task { await model.splitAtPlayhead() } }
            }
            .buttonStyle(.bordered)
            .onChange(of: item) { new in
                if let new = new { Task { await model.append(new) } }
            }
            ForEach(Array(model.clips.enumerated()), id: \.element.id) { i, clip in
                VStack {
                    HStack {
                        Text(tr("مقطع \(i + 1)", "Clip \(i + 1)")).font(.headline)
                        Spacer()
                        Button(tr("قدّم", "Move up")) { move(clip.id) }.disabled(i == 0)
                        Button(tr("حذف", "Delete"), role: .destructive) {
                            model.clips.removeAll { $0.id == clip.id }
                            Task { await model.rebuild() }
                        }
                        .disabled(model.clips.count == 1)
                    }
                    trim(tr("البداية", "Start"), clip.id, \.start)
                    trim(tr("النهاية", "End"), clip.id, \.end)
                }
            }
        }
    }

    private func move(_ id: UUID) {
        guard let i = model.clips.firstIndex(where: { $0.id == id }), i > 0 else { return }
        model.clips.swapAt(i, i - 1)
        Task { await model.rebuild() }
    }

    private func trim(_ title: String, _ id: UUID, _ key: WritableKeyPath<Clip, Double>) -> some View {
        let clip = model.clips.first { $0.id == id }
        return HStack {
            Text(title).font(.caption)
            Slider(value: Binding(
                get: { clip?[keyPath: key] ?? 0 },
                set: { v in
                    guard let i = model.clips.firstIndex(where: { $0.id == id }) else { return }
                    var c = model.clips[i]
                    c[keyPath: key] = v
                    if c.end - c.start >= 0.2 { model.clips[i] = c }
                }), in: 0...max(clip?.duration ?? 1, 0.2),
                onEditingChanged: { editing in
                    if !editing { Task { await model.rebuild() } }
                })
                .environment(\.layoutDirection, .leftToRight)
            Text(String(format: "%.1f", clip?[keyPath: key] ?? 0)).font(.caption).monospacedDigit()
        }
    }
}

struct ExportSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if model.clips.isEmpty {
                Text(tr("الصورة بتنحفظ JPEG بحجمها الكامل", "Photos are saved as full-size JPEG"))
            } else {
                Picker(tr("الدقة", "Resolution"), selection: $model.options.shortSide) {
                    Text(tr("الأصلية", "Source")).tag(0)
                    Text("4K").tag(2160)
                    Text("1080p").tag(1080)
                    Text("720p").tag(720)
                }
                Picker(tr("الترميز", "Codec"), selection: $model.options.hevc) {
                    Text("HEVC").tag(true)
                    Text("H.264").tag(false)
                }
                Picker(tr("الصيغة", "Format"), selection: $model.options.mp4) {
                    Text("MP4").tag(true)
                    Text("MOV").tag(false)
                }
                Picker("Bit Rate", selection: $model.options.mbps) {
                    Text(tr("تلقائي", "Auto")).tag(0)
                    ForEach([10, 20, 50, 100], id: \.self) { Text("\($0) Mbps").tag($0) }
                }
                Stepper(tr("مخصص: \(model.options.mbps) Mbps", "Custom: \(model.options.mbps) Mbps"), value: $model.options.mbps, in: 0...200, step: 5)
            }
            Button(tr("تصدير", "Export")) {
                dismiss()
                Task { await model.export() }
            }
        }
    }
}
