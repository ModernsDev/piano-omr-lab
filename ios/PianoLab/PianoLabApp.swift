import SwiftUI
import UniformTypeIdentifiers
import PDFKit

@main
struct PianoLabApp: App {
    var body: some Scene {
        WindowGroup { ProjectLibrary() }
    }
}


struct ScoreProject: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    let originalPages: [Int]
    let createdAt: Date
    var formatVersion: Int?
    var folder: URL { projectRoot.appendingPathComponent(id.uuidString, isDirectory: true) }
    var pdfURL: URL { folder.appendingPathComponent("source.pdf") }
    var scoreURL: URL { folder.appendingPathComponent("score.musicxml") }
    var isReady: Bool { FileManager.default.fileExists(atPath: scoreURL.path) }
}

private var projectRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Projects", isDirectory: true)
}

private struct PDFImport: Identifiable {
    let id = UUID()
    let name: String
    let document: PDFDocument
}

private struct ProjectLibrary: View {
    private enum Route: Hashable {
        case demo, project(ScoreProject)
    }

    @State private var path: [Route] = []
    @State private var readingPackage = false
    @State private var update: ScorePackage?
    @State private var projects: [ScoreProject] = []
    @State private var importing = false
    @State private var showingSettings = false
    @State private var draft: PDFImport?
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(projects) { project in
                    NavigationLink(value: Route.project(project)) {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(project.name).font(.headline)
                                Text(project.isReady ? "练习" : "待识谱 · \(project.originalPages.count) 页")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }.padding(.vertical, 6)
                        } icon: {
                            Image(systemName: project.isReady ? "pianokeys" : "music.note.list").font(.title2)
                        }
                    }
                }
                Section("内置示例") {
                    NavigationLink(value: Route.demo) {
                        Label("溪畔 · Brookside", systemImage: "pianokeys").padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("我的曲谱")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("API 设置", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("导入曲谱", systemImage: "plus") { importing = true }
                }
            }
            .disabled(readingPackage)
            .overlay {
                if readingPackage {
                    ProgressView("正在导入曲谱…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .demo:
                    PracticeView(project: nil)
                        .navigationTitle("溪畔 · Brookside").navigationBarTitleDisplayMode(.inline)
                case .project(let project):
                    ImportedProjectView(project: project)
                        .navigationTitle(project.name).navigationBarTitleDisplayMode(.inline)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, UTType(exportedAs: "dev.moderns.pianolab.score")]) { result in
                do {
                    let url = try result.get()
                    if url.pathExtension.lowercased() == "pianolab" {
                        openPackage(url)
                        return
                    }
                    let accessible = url.startAccessingSecurityScopedResource()
                    defer { if accessible { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
                        throw ImportFailure.invalidPDF
                    }
                    draft = PDFImport(name: url.deletingPathExtension().lastPathComponent, document: document)
                } catch { self.error = "无法打开 PDF：\(error.localizedDescription)" }
            }
            .sheet(item: $draft) { item in
                PDFPageSelection(draft: item) { project in
                    projects.insert(project, at: 0)
                    draft = nil
                    path = [.project(project)]
                }
            }
            .onAppear { loadProjects() }
            .onOpenURL(perform: openPackage)
            .alert("更新曲谱？", isPresented: Binding(get: { update != nil }, set: { if !$0 { update = nil } }), presenting: update) { package in
                Button("取消", role: .cancel) {}
                Button("更新", role: .destructive) { install(package, replacing: true) }
            } message: { package in
                let current = projects.first { $0.id == package.project.id }?.name ?? package.project.name
                Text("将用《\(package.project.name)》替换本机的《\(current)》及其原 PDF。")
            }
            .sheet(isPresented: $showingSettings) { APISettingsView() }
            .alert("曲谱项目", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好的", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func openPackage(_ url: URL) {
        guard !readingPackage, update == nil, draft == nil else {
            error = "请完成当前导入后再打开另一份曲谱。"
            return
        }
        path = []
        showingSettings = false
        importing = false
        readingPackage = true
        Task {
            defer { readingPackage = false }
            do {
                let package = try await Task.detached(priority: .userInitiated) { try ScorePackage.read(url) }.value
                if FileManager.default.fileExists(atPath: package.project.folder.path) {
                    update = package
                } else {
                    install(package, replacing: false)
                }
            } catch { self.error = "无法导入曲谱：\(error.localizedDescription)" }
        }
    }

    private func install(_ package: ScorePackage, replacing: Bool) {
        do {
            try package.install(replacing: replacing)
            let project = package.project
            projects.removeAll { $0.id == project.id }
            projects.insert(project, at: 0)
            path = [.project(project)]
        } catch { self.error = "无法保存曲谱：\(error.localizedDescription)" }
    }

    private func loadProjects() {
        do {
            try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)
            let folders = try FileManager.default.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil)
            projects = try folders.filter { !$0.lastPathComponent.hasPrefix(".") }.map {
                try JSONDecoder().decode(ScoreProject.self, from: Data(contentsOf: $0.appendingPathComponent("project.json")))
            }.sorted { $0.createdAt > $1.createdAt }
        } catch { self.error = "无法读取已保存的项目：\(error.localizedDescription)" }
    }
}

