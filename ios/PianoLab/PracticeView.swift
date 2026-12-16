import SwiftUI
import WebKit
import AVFAudio
import UniformTypeIdentifiers

struct PracticeView: View {
    let project: ScoreProject?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var player = PracticePlayer()
    @State private var reference = false
    @State private var information = false
    private var scoreURL: URL {
        project?.scoreURL ?? Bundle.main.url(forResource: "demo", withExtension: "musicxml", subdirectory: "Web")!
    }

    var body: some View {
        VStack(spacing: 0) {
            ScoreSurface(player: player, scoreURL: scoreURL)
                .overlay {
                    if let error = player.loadError {
                        ContentUnavailableView("无法打开曲谱", systemImage: "music.note", description: Text(error))
                            .background(.background)
                    } else if !player.ready {
                        ProgressView("正在排谱…").frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
                    }
                }
            Divider()
            PlaybackBar(player: player)
                .padding(.horizontal, sizeClass == .compact ? 12 : 24).padding(.vertical, 6)
            if player.mode == "practice" {
                PianoKeyboard(player: player)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Picker("模式", selection: Binding(get: { player.mode }, set: { player.send("mode", $0) })) {
                    Text("练习").tag("practice")
                    Text("表演").tag("performance")
                }
                .pickerStyle(.segmented).frame(width: 144).disabled(!player.ready)
            }
            if project != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("原谱") {
                        player.pause()
                        reference = true
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("曲谱信息", systemImage: "info.circle") { information = true }
                    ShareLink(item: scoreURL) { Label("导出 MusicXML", systemImage: "music.note.list") }
                    if let midi = player.midi {
                        ShareLink(item: midi, preview: SharePreview("score.mid")) {
                            Label("导出 MIDI", systemImage: "pianokeys")
                        }
                    }
                } label: { Label("更多", systemImage: "ellipsis") }
            }
        }
        .sheet(isPresented: $reference) {
            if let project { ReferenceView(project: project) }
        }
        .alert("曲谱信息", isPresented: $information) {
            Button("好", role: .cancel) {}
        } message: { Text(player.info) }
        .alert("钢琴播放", isPresented: Binding(get: { player.error != nil }, set: { if !$0 { player.error = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(player.error ?? "") }
        .onChange(of: scenePhase) { _, phase in if phase != .active { player.pause() } }
        .onDisappear { player.pause() }
    }
}

private struct PlaybackBar: View {
    let player: PracticePlayer
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: 8) {
            Button("回到开头", systemImage: "backward.end.fill") { player.send("rewind") }
                .frame(minWidth: 44, minHeight: 44)
            Button { player.send("play") } label: {
                Group {
                    if player.busy { ProgressView() }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill") }
                }.font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            .keyboardShortcut(.space, modifiers: [])
            .buttonStyle(.borderedProminent).buttonBorderShape(.circle).controlSize(.mini)
            if sizeClass != .compact { time(player.time) }
            Slider(value: Binding(get: { player.time }, set: { value in
                player.time = value
                player.send("seek", value)
            }), in: 0...max(player.duration, 0.01)) { Text("播放进度") }
            if sizeClass != .compact { time(player.duration) }
            Menu {
                Picker("播放速度", selection: Binding(get: { player.rate }, set: { value in
                    player.rate = value
                    player.send("speed", value)
                })) {
                    ForEach([0.5, 0.75, 1.0, 1.25], id: \.self) { rate in
                        Text("\(rate.formatted())×").tag(rate)
                    }
                }
            } label: {
                Text("\(player.rate.formatted())×").font(.headline.monospacedDigit())
                    .frame(minWidth: 48, minHeight: 44)
            }.accessibilityLabel("播放速度")
            if sizeClass != .compact { Divider().frame(height: 24) }
            Button("上一页", systemImage: "chevron.left") { player.send("turnPage", -1) }
                .keyboardShortcut(.leftArrow, modifiers: []).disabled(player.page <= 1)
                .frame(minWidth: 44, minHeight: 44)
            Text("\(player.page) / \(player.pages)").font(.subheadline.monospacedDigit()).fixedSize()
                .accessibilityLabel("第 \(player.page) 页，共 \(player.pages) 页")
            Button("下一页", systemImage: "chevron.right") { player.send("turnPage", 1) }
                .keyboardShortcut(.rightArrow, modifiers: []).disabled(player.page >= player.pages)
                .frame(minWidth: 44, minHeight: 44)
        }
        .labelStyle(.iconOnly).disabled(!player.ready)
    }

    private func time(_ value: Double) -> some View {
        Text(String(format: "%d:%02d", Int(value)/60, Int(value)%60))
            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
    }
}

private struct PianoKeyboard: View {
    let player: PracticePlayer
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        VStack(spacing: 7) {
            HStack {
                if let focus = player.focus {
                    Text(player.attacks.sorted().map(noteName).joined(separator: " · "))
                        .foregroundStyle(.orange)
                    if !player.sustained.isEmpty {
                        Text("按住 " + player.sustained.sorted().map(noteName).joined(separator: " · "))
                            .foregroundStyle(.cyan)
                    }
                    if player.attacks.isEmpty && player.sustained.isEmpty { Text(noteName(focus)) }
                } else if let pedal = player.pedal {
                    Label(pedal ? "延音踏板踩下" : "延音踏板抬起", systemImage: pedal ? "circle.fill" : "circle")
                } else {
                    Text(player.playing ? "跟随乐谱" : "轻点音符试听")
                }
                Spacer()
                if sizeClass != .compact && player.focus == nil {
                    Label("新按下", systemImage: "circle.fill").foregroundStyle(.orange)
                    Label("按住", systemImage: "circle.fill").foregroundStyle(.cyan)
                }
            }.font(.caption.weight(.medium)).foregroundStyle(.white).lineLimit(1)
            PianoKeys(player: player).frame(height: sizeClass == .compact ? 76 : 108)
                .disabled(!player.ready)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color(white: 0.12).ignoresSafeArea(edges: .bottom))
    }
}

