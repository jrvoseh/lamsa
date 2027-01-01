import SwiftUI

struct SavedClip: Codable {
    var file: String
    var duration, start, end: Double
}

struct Project: Codable, Identifiable {
    var id: UUID
    var date: Date
    var adjustments: Adjustments
    var photoFile: String?
    var lutFile: String?
    var clips: [SavedClip]
}

// Each project is a folder holding its own copy of the media. Only file names are
// stored, because the app's container path can change between installs.
enum ProjectStore {
    private static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects", isDirectory: true)
    }

    private static func folder(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func url(_ id: UUID, _ file: String) -> URL {
        folder(id).appendingPathComponent(file)
    }

    static func save(id: UUID, adjustments: Adjustments, photo: Data?, clips: [Clip], lutText: String?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder(id), withIntermediateDirectories: true)
        var project = Project(id: id, date: Date(), adjustments: adjustments, clips: [])
        if let photo = photo {
            try photo.write(to: url(id, "photo"))
            project.photoFile = "photo"
        }
        for clip in clips {
            let name = clip.url.lastPathComponent
            if !fm.fileExists(atPath: url(id, name).path) {
                try fm.copyItem(at: clip.url, to: url(id, name))
            }
            project.clips.append(SavedClip(file: name, duration: clip.duration,
                                           start: clip.start, end: clip.end))
        }
        if let text = lutText {
            try text.write(to: url(id, "look.cube"), atomically: true, encoding: .utf8)
            project.lutFile = "look.cube"
        }
        try JSONEncoder().encode(project).write(to: url(id, "project.json"))
    }

    static func list() -> [Project] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { try? Data(contentsOf: $0.appendingPathComponent("project.json")) }
            .compactMap { try? JSONDecoder().decode(Project.self, from: $0) }
            .sorted { $0.date > $1.date }
    }

    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
    }
}

struct ProjectsSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var projects = ProjectStore.list()

    var body: some View {
        List {
            if projects.isEmpty { Text(tr("ما في مشاريع محفوظة", "No saved projects")) }
            ForEach(projects) { project in
                Button {
                    dismiss()
                    Task { await model.open(project) }
                } label: {
                    HStack {
                        Image(systemName: project.photoFile == nil ? "film" : "photo")
                        Text(project.date, style: .date)
                        Text(project.date, style: .time)
                    }
                }
            }
            .onDelete { offsets in
                offsets.forEach { ProjectStore.delete(projects[$0].id) }
                projects.remove(atOffsets: offsets)
            }
        }
    }
}