private enum ImportFailure: LocalizedError {
    case invalidPDF, saveFailed
    var errorDescription: String? {
        switch self {
        case .invalidPDF: return "文件不是可读取的 PDF，或文件已加密。"
        case .saveFailed: return "无法保存所选页面，请重试。"
        }
    }
}

private struct PDFPageSelection: View {
    let draft: PDFImport
    let onCreate: (ScoreProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selected: Set<Int>
    @State private var error: String?
    @State private var saving = false

    init(draft: PDFImport, onCreate: @escaping (ScoreProject) -> Void) {
        self.draft = draft
        self.onCreate = onCreate
        _name = State(initialValue: draft.name)
        _selected = State(initialValue: Set(0..<draft.document.pageCount))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("项目名称", text: $name).textFieldStyle(.roundedBorder)
                HStack {
                    Text("已选 \(selected.count) / \(draft.document.pageCount) 页").foregroundStyle(.secondary)
                    Spacer()
                    Button("全选") { selected = Set(0..<draft.document.pageCount) }
                    Button("清空") { selected.removeAll() }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 16) {
                        ForEach(0..<draft.document.pageCount, id: \.self) { index in
                            Button {
                                if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
                            } label: {
                                VStack(spacing: 8) {
                                    if let page = draft.document.page(at: index) {
                                        Image(uiImage: page.thumbnail(of: CGSize(width: 240, height: 320), for: .cropBox))
                                            .resizable().scaledToFit().frame(height: 180)
                                    }
                                    Label("第 \(index + 1) 页", systemImage: selected.contains(index) ? "checkmark.circle.fill" : "circle")
                                }.padding(10).frame(maxWidth: .infinity)
                                    .background(selected.contains(index) ? Color.green.opacity(0.1) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected.contains(index) ? Color.green : Color.gray.opacity(0.2)))
                            }.buttonStyle(.plain).accessibilityLabel("第 \(index + 1) 页，\(selected.contains(index) ? "已选择" : "未选择")")
                        }
                    }
                }
                Text("只保存选中的页面。创建项目后可通过 OpenAI 识别，生成可播放曲谱。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(saving ? "正在保存…" : "创建曲谱项目") { createProject() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(selected.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
            }.padding(24)
                .navigationTitle("选择乐谱页面").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
                .alert("无法创建项目", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好的", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }.interactiveDismissDisabled(saving)
    }

