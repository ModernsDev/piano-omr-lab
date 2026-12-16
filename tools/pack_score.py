import argparse
import json
import math
import subprocess
import tempfile
import time
import uuid
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path


def pack(folder, output):
    pdf, score = folder / "source.pdf", folder / "score.musicxml"
    manifest_path = folder / "project.json"
    if manifest_path.exists():
        project = json.loads(manifest_path.read_text(encoding="utf-8"))
    else:
        info = subprocess.check_output(["pdfinfo", pdf], text=True)
        count = int(next(line.split()[1] for line in info.splitlines() if line.startswith("Pages:")))
        project = dict(id=str(uuid.uuid4()).upper(), name=folder.resolve().name,
                       originalPages=list(range(1, count + 1)), createdAt=time.time() - 978307200)
    name = project["name"].strip()
    pages = project["originalPages"]
    created = project["createdAt"]
    if not name or not pages or not all(type(p) is int and p > 0 for p in pages) or not math.isfinite(created):
        raise ValueError("曲名、页码或创建时间无效")
    metadata = dict(formatVersion=1, id=str(uuid.UUID(project["id"])).upper(), name=name,
                    originalPages=pages, createdAt=created)
    manifest = json.dumps(metadata, ensure_ascii=False, allow_nan=False).encode()
    if len(manifest) > 65536 or not 0 < pdf.stat().st_size <= 128 << 20 or not 0 < score.stat().st_size <= 16 << 20:
        raise ValueError("文件为空或超出曲谱包大小限制")
    root = ET.parse(score).getroot()
    if root.tag != "score-partwise" or root.find("part/measure/note/pitch/step") is None or root.find("part/measure/note/duration") is None:
        raise ValueError("需要含音符的 score-partwise MusicXML")
    output.mkdir(parents=True, exist_ok=True)
    target = output / (name.replace("/", "／").replace(":", "：") + ".pianolab")
    with tempfile.TemporaryDirectory(dir=output) as work:
        archive = Path(work) / "score.zip"
        with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("project.json", manifest)
            z.write(pdf, "source.pdf")
            z.write(score, "score.musicxml")
        if target.exists():
            with zipfile.ZipFile(target) as current:
                if json.loads(current.read("project.json"))["id"] != metadata["id"]:
                    raise ValueError(f"已存在其他同名项目，请指定不同的输出目录：{target}")
        if not manifest_path.exists():
            with manifest_path.open("x", encoding="utf-8") as f:
                json.dump(project, f, ensure_ascii=False, indent=2)
        archive.replace(target)
    print(target)


parser = argparse.ArgumentParser(description="将已识谱的项目打包为 iPad 曲谱文件")
parser.add_argument("projects", nargs="+", type=Path)
parser.add_argument("-o", "--output", type=Path, default=Path(__file__).resolve().parents[1] / "data/exports")
args = parser.parse_args()
for project in args.projects:
    pack(project, args.output)
