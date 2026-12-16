use serde::Deserialize;
use serde_json::{json, Value};
use std::{
    collections::{BTreeSet, HashSet},
    fs,
};
use xmltree::{Element, XMLNode};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Markers {
    tempos: Vec<Tempo>,
    octave_spans: Vec<Span>,
    #[serde(default)]
    other_markings: Vec<Value>,
    #[serde(default)]
    uncertainties: Vec<Value>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Tempo {
    measure: u32,
    beat: f64,
    bpm: f64,
    evidence: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Anchor {
    measure: u32,
    note_index: usize,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Span {
    staff: u32,
    start: Anchor,
    end: Anchor,
    semitones: i32,
    evidence: String,
}
fn txt(e: &Element, n: &str) -> Option<String> {
    e.get_child(n)?.get_text().map(|x| x.to_string())
}
fn num(e: &Element, n: &str, default: f64) -> Result<f64, String> {
    match txt(e, n) {
        Some(s) => s.parse().map_err(|_| format!("invalid {n}")),
        None => Ok(default),
    }
}
fn el(name: &str, text: Option<String>) -> Element {
    let mut e = Element::new(name);
    if let Some(t) = text {
        e.children.push(XMLNode::Text(t));
    }
    e
}
fn put(e: &mut Element, name: &str, value: String) {
    if let Some(c) = e.get_mut_child(name) {
        c.children = vec![XMLNode::Text(value)];
    } else {
        e.children.push(XMLNode::Element(el(name, Some(value))));
    }
}
fn has(e: &Element, name: &str) -> bool {
    e.name == name
        || e.children
            .iter()
            .filter_map(XMLNode::as_element)
            .any(|x| has(x, name))
}
#[derive(Clone)]
struct Note {
    mi: usize,
    ci: usize,
    measure: u32,
    staff: u32,
    group: usize,
    onset: f64,
    end: f64,
    div: f64,
    octave: i32,
    multiple_voices: bool,
}
fn scan(root: &Element) -> Result<Vec<Note>, String> {
    let parts: Vec<_> = root
        .children
        .iter()
        .filter_map(XMLNode::as_element)
        .filter(|e| e.name == "part")
        .collect();
    if parts.len() != 1 {
        return Err("expected exactly one part".into());
    }
    let mut out = vec![];
    let mut div = 1.;
    let mut seen = BTreeSet::new();
    for (mi, node) in parts[0].children.iter().enumerate() {
        let Some(m) = node.as_element().filter(|e| e.name == "measure") else {
            continue;
        };
        let measure: u32 = m
            .attributes
            .get("number")
            .ok_or("missing measure number")?
            .parse()
            .map_err(|_| "non-numeric measure")?;
        if !seen.insert(measure) {
            return Err("duplicate measure".into());
        }
        let mut pos = 0.;
        let mut onset = 0.;
        let mut groups = std::collections::HashMap::<u32, usize>::new();
        let mut voices = std::collections::HashMap::<u32, HashSet<String>>::new();
        for (ci, node) in m.children.iter().enumerate() {
            let Some(e) = node.as_element() else { continue };
            match e.name.as_str() {
                "attributes" => {
                    div = num(e, "divisions", div)?;
                    if div <= 0. {
                        return Err("invalid divisions".into());
                    }
                }
                "backup" => pos -= num(e, "duration", 0.)?,
                "forward" => pos += num(e, "duration", 0.)?,
                "note" => {
                    let staff = num(e, "staff", 1.)? as u32;
                    let chord = e.get_child("chord").is_some();
                    let dur = num(e, "duration", 0.)?;
                    if !chord {
                        onset = pos;
                        pos += dur;
                    }
                    voices
                        .entry(staff)
                        .or_default()
                        .insert(txt(e, "voice").unwrap_or_else(|| "1".into()));
                    if let Some(p) = e.get_child("pitch") {
                        let group = groups.entry(staff).or_default();
                        if !chord {
                            *group += 1;
                        }
                        if *group == 0 {
                            return Err("orphan chord note".into());
                        }
                        let octave = txt(p, "octave")
                            .ok_or("missing octave")?
                            .parse()
                            .map_err(|_| "invalid octave")?;
                        out.push(Note {
                            mi,
                            ci,
                            measure,
                            staff,
                            group: *group,
                            onset,
                            end: onset + dur,
                            div,
                            octave,
                            multiple_voices: false,
                        });
                    }
                }
                _ => {}
            }
        }
        for note in out.iter_mut().filter(|n| n.mi == mi) {
            note.multiple_voices = voices.get(&note.staff).is_some_and(|v| v.len() > 1);
        }
    }
    Ok(out)
}
fn direction(kind: &str, offset: f64, staff: Option<u32>, bpm: Option<f64>) -> Element {
    let mut d = el("direction", None);
    let mut dt = el("direction-type", None);
    if let Some(b) = bpm {
        let mut met = el("metronome", None);
        met.children
            .push(XMLNode::Element(el("beat-unit", Some("quarter".into()))));
        met.children
            .push(XMLNode::Element(el("per-minute", Some(b.to_string()))));
        dt.children.push(XMLNode::Element(met));
    } else {
        let mut shift = el("octave-shift", None);
        shift.attributes.insert("type".into(), kind.into());
        shift.attributes.insert("size".into(), "8".into());
        shift.attributes.insert("number".into(), "1".into());
        dt.children.push(XMLNode::Element(shift));
    }
    d.children.push(XMLNode::Element(dt));
    let mut offset_node = el("offset", Some(offset.to_string()));
    if bpm.is_some() {
        offset_node.attributes.insert("sound".into(), "yes".into());
    }
    d.children.push(XMLNode::Element(offset_node));
    if let Some(s) = staff {
        d.children
            .push(XMLNode::Element(el("staff", Some(s.to_string()))));
    }
    if let Some(b) = bpm {
        let mut s = el("sound", None);
        s.attributes.insert("tempo".into(), b.to_string());
        d.children.push(XMLNode::Element(s));
    }
    d
}
fn apply(mut root: Element, markers: Markers) -> Result<(Element, Value), String> {
    if root.name != "score-partwise" {
        return Err("expected score-partwise".into());
    }
    if has(&root, "octave-shift") {
        return Err("input already has octave-shift; refusing double transposition".into());
    }
    let notes = scan(&root)?;
    let part = root.get_mut_child("part").unwrap();
    let mut changes = vec![];
    let mut tempo_report = vec![];
    let mut touched = HashSet::new();
    let mut inserts: Vec<(usize, usize, Element)> = vec![];
    for s in &markers.octave_spans {
        if ![-12, 12].contains(&s.semitones) || s.staff == 0 || s.evidence.trim().is_empty() {
            return Err("invalid octave span".into());
        }
        let start = notes
            .iter()
            .find(|n| {
                n.staff == s.staff && n.measure == s.start.measure && n.group == s.start.note_index
            })
            .ok_or("start anchor not found")?;
        let end = notes
            .iter()
            .rev()
            .find(|n| {
                n.staff == s.staff && n.measure == s.end.measure && n.group == s.end.note_index
            })
            .ok_or("end anchor not found")?;
        if (start.mi, start.ci) > (end.mi, end.ci) {
            return Err("reversed span".into());
        }
        for n in notes.iter().filter(|n| {
            n.staff == s.staff
                && (n.mi, n.ci) >= (start.mi, start.ci)
                && (n.mi, n.ci) <= (end.mi, end.ci)
        }) {
            if n.multiple_voices {
                return Err(format!("octave span crosses ambiguous multiple voices in measure {} staff {}", n.measure, n.staff));
            }
            if !touched.insert((n.mi, n.ci)) {
                return Err("overlapping spans".into());
            }
            let octave = n.octave + s.semitones / 12;
            if !(0..=9).contains(&octave) {
                return Err("octave out of range".into());
            }
            let m = part.children[n.mi].as_mut_element().unwrap();
            let note = m.children[n.ci].as_mut_element().unwrap();
            put(
                note.get_mut_child("pitch").unwrap(),
                "octave",
                octave.to_string(),
            );
            changes.push(json!({"measure":n.measure,"staff":n.staff,"note_index":n.group,"step":txt(note.get_child("pitch").unwrap(),"step"),"old_octave":n.octave,"new_octave":octave,"evidence":s.evidence}));
        }
        // Start sits immediately before its first note; stop after all chord members.
        inserts.push((
            start.mi,
            start.ci,
            direction(
                if s.semitones > 0 { "down" } else { "up" },
                0.,
                Some(s.staff),
                None,
            ),
        ));
        // The cursor is at the chord end after the final chord member; a negative offset anchors the line to its onset.
        inserts.push((
            end.mi,
            end.ci + 1,
            direction("stop", end.onset - end.end, Some(s.staff), None),
        ));
    }
    let mut keys = HashSet::new();
    for t in &markers.tempos {
        if !t.beat.is_finite()
            || t.beat < 0.
            || !t.bpm.is_finite()
            || t.bpm < 10.
            || t.bpm > 400.
            || t.evidence.trim().is_empty()
        {
            return Err("invalid tempo".into());
        }
        if !keys.insert((t.measure, t.beat.to_bits())) {
            return Err("duplicate requested tempo position".into());
        }
        let n = notes
            .iter()
            .find(|n| n.measure == t.measure)
            .ok_or("tempo measure not found")?;
        let target = t.beat * n.div;
        let max = notes
            .iter()
            .filter(|v| v.mi == n.mi)
            .map(|v| v.end)
            .fold(0., f64::max);
        if target > max {
            return Err("tempo beat outside measure".into());
        }
        let m = part.children[n.mi].as_mut_element().unwrap();
        let existing_tempos: Vec<_> = m
            .children
            .iter()
            .filter_map(XMLNode::as_element)
            .filter(|e| {
                e.name == "direction"
                    && (e
                        .get_child("sound")
                        .is_some_and(|s| s.attributes.contains_key("tempo"))
                        || e.get_child("direction-type")
                            .and_then(|d| d.get_child("metronome"))
                            .is_some())
            })
            .collect();
        let relocate = existing_tempos.len() == 1
            && existing_tempos[0]
                .get_child("sound")
                .and_then(|s| s.attributes.get("tempo"))
                .and_then(|s| s.parse::<f64>().ok())
                .is_some_and(|b| (b - t.bpm).abs() < 1e-6);
        let mut pos = 0.;
        let mut found = 0;
        let mut updated = false;
        let mut relocated = false;
        for node in &mut m.children {
            let Some(e) = node.as_mut_element() else {
                continue;
            };
            match e.name.as_str() {
                "note" => {
                    if e.get_child("chord").is_none() {
                        pos += num(e, "duration", 0.)?
                    }
                }
                "backup" => pos -= num(e, "duration", 0.)?,
                "forward" => pos += num(e, "duration", 0.)?,
                "direction" => {
                    let at = pos + num(e, "offset", 0.)?;
                    let tempo = e
                        .get_child("sound")
                        .and_then(|s| s.attributes.get("tempo"))
                        .cloned();
                    let met = e
                        .get_child("direction-type")
                        .and_then(|dt| dt.get_child("metronome"))
                        .is_some();
                    if ((at - target).abs() < 1e-6 || relocate) && (tempo.is_some() || met) {
                        found += 1;
                        if (at - target).abs() >= 1e-6 {
                            relocated = true;
                            let mut offset = el("offset", Some((target - pos).to_string()));
                            offset.attributes.insert("sound".into(), "yes".into());
                            if let Some(old) = e.get_mut_child("offset") {
                                *old = offset;
                            } else {
                                let i = e
                                    .children
                                    .iter()
                                    .position(|n| {
                                        n.as_element().is_some_and(|x| {
                                            matches!(x.name.as_str(), "staff" | "sound")
                                        })
                                    })
                                    .unwrap_or(e.children.len());
                                e.children.insert(i, XMLNode::Element(offset));
                            }
                        }
                        let same = tempo
                            .as_ref()
                            .and_then(|x| x.parse::<f64>().ok())
                            .is_some_and(|b| (b - t.bpm).abs() < 1e-6);
                        updated |= !same;
                        if e.get_child("sound").is_none() {
                            e.children.push(XMLNode::Element(el("sound", None)));
                        }
                        e.get_mut_child("sound")
                            .unwrap()
                            .attributes
                            .insert("tempo".into(), t.bpm.to_string());
                        if let Some(mt) = e
                            .get_mut_child("direction-type")
                            .and_then(|dt| dt.get_mut_child("metronome"))
                        {
                            put(mt, "beat-unit", "quarter".into());
                            mt.children.retain(|x| {
                                x.as_element().is_none_or(|v| v.name != "beat-unit-dot")
                            });
                            put(mt, "per-minute", t.bpm.to_string());
                        }
                    }
                }
                _ => {}
            }
        }
        if found > 1 {
            return Err("multiple existing tempos at same position".into());
        }
        if found == 0 {
            let ci = m
                .children
                .iter()
                .position(|node| {
                    node.as_element()
                        .is_some_and(|e| matches!(e.name.as_str(), "note" | "backup" | "forward"))
                })
                .unwrap_or(m.children.len());
            inserts.push((n.mi, ci, direction("", target, None, Some(t.bpm))));
        }
        tempo_report.push(json!({"measure":t.measure,"beat":t.beat,"bpm":t.bpm,"status":if found==0{"added"}else if relocated{"relocated"}else if updated{"updated"}else{"existing"},"evidence":t.evidence}));
    }
    for marking in &markers.other_markings {
        if marking["kind"] == "repeat" {
            let start = marking["measure"].as_u64().ok_or("missing repeat start")?;
            let end = marking["end_measure"].as_u64().ok_or("missing repeat end")?;
            let times = marking["times"].as_u64().filter(|n| (2..=8).contains(n)).ok_or("invalid repeat count")?;
            let find_repeat = |m: &Element, dir: &str| m.children.iter().filter_map(XMLNode::as_element).filter(|e| e.name == "barline").any(|e| e.get_child("repeat").is_some_and(|r| r.attributes.get("direction").is_some_and(|v| v == dir)));
            let start_measure = part.children.iter().filter_map(XMLNode::as_element).find(|e| e.attributes.get("number") == Some(&start.to_string())).ok_or("repeat start not found")?;
            if start > end || !find_repeat(start_measure, "forward") { return Err("repeat start barline not found".into()); }
            let end_measure = part.children.iter_mut().filter_map(XMLNode::as_mut_element).find(|e| e.attributes.get("number") == Some(&end.to_string())).ok_or("repeat end not found")?;
            let repeat = end_measure.children.iter_mut().filter_map(XMLNode::as_mut_element).filter(|e| e.name == "barline").filter_map(|e| e.get_mut_child("repeat")).find(|e| e.attributes.get("direction").is_some_and(|v| v == "backward")).ok_or("repeat end barline not found")?;
            repeat.attributes.insert("times".into(), times.to_string());
        }
        if marking["kind"] == "fermata" {
            let measure = marking["measure"].as_u64().ok_or("missing fermata measure")? as u32;
            let group = marking["note_index"].as_u64().ok_or("missing fermata anchor")? as usize;
            for staff in marking["staves"].as_array().ok_or("missing fermata staves")? {
                let staff = staff.as_u64().ok_or("invalid fermata staff")? as u32;
                let n = notes.iter().find(|n| n.measure == measure && n.staff == staff && n.group == group).ok_or("fermata anchor not found")?;
                let note = part.children[n.mi].as_mut_element().unwrap().children[n.ci].as_mut_element().unwrap();
                if note.get_child("notations").is_none() { note.children.push(XMLNode::Element(el("notations", None))); }
                let notations = note.get_mut_child("notations").unwrap();
                if notations.get_child("fermata").is_none() { notations.children.push(XMLNode::Element(el("fermata", None))); }
            }
        }
    }
    inserts.sort_by(|a, b| (b.0, b.1).cmp(&(a.0, a.1)));
    for (mi, ci, d) in inserts {
        part.children[mi]
            .as_mut_element()
            .unwrap()
            .children
            .insert(ci, XMLNode::Element(d));
    }
    Ok((
        root,
        json!({"pitch_changes":changes,"tempos":tempo_report,"other_markings":markers.other_markings,"uncertainties":markers.uncertainties}),
    ))
}
fn run() -> Result<(), String> {
    let a: Vec<_> = std::env::args().collect();
    if a.len() != 5 {
        return Err("usage: apply_markers INPUT_XML MARKERS_JSON OUTPUT_XML REPORT_JSON".into());
    }
    if a[1] == a[3] {
        return Err("output must differ from input".into());
    }
    let bytes = fs::read(&a[1]).map_err(|e| e.to_string())?;
    let root = Element::parse(bytes.as_slice()).map_err(|e| e.to_string())?;
    let markers = serde_json::from_slice(&fs::read(&a[2]).map_err(|e| e.to_string())?)
        .map_err(|e| e.to_string())?;
    let (root, report) = apply(root, markers)?;
    let mut out = Vec::new();
    root.write_with_config(&mut out, xmltree::EmitterConfig::new().perform_indent(true))
        .map_err(|e| e.to_string())?;
    fs::write(&a[3], out).map_err(|e| e.to_string())?;
    fs::write(&a[4], serde_json::to_vec_pretty(&report).unwrap()).map_err(|e| e.to_string())?;
    Ok(())
}
fn main() {
    if let Err(e) = run() {
        eprintln!("{e}");
        std::process::exit(1)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn score() -> Element {
        Element::parse(r#"<score-partwise><part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes><direction><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>100</per-minute></metronome></direction-type><sound tempo="100"/></direction><note><rest/><duration>1</duration><staff>1</staff></note><note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration><staff>1</staff></note><note><chord/><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration><staff>1</staff></note><note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration><staff>1</staff></note><backup><duration>3</duration></backup><note><pitch><step>C</step><octave>2</octave></pitch><duration>3</duration><staff>2</staff></note></measure></part></score-partwise>"#.as_bytes()).unwrap()
    }
    fn markers() -> Markers {
        serde_json::from_value(json!({"tempos":[{"measure":1,"beat":0.,"bpm":100.,"evidence":"test"}],"octave_spans":[{"staff":1,"start":{"measure":1,"note_index":1},"end":{"measure":1,"note_index":1},"semitones":12,"evidence":"test"}]})).unwrap()
    }
    #[test]
    fn inclusive_chord_excludes_rest_next_note_and_other_staff() {
        let (s, r) = apply(score(), markers()).unwrap();
        assert_eq!(r["pitch_changes"].as_array().unwrap().len(), 2);
        let ns = scan(&s).unwrap();
        assert_eq!(
            ns.iter().map(|n| n.octave).collect::<Vec<_>>(),
            vec![5, 5, 4, 2]
        );
        let m = s.get_child("part").unwrap().get_child("measure").unwrap();
        let stop = m
            .children
            .iter()
            .position(|x| {
                x.as_element().is_some_and(|e| {
                    e.get_child("direction-type")
                        .and_then(|dt| dt.get_child("octave-shift"))
                        .is_some_and(|o| o.attributes["type"] == "stop")
                })
            })
            .unwrap();
        assert_eq!(m.children[stop + 1].as_element().unwrap().name, "note");
        assert_eq!(
            txt(m.children[stop].as_element().unwrap(), "offset").unwrap(),
            "-1"
        );
    }
    #[test]
    fn permits_unrelated_polyphony_but_rejects_ambiguous_span() {
        let mut root = score();
        let m = root.get_mut_child("part").unwrap().get_mut_child("measure").unwrap();
        let mut extra = m.children.iter().filter_map(XMLNode::as_element).find(|e| e.name == "note" && e.get_child("pitch").is_some()).unwrap().clone();
        put(&mut extra, "voice", "2".into());
        m.children.push(XMLNode::Element(extra));
        let mut tempo_only = markers();
        tempo_only.octave_spans.clear();
        assert!(apply(root.clone(), tempo_only).is_ok());
        assert!(apply(root, markers()).unwrap_err().contains("ambiguous multiple voices"));
    }
    #[test]
    fn invalid_anchor_fails() {
        let mut m = markers();
        m.octave_spans[0].end.note_index = 99;
        assert!(apply(score(), m).is_err());
    }
    #[test]
    fn tempo_not_duplicated() {
        let (_, r) = apply(score(), markers()).unwrap();
        assert_eq!(r["tempos"][0]["status"], "existing");
        let mut m = markers();
        m.octave_spans.clear();
        m.tempos[0].bpm = 150.;
        let (s, r) = apply(score(), m).unwrap();
        assert_eq!(r["tempos"][0]["status"], "updated");
        let m = s.get_child("part").unwrap().get_child("measure").unwrap();
        assert_eq!(
            m.children
                .iter()
                .filter_map(XMLNode::as_element)
                .filter(|e| e.get_child("sound").is_some())
                .count(),
            1
        );
    }
    #[test]
    fn relocates_single_same_tempo_to_requested_beat() {
        let mut root = score();
        let m = root
            .get_mut_child("part")
            .unwrap()
            .get_mut_child("measure")
            .unwrap();
        let tempo = m.children.remove(1);
        m.children.insert(2, tempo);
        let mut markers = markers();
        markers.octave_spans.clear();
        let (s, r) = apply(root, markers).unwrap();
        assert_eq!(r["tempos"][0]["status"], "relocated");
        let m = s.get_child("part").unwrap().get_child("measure").unwrap();
        let ds: Vec<_> = m
            .children
            .iter()
            .filter_map(XMLNode::as_element)
            .filter(|e| e.get_child("sound").is_some())
            .collect();
        assert_eq!(ds.len(), 1);
        assert_eq!(txt(ds[0], "offset").as_deref(), Some("-1"));
        assert_eq!(
            ds[0].get_child("offset").unwrap().attributes["sound"],
            "yes"
        );
    }
}