private func noteName(_ midi: Int) -> String {
    ["C","C♯","D","D♯","E","F","F♯","G","G♯","A","A♯","B"][midi % 12] + String(midi / 12 - 1)
}

private struct PianoKeys: UIViewRepresentable {
    let player: PracticePlayer
    func makeUIView(context: Context) -> Keybed {
        let view = Keybed()
        for key in view.keys {
            let midi = key.tag
            key.addAction(UIAction { _ in player.send("press", midi) }, for: .touchDown)
            key.addAction(UIAction { _ in player.send("release", midi) }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
            key.addAction(UIAction { _ in
                player.send("press", midi)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { player.send("release", midi) }
            }, for: .primaryActionTriggered)
        }
        return view
    }
    func updateUIView(_ view: Keybed, context: Context) {
        for key in view.keys {
            key.sounding = player.attacks.contains(key.tag)
            key.held = player.sustained.contains(key.tag)
            key.focusedNote = player.focus == key.tag
            key.paint()
        }
    }
}

private final class Keybed: UIView {
    let keys = (21...108).map { PianoKey($0) }
    override init(frame: CGRect) {
        super.init(frame: frame)
        for key in keys where !key.black { addSubview(key) }
        for key in keys where key.black { addSubview(key) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width / 52
        var x: CGFloat = 0
        for key in keys {
            key.frame = key.black
                ? CGRect(x: x - width * 0.32, y: 0, width: width * 0.64, height: bounds.height * 0.62)
                : CGRect(x: x + 0.4, y: 0, width: width - 0.8, height: bounds.height)
            if !key.black { x += width }
        }
    }
}

private final class PianoKey: UIControl {
    let black: Bool
    var sounding = false
    var held = false
    var focusedNote = false
    let caption = UILabel()
    override var isHighlighted: Bool { didSet { paint() } }
    init(_ midi: Int) {
        black = [1,3,6,8,10].contains(midi % 12)
        super.init(frame: .zero)
        tag = midi
        isAccessibilityElement = true
        accessibilityLabel = noteName(midi)
        accessibilityTraits = .button
        layer.cornerRadius = black ? 3 : 4
        layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        caption.font = .systemFont(ofSize: 9, weight: .medium)
        caption.textAlignment = .center
        addSubview(caption)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        caption.frame = CGRect(x: 0, y: bounds.height - 21, width: bounds.width, height: 16)
    }
    override func accessibilityActivate() -> Bool {
        sendActions(for: .primaryActionTriggered)
        return true
    }
    func paint() {
        backgroundColor = isHighlighted || sounding ? .systemOrange : held ? .systemCyan : black ? UIColor(white: 0.12, alpha: 1) : .white
        caption.textColor = focusedNote ? .black : .darkGray
        caption.text = focusedNote ? "●" : tag % 12 == 0 || tag == 21 ? noteName(tag) : nil
    }
}

private struct MIDIFile: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .midi) { $0.data }.suggestedFileName("score.mid")
    }
}

