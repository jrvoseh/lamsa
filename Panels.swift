import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// The tool list: category, order and controls.
enum ToolCategory: Int, CaseIterable, Identifiable {
    case adjust, film, effects, presets, masks, crop, match

    var id: Int { rawValue }
    var icon: String {
        switch self {
        case .adjust: return "slider.horizontal.3"
        case .film: return "film"
        case .effects: return "wand.and.stars"
        case .presets: return "square.3.layers.3d"
        case .masks: return "theatermasks"
        case .crop: return "crop"
        case .match: return "camera.filters"
        }
    }
}

struct Control: Identifiable {
    enum Kind {
        case slider(ClosedRange<Double>)
        case choice([String])
        case toggle
    }
    let key: String
    let title: String
    let kind: Kind
    let value: Double
    var id: String { key }
}

struct ToolInfo: Identifiable {
    enum Panel { case sliders, lut, wheels, grade, curves, rgbCurves, ranges, mixer, hsl, desqueeze }
    let id: String
    let category: ToolCategory
    let title: String
    var panel: Panel = .sliders
    var controls: [Control] = []
}

private func s(_ key: String, _ ar: String, _ en: String, _ value: Double = 0,
               _ range: ClosedRange<Double> = -1...1) -> Control {
    Control(key: key, title: tr(ar, en), kind: .slider(range), value: value)
}
private func u(_ key: String, _ ar: String, _ en: String, _ value: Double = 0) -> Control {
    s(key, ar, en, value, 0...1)
}
private func pick(_ key: String, _ ar: String, _ en: String, _ options: [String], _ value: Double = 0) -> Control {
    Control(key: key, title: tr(ar, en), kind: .choice(options), value: value)
}
private func flag(_ key: String, _ ar: String, _ en: String, _ value: Double) -> Control {
    Control(key: key, title: tr(ar, en), kind: .toggle, value: value)
}

private func colorControls(_ prefix: String) -> [Control] {
    [s("\(prefix).red", "أحمر", "Red"), s("\(prefix).green", "أخضر", "Green"), s("\(prefix).blue", "أزرق", "Blue"),
     s("\(prefix).cyan", "سماوي", "Cyan"), s("\(prefix).magenta", "أرجواني", "Magenta"),
     s("\(prefix).yellow", "أصفر", "Yellow")]
}

private func tetraControls() -> [Control] {
    let colors: [(String, String, String)] = [
        ("red", "الأحمر", "Red"), ("yellow", "الأصفر", "Yellow"), ("green", "الأخضر", "Green"),
        ("cyan", "السماوي", "Cyan"), ("blue", "الأزرق", "Blue"), ("magenta", "الأرجواني", "Magenta")
    ]
    var list: [Control] = []
    for c in colors {
        list.append(s("tetra.\(c.0).r", "\(c.1): أحمر", "\(c.2): R"))
        list.append(s("tetra.\(c.0).g", "\(c.1): أخضر", "\(c.2): G"))
        list.append(s("tetra.\(c.0).b", "\(c.1): أزرق", "\(c.2): B"))
    }
    return list
}

enum Catalog {
    static var tools: [ToolInfo] { adjust + film + effects }

