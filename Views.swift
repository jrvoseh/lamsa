import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers

enum Tool: String, CaseIterable, Identifiable {
    case light, color, wheels, detail, film, curves, hsl, mixer, masks, match, textures, crop, timeline, looks

    var id: String { rawValue }
    var title: String {
        switch self {
        case .light: return tr("الإضاءة", "Light")
        case .color: return tr("الألوان", "Color")
        case .wheels: return tr("التدريج", "Grade")
        case .detail: return tr("التفاصيل", "Detail")
        case .film: return tr("الفيلم", "Film")
        case .curves: return tr("المنحنيات", "Curves")
        case .hsl: return tr("HSL", "HSL")
        case .mixer: return tr("خلط القنوات", "Mixer")
        case .masks: return tr("الماسكات", "Masks")
        case .match: return tr("مطابقة", "Match")
        case .textures: return tr("الملمس والورق", "Texture")
        case .crop: return tr("القص", "Crop")
        case .timeline: return tr("التايملاين", "Timeline")
        case .looks: return tr("الستايلات", "Looks")
        }
    }
    var params: [Param] {
        switch self {
        case .light: return [.exposure, .contrast, .highlights, .shadows, .fade]
        case .color: return [.temperature, .tint, .saturation, .vibrance]
        case .wheels: return [.liftR, .liftG, .liftB, .gamma, .gainR, .gainG, .gainB]
        case .detail: return [.clarity, .sharpness]
        case .film: return [.grain, .grainSize, .halation, .bloom, .vignette, .aberration, .distortion, .weave]
        default: return []
        }
    }
}

private func look(_ v: [Param: Double]) -> Adjustments {
    var a = Adjustments()
    for (p, x) in v { a[p] = x }
    return a
}

private var builtInLooks: [(String, Adjustments)] { [
    (tr("غروب", "Sunset"), look([.temperature: 0.35, .fade: 0.2, .halation: 0.4, .grain: 0.25])),
    (tr("ليل بارد", "Cold night"), look([.temperature: -0.3, .contrast: 0.25, .liftB: 0.3, .vignette: 0.35])),
    (tr("سينما", "Cinema"), look([.liftB: 0.25, .liftG: 0.1, .gainR: 0.2, .gainB: -0.15, .contrast: 0.2])),
    (tr("أبيض وأسود", "Black & white"), look([.saturation: -1, .contrast: 0.3, .grain: 0.45])),
    (tr("سوبر 8", "Super 8"), look([.fade: 0.3, .temperature: 0.2, .grain: 0.6, .grainSize: 0.6, .weave: 0.5, .vignette: 0.5])),
    (tr("عدسة قديمة", "Old lens"), look([.aberration: 0.35, .distortion: 0.2, .bloom: 0.3, .vignette: 0.4]))
] }

struct EditorView: View {
    @ObservedObject var model: EditorModel
    let openSettings: () -> Void
    @State private var exporting = false
    @State private var browsing = false
    @State private var item: PhotosPickerItem?
    @State private var tool: Tool = .light
    @State private var importingLUT = false

    var body: some View {
        VStack(spacing: 12) {
            topBar
            canvas
            if model.hasMedia {
                panel.frame(height: 250)
                toolBar
            }
        }
        .padding(.horizontal)
        .background(Color.black.ignoresSafeArea())
        .onChange(of: item) { new in
            if let new = new { Task { await model.load(new) } }
        }
        .fileImporter(isPresented: $importingLUT, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.loadLUT(url) }
        }
        .sheet(isPresented: $browsing) { ProjectsSheet(model: model).localized() }
        .sheet(isPresented: $exporting) { ExportSheet(model: model).localized() }
        .alert(model.message ?? "", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } })) {
            Button(tr("تمام", "OK"), role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            PhotosPicker(selection: $item, matching: .any(of: [.images, .videos])) {
                Label(tr("استيراد", "Import"), systemImage: "plus")
            }
            Button { openSettings() } label: { Image(systemName: "gearshape") }
            Button { browsing = true } label: { Image(systemName: "folder") }
            if model.hasMedia {
                Button { model.saveProject() } label: { Image(systemName: "square.and.arrow.down") }
            }
            Spacer()
            Text(tr("لمسة", "Lamsa")).font(.headline)
            Spacer()
            Button(tr("حفظ", "Export")) { exporting = true }
                .disabled(!model.hasMedia || model.busy)
        }
    }

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            if let player = model.player {
                VideoPlayer(player: player)
            } else if let image = model.preview {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(tr("اختار صورة أو فيديو", "Choose a photo or video"))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.hasMedia {
                Button(model.comparing ? tr("بعد", "After") : tr("قبل", "Before")) { model.comparing.toggle() }
                    .buttonStyle(.borderedProminent)
                    .environment(\.layoutDirection, L.direction)
                    .padding(8)
            }
            if model.hasMedia {
                HistogramView(model: model)
                    .frame(width: 120, height: 60)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
            if model.busy {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var panel: some View {
        ScrollView {
            VStack(spacing: 14) {
                switch tool {
                case .looks: looksPanel
                case .curves: CurvesPanel(model: model)
                case .hsl: HSLPanel(model: model)
                case .mixer: MixerPanel(model: model)
                case .masks: MasksPanel(model: model)
                case .match: MatchPanel(model: model)
                case .textures:
                    ForEach([Param.dust, .scratches, .leak]) { slider($0) }
                    PaperPanel(model: model)
                case .crop: CropPanel(model: model)
                case .timeline: TimelinePanel(model: model)
                default: ForEach(tool.params) { slider($0) }
                }
            }
            .padding()
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
    }

    private var looksPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("مكتبة LUT", "LUT library")).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(LUTLibrary.all, id: \.name) { entry in
                        Button(LUTLibrary.title(entry.name)) { model.adjustments.lutName = entry.name }
                            .tint(model.adjustments.lutName == entry.name ? .orange : .gray)
                    }
                    if model.lut != nil {
                        Button(tr("ملفك", "Yours")) { model.adjustments.lutName = "custom" }
                    }
                }
                .buttonStyle(.bordered)
            }
            Button(tr("استيراد ملف LUT (.cube)", "Import LUT file (.cube)")) { importingLUT = true }
            if model.adjustments.lutName != nil {
                slider(.lutMix)
                Button(tr("إزالة الـ LUT", "Remove LUT"), role: .destructive) { model.adjustments.lutName = nil }
            }
            Text(tr("ستايلات", "Styles")).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Button(tr("الأصلي", "Original")) { model.applyLook(Adjustments()) }
                    ForEach(builtInLooks, id: \.0) { entry in
                        Button(entry.0) { model.applyLook(entry.1) }
                    }
                    ForEach(model.presets.keys.sorted(), id: \.self) { name in
                        Button(name) { model.applyLook(model.presets[name] ?? Adjustments()) }
                    }
                }
                .buttonStyle(.bordered)
            }
            Button(tr("حفظ الإعدادات كستايل", "Save as style")) { model.savePreset() }
        }
    }

    private func slider(_ p: Param) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(p.title)
                Spacer()
                Text("\(Int((model.adjustments[p] * 100).rounded()))")
                    .monospacedDigit().foregroundColor(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .font(.subheadline)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.adjustments[p] = p.neutral }
            Slider(value: Binding(
                get: { model.adjustments[p] },
                set: { model.adjustments[p] = $0 }), in: p.range)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var toolBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Tool.allCases) { t in
                    Button(t.title) { tool = t }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(tool == t ? Color.orange : Color.white.opacity(0.1), in: Capsule())
                        .foregroundColor(.white)
                }
            }
        }
    }
}
