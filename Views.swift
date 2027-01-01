import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

private struct Appear: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 24)
            .onAppear { withAnimation(.easeOut(duration: 0.35).delay(0.05)) { shown = true } }
    }
}

extension View {
    func appearing() -> some View { modifier(Appear()) }
    func card() -> some View {
        background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// A plain video layer: orientation comes only from the video composition.
private struct PlayerView: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.playerLayer.player = player
    }
}

private struct RoundButton: View {
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(Color(white: 0.13), in: Circle())
        }
        .buttonStyle(PressStyle())
    }
}

struct EditorView: View {
    @ObservedObject var model: EditorModel
    let openSettings: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.hasMedia {
                Workspace(model: model, openSettings: openSettings)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                HomeView(model: model, openSettings: openSettings)
                    .transition(.opacity)
            }
            if model.busy {
                ProgressView().controlSize(.large).padding(30).card()
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: model.hasMedia)
        .alert(model.message ?? "", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } })) {
            Button(tr("تمام", "OK"), role: .cancel) {}
        }
    }
}

// MARK: - Home

private struct HomeView: View {
    @ObservedObject var model: EditorModel
    let openSettings: () -> Void
    @State private var tab = 0
    @State private var item: PhotosPickerItem?
    @State private var projects: [Project] = []
    @State private var importingLUT = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(heading).font(.largeTitle.bold())
                Spacer()
                RoundButton(icon: "gearshape.fill", action: openSettings)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if tab == 2 { library } else { media }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(tab)
                .transition(.opacity.combined(with: .offset(y: 16)))
            }
            tabBar
        }
        .padding(.horizontal)
        .onAppear { projects = ProjectStore.list() }
        .onChange(of: item) { new in
            if let new = new { Task { await model.load(new) } }
        }
        .fileImporter(isPresented: $importingLUT, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.loadLUT(url) }
        }
    }

    private var heading: String {
        [tr("التدريج", "Grade"), tr("المونتاج", "Edit"), "LUTs"][tab]
    }

    private var media: some View {
        Group {
            PhotosPicker(selection: $item, matching: tab == 0 ? .any(of: [.images, .videos]) : .videos) {
                Label(tab == 0 ? tr("استيراد صورة أو فيديو", "Import photo or video")
                               : tr("مشروع جديد", "New Project"), systemImage: "plus")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .card()
            }
            Text(tr("الأخيرة", "Recent")).font(.headline).foregroundColor(.secondary)
            let shown = projects.filter { tab == 0 || $0.photoFile == nil }
            if shown.isEmpty {
                Text(tr("ما في مشاريع محفوظة", "No saved projects")).foregroundColor(.secondary)
            }
            ForEach(shown) { project in
                HStack(spacing: 12) {
                    Image(systemName: project.photoFile == nil ? "film" : "photo").frame(width: 44, height: 44)
                        .background(Color(white: 0.18), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading) {
                        Text(project.date, style: .date)
                        Text(project.date, style: .time).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        ProjectStore.delete(project.id)
                        projects = ProjectStore.list()
                    } label: { Image(systemName: "trash") }
                }
                .padding(12)
                .card()
                .contentShape(Rectangle())
                .onTapGesture { Task { await model.open(project) } }
            }
        }
    }

    private var library: some View {
        Group {
            Button { importingLUT = true } label: {
                Label(tr("استيراد ملف LUT (.cube)", "Import LUT file (.cube)"), systemImage: "cube")
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .card()
            }
            if model.lut != nil {
                Text(tr("ملفك جاهز، بتلاقيه بأداة LUTs", "Your LUT is ready in the LUTs tool")).foregroundColor(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(LUTLibrary.all, id: \.name) { entry in
                    VStack(spacing: 6) {
                        LinearGradient(colors: swatch(entry.recipe), startPoint: .leading, endPoint: .trailing)
                            .frame(height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text(LUTLibrary.title(entry.name)).font(.caption)
                    }
                    .padding(8)
                    .card()
                }
            }
        }
    }

    private func swatch(_ recipe: Recipe) -> [Color] {
        let samples: [RGB] = [(0.1, 0.1, 0.12), (0.2, 0.45, 0.65), (0.35, 0.55, 0.3), (0.8, 0.6, 0.48), (0.95, 0.93, 0.88)]
        return samples.map { sample in
            let c = recipe.map(sample)
            return Color(red: c.r, green: c.g, blue: c.b)
        }
    }

    private var tabBar: some View {
        HStack {
            tabButton(0, "circle.hexagongrid.circle", tr("التدريج", "Grade"))
            tabButton(1, "timeline.selection", tr("المونتاج", "Edit"))
            tabButton(2, "cube.fill", "LUTs")
        }
        .padding(6)
        .card()
    }

    private func tabButton(_ index: Int, _ icon: String, _ title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tab = index }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2.bold())
            }
            .foregroundColor(tab == index ? .orange : .white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(tab == index ? Color.white.opacity(0.1) : Color.clear, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - Editor

private struct Workspace: View {
    @ObservedObject var model: EditorModel
    let openSettings: () -> Void
    @State private var category: ToolCategory = .adjust
    @State private var toolID = "cst"
    @State private var exporting = false
    @Namespace private var highlight

    private var tools: [ToolInfo] { Catalog.tools.filter { $0.category == category } }

    var body: some View {
        GeometryReader { screen in
            VStack(spacing: 8) {
                topBar
                canvas
                if model.player != nil { transport }
                VStack(spacing: 0) {
                    panel
                        .frame(height: category == .crop ? 150 : screen.size.height * 0.28)
                    if !tools.isEmpty { chips }
                    Divider().padding(.horizontal)
                    categories
                }
                .card()
            }
            .padding(.horizontal, 10)
        }
        .sheet(isPresented: $exporting) { ExportSheet(model: model).appearing().localized() }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            RoundButton(icon: L.arabic ? "chevron.right" : "chevron.left") { model.close() }
            Spacer()
            RoundButton(icon: "rotate.right") { model.rotate() }
            RoundButton(icon: model.comparing ? "eye.slash" : "eye") { model.comparing.toggle() }
            RoundButton(icon: "square.and.arrow.down") { model.saveProject() }
            RoundButton(icon: "gearshape", action: openSettings)
            RoundButton(icon: "square.and.arrow.up") { exporting = true }
        }
    }

    private var canvas: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let player = model.player {
                    PlayerView(player: player).onTapGesture { model.togglePlay() }
                } else if let image = model.preview {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HistogramView(model: model)
                .frame(width: 96, height: 46)
                .allowsHitTesting(false)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var transport: some View {
        HStack(spacing: 10) {
            Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill") }
            Text(clock(model.time)).font(.caption.monospacedDigit())
            Slider(value: Binding(get: { min(model.time, max(model.duration, 0.1)) }, set: { model.seek($0) }),
                   in: 0...max(model.duration, 0.1))
                .tint(.white)
            Text(clock(model.duration)).font(.caption.monospacedDigit())
            Button { model.muted.toggle() } label: {
                Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
        }
        .foregroundColor(.white)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(seconds) : 0
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var panel: some View {
        ScrollView {
            VStack(spacing: 14) {
                switch category {
                case .adjust, .film, .effects:
                    if let tool = tools.first(where: { $0.id == toolID }) {
                        ToolPanel(model: model, tool: tool)
                    }
                case .presets: PresetsPanel(model: model)
                case .masks: MasksPanel(model: model)
                case .crop: CropPanel(model: model)
                case .match:
                    MatchPanel(model: model)
                    if !model.clips.isEmpty { TimelinePanel(model: model) }
                }
            }
            .padding(16)
            .id("\(category.rawValue)-\(toolID)")
            .transition(.opacity.combined(with: .offset(y: 16)))
        }
    }

    private var chips: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tools) { tool in
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                toolID = tool.id
                                scroller.scrollTo(tool.id, anchor: .center)
                            }
                        } label: {
                            Text(tool.title)
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background {
                                    ZStack {
                                        Capsule().fill(Color.white.opacity(0.08))
                                        if toolID == tool.id {
                                            Capsule().fill(Color.orange)
                                                .matchedGeometryEffect(id: "tool", in: highlight)
                                        }
                                    }
                                }
                        }
                        .buttonStyle(PressStyle())
                        .id(tool.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    private var categories: some View {
        HStack {
            ForEach(ToolCategory.allCases) { c in
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        category = c
                        if let first = Catalog.tools.first(where: { $0.category == c }) { toolID = first.id }
                    }
                } label: {
                    Image(systemName: c.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(category == c ? Color.orange : Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(PressStyle())
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
    }
}