    private func createProject() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty, !title.isEmpty, !saving else { return }
        saving = true
        let indices = selected.sorted()
        let project = ScoreProject(id: UUID(), name: title, originalPages: indices.map { $0 + 1 }, createdAt: Date())
        do {
            let document = PDFDocument()
            for index in indices {
                guard let page = draft.document.page(at: index)?.copy() as? PDFPage else { throw ImportFailure.invalidPDF }
                document.insert(page, at: document.pageCount)
            }
            try FileManager.default.createDirectory(at: project.folder, withIntermediateDirectories: true)
            guard document.write(to: project.pdfURL) else { throw ImportFailure.saveFailed }
            try JSONEncoder().encode(project).write(to: project.folder.appendingPathComponent("project.json"), options: .atomic)
            onCreate(project)
        } catch {
            try? FileManager.default.removeItem(at: project.folder)
            self.error = error.localizedDescription
        }
        saving = false
    }
}

private struct ImportedProjectView: View {
    let project: ScoreProject
    @Environment(\.scenePhase) private var scenePhase
    @State private var ready: Bool
    @State private var showingReference = false
    @State private var error: String?
    @State private var progress = ""
    @State private var job: Task<Void, Never>?
    @State private var showingSettings = false

    init(project: ScoreProject) {
        self.project = project
        _ready = State(initialValue: project.isReady)
    }

    var body: some View {
        if ready {
            PracticeView(project: project)
        } else {
            ContentUnavailableView {
                Label(job == nil ? "待识谱" : progress, systemImage: "music.note.list")
            } description: {
                Text("生成曲谱后即可离线练习。识谱会将所选的 \(project.originalPages.count) 页发送至 OpenAI，并产生 API 费用。")
            } actions: {
                if let error { Text(error).foregroundStyle(.red) }
                if job != nil {
                    ProgressView()
                    Button("暂停识别") { job?.cancel() }
                } else {
                    Button("生成曲谱") { recognize() }.buttonStyle(.borderedProminent)
                    Button("API 设置") { showingSettings = true }
                }
            }
            .toolbar {
                Button("原谱") { showingReference = true }
            }
            .sheet(isPresented: $showingReference) { ReferenceView(project: project) }
            .sheet(isPresented: $showingSettings) { APISettingsView() }
            .onDisappear { job?.cancel(); UIApplication.shared.isIdleTimerDisabled = false }
            .onChange(of: scenePhase) { _, phase in if phase == .background { job?.cancel() } }
        }
    }

    private func recognize() {
        guard job == nil else { return }
        error = nil
        do {
            guard let key = try OpenAIKeyStore.read(), !key.isEmpty else { showingSettings = true; return }
            progress = "正在准备页面…"
            UIApplication.shared.isIdleTimerDisabled = true
            job = Task { @MainActor in
                defer { job = nil; UIApplication.shared.isIdleTimerDisabled = false }
                do {
                    _ = try await OpenAIRecognition.recognize(pdfURL: project.pdfURL, originalPages: project.originalPages, outputDirectory: project.folder, apiKey: key) { progress = $0 }
                    try Task.checkCancellation()
                    ready = true
                } catch {
                    if Task.isCancelled { self.error = "识别已暂停，已完成的页面已保存。点“生成曲谱”可继续。" }
                    else { self.error = error.localizedDescription }
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct ReferenceView: View {
    let project: ScoreProject
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var index = 0
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    PDFPages(document: document)
                        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged)) { note in
                            guard let view = note.object as? PDFView, view.document === document,
                                  let page = view.currentPage else { return }
                            index = document.index(for: page)
                        }
                } else if loading {
                    ProgressView("正在打开原谱…")
                } else {
                    ContentUnavailableView("无法读取原谱", systemImage: "doc.questionmark")
                }
            }
            .navigationTitle(document == nil ? "原谱" : "原谱 · 第 \(project.originalPages[index]) 页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: project.pdfURL).disabled(document == nil)
                }
            }
        }
        .onAppear {
            if let pdf = PDFDocument(url: project.pdfURL), !pdf.isLocked,
               pdf.pageCount == project.originalPages.count, pdf.pageCount > 0 { document = pdf }
            loading = false
        }
    }
}

private struct PDFPages: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
