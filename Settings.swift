import SwiftUI
import UniformTypeIdentifiers
import Photos

enum L {
    static var code: String {
        UserDefaults.standard.string(forKey: "lang")
            ?? (Locale.preferredLanguages.first?.hasPrefix("ar") == true ? "ar" : "en")
    }
    static var arabic: Bool { code == "ar" }
    static var direction: LayoutDirection { arabic ? .rightToLeft : .leftToRight }
}

func tr(_ ar: String, _ en: String) -> String { L.arabic ? ar : en }

extension View {
    func localized() -> some View {
        environment(\.layoutDirection, L.direction)
            .environment(\.locale, Locale(identifier: L.code))
    }
}

enum SaveDestination: String {
    case photos, folder

    static var current: SaveDestination {
        SaveDestination(rawValue: UserDefaults.standard.string(forKey: "destination") ?? "") ?? .photos
    }

    static func setFolder(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let bookmark = try? url.bookmarkData() {
            UserDefaults.standard.set(bookmark, forKey: "folder")
            UserDefaults.standard.set(url.lastPathComponent, forKey: "folderName")
        }
    }

    func save(_ file: URL, isVideo: Bool) async throws {
        switch self {
        case .photos:
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset()
                    .addResource(with: isVideo ? .video : .photo, fileURL: file, options: nil)
            }
        case .folder:
            var stale = false
            guard let bookmark = UserDefaults.standard.data(forKey: "folder") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let name = "Lamsa-\(format.string(from: Date())).\(file.pathExtension)"
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(name))
        }
    }
}

struct LogoView: View {
    var size: CGFloat = 120

    var body: some View {
        ZStack {
            circle(Color(red: 1.0, green: 0.62, blue: 0.11), x: 0, y: -0.14)
            circle(Color(red: 0.95, green: 0.27, blue: 0.36), x: -0.13, y: 0.10)
            circle(Color(red: 0.10, green: 0.72, blue: 0.70), x: 0.13, y: 0.10)
        }
        .frame(width: size, height: size)
        .compositingGroup()
        .environment(\.layoutDirection, .leftToRight)
    }

    private func circle(_ color: Color, x: CGFloat, y: CGFloat) -> some View {
        Circle().fill(color)
            .frame(width: size * 0.62, height: size * 0.62)
            .offset(x: size * x, y: size * y)
            .blendMode(.screen)
    }
}

struct RootView: View {
    @StateObject private var model = EditorModel()
    @AppStorage("lang") private var language = L.code
    @State private var settings = false
    @State private var splash = true
    @State private var shown = false

    var body: some View {
        ZStack {
            EditorView(model: model) { settings = true }
                .id(language)
                .localized()
            if splash {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 16) {
                        LogoView()
                            .rotationEffect(.degrees(shown ? 0 : -90))
                        Text(tr("لمسة", "Lamsa")).font(.largeTitle.bold())
                    }
                    .scaleEffect(shown ? 1 : 0.6)
                    .opacity(shown ? 1 : 0)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $settings) { SettingsSheet(model: model) }
        .task {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.7)) { shown = true }
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeOut(duration: 0.35)) { splash = false }
        }
    }
}

struct SettingsSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lang") private var language = L.code
    @AppStorage("destination") private var destination = SaveDestination.photos.rawValue
    @AppStorage("folderName") private var folderName = ""
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("اللغة", "Language")) {
                    Picker(tr("اللغة", "Language"), selection: $language) {
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    }
                    .pickerStyle(.segmented)
                }
                Section(tr("مسار الحفظ", "Save location")) {
                    Picker(tr("احفظ في", "Save to"), selection: $destination) {
                        Text(tr("الصور", "Photos")).tag(SaveDestination.photos.rawValue)
                        Text(tr("مجلد", "Folder")).tag(SaveDestination.folder.rawValue)
                    }
                    if destination == SaveDestination.folder.rawValue {
                        Button(folderName.isEmpty ? tr("اختار مجلد", "Choose folder") : folderName) {
                            picking = true
                        }
                    }
                }
                Section(tr("التصدير الافتراضي", "Default export")) {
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
                }
            }
            .navigationTitle(tr("الإعدادات", "Settings"))
            .toolbar {
                Button(tr("تم", "Done")) { dismiss() }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result {
                    SaveDestination.setFolder(url)
                    folderName = url.lastPathComponent
                }
            }
        }
        .localized()
        .id(language)
    }
}