    private static var adjust: [ToolInfo] {
        var list: [ToolInfo] = []
        list.append(ToolInfo(id: "cst", category: .adjust, title: tr("تحويل الفضاء اللوني", "Color Space Transform"), controls: [
            flag("cst.tonemap", "تعيين النغمات", "Tone Mapping", 1),
            pick("cst.input", "مصدر التصوير", "Input Gamma", ["Rec.709", "Apple Log", "S-Log3", "V-Log"])
        ]))
        list.append(ToolInfo(id: "lut", category: .adjust, title: "LUTs", panel: .lut, controls: [
            u("lut.mix", "قوة الـ LUT", "Intensity", 1)
        ]))
        list.append(ToolInfo(id: "balance", category: .adjust, title: tr("توازن اللون", "Balance"), controls: [
            s("balance.temperature", "الحرارة", "Temperature"), s("balance.tint", "الصبغة", "Tint")
        ]))
        list.append(ToolInfo(id: "light", category: .adjust, title: tr("الإضاءة", "Light"), controls: [
            s("light.exposure", "التعريض", "Exposure"), s("light.contrast", "التباين", "Contrast"),
            s("light.film", "تباين الفيلم", "Film Contrast"), s("light.toe", "قدم الظلال", "Shadow Toe"),
            s("light.highlights", "الإضاءات", "Highlights"), s("light.shadows", "الظلال", "Shadows"),
            s("light.whites", "الأبيض", "Whites"), s("light.blacks", "الأسود", "Blacks")
        ]))
        list.append(ToolInfo(id: "wheels", category: .adjust, title: tr("عجلات الألوان", "Color Wheels"), panel: .wheels, controls: [
            u("wheels.lummix", "مزج السطوع", "Lum Mix", 1)
        ]))
        list.append(ToolInfo(id: "curves", category: .adjust, title: tr("المنحنيات", "Curves"), panel: .curves))
        list.append(ToolInfo(id: "grade", category: .adjust, title: tr("التدريج اللوني", "Color Grade"), panel: .grade, controls: [
            u("grade.blending", "المزج", "Blending", 0.5), s("grade.balance", "التوازن", "Balance")
        ]))
        list.append(ToolInfo(id: "ranges", category: .adjust, title: tr("نطاقات اللون", "Color Ranges"), panel: .ranges))
        list.append(ToolInfo(id: "mixer", category: .adjust, title: tr("خلط القنوات", "Channel Mixer"), panel: .mixer, controls: [
            flag("mixer.preserve", "حفظ السطوع", "Preserve Luminance", 1), flag("mixer.mono", "أحادي اللون", "Monochrome", 0)
        ]))
        list.append(ToolInfo(id: "separation", category: .adjust, title: tr("فصل الألوان", "Color Separation"), controls: [
            u("separation.amount", "المقدار", "Amount"), s("separation.pivot", "نقطة الفصل", "Pivot")
        ]))
        list.append(ToolInfo(id: "details", category: .adjust, title: tr("التفاصيل", "Details"), controls: [
            s("details.clarity", "الوضوح", "Clarity"), s("details.structure", "البنية", "Structure"),
            u("details.sharpness", "الحدة", "Sharpness"), s("details.dehaze", "إزالة الضباب", "Dehaze")
        ]))
        list.append(ToolInfo(id: "rgb", category: .adjust, title: tr("منحنيات RGB", "RGB Curves"), panel: .rgbCurves))
        list.append(ToolInfo(id: "hsl", category: .adjust, title: tr("خلاط HSL", "HSL Color Mixer"), panel: .hsl))
        list.append(ToolInfo(id: "luminance", category: .adjust, title: tr("سطوع الألوان", "Color Luminance"),
                             controls: colorControls("luminance")))
        return list
    }

