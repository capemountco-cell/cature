# Pose renders

The glossy mannequin pictures in the pose picker and viewfinder. They are made once, on a
development machine, and bundled in the app as `CatureApp/Resources/Poses/pose-<id>-<build>.png`.
The app never calls an image model and holds no key.

1. Export a guide drawing per pose and build from Silver's own pose figures:
   `POSE_GUIDES=$PWD/guides swift test --filter PoseGuideImageExport` (in `Packages/CatureCore`),
   then `node topng.js $PWD/guides $PWD/guides-png`.
2. `OPENAI_API_KEY=… python3 batch.py` asks an image model to render each guide as a glossy,
   faceless ivory mannequin in exactly that pose, on flat chroma green (`raw/`).
3. `POSE_MODEL=pose_landmarker_heavy.task python3 extract.py` (MediaPipe) keys out the green,
   writes 512×768 transparent PNGs to `cut/`, and reads each render's joints back into
   `skeletons.json`. Copy `cut/*.png` to the app as `pose-*.png` and regenerate
   `CatureCore/Posing/PoseRenders.swift` from `skeletons.json`.
4. `python3 sheet.py sheet.png <names…>` draws the joints over the renders for checking.

A pose matches against the joints read from its render when that reading has everyone in it and
agrees with the pose (`PoseRenders.accepted`); otherwise it matches its own figures. Poses made
from your photographs use the drawn mannequin.
