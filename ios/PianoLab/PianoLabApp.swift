import SwiftUI
import WebKit
import AVFAudio
import UniformTypeIdentifiers
import PDFKit

@main
struct PianoLabApp: App {
    var body: some Scene {
        WindowGroup { ProjectLibrary().preferredColorScheme(.light).tint(Color(red: 0.16, green: 0.31, blue: 0.24)) }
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
    private let columns = [GridItem(.adaptive(minimum: 280), spacing: 20)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("我的曲谱").font(.largeTitle.bold())
                            Text("导入 .pianolab 直接播放，或从 PDF 识谱。").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { showingSettings = true } label: { Label("API 设置", systemImage: "gearshape") }.buttonStyle(.bordered).controlSize(.large)
                        Button { importing = true } label: {
                            Label("导入曲谱", systemImage: "plus")
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                        NavigationLink(value: Route.demo) {
                            projectCard("溪畔 · Brookside", detail: "内置示例 · 离线播放", symbol: "music.note.list")
                        }.buttonStyle(.plain)
                        ForEach(projects) { project in
                            NavigationLink(value: Route.project(project)) {
                                projectCard(project.name, detail: "\(project.originalPages.count) 页 · \(project.isReady ? "可播放" : "待识谱")", symbol: "doc.richtext")
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(32)
            }
            .background(Color(red: 0.95, green: 0.96, blue: 0.94))
            .toolbar(.hidden, for: .navigationBar)
            .disabled(readingPackage)
            .overlay {
                if readingPackage {
                    ProgressView("正在导入曲谱…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .demo:
                    PianoView().modifier(ScoreBackNavigation()).navigationTitle("溪畔 · Brookside")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.visible, for: .navigationBar)
                case .project(let project):
                    ImportedProjectView(project: project)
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

    private func projectCard(_ name: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(Color(red: 0.16, green: 0.31, blue: 0.24))
            Text(name).font(.title3.bold()).lineLimit(2).frame(height: 52, alignment: .topLeading)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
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
                                    .background(selected.contains(index) ? Color.green.opacity(0.1) : Color.white, in: RoundedRectangle(cornerRadius: 12))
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
    @State private var page = 0
    @State private var document: PDFDocument?
    @State private var ready = false
    @State private var error: String?
    @State private var progress = ""
    @State private var job: Task<Void, Never>?
    @State private var showingSettings = false

    var body: some View {
        Group {
            if ready { PianoView(project: project) }
            else {
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(job == nil ? "待识谱" : progress).font(.headline)
                            Text("所选页面将直接发送至 OpenAI，使用 GPT-6 Astra 识谱。生成后可离线播放。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if job != nil {
                            ProgressView()
                            Button("暂停识别") { job?.cancel() }.buttonStyle(.bordered)
                        } else {
                            Button("API 设置") { showingSettings = true }.buttonStyle(.bordered)
                            Button("生成曲谱") { recognize() }.buttonStyle(.borderedProminent).disabled(document == nil)
                        }
                    }.padding(.horizontal, 24)
                    if let error { Text(error).font(.subheadline).foregroundStyle(.red).padding(.horizontal, 24) }
                    if let document {
                        PDFSinglePage(document: document, index: page)
                        HStack(spacing: 24) {
                            Button { page -= 1 } label: { Label("上一页", systemImage: "chevron.left") }.disabled(page == 0)
                            Text("\(page + 1) / \(document.pageCount) · 原 PDF 第 \(project.originalPages[page]) 页").monospacedDigit()
                            Button { page += 1 } label: { Label("下一页", systemImage: "chevron.right") }.disabled(page + 1 >= document.pageCount)
                        }.buttonStyle(.bordered).padding(.bottom)
                    } else { ContentUnavailableView("无法读取项目 PDF", systemImage: "doc.questionmark", description: Text("请返回重新导入。")) }
                }
            }
        }.modifier(ScoreBackNavigation()).navigationTitle(project.name).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .sheet(isPresented: $showingSettings) { APISettingsView() }
            .onAppear {
                ready = project.isReady
                if let loaded = PDFDocument(url: project.pdfURL), loaded.pageCount == project.originalPages.count, loaded.pageCount > 0 { document = loaded }
            }
            .onDisappear { job?.cancel(); UIApplication.shared.isIdleTimerDisabled = false }
            .onChange(of: scenePhase) { _, phase in if phase == .background { job?.cancel() } }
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

private struct PDFSinglePage: UIViewRepresentable {
    let document: PDFDocument
    let index: Int
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.autoScales = true
        view.backgroundColor = UIColor.secondarySystemBackground
        view.document = document
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if let page = document.page(at: index), view.currentPage !== page { view.go(to: page) }
        view.autoScales = true
    }
}

private struct ScoreBackNavigation: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        content.navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                            Text("返回曲谱")
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("返回曲谱列表")
                }
            }
    }
}

struct PianoView: UIViewControllerRepresentable {
    var project: ScoreProject? = nil
    func makeUIViewController(context: Context) -> PianoController { PianoController(project: project) }
    func updateUIViewController(_ controller: PianoController, context: Context) {}
}

final class PianoController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private var webView: WKWebView!
    private let assets = BundleAssets()
    private var observer: NSObjectProtocol?
    private let project: ScoreProject?
    init(project: ScoreProject? = nil) { self.project = project; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(project:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.95, green: 0.96, blue: 0.94, alpha: 1)
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(assets, forURLScheme: "pianolab")
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        if let project {
            let config: [String: Any] = ["title": project.name, "badge": project.formatVersion == nil ? "AI 识谱" : "导入曲谱", "scoreURL": "/projects/\(project.id.uuidString)/score.musicxml", "pdfURL": "/projects/\(project.id.uuidString)/source.pdf", "pages": project.originalPages]
            if let data = try? JSONSerialization.data(withJSONObject: config), let json = String(data: data, encoding: .utf8) {
                configuration.userContentController.addUserScript(WKUserScript(source: "window.pianoLabProject = \(json);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
        }
        configuration.userContentController.add(MIDIMessageHandler(owner: self), name: "exportMIDI")
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { showError("无法启用钢琴音频：\(error.localizedDescription)") }
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.webView.evaluateJavaScript("window.pianoLabPause?.()", completionHandler: nil)
        }
        webView.load(URLRequest(url: URL(string: "pianolab://app/index.html")!))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        webView.evaluateJavaScript("window.pianoLabPause?.()", completionHandler: nil)
    }

    private func shareFile(_ requestedURL: URL) {
        guard requestedURL.scheme == "pianolab", requestedURL.host == "app",
              let source = assets.fileURL(for: requestedURL) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: url)
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = view
            share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 12, width: 1, height: 1)
            share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: folder) }
            present(share, animated: true)
        } catch { showError("无法导出文件：\(error.localizedDescription)") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            shareFile(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(navigationAction.request.url?.scheme == "pianolab" ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { shareFile(url) }
        return nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { showError(error.localizedDescription) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
    private func showError(_ message: String) {
        let alert = UIAlertController(title: "曲谱试奏", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        DispatchQueue.main.async { [weak self] in self?.present(alert, animated: true) }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}

private final class MIDIMessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: PianoController?
    init(owner: PianoController) { self.owner = owner }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let text = message.body as? String, let data = Data(base64Encoded: text), data.starts(with: [0x4d, 0x54, 0x68, 0x64]) else { return }
        owner?.exportMIDI(data)
    }
}

extension PianoController {
    fileprivate func exportMIDI(_ data: Data) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("score.mid")
            try data.write(to: url)
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = view
            share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: 12, width: 1, height: 1)
            share.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: folder) }
            present(share, animated: true)
        } catch { showError("无法导出 MIDI：\(error.localizedDescription)") }
    }
}

final class BundleAssets: NSObject, WKURLSchemeHandler {
    func fileURL(for url: URL) -> URL? {
        guard url.host == "app" else { return nil }
        let root: URL
        let path: String
        if url.path.hasPrefix("/projects/") {
            root = projectRoot
            path = String(url.path.dropFirst("/projects/".count))
        } else {
            guard let resources = Bundle.main.resourceURL else { return nil }
            root = resources.appendingPathComponent("Web", isDirectory: true)
            path = url.path
        }
        // iPad resolves /private/var to /var; normalize both sides before containment checks.
        let normalizedRoot = root.standardizedFileURL
        let file = normalizedRoot.appendingPathComponent(path).standardizedFileURL
        return file.path.hasPrefix(normalizedRoot.path + "/") ? file : nil
    }
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let file = fileURL(for: url), let data = try? Data(contentsOf: file) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let types = ["html":"text/html", "js":"application/javascript", "css":"text/css", "musicxml":"application/xml", "json":"application/json", "wasm":"application/wasm", "pdf":"application/pdf"]
        let mime = types[file.pathExtension] ?? UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}