    private static var film: [ToolInfo] {
        var list: [ToolInfo] = []
        let off = tr("بدون", "Off")
        list.append(ToolInfo(id: "filmlook", category: .film, title: tr("مظهر الفيلم", "Film Look"), controls: [
            pick("filmlook.preset", "النوع", "Stock", [off, "Vision", "Portrait", "Slide", "Cool"]),
            u("filmlook.strength", "القوة", "Strength", 1)
        ]))
        list.append(ToolInfo(id: "super8", category: .film, title: tr("سوبر 8", "Super 8"), controls: [
            pick("super8.stock", "الفيلم", "Look", ["Kodachrome 64", "Ektachrome 100D", "Vision3"]),
            u("super8.amount", "المقدار", "Amount")
        ]))
        list.append(ToolInfo(id: "density", category: .film, title: tr("كثافة الفيلم", "Film Density"), controls: [
            u("density.amount", "الكثافة", "Film Density"), s("density.red", "وزن الأحمر", "Red Weight", 1, 0...2),
            s("density.green", "وزن الأخضر", "Green Weight", 1, 0...2), s("density.blue", "وزن الأزرق", "Blue Weight", 1, 0...2)
        ]))
        list.append(ToolInfo(id: "filmsat", category: .film, title: tr("تشبع الفيلم", "Film Saturation"), controls: [
            s("filmsat.amount", "التشبع", "Intensity", 1, 0...2), u("filmsat.softness", "النعومة", "Softness"),
            u("filmsat.midpoint", "المنتصف", "Midpoint", 0.5)
        ]))
        list.append(ToolInfo(id: "dir", category: .film, title: tr("مقترنات DIR", "DIR Couplers"), controls: [
            u("dir.strength", "القوة", "Strength"), u("dir.spread", "الانتشار", "Spread", 0.4)
        ]))
        list.append(ToolInfo(id: "tetra", category: .film, title: tr("خلط رباعي", "Tetra Color Mix"), controls: tetraControls()))
        list.append(ToolInfo(id: "split", category: .film, title: tr("الفصل السينمائي", "Filmic Split"), controls: [
            pick("split.preset", "الإعداد", "Preset", [off, "Velvet Negative", "Cinema Stock"]),
            u("split.strength", "القوة", "Strength", 1), s("split.saturation", "تشبع الفيلم", "Film Saturation", 1, 0...2),
            s("split.push", "دفع وسحب", "Push & Pull")
        ]))
        list.append(ToolInfo(id: "bleach", category: .film, title: "Bleach Bypass", controls: [
            u("bleach.amount", "المقدار", "Amount")
        ]))
        list.append(ToolInfo(id: "saturate", category: .film, title: tr("التشبيع", "Saturate"),
                             controls: colorControls("saturate") + [s("saturate.global", "عام", "Global")]))
        list.append(ToolInfo(id: "technicolor", category: .film, title: "Technicolor 3-Strip", controls: [
            u("technicolor.amount", "المقدار", "Amount")
        ]))
        list.append(ToolInfo(id: "greens", category: .film, title: tr("الأخضر والنبات", "Greens/Foliage"), controls: [
            s("greens.saturation", "التشبع", "Saturation"), s("greens.tone", "النغمة", "Tone"), s("greens.range", "المدى", "Range")
        ]))
        list.append(ToolInfo(id: "print", category: .film, title: tr("محاكاة الطباعة", "Print Simulation"), controls: [
            pick("print.paper", "نوع الورق", "Paper Type", [off, tr("محايد", "Neutral"), tr("مطفي", "Matte"), tr("لامع", "Glossy")]),
            u("print.intensity", "قوة الورق", "Paper Intensity", 0.5), u("print.rolloff", "تدرج الإضاءات", "Highlight Roll-Off"),
            s("print.tone", "نغمة الورق", "Paper Tone")
        ]))
        return list
    }

