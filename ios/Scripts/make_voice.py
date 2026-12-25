#!/usr/bin/env python3
"""Records the posing voice guide ("Hope") with ElevenLabs, once, at development time.

The recordings are bundled in the app, so the guide answers instantly, works offline and no key
ever ships on the phone. Run again after changing pose steps or hints:

    ELEVENLABS_API_KEY=... python3 ios/Scripts/make_voice.py          # record what is missing
    python3 ios/Scripts/make_voice.py --catalog-only                    # just rewrite the catalog

It also writes CatureCore/Posing/VoiceCatalog.swift (the list of recorded keys, checked by a unit
test) and the chime, which is synthesised here rather than recorded.
"""
import json, math, os, re, struct, sys, time, urllib.request, wave
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, "Packages/CatureCore/Sources/CatureCore/Posing")
OUT = os.path.join(ROOT, "CatureApp/Resources/Voice")
VOICE = "WAhoMTNdLdMoq1j3wf3I"   # Hope, "Smooth talker", from the ElevenLabs voice library
MODEL = "eleven_multilingual_v2"

def key(text):
    out, dash = "", False
    for ch in text.lower():
        if ("a" <= ch <= "z") or ("0" <= ch <= "9"):
            if dash and out: out += "-"
            out += ch; dash = False
        else:
            dash = True
    if len(out) > 60:
        out = out[:60].rstrip("-")
    return out

def lines():
    spoken = {}
    def add(k, text):
        if k in spoken and spoken[k] != text:
            sys.exit(f"Two lines share the key {k!r}: {spoken[k]!r} and {text!r}")
        spoken[k] = text
    # Hints: the same table as PoseMatcher.phrase, spoken a little more gently.
    parts = {
        "arm": ["Raise your {} arm", "Lower your {} arm", "Move your {} elbow out", "Bring your {} elbow in"],
        "hand": ["Raise your {} hand", "Lower your {} hand", "Move your {} hand out", "Bring your {} hand in"],
        "knee": ["Lift your {} knee", "Lower your {} knee", "Move your {} knee out", "Bring your {} knee in"],
        "foot": ["Lift your {} foot", "Put your {} foot down", "Move your {} foot out", "Bring your {} foot in"],
    }
    for templates in parts.values():
        for t in templates:
            for side in ("left", "right"):
                text = t.format(side)
                add(key(text), text + ("." if text.endswith("down") else " a little."))
    for side in ("left", "right"):
        add(key(f"Lean to your {side}"), f"Lean to your {side}, just a touch.")
    for who in ["On the left", "On the right", "In the middle", "Second from the left", "Second from the right"]:
        add(key(who), who + ",")
    # Every step of every built-in pose, read from the library's source.
    src = open(os.path.join(CORE, "PoseLibrary.swift")).read()
    for block in re.findall(r"\.(?:standing|seated|mirror|two|group),\s*\n\s*\[(.*?)\]", src, re.S):
        for step in re.findall(r'"((?:[^"\\]|\\.)*)"', block):
            add(key(step), step)
    for step in ["Match the figure.", "Hold still for a moment.", "Everyone match a figure, left to right."]:
        add(key(step), step)
    # Hope's own lines. Warm, never pushy.
    add("intro", "Hi, I'm Hope. Let's get you into this pose. Just follow the figure, and I'll guide you.")
    add("step-in", "Step into the frame for me, so I can see all of you, head to toe.")
    add("everyone-in", "Everyone into the frame, so I can see you all, head to toe.")
    add("hold-1", "Yes! That's it. Hold it right there.")
    add("hold-2", "Lovely, just like that. Hold still.")
    add("perfect-1", "Perfect! You look amazing.")
    add("perfect-2", "Oh, that's beautiful. Absolutely perfect.")
    add("perfect-3", "Stunning. That's exactly it.")
    add("perfect-4", "Perfect! You nailed it.")
    add("nearly-1", "You're so close. Keep going, you're doing great.")
    add("nearly-2", "Lovely, you're nearly there.")
    add("nearly-3", "That's looking really good. Just a little more.")
    add("got-it-1", "Got it! That one's gorgeous.")
    add("got-it-2", "Beautiful, I've got that one.")
    return spoken

def write_catalog(keys):
    body = ",\n".join(f'        "{k}"' for k in sorted(keys))
    swift = f"""import Foundation

/// The voice guide's recorded lines, by key. Written by ios/Scripts/make_voice.py, which also
/// records them; a unit test checks every hint and pose step has one.
public enum VoiceCatalog {{
    public static let recorded: [String] = [
{body},
    ]
}}
"""
    open(os.path.join(CORE, "VoiceCatalog.swift"), "w").write(swift)

def chime(path):
    """A soft two-note bell, synthesised: E6 then B6, each with a few overtones and a long decay."""
    rate, length = 44100, 1.4
    n = int(rate * length)
    samples = [0.0] * n
    for start, f in ((0.0, 1318.51), (0.12, 1975.53)):
        s0 = int(start * rate)
        for i in range(n - s0):
            t = i / rate
            env = min(1, t / 0.004) * math.exp(-t * 3.2)
            v = (math.sin(2 * math.pi * f * t) + 0.35 * math.sin(2 * math.pi * f * 2.76 * t) * math.exp(-t * 6)
                 + 0.15 * math.sin(2 * math.pi * f * 5.4 * t) * math.exp(-t * 10))
            samples[s0 + i] += v * env * 0.28
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, x)) * 32767)) for x in samples))

def record(k, text, api_key):
    path = os.path.join(OUT, f"hope-{k}.mp3")
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return k, "kept"
    body = json.dumps({"text": text, "model_id": MODEL,
                       "voice_settings": {"stability": 0.55, "similarity_boost": 0.8, "style": 0.25, "use_speaker_boost": True}}).encode()
    req = urllib.request.Request(f"https://api.elevenlabs.io/v1/text-to-speech/{VOICE}?output_format=mp3_44100_64",
                                 data=body, method="POST",
                                 headers={"xi-api-key": api_key, "Content-Type": "application/json", "Accept": "audio/mpeg"})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                data = r.read()
            open(path, "wb").write(data)
            return k, f"{len(data)} bytes"
        except Exception as e:
            if attempt == 3: return k, f"FAILED {e}"
            time.sleep(2 * (attempt + 1))

def main():
    spoken = lines()
    write_catalog(spoken.keys())
    print(f"{len(spoken)} lines, {sum(len(t) for t in spoken.values())} characters")
    if "--catalog-only" in sys.argv: return
    os.makedirs(OUT, exist_ok=True)
    chime(os.path.join(OUT, "chime.wav"))
    api_key = os.environ.get("ELEVENLABS_API_KEY")
    if not api_key: sys.exit("Set ELEVENLABS_API_KEY to record.")
    todo = [(k, t) for k, t in spoken.items() if not os.path.exists(os.path.join(OUT, f"hope-{k}.mp3"))]
    print(f"recording {len(todo)} ({sum(len(t) for _, t in todo)} characters)")
    with ThreadPoolExecutor(3) as pool:
        results = list(pool.map(lambda kt: record(kt[0], kt[1], api_key), todo))
    failed = [r for r in results if r[1].startswith("FAILED")]
    for r in failed: print(*r)
    print(f"done, {len(failed)} failed")
    # Drop recordings no longer needed.
    for f in os.listdir(OUT):
        if f.startswith("hope-") and f[5:-4] not in spoken: os.remove(os.path.join(OUT, f))

main()
