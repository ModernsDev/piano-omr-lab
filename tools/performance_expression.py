import json
import xml.etree.ElementTree as ET
from bisect import bisect_right


def attacks(root):
    divisions = int(root.findtext("part/measure/attributes/divisions"))
    cursor = seconds = 0
    starts, tempos = [], []
    events = []
    for measure in root.findall("part/measure"):
        step = 60 / (float(measure.find("sound[@tempo]").get("tempo")) * divisions)
        starts.append(cursor)
        tempos.append((seconds, step))
        for item in measure:
            if item.tag == "backup":
                cursor -= int(item.findtext("duration"))
            if item.tag != "note":
                continue
            if item.find("chord") is None:
                onset = cursor
                cursor += int(item.findtext("duration"))
            pitch = item.find("pitch")
            if pitch is None:
                continue
            midi = 12 * (1 + int(pitch.findtext("octave"))) + "C D EF G A B".index(pitch.findtext("step")) + int(pitch.findtext("alter", "0"))
            tick = onset + int(item.get("attack", "0"))
            events.append((tick, midi, round(float(item.get("dynamics")) * .9), item.get("id")))
        seconds += (cursor - starts[-1]) * step
    for tick, midi, velocity, note_id in sorted(events):
        i = bisect_right(starts, tick) - 1
        seconds, step = tempos[i]
        yield seconds + (tick - starts[i]) * step, midi, velocity, note_id


def embed_expression(root):
    misc = root.find("identification/miscellaneous")
    field = misc.find("miscellaneous-field[@name='pianolab-expression-v1']")
    if field is not None:
        return
    parrino = root.findtext("identification/source") == "https://www.youtube.com/watch?v=0GJRdRBfGyA"
    chords = []
    for event in attacks(root):
        if not chords or event[0] - chords[-1][0][0] > .055:
            chords.append([])
        chords[-1].append(event)
    expression = {}
    for chord in chords:
        pitches = [e[1] for e in chord]
        for t, key, velocity, note_id in chord:
            if not note_id or note_id in expression:
                raise ValueError("演奏版每个音符需要唯一的 MusicXML ID")
            melody = key == max(pitches) and key >= 65
            bass = key == min(pitches) and key < 55
            weight = 1 if melody else .70 if bass else .61
            release = .85 if melody else .45
            if parrino:
                if t < 7:
                    weight *= .62
                    release = .44
                elif t < 53.57 or t >= 229.38:
                    release = 1.25 if melody else .95
                elif 107.16 <= t < 144.07:
                    release = 1.05 if melody else .58
            gain = weight * (.88 * (velocity / 127 * 1.13) ** 1.7) ** 1.23
            softness = 1 - min(1, gain)
            expression[note_id] = dict(gain=round(gain, 6), attack=round(.002 + .01 * softness, 7),
                                       trebleDb=round(-13 * softness, 5), release=release)
    field = ET.SubElement(misc, "miscellaneous-field", name="pianolab-expression-v1")
    field.text = json.dumps(expression, separators=(",", ":"))
