# Piano OMR Lab · 曲谱试奏

Read and play piano scores in a browser or on iPad. Try the included étude, open a MusicXML score, or transcribe sheet music from a PDF.

用一首 16 小节的双手练习曲《溪畔》试奏。点击音符可以从指定位置开始，拖动进度条或切换速度可以反复练习。练习模式下，谱面自动翻页，88 键键盘同步亮起。切换到表演模式后，键盘收起，手动翻页不会打断播放。

## 在电脑上试奏

准备稳定版 Rust、Node.js 22+、npm、Bash 和 curl。在 macOS 或 Linux 下运行以下命令。

```sh
git clone https://github.com/ModernsDev/piano-omr-lab.git
cd piano-omr-lab
npm ci
npm run build
./start.sh
```

打开 [本机播放器](http://127.0.0.1:8765/)，点击播放。首次构建需联网下载依赖和钢琴采样。示例播放无需 API Key、PDF 或识谱引擎。点击「⋯」可导出 MusicXML 和 MIDI。

已有 MusicXML 时，将未压缩的 `score-partwise` 文件放到 `data/score.musicxml`，点击「打开本地曲谱」。服务启动时会创建 `data/`，其中的文件可通过本机的 `/data/` 路径访问。请勿将此服务直接开放到公网。

## 在本机识别 PDF

网页版通过 Audiveris 处理整份 PDF。请先移除封面和不含乐谱的页面。识谱需要 Python 3，在 Apple Silicon Mac 上可运行 `tools/setup.sh` 安装引擎、英语 OCR 模型并构建网页。其他平台请自行安装 [Audiveris](https://github.com/Audiveris/audiveris)，将 `AUDIVERIS_BIN` 指向可执行文件，`TESSDATA_PREFIX` 指向含有 [eng.traineddata](https://github.com/tesseract-ocr/tessdata/tree/4.1.0) 的目录。

识谱成功后会覆盖同名输出，请先另存需要保留的曲谱。将自己的 PDF 放到 `data/source.pdf`，在项目根目录运行以下命令。

```sh
tools/recognize.sh
```

在运行中的播放器打开 [本地曲谱](http://127.0.0.1:8765/?score=local)。识谱会生成 `data/score.musicxml`、`data/score.mxl` 和结构统计 `data/metrics.json`。也可在启动服务前配置好上述环境变量，通过以下接口异步识谱。

```sh
curl -X POST http://127.0.0.1:8765/api/recognize
curl http://127.0.0.1:8765/api/status
```

状态为 `ready` 后刷新播放器。若返回 `error`，查看 `data/recognition.log`。同一服务已有任务时，新的请求返回 HTTP 409。

识别后请对照原谱检查音高、节奏、速度和反复记号。Swing、延长记号与踏板的演奏效果可能与原谱有差异。

## iPad

[iPadOS 17+ 工程](ios/README.md) 支持离线试奏、PDF 选页、逐页识别和本机项目管理。只有主动发起 AI 识谱时，应用才会把选中页面的图片和上一页的部分识谱结果发送至 OpenAI，并产生 API 用量费用。

## 开源许可

项目源码和原创示例采用 [MIT 许可证](LICENSE)。外部依赖与音色遵循各自的许可。浏览器使用 [Verovio](https://github.com/rism-digital/verovio) 排谱、[@tonejs/midi](https://github.com/Tonejs/Midi) 解析 MIDI、[soundfont-player](https://github.com/danigb/soundfont-player) 播放 [MusyngKite 钢琴采样](https://github.com/gleitz/midi-js-soundfonts)。仓库不包含 Audiveris 二进制、钢琴采样、用户 PDF 或识谱结果。