@Observable
private final class PracticePlayer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    @ObservationIgnored weak var webView: WKWebView?
    var duration = 0.0
    var time = 0.0
    var playing = false
    var busy = false
    var rate = 1.0
    var mode = "practice"
    var page = 1
    var pages = 1
    var pedal: Bool?
    var focus: Int?
    var attacks: [Int] = []
    var sustained: [Int] = []
    var midi: MIDIFile?
    var info = "正在排谱…"
    var error: String?
    var loadError: String?
    var ready: Bool { duration > 0 && loadError == nil }

    func send(_ command: String, _ value: Any = NSNull()) {
        guard ready else { return }
        webView?.callAsyncJavaScript("await window.player[command](value)",
            arguments: ["command": command, "value": value], in: nil, in: .page) { [weak self] result in
            if case .failure(let failure) = result { self?.error = failure.localizedDescription }
        }
    }

    func pause() { send("pause") }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let state = message.body as? [String: Any] else { return }
        if let value = state["time"] as? Double {
            time = value
            playing = state["playing"] as? Bool == true
            busy = state["busy"] as? Bool == true
            pedal = state["pedal"] as? Bool
            focus = state["focus"] as? Int
            attacks = state["attacks"] as? [Int] ?? []
            sustained = state["sustained"] as? [Int] ?? []
        } else if let value = state["page"] as? Int {
            page = value
            pages = state["pages"] as! Int
            mode = state["mode"] as! String
        } else if let value = state["duration"] as? Double {
            duration = value
            let data = Data(base64Encoded: state["midi"] as! String)
            if let data, data.starts(with: [0x4d, 0x54, 0x68, 0x64]) { midi = MIDIFile(data: data) }
            let edition = state["edition"] as? Bool == true
            info = [state["status"] as? String, state["arranger"] as? String,
                    edition ? "根据录音转写，踏板和放键位置为听辨估计。播放与 MIDI 保留触键时差、力度和换踏板间隙。" : "播放采用本地钢琴采样，导出保留原谱节奏和力度。"]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        } else if let message = state["error"] as? String {
            if ready { error = message } else { loadError = message }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.absoluteString == "pianolab://app/index.html" ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadError = error.localizedDescription
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        duration = 0
        rate = 1
        midi = nil
        loadError = nil
        webView.reload()
    }
}

private struct ScoreSurface: UIViewRepresentable {
    let player: PracticePlayer
    let scoreURL: URL
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(ScoreAssets(scoreURL), forURLScheme: "pianolab")
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(player, name: "player")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = player
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.isScrollEnabled = false
        view.scrollView.pinchGestureRecognizer?.isEnabled = false
        player.webView = view
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .default)
                    try session.setActive(true)
                }.value
            } catch { player.error = "无法启用钢琴音频：\(error.localizedDescription)" }
        }
        view.load(URLRequest(url: URL(string: "pianolab://app/index.html")!))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private final class ScoreAssets: NSObject, WKURLSchemeHandler {
    let scoreURL: URL
    init(_ scoreURL: URL) { self.scoreURL = scoreURL }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "app" else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let file: URL?
        switch url.path {
        case "/score.musicxml": file = scoreURL
        case "/index.html", "/app.js", "/vendor/acoustic_grand_piano-mp3.js":
            file = Bundle.main.resourceURL?.appendingPathComponent("Web" + url.path)
        default: file = nil
        }
        guard let file, let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime = ["html":"text/html", "js":"application/javascript", "musicxml":"application/xml"][file.pathExtension]!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