    private static var effects: [ToolInfo] {
        var list: [ToolInfo] = []
        list.append(ToolInfo(id: "desqueeze", category: .effects, title: tr("فك الأنامورفيك", "Anamorphic Desqueeze"), panel: .desqueeze))
        list.append(ToolInfo(id: "grain", category: .effects, title: tr("الحبيبات", "Grain"), controls: [
            u("grain.amount", "المقدار", "Amount"), u("grain.size", "الحجم", "Size", 0.3), u("grain.roughness", "الخشونة", "Roughness", 0.5)
        ]))
        list.append(ToolInfo(id: "vignette", category: .effects, title: tr("تعتيم الأطراف", "Vignette"), controls: [
            s("vignette.amount", "المقدار", "Amount"), u("vignette.midpoint", "المنتصف", "Midpoint", 0.5),
            u("vignette.feather", "النعومة", "Feather", 0.5)
        ]))
        list.append(ToolInfo(id: "halation", category: .effects, title: tr("الهالة", "Halation"), controls: [
            u("halation.intensity", "الشدة", "Intensity"), s("halation.size", "الحجم", "Size", 5, 1...20),
            u("halation.limit", "حد المصدر", "Source Limit", 0.65)
        ]))
        list.append(ToolInfo(id: "diffusion", category: .effects, title: tr("الانتشار", "Diffusion"), controls: [
            pick("diffusion.type", "الفلتر", "Filter", ["GlimmerGlass", "Black Pro-Mist", "Pro-Mist"]),
            u("diffusion.strength", "القوة", "Strength"), s("diffusion.warmth", "الدفء", "Warmth")
        ]))
        list.append(ToolInfo(id: "bloom", category: .effects, title: tr("التوهج", "Bloom"), controls: [
            u("bloom.intensity", "الشدة", "Intensity"), u("bloom.threshold", "العتبة", "Threshold", 0.5),
            u("bloom.radius", "نصف القطر", "Radius", 0.5), u("bloom.warmth", "الدفء", "Warmth")
        ]))
        list.append(ToolInfo(id: "weave", category: .effects, title: tr("اهتزاز البوابة", "Gate Weave"), controls: [
            u("weave.amount", "الاهتزاز", "Weave"), u("weave.jitter", "الرجفة", "Jitter"), u("weave.speed", "السرعة", "Weave Speed", 0.5)
        ]))
        list.append(ToolInfo(id: "frame", category: .effects, title: tr("إطار سينمائي", "Cinematic Frame"), controls: [
            pick("frame.aspect", "النسبة", "Aspect", [tr("بدون", "Off"), "2.39:1", "1.85:1", "4:3", "1:1"]),
            u("frame.opacity", "العتمة", "Opacity", 1)
        ]))
        list.append(ToolInfo(id: "crt", category: .effects, title: tr("شاشة CRT", "CRT Emulation"), controls: [
            u("crt.blend", "المزج", "Blend"), u("crt.curve", "انحناء الشاشة", "Distortion Curve"),
            u("crt.aberration", "الانحراف اللوني", "Chromatic Aberration", 0.1), u("crt.scanlines", "خطوط المسح", "Scanline Intensity", 0.3)
        ]))
        list.append(ToolInfo(id: "textures", category: .effects, title: tr("الملامس", "Textures"), controls: [
            u("textures.dust", "غبار", "Dust"), u("textures.scratches", "خدوش", "Scratches"), u("textures.leak", "تسريب ضوء", "Light Leak")
        ]))
        list.append(ToolInfo(id: "chroma", category: .effects, title: tr("الانحراف اللوني", "Chromatic Aberration"), controls: [
            u("chroma.amount", "المقدار", "Amount")
        ]))
        list.append(ToolInfo(id: "lens", category: .effects, title: tr("تشويه العدسة", "Lens Distortion"), controls: [
            s("lens.distortion", "التشويه", "Distortion"), s("lens.cubic", "تشويه تكعيبي", "Cubic Distortion"),
            u("lens.fringing", "الهدب اللوني", "Fringing"), s("lens.scale", "التكبير", "Scale", 1, 0.8...1.5)
        ]))
        return list
    }

    // Built once; only the numbers matter here, not the translated titles.
    static let defaults: [String: Double] = {
        var map: [String: Double] = ["match.mix": 1]
        for tool in Catalog.tools {
            for control in tool.controls { map[control.key] = control.value }
        }
        let names = ["red", "skin", "yellow", "green", "cyan", "blue", "magenta"]
        for name in names { map["ranges.\(name).saturation"] = 1 }
        return map
    }()
}

// MARK: - Controls

private func percent(_ value: Double, _ range: ClosedRange<Double>) -> String {
    if range.upperBound > 2 { return String(format: "%.1f", value) }
    return "\(Int((value * 100).rounded()))%"
}

struct Row: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -1...1
    var neutral = 0.0

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(percent(value, range)).monospacedDigit().foregroundColor(.secondary)
                    .environment(\.layoutDirection, .leftToRight)
            }
            .font(.subheadline.weight(.medium))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = neutral }
            Slider(value: $value, in: range)
                .tint(.orange)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

extension EditorModel {
    func bind(_ key: String) -> Binding<Double> {
        Binding(get: { self.adjustments[key] }, set: { self.adjustments[key] = $0 })
    }
}

private struct ControlView: View {
    @ObservedObject var model: EditorModel
    let control: Control

