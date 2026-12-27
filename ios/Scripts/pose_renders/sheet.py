import json, sys
from PIL import Image, ImageDraw
SK = json.load(open("skeletons.json"))
BONES = [("head","neck"),("leftShoulder","rightShoulder"),("leftShoulder","leftElbow"),("leftElbow","leftWrist"),("rightShoulder","rightElbow"),("rightElbow","rightWrist"),
         ("leftShoulder","leftHip"),("rightShoulder","rightHip"),("leftHip","rightHip"),("leftHip","leftKnee"),("leftKnee","leftAnkle"),("rightHip","rightKnee"),("rightKnee","rightAnkle")]
names = sys.argv[2:]; cols = 6; W, H = 256, 384
sheet = Image.new("RGB", (cols * W, ((len(names) + cols - 1) // cols) * H), (20, 20, 20))
scale, top = (512 / 0.75), (768 - 512 / 0.75) / 2
for i, n in enumerate(names):
    im = Image.open(f"cut/{n}.png"); bg = Image.new("RGBA", im.size, (27, 27, 27, 255)); bg.alpha_composite(im)
    d = ImageDraw.Draw(bg)
    for s in SK.get(n, []):
        P = lambda j: (s[j][0] * scale, s[j][1] * scale + top)
        for a, b in BONES:
            if a in s and b in s: d.line([P(a), P(b)], fill=(255, 120, 40), width=3)
        for j in s: x, y = P(j); d.ellipse([x-4, y-4, x+4, y+4], fill=(255, 200, 0))
    d.text((8, 8), f"{n} ({len(SK.get(n, []))})", fill=(255, 255, 255))
    sheet.paste(bg.convert("RGB").resize((W, H)), ((i % cols) * W, (i // cols) * H))
sheet.save(sys.argv[1])
