import base64, json, sys, os, urllib.request, uuid
def edit(guide, out, prompt, model="gpt-image-2", quality="medium"):
    boundary = uuid.uuid4().hex
    parts = []
    def field(name, value):
        parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n'.encode())
    for k, v in [("model", model), ("prompt", prompt), ("size", "1024x1536"), ("quality", quality), ("output_format", "png"), ("n", "1")]:
        field(k, v)
    parts.append(f'--{boundary}\r\nContent-Disposition: form-data; name="image[]"; filename="guide.png"\r\nContent-Type: image/png\r\n\r\n'.encode() + open(guide, "rb").read() + b"\r\n")
    parts.append(f"--{boundary}--\r\n".encode())
    req = urllib.request.Request("https://api.openai.com/v1/images/edits", data=b"".join(parts), method="POST",
        headers={"Authorization": "Bearer " + os.environ["OPENAI_API_KEY"], "Content-Type": f"multipart/form-data; boundary={boundary}"})
    try:
        with urllib.request.urlopen(req, timeout=300) as r: d = json.load(r)
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code} {e.read()[:400]}"
    open(out, "wb").write(base64.b64decode(d["data"][0]["b64_json"]))
    return "ok " + json.dumps(d.get("usage", {}))
PROMPT = {
 "women": "Re-render this exact figure as a photorealistic 3D studio render of a smooth, glossy, featureless female display mannequin: egg-shaped faceless head, elegant slim feminine proportions with a defined waist and hips, softly sculpted smooth body with no nipples and no genitals, fully sculpted hands with fingers and bare sculpted feet, warm ivory porcelain colour with soft champagne highlights, gentle studio lighting from the upper left and soft specular sheen.",
 "men": "Re-render this exact figure as a photorealistic 3D studio render of a smooth, glossy, featureless male display mannequin: egg-shaped faceless head, athletic masculine proportions with broader shoulders and chest, smooth sculpted body with no genitals, fully sculpted hands with fingers and bare sculpted feet, warm ivory porcelain colour with soft champagne highlights, gentle studio lighting from the upper left and soft specular sheen.",
}
TAIL = " Keep the pose, every limb angle, the head position, the number of people, their sizes and their exact placement in the frame identical to the guide drawing, so the render lines up with it exactly. Full body, head to toe, nothing cropped. Background: one perfectly flat, uniform pure chroma-key green (#00FF00) filling the whole frame, no floor, no cast shadow, no gradient, no props, no text."
if __name__ == "__main__":
    guide, out, build = sys.argv[1:4]
    print(out, edit(guide, out, PROMPT[build] + TAIL))
