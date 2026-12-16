"""Unpack Audiveris output unchanged; record structural counts, not accuracy."""
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    container = ET.fromstring(archive.read('META-INF/container.xml'))
    score_path = next(e.attrib['full-path'] for e in container.iter() if e.tag.split('}')[-1] == 'rootfile')
    xml = archive.read(score_path)
root = ET.fromstring(xml)
assert root.tag == 'score-partwise', 'Expected score-partwise MusicXML'
notes = root.findall('.//note')
pitched = [n for n in notes if n.find('pitch') is not None]
assert pitched, 'No pitched notes recognized'
Path('data/score.musicxml.tmp').write_bytes(xml)
Path('data/score.musicxml.tmp').replace('data/score.musicxml')
stats = {
    'engine': 'Audiveris',
    'parts': len(root.findall('part')), 'measures': len(root.findall('.//measure')),
    'pitched_notes': len(pitched), 'rests': sum(n.find('rest') is not None for n in notes),
    'tempo_markings': [s.get('tempo') for s in root.findall('.//sound') if s.get('tempo')],
    'octave_shifts': len(root.findall('.//octave-shift')),
    'manually_corrected': False,
}
Path('data/metrics.json').write_text(json.dumps(stats, indent=2)+'\n')
print(json.dumps(stats, ensure_ascii=False))
