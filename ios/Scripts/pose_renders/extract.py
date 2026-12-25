"""Cuts each render out of its green background and reads its joints with MediaPipe.
Writes cut/<id>-<build>.png (512x768, transparent) and skeletons.json in pose space
(the 3:4 frame fills the width; y from 0 at the frame's top to 1 at its bottom)."""
import json, os, sys
import numpy as np
from PIL import Image
import mediapipe as mp
from mediapipe.tasks import python as mpt
from mediapipe.tasks.python import vision

MODEL = os.environ.get("POSE_MODEL", "pose_landmarker_heavy.task")
SCALE, TOP = 1024 / 0.75, (1536 - 1024 / 0.75) / 2
NAMES = {0: "head", 11: "leftShoulder", 12: "rightShoulder", 13: "leftElbow", 14: "rightElbow", 15: "leftWrist", 16: "rightWrist",
         23: "leftHip", 24: "rightHip", 25: "leftKnee", 26: "rightKnee", 27: "leftAnkle", 28: "rightAnkle"}

def cutout(img):
    a = np.asarray(img.convert("RGB")).astype(np.float32)
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    spill = g - np.maximum(r, b)
    alpha = np.clip(1 - (spill - 18) / (70 - 18), 0, 1)
    g2 = np.minimum(g, np.maximum(r, b) * 1.02)
    out = np.dstack([r, g2, b, alpha * 255]).clip(0, 255).astype(np.uint8)
    return Image.fromarray(out, "RGBA"), alpha

def main(names):
    opts = vision.PoseLandmarkerOptions(base_options=mpt.BaseOptions(model_asset_path=MODEL), num_poses=5,
                                        min_pose_detection_confidence=0.3, min_pose_presence_confidence=0.3)
    det = vision.PoseLandmarker.create_from_options(opts)
    os.makedirs("cut", exist_ok=True)
    result = json.load(open("skeletons.json")) if os.path.exists("skeletons.json") else {}
    for name in names:
        img = Image.open(f"raw/{name}.png")
        cut, alpha = cutout(img)
        cut.resize((512, 768), Image.LANCZOS).save(f"cut/{name}.png", optimize=True)
        # Read joints from the figure on a plain grey ground.
        rgb = np.asarray(img.convert("RGB")).astype(np.float32)
        grey = np.full_like(rgb, 128)
        comp = (rgb * alpha[..., None] + grey * (1 - alpha[..., None])).astype(np.uint8)
        res = det.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=np.ascontiguousarray(comp)))
        people = []
        for lm in res.pose_landmarks:
            joints = {}
            for i, j in NAMES.items():
                p = lm[i]
                if (p.visibility or 0) < 0.3 and i in (25, 26, 27, 28, 13, 14, 15, 16): continue
                joints[j] = [p.x * 1024 / SCALE, (p.y * 1536 - TOP) / SCALE]
            if "leftShoulder" in joints and "rightShoulder" in joints:
                ls, rs = joints["leftShoulder"], joints["rightShoulder"]
                joints["neck"] = [(ls[0] + rs[0]) / 2, (ls[1] + rs[1]) / 2]
                if "head" in joints:   # nose → middle of the head, as BodyReader does
                    n, k = joints["head"], joints["neck"]
                    joints["head"] = [n[0] + (n[0] - k[0]) * 0.25, n[1] + (n[1] - k[1]) * 0.25]
            if "leftHip" in joints and "rightHip" in joints and "neck" in joints:
                people.append(joints)
        people.sort(key=lambda s: (s["leftHip"][0] + s["rightHip"][0]) / 2)
        result[name] = people
        print(name, len(people), flush=True)
    json.dump(result, open("skeletons.json", "w"), indent=0)

if __name__ == "__main__":
    main(sys.argv[1:] or sorted(f[:-4] for f in os.listdir("raw")))