    var body: some View {
        switch control.kind {
        case .slider(let range):
            Row(title: control.title, value: model.bind(control.key), range: range, neutral: control.value)
        case .toggle:
            Toggle(control.title, isOn: Binding(
                get: { model.adjustments[control.key] > 0.5 },
                set: { model.adjustments[control.key] = $0 ? 1 : 0 }))
        case .choice(let options):
            VStack(alignment: .leading, spacing: 8) {
                Text(control.title).font(.subheadline.weight(.medium))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(0..<options.count, id: \.self) { i in
                            Chip(title: options[i], selected: Int(model.adjustments[control.key]) == i) {
                                model.adjustments[control.key] = Double(i)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(selected ? .orange : .white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.orange : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(PressStyle())
        .animation(.easeInOut(duration: 0.2), value: selected)
    }
}

struct ToolPanel: View {
    @ObservedObject var model: EditorModel
    let tool: ToolInfo

    var body: some View {
        HStack {
            Text(tool.title).font(.title3.bold())
            Spacer()
            Button { reset() } label: { Image(systemName: "arrow.counterclockwise") }
                .foregroundColor(.white)
        }
        switch tool.panel {
        case .sliders: EmptyView()
        case .lut: LUTPanel(model: model)
        case .wheels: WheelsPanel(model: model, prefix: "wheels", tabs: [
            ("lift", tr("الظلال", "Lift")), ("gamma", tr("المنتصف", "Gamma")),
            ("gain", tr("الإضاءات", "Gain")), ("offset", tr("الإزاحة", "Offset"))])
        case .grade: WheelsPanel(model: model, prefix: "grade", tabs: [
            ("shadow", tr("الظلال", "Shadows")), ("mid", tr("المنتصف", "Midtones")),
            ("high", tr("الإضاءات", "Highlights")), ("global", tr("عام", "Global"))])
        case .curves: CurvesPanel(model: model, base: 0)
        case .rgbCurves: CurvesPanel(model: model, base: 4)
        case .ranges: RangesPanel(model: model)
        case .mixer: MixerPanel(model: model)
        case .hsl: HSLPanel(model: model)
        case .desqueeze: DesqueezePanel(model: model)
        }
        ForEach(tool.controls) { ControlView(model: model, control: $0) }
    }

    private func reset() {
        var next = model.adjustments
        next.values = next.values.filter { !$0.key.hasPrefix(tool.id + ".") }
        let clean = Adjustments()
        switch tool.panel {
        case .lut: next.lutName = nil
        case .curves: for i in 0..<4 { next.curves[i] = clean.curves[i] }
        case .rgbCurves: for i in 4..<8 { next.curves[i] = clean.curves[i] }
        case .mixer: next.mixer = clean.mixer
        case .hsl: next.hsl = clean.hsl
        case .desqueeze: next.crop.squeeze = 1
        default: break
        }
        model.adjustments = next
    }
}

private struct LookThumb: View {
    @ObservedObject var model: EditorModel
    let title: String
    let look: Adjustments
    let selected: Bool
    let action: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image = image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Color(white: 0.2)
                    }
                }
                .frame(width: 74, height: 74)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.orange : Color.clear, lineWidth: 2.5))
                Text(title).font(.caption2).lineLimit(1).foregroundColor(.white).frame(width: 78)
            }
        }
        .buttonStyle(PressStyle())
        .task(id: model.thumbnail) { image = model.render(look) }
    }
}

private struct LUTPanel: View {
    @ObservedObject var model: EditorModel
    @State private var importing = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(LUTLibrary.all, id: \.name) { entry in
                    LookThumb(model: model, title: LUTLibrary.title(entry.name), look: look(entry.name),
                              selected: model.adjustments.lutName == entry.name) {
                        model.adjustments.lutName = entry.name
                    }
                }
            }
            .environment(\.layoutDirection, L.direction)
        }
        HStack {
            if model.lut != nil {
                Chip(title: tr("ملفك", "Yours"), selected: model.adjustments.lutName == "custom") {
                    model.adjustments.lutName = "custom"
                }
            }
            Chip(title: tr("استيراد .cube", "Import .cube"), selected: false) { importing = true }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.loadLUT(url) }
        }
    }

    private func look(_ name: String) -> Adjustments {
        var a = Adjustments()
        a.lutName = name
        return a
    }
}

private struct ColorWheel: View {
    @Binding var x: Double
    @Binding var y: Double
    private let side: CGFloat = 150

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                          center: .center, startAngle: .degrees(0), endAngle: .degrees(-360)))
            Circle().fill(RadialGradient(colors: [Color(white: 0.12), Color(white: 0.12).opacity(0.35)],
                                         center: .center, startRadius: 0, endRadius: side / 2))
            Rectangle().fill(Color.white.opacity(0.25)).frame(width: side, height: 1)
            Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: side)
            Circle().fill(Color.white).frame(width: 18, height: 18)
                .shadow(radius: 3)
                .offset(x: CGFloat(x) * side / 2, y: CGFloat(-y) * side / 2)
        }
        .frame(width: side, height: side)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            var dx = Double(drag.location.x / side) * 2 - 1
            var dy = 1 - Double(drag.location.y / side) * 2
            let length = (dx * dx + dy * dy).squareRoot()
            if length > 1 { dx /= length; dy /= length }
            x = dx
            y = dy
        })
        .onTapGesture(count: 2) { x = 0; y = 0 }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct WheelsPanel: View {
    @ObservedObject var model: EditorModel
    let prefix: String
    let tabs: [(String, String)]
    @State private var index = 0

    var body: some View {
        Picker("", selection: $index) {
            ForEach(0..<tabs.count, id: \.self) { Text(tabs[$0].1).tag($0) }
        }
        .pickerStyle(.segmented)
        let name = "\(prefix).\(tabs[index].0)"
        ColorWheel(x: model.bind("\(name).x"), y: model.bind("\(name).y"))
        Row(title: tr("السطوع", "Luminance"), value: model.bind("\(name).m"))
    }
}

