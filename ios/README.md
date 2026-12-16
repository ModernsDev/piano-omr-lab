# 曲谱试奏 · iPad

iPadOS 17+。打开内置《溪畔》或已生成的曲谱，直接进入离线练习。点音符试听，切到「表演」可收起琴键。点「原谱」暂停播放并查阅 PDF，关闭后可从原位置继续。

曲谱库、播放控件和琴键使用 SwiftUI 与 UIKit，原谱使用 PDFKit，排谱和钢琴音频通过 WKWebView 运行。

## 从源码运行

在仓库根目录执行以下命令。首次构建需联网下载依赖和音色。

```sh
npm ci
npm run ipad
open ios/PianoLab.xcodeproj
```

在 Xcode 里选择 PianoLab scheme 和 iPad 模拟器，按 ⌘R 运行。修改网页、样例或音色后重新运行 `npm run ipad`，生成的资源位于 `ios/PianoLab/Web/`。

安装到自己的 iPad 时，在 `ios/Config/Signing.local.xcconfig` 填写自己的签名团队和唯一的 Bundle ID。此文件由 Git 忽略。

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = com.example.yourpianolab
```

## 导入已制作的曲谱

每首曲子使用独立目录，放入 `source.pdf` 和已校正的 `score.musicxml`。以曲名作为目录名。首次打包没有 `project.json` 时，脚本使用 `pdfinfo`（macOS 可用 `brew install poppler` 安装）读取页数并生成项目 ID。修订同一首曲子时保留该文件。

```sh
python3 tools/pack_score.py "data/projects/曲名"
```

从 `data/exports/` 将生成的 `.pianolab` 文件隔空投送到 iPad，用「曲谱试奏」打开。也可以放入 iCloud 云盘或通过 Finder 复制到 App 文稿，再点「导入曲谱」选取。曲谱会复制到本机，可离线播放，无需 API Key。同一项目再次导入时，确认更新才会替换本机曲谱和原 PDF。

## 从 PDF 识谱

1. 点击「导入曲谱」，打开 PDF，选择含乐谱的页面，命名并保存到本机。
2. 在「API 设置」填写自己的 OpenAI API Key。密钥保存在本机 Keychain，可随时移除。源码配置的模型为 `gpt-6-astra`，需账号有相应访问权限。
3. 发起识谱后，应用逐页向 OpenAI Responses API 发送页面图片，后续页面还会附上前一页 MusicXML 的末段。这一步需要联网，会产生 API 费用。请只提交有权发送的内容。
4. 识谱中断后可继续，已完成的页面会从本机读取。完成后自动进入练习。点「原谱」可查看和分享所选页面的 PDF，点「⋯」可导出 MusicXML 和 MIDI。
