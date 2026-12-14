import Foundation
import CatureCore

// Usage: NightBench <list.tsv> <outdir>
// Each line of list.tsv: <id>\t<input.ppm>. Inputs are 8-bit sRGB PPM (P6) files.
//
// For every photograph this does what Silver does with a processed (HEIC/JPEG) capture:
//   - reads the scene statistics and classifies it (no classifier labels, no faces: statistics only),
//   - takes the film auto look would pick for that scene,
//   - renders it, and the comparison films, through the same baked 3D LUT the GPU uses
//     (display-referred source, sRGB output), and writes <outdir>/<id>__<profile>.ppm.
// Spatial effects (grain, halation, sharpening) are not part of this bench.
// Prints one JSON line per photograph with the scene, the auto pick and the output files.

func readPPM(_ path: String) -> (w: Int, h: Int, rgb: [UInt8])? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    var fields: [String] = []
    var i = 0
    let bytes = [UInt8](d)
    while fields.count < 4 && i < bytes.count {
        while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D || bytes[i] == 0x09 { i += 1 }
        if bytes[i] == 0x23 { while i < bytes.count, bytes[i] != 0x0A { i += 1 }; continue }
        var s = ""
        while i < bytes.count, !(bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D || bytes[i] == 0x09) { s.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
        fields.append(s)
    }
    i += 1
    guard fields.count == 4, fields[0] == "P6", let w = Int(fields[1]), let h = Int(fields[2]) else { return nil }
    return (w, h, Array(bytes[i..<(i + w * h * 3)]))
}

func writePPM(_ path: String, _ w: Int, _ h: Int, _ rgb: [UInt8]) {
    var d = Data("P6\n\(w) \(h)\n255\n".utf8)
    d.append(contentsOf: rgb)
    FileManager.default.createFile(atPath: path, contents: d)
}

let args = CommandLine.arguments
guard args.count >= 3, let list = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    FileHandle.standardError.write("usage: NightBench <list.tsv> <outdir>\n".data(using: .utf8)!); exit(2)
}
let outDir = args[2]
let compare = (ProcessInfo.processInfo.environment["BENCH_PROFILES"] ?? "cature.natural,cature.original")
    .split(separator: ",").map(String.init)

let toRec2020 = RGBSpace.sRGB.matrix(to: .rec2020)
let fromRec2020 = RGBSpace.rec2020.matrix(to: .sRGB)
var decode = [Double](repeating: 0, count: 256)
for v in 0..<256 { decode[v] = TransferFunction.sRGBDecode(Double(v) / 255) }
var lutCache: [String: LookLUT] = [:]

func lut(_ id: String, _ edits: EditParameters = EditParameters()) -> LookLUT {
    let key = "\(id)#\(edits.shadows),\(edits.shadowDensity),\(edits.contrast),\(edits.intensity),\(edits.brightness)"
    if let l = lutCache[key] { return l }
    let p = ProfileLibrary.profile(id: id) ?? ProfileLibrary.profile(id: ProfileLibrary.defaultProfileID)!
    let l = LookLUT.bake(ResolvedLook(profile: p, edits: edits), source: .displayReferred, size: 64, gamut: .sRGB)
    lutCache[key] = l
    return l
}

/// BENCH_NIGHT="shadows,shadowDensity,contrast,intensity,brightness" overrides the calibration for sweeps.
let calibration: NightCalibration = {
    guard let s = ProcessInfo.processInfo.environment["BENCH_NIGHT"] else { return .standard }
    let v = s.split(separator: ",").compactMap { Double($0) }
    guard v.count == 5 else { return .standard }
    return NightCalibration(shadows: v[0], shadowDensity: v[1], contrast: v[2], intensity: v[3], brightness: v[4])
}()

func render(_ img: (w: Int, h: Int, rgb: [UInt8]), _ l: LookLUT) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: img.rgb.count)
    let n = img.w * img.h
    img.rgb.withUnsafeBufferPointer { src in
        out.withUnsafeMutableBufferPointer { dst in
            let s = src, dptr = SendableBytes(dst.baseAddress!)
            let rows = 64
            DispatchQueue.concurrentPerform(iterations: rows) { chunk in
                let start = n * chunk / rows, end = n * (chunk + 1) / rows
                for p in start..<end {
                    let o = p * 3
                    let lin = toRec2020 * Vec3(decode[Int(s[o])], decode[Int(s[o + 1])], decode[Int(s[o + 2])])
                    let r = fromRec2020 * l.sample(lin)
                    func enc(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (TransferFunction.sRGBEncode(min(max(v, 0), 1)) * 255).rounded()))) }
                    dptr.p[o] = enc(r.x); dptr.p[o + 1] = enc(r.y); dptr.p[o + 2] = enc(r.z)
                }
            }
        }
    }
    return out
}

struct SendableBytes: @unchecked Sendable { let p: UnsafeMutablePointer<UInt8>; init(_ p: UnsafeMutablePointer<UInt8>) { self.p = p } }

for line in list.split(separator: "\n") {
    let parts = line.split(separator: "\t").map(String.init)
    guard parts.count >= 2, let img = readPPM(parts[1]) else { continue }
    let id = parts[0]
    // Scene statistics as the viewfinder reads them (RGBA bytes, every 4th pixel).
    var rgba = [UInt8](repeating: 255, count: img.w * img.h * 4)
    for p in 0..<(img.w * img.h) { rgba[p * 4] = img.rgb[p * 3]; rgba[p * 4 + 1] = img.rgb[p * 3 + 1]; rgba[p * 4 + 2] = img.rgb[p * 3 + 2] }
    let hist = rgba.withUnsafeBufferPointer {
        Histogram(bytes: $0, width: img.w, height: img.h, bytesPerRow: img.w * 4, redOffset: 0, greenOffset: 1, blueOffset: 2, step: 4)
    }
    let kelvin = ProcessInfo.processInfo.environment["BENCH_KELVIN"].flatMap(Double.init)
    let scene = SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: hist, colorTemperature: kelvin, hourOfDay: 22)
    let pick = SceneIntelligence.recommendedProfiles(for: scene).first ?? ProfileLibrary.defaultProfileID
    var files: [String: String] = [:]
    // "auto": the film auto look picks, with the edits it applies (the night adaptation).
    let autoPath = "\(outDir)/\(id)__auto.ppm"
    writePPM(autoPath, img.w, img.h, render(img, lut(pick, SceneIntelligence.autoEdits(for: scene, histogram: hist, calibration: calibration))))
    files["auto"] = autoPath
    for pid in compare {
        let path = "\(outDir)/\(id)__\(pid).ppm"
        writePPM(path, img.w, img.h, render(img, lut(pid)))
        files[pid] = path
    }
    let json: [String: Any] = ["id": id, "scene": scene.rawValue, "auto": pick, "meanLuma": hist.meanLuma, "files": files]
    if let d = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) { print(String(decoding: d, as: UTF8.self)) }
}