private struct CurvesPanel: View {
    @ObservedObject var model: EditorModel
    let base: Int
    @State private var channel = 0
    private let colors: [Color] = [.white, .red, .green, .blue]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<4, id: \.self) { i in
                Chip(title: ["Y", "R", "G", "B"][i], selected: channel == i) { channel = i }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        graph.frame(height: 190).environment(\.layoutDirection, .leftToRight)
    }

    private func point(_ i: Int, _ size: CGSize) -> CGPoint {
        let x = Double(i) / 4
        let y = min(max(x + model.adjustments.curves[base + channel][i] * 0.5, 0), 1)
        return CGPoint(x: size.width * CGFloat(x), y: size.height * CGFloat(1 - y))
    }

    private var graph: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Path { p in
                    for i in 0...4 {
                        let fx = size.width * CGFloat(i) / 4, fy = size.height * CGFloat(i) / 4
                        p.move(to: CGPoint(x: fx, y: 0)); p.addLine(to: CGPoint(x: fx, y: size.height))
                        p.move(to: CGPoint(x: 0, y: fy)); p.addLine(to: CGPoint(x: size.width, y: fy))
                    }
                }
                .stroke(Color.white.opacity(0.12))
                Path { p in
                    p.move(to: point(0, size))
                    for i in 1..<5 { p.addLine(to: point(i, size)) }
                }
                .stroke(colors[channel], lineWidth: 2.5)
                ForEach(0..<5, id: \.self) { i in
                    Circle().fill(colors[channel]).frame(width: 16, height: 16).position(point(i, size))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let i = min(max(Int((drag.startLocation.x / size.width * 4).rounded()), 0), 4)
                let y = min(max(1 - Double(drag.location.y / size.height), 0), 1)
                model.adjustments.curves[base + channel][i] = min(max((y - Double(i) / 4) / 0.5, -1), 1)
            })
        }
        .padding(8)
    }
}

private struct RangesPanel: View {
    @ObservedObject var model: EditorModel
    @State private var index = 0
    private let names = ["red", "skin", "yellow", "green", "cyan", "blue", "magenta"]
    private let colors: [Color] = [.red, Color(red: 0.85, green: 0.62, blue: 0.48), .yellow, .green, .cyan, .blue, .purple]

    var body: some View {
        Swatches(colors: colors, selected: $index)
        let key = "ranges.\(names[index])"
        Row(title: tr("المركز", "Center"), value: model.bind("\(key).center"))
        Row(title: tr("تدرج اللون", "Hue"), value: model.bind("\(key).hue"))
        Row(title: tr("الكثافة", "Density"), value: model.bind("\(key).density"))
        Row(title: tr("التشبع", "Saturation"), value: model.bind("\(key).saturation"), range: 0...2, neutral: 1)
    }
}

private struct Swatches: View {
    let colors: [Color]
    @Binding var selected: Int

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<colors.count, id: \.self) { i in
                Circle().fill(colors[i])
                    .frame(width: 28, height: 28)
                    .overlay(Circle().stroke(Color.white, lineWidth: selected == i ? 3 : 0))
                    .scaleEffect(selected == i ? 1.15 : 1)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { selected = i }
                    }
            }
        }
    }
}

private struct MixerPanel: View {
    @ObservedObject var model: EditorModel
    @State private var output = 0

