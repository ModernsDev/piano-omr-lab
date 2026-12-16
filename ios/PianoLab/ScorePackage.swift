import Foundation
import PDFKit
import ZIPFoundation

final class ScorePackage {
    let project: ScoreProject
    private let staging: URL
    private static let files = FileManager.default

    static func read(_ url: URL) throws -> ScorePackage {
        guard url.isFileURL, url.pathExtension.lowercased() == "pianolab" else { throw Failure.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<ScorePackage, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { source in
            result = Result { try ScorePackage(source) }
        }
        if let error { throw error }
        guard let result else { throw Failure.invalid }
        return try result.get()
    }

    private init(_ url: URL) throws {
        let folder = Self.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try Self.files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let archive = try Archive(url: url, accessMode: .read)
            var limits = ["project.json": 65536, "score.musicxml": 16 << 20, "source.pdf": 128 << 20]
            for entry in archive {
                guard entry.type == .file, let limit = limits.removeValue(forKey: entry.path),
                      entry.uncompressedSize > 0, entry.uncompressedSize <= limit else { throw Failure.invalid }
                let file = folder.appendingPathComponent(entry.path)
                try Data().write(to: file)
                let output = try FileHandle(forWritingTo: file)
                defer { try? output.close() }
                var count = 0
                let crc = try archive.extract(entry) { data in
                    count += data.count
                    guard count <= limit else { throw Failure.invalid }
                    try output.write(contentsOf: data)
                }
                guard crc == entry.checksum, count == entry.uncompressedSize else { throw Failure.invalid }
            }
            guard limits.isEmpty else { throw Failure.invalid }
            let metadata = try Data(contentsOf: folder.appendingPathComponent("project.json"))
            let project = try JSONDecoder().decode(ScoreProject.self, from: metadata)
            guard project.formatVersion == 1 else { throw Failure.version }
            guard !project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !project.originalPages.isEmpty, project.originalPages.allSatisfy({ $0 > 0 }),
                  let pdf = PDFDocument(url: folder.appendingPathComponent("source.pdf")),
                  !pdf.isLocked, pdf.pageCount == project.originalPages.count else { throw Failure.invalid }
            let xml = try Data(contentsOf: folder.appendingPathComponent("score.musicxml"))
            guard ScoreCheck().valid(xml) else { throw Failure.musicXML }
            self.project = project
            staging = folder
        } catch {
            try? Self.files.removeItem(at: folder)
            throw error
        }
    }

    deinit { try? Self.files.removeItem(at: staging) }

    func install(replacing: Bool) throws {
        let destination = project.folder
        try Self.files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if replacing {
            _ = try Self.files.replaceItemAt(destination, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try Self.files.moveItem(at: staging, to: destination)
        }
    }

    private enum Failure: LocalizedError {
        case invalid, version, musicXML
        var errorDescription: String? {
            switch self {
            case .invalid: return "文件损坏、超出大小限制或缺少有效的曲谱和原谱。"
            case .version: return "不支持此曲谱包版本，请更新应用或重新打包。"
            case .musicXML: return "MusicXML 无效或没有可播放的音符。"
            }
        }
    }
}

private final class ScoreCheck: NSObject, XMLParserDelegate {
    private var path: [String] = []
    private var hasPitch = false
    private var hasDuration = false

    func valid(_ data: Data) -> Bool {
        guard let xml = String(data: data, encoding: .utf8), !xml.contains("<!ENTITY") else { return false }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        return parser.parse() && parser.parserError == nil && hasPitch && hasDuration
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(name)
        if path == ["score-partwise", "part", "measure", "note", "pitch", "step"] { hasPitch = true }
        if path == ["score-partwise", "part", "measure", "note", "duration"] { hasDuration = true }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        path.removeLast()
    }
}