    var body: some View {
        let names = [tr("أحمر", "Red"), tr("أخضر", "Green"), tr("أزرق", "Blue")]
        Picker("", selection: $output) {
            ForEach(0..<3, id: \.self) { Text(names[$0]).tag($0) }
        }
        .pickerStyle(.segmented)
        ForEach(0..<3, id: \.self) { source in
            Row(title: names[source], value: $model.adjustments.mixer[output * 3 + source],
                range: -2...2, neutral: source == output ? 1 : 0)
        }
    }
}

private struct HSLPanel: View {
    @ObservedObject var model: EditorModel
    @State private var hue = 0

    var body: some View {
        Swatches(colors: ColorCube.hueCenters.map { Color(hue: $0 / 360, saturation: 0.9, brightness: 0.9) },
                 selected: $hue)
        Row(title: tr("تدرج اللون", "Hue"), value: $model.adjustments.hsl[hue * 3])
        Row(title: tr("التشبع", "Saturation"), value: $model.adjustments.hsl[hue * 3 + 1])
        Row(title: tr("السطوع", "Luminance"), value: $model.adjustments.hsl[hue * 3 + 2])
    }
}

private struct DesqueezePanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack {
            ForEach([1.0, 1.33, 1.5, 1.55], id: \.self) { factor in
                Chip(title: factor == 1 ? tr("بدون", "Off") : "\(String(format: "%g", factor))×",
                     selected: model.adjustments.crop.squeeze == factor) {
                    model.adjustments.crop.squeeze = factor
                }
            }
        }
    }
}

// MARK: - Presets

private func look(_ v: [String: Double]) -> Adjustments {
    var a = Adjustments()
    a.values = v
    return a
}

struct PresetsPanel: View {
    @ObservedObject var model: EditorModel

    private var cinema: [(String, Adjustments)] {
        [
            ("Deep Cine", look(["light.film": 0.5, "split.preset": 2, "vignette.amount": 0.25])),
            ("Tealer", look(["split.preset": 2, "split.saturation": 1.15, "light.contrast": 0.2])),
            ("Bleach", look(["bleach.amount": 0.7, "grain.amount": 0.3])),
            ("Velvet", look(["split.preset": 1, "diffusion.type": 1, "diffusion.strength": 0.35]))
        ]
    }

    private var stock: [(String, Adjustments)] {
        [
            ("Super 8", look(["super8.amount": 1, "grain.amount": 0.6, "grain.size": 0.6, "weave.amount": 0.4, "vignette.amount": 0.4])),
            ("Vision", look(["filmlook.preset": 1, "grain.amount": 0.25, "halation.intensity": 0.4])),
            ("Portrait", look(["filmlook.preset": 2, "bloom.intensity": 0.2])),
            ("3-Strip", look(["technicolor.amount": 0.8, "light.contrast": 0.15]))
        ]
    }

    private var groups: [(String, [(String, Adjustments)])] {
        [(tr("سينما", "Cinema Look"), cinema), (tr("فيلم", "Film"), stock)]
    }

    var body: some View {
        ForEach(groups, id: \.0) { group in
            Text(group.0).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            row(group.1)
        }
        Text(tr("ستايلاتي", "My Presets")).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        row(model.presets.keys.sorted().map { ($0, model.presets[$0] ?? Adjustments()) })
        HStack {
            Chip(title: tr("+ حفظ كستايل", "+ Save As Preset"), selected: false) { model.savePreset() }
            Chip(title: tr("إرجاع الأصلي", "Reset all"), selected: false) { model.applyLook(Adjustments()) }
        }
    }

    private func row(_ items: [(String, Adjustments)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(items, id: \.0) { item in
                    LookThumb(model: model, title: item.0, look: item.1, selected: false) { model.applyLook(item.1) }
                }
            }
        }
    }
}

// MARK: - Masks, crop, match, timeline, export

struct MasksPanel: View {
    @ObservedObject var model: EditorModel
    @State private var selected: UUID?

    var body: some View {
        Text(tr("الماسكات والطبقات", "Masks & Layers")).font(.title3.bold())
            .frame(maxWidth: .infinity, alignment: .leading)
        HStack {
            Chip(title: tr("+ دائري", "+ Radial"), selected: false) { add(radial: true) }
            Chip(title: tr("+ خطي", "+ Linear"), selected: false) { add(radial: false) }
            Chip(title: tr("+ سما", "+ Sky"), selected: false) { add(radial: false, sky: true) }
        }
        Label(tr("الصورة الأصلية", "Original Image"), systemImage: "photo")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        ForEach(Array(model.adjustments.masks.enumerated()), id: \.element.id) { i, mask in
            Chip(title: "\(tr("ماسك", "Mask")) \(i + 1)", selected: selected == mask.id) { selected = mask.id }
        }
        if let id = selected, let mask = model.adjustments.masks.first(where: { $0.id == id }) {
            if !mask.sky {
                if mask.radial {
                    Row(title: tr("أفقي", "Horizontal"), value: bind(id, \.x), range: 0...1, neutral: 0.5)
                }
                Row(title: tr("عمودي", "Vertical"), value: bind(id, \.y), range: 0...1, neutral: 0.5)
                if mask.radial {
                    Row(title: tr("الحجم", "Size"), value: bind(id, \.size), range: 0.05...1, neutral: 0.35)
                }
                Row(title: tr("النعومة", "Feather"), value: bind(id, \.feather), range: 0...1, neutral: 0.3)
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
        mask.radial = radial
        mask.sky = sky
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

    var body: some View {
        let ratios: [(String, Double)] = [
            (tr("حر", "Free"), 0), ("1:1", 1), ("4:5", 0.8), ("9:16", 9.0 / 16), ("16:9", 16.0 / 9), ("2.39:1", 2.39)
        ]
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(ratios, id: \.0) { r in
                    Chip(title: r.0, selected: model.adjustments.crop.aspect == r.1) {
                        model.adjustments.crop.aspect = r.1
                    }
                }
            }
        }
        Row(title: tr("تعديل الميلان", "Straighten"), value: Binding(
            get: { model.adjustments.crop.angle / 100 },
            set: { model.adjustments.crop.angle = $0 * 100 }), range: -0.45...0.45)
        HStack {
            Chip(title: tr("تدوير", "Rotate"), selected: false) { model.rotate() }
            Chip(title: tr("قلب أفقي", "Flip"), selected: model.adjustments.crop.flip) { model.adjustments.crop.flip.toggle() }
            Chip(title: tr("إرجاع", "Reset"), selected: false) { model.adjustments.crop = Crop() }
        }
    }
}

struct MatchPanel: View {
    @ObservedObject var model: EditorModel
    @State private var item: PhotosPickerItem?

    var body: some View {
        Text("Shot Match").font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
        PhotosPicker(tr("اختار صورة مرجعية", "Choose reference photo"), selection: $item, matching: .images)
            .buttonStyle(.bordered)
            .onChange(of: item) { new in
                if let new = new { Task { await model.matchShot(new) } }
            }
        if model.adjustments.match != Adjustments().match {
            Row(title: tr("قوة المطابقة", "Match strength"), value: model.bind("match.mix"), range: 0...1, neutral: 1)
            Button(tr("إلغاء المطابقة", "Clear match"), role: .destructive) {
                model.adjustments.match = Adjustments().match
            }
        }
    }
}

struct TimelinePanel: View {
    @ObservedObject var model: EditorModel
    @State private var item: PhotosPickerItem?

    var body: some View {
        Text(tr("التايملاين", "Timeline")).font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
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
                    Text("\(tr("مقطع", "Clip")) \(i + 1)").font(.headline)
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
                Picker(tr("الصيغة", "Format"), selection: $model.options.mp4) {
                    Text("MP4").tag(true)
                    Text("MOV").tag(false)
                }
                Picker(tr("الدقة", "Resolution"), selection: $model.options.shortSide) {
                    Text(tr("الأصلية", "Source")).tag(0)
                    Text("4K").tag(2160)
                    Text("1080p").tag(1080)
                    Text("720p").tag(720)
                }
                Picker("Bit Rate", selection: $model.options.mbps) {
                    Text(tr("تلقائي", "Auto")).tag(0)
                    ForEach([10, 20, 50, 100], id: \.self) { Text("\($0) Mbps").tag($0) }
                }
                Picker(tr("الترميز", "Codec"), selection: $model.options.hevc) {
                    Text("HEVC").tag(true)
                    Text("H.264").tag(false)
                }
            }
            Button(tr("تصدير", "Export")) {
                dismiss()
                Task { await model.export() }
            }
        }
    }
}
