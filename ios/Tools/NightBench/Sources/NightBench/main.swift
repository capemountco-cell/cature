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
    let std = NightCalibration.standard
    let s = ProcessInfo.processInfo.environment["BENCH_NIGHT"] ?? "\(std.shadows),\(std.shadowDensity),\(std.contrast),\(std.intensity),\(std.brightness)"
    let v = s.split(separator: ",").compactMap { Double($0) }
    guard v.count == 5 else { return .standard }
    var c = NightCalibration(shadows: v[0], shadowDensity: v[1], contrast: v[2], intensity: v[3], brightness: v[4])
    // BENCH_NIGHT_EV="darkEV,lightEV" overrides the light reading's range ("0,0" switches it off).
    if let e = ProcessInfo.processInfo.environment["BENCH_NIGHT_EV"]?.split(separator: ",").compactMap({ Double($0) }), e.count == 2 {
        c.darkEV = e[0]; c.lightEV = e[1]
    }
    return c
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


// MARK: RAW mode (BENCH_SOURCE=raw)
// list lines: <id> <frame0.pfm> <frame1.pfm> <frame2.pfm> <sceneEV or empty> <gain>
// Frames are scene-linear Rec.2020 (PFM), the reference first. For each burst this renders, the way
// Silver renders a RAW capture (preMatrix, then the look LUT with the scene shaper):
//   auto        - the reference frame alone, with the film and edits auto look picks
//   auto_grain  - the same with the film's grain (CPU copy of the Metal grain kernel)
//   fused       - the three frames merged with FusionMath (equal exposures), auto look
//   fused_grain - fused, with grain
//   <profile>   - the reference frame with each comparison film, no edits
//   input       - a neutral rendering (sRGB-encoded linear) used as the "before"

func readPFM(_ path: String) -> (w: Int, h: Int, px: [Vec3])? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    let bytes = [UInt8](d)
    var fields: [String] = [], i = 0
    while fields.count < 4 && i < bytes.count {
        while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D { i += 1 }
        var s = ""
        while i < bytes.count, !(bytes[i] == 0x20 || bytes[i] == 0x0A || bytes[i] == 0x0D) { s.append(Character(UnicodeScalar(bytes[i]))); i += 1 }
        fields.append(s)
    }
    i += 1
    guard fields.count == 4, fields[0] == "PF", let w = Int(fields[1]), let h = Int(fields[2]), Double(fields[3]) ?? 0 < 0 else { return nil }
    var px = [Vec3](repeating: .zero, count: w * h)
    d.withUnsafeBytes { raw in
        for y in 0..<h {
            let row = h - 1 - y   // PFM rows run bottom to top
            for x in 0..<w {
                let o = i + (row * w + x) * 12
                func f(_ k: Int) -> Double { Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + k * 4, as: UInt32.self)))) }
                px[y * w + x] = Vec3(f(0), f(1), f(2))
            }
        }
    }
    return (w, h, px)
}

func encodeSRGB(_ v: Double) -> UInt8 { UInt8(max(0, min(255, (TransferFunction.sRGBEncode(min(max(v, 0), 1)) * 255).rounded()))) }

struct SendableVec: @unchecked Sendable { let p: UnsafeMutablePointer<Vec3>; init(_ p: UnsafeMutablePointer<Vec3>) { self.p = p } }

func parallelPixels(_ n: Int, _ body: @escaping @Sendable (Int, Int) -> Void) {
    let chunks = 64
    DispatchQueue.concurrentPerform(iterations: chunks) { c in body(n * c / chunks, n * (c + 1) / chunks) }
}

func renderScene(_ px: [Vec3], w: Int, h: Int, look: ResolvedLook, lut l: LookLUT, grain: Bool, seedID: String) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: w * h * 3)
    let pre = look.preMatrix
    let g = look.effects.grain
    let scale = GrainModel.renderScale(longEdge: Double(max(w, h)))
    let seeds = GrainModel.seeds(for: seedID)
    px.withUnsafeBufferPointer { src in
        out.withUnsafeMutableBufferPointer { dst in
            let s = src, dptr = SendableBytes(dst.baseAddress!)
            parallelPixels(w * h) { start, end in
                for p in start..<end {
                    var r = l.sample(pre * s[p])
                    if grain && g.amplitude > 0.0005 {
                        // Same as catureGrain: added in a gamma-2.2 domain, weighted by luma.
                        var e = Vec3(pow(max(r.x, 0), 1 / 2.2), pow(max(r.y, 0), 1 / 2.2), pow(max(r.z, 0), 1 / 2.2))
                        let luma = min(max(e.x * 0.2627 + e.y * 0.6780 + e.z * 0.0593, 0), 1)
                        e = e + GrainModel.grain(xPixel: Double(p % w), yPixel: Double(p / w), luma: luma, parameters: g, renderScale: scale, seeds: seeds)
                        r = Vec3(pow(max(e.x, 0), 2.2), pow(max(e.y, 0), 2.2), pow(max(e.z, 0), 2.2))
                    }
                    r = Vec3(min(max(r.x, 0), 1), min(max(r.y, 0), 1), min(max(r.z, 0), 1))
                    let o = fromRec2020 * r
                    dptr.p[p * 3] = encodeSRGB(o.x); dptr.p[p * 3 + 1] = encodeSRGB(o.y); dptr.p[p * 3 + 2] = encodeSRGB(o.z)
                }
            }
        }
    }
    return out
}

func fuse(_ frames: [[Vec3]]) -> [Vec3] {
    let n = frames[0].count
    var out = [Vec3](repeating: .zero, count: n)
    let fr = frames.map { _ in FusionMath.Frame(bias: 0) }
    out.withUnsafeMutableBufferPointer { dst in
        let d = SendableVec(dst.baseAddress!)
        parallelPixels(n) { start, end in
            for p in start..<end { d.p[p] = FusionMath.merge(samples: frames.map { $0[p] }, frames: fr, referenceIndex: 0) }
        }
    }
    return out
}

if ProcessInfo.processInfo.environment["BENCH_SOURCE"] == "raw" {
    for line in list.split(separator: "\n") {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { continue }
        let id = parts[0]
        let frames = parts[1...3].compactMap(readPFM)
        guard frames.count == 3, let ref = frames.first else { continue }
        let (w, h) = (ref.w, ref.h)
        let sceneEV = parts.count > 4 ? Double(parts[4]) : nil
        let fromR2020toSRGB = fromRec2020
        // The "before": the linear frame shown as it is, as the viewfinder's statistics would see it.
        var input = [UInt8](repeating: 0, count: w * h * 3)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for p in 0..<(w * h) {
            let o = fromR2020toSRGB * ref.px[p]
            let c = [encodeSRGB(o.x), encodeSRGB(o.y), encodeSRGB(o.z)]
            for k in 0..<3 { input[p * 3 + k] = c[k]; rgba[p * 4 + k] = c[k] }
        }
        let hist = rgba.withUnsafeBufferPointer {
            Histogram(bytes: $0, width: w, height: h, bytesPerRow: w * 4, redOffset: 0, greenOffset: 1, blueOffset: 2, step: 4)
        }
        let scene = SceneIntelligence.classify(labels: [:], faceCount: 0, histogram: hist, colorTemperature: nil, hourOfDay: 22, sceneEV: sceneEV)
        let pick = SceneIntelligence.recommendedProfiles(for: scene).first ?? ProfileLibrary.defaultProfileID
        let edits = SceneIntelligence.autoEdits(for: scene, histogram: hist, sceneEV: sceneEV, calibration: calibration)
        func look(_ pid: String, _ e: EditParameters) -> (ResolvedLook, LookLUT) {
            let p = ProfileLibrary.profile(id: pid) ?? ProfileLibrary.profile(id: ProfileLibrary.defaultProfileID)!
            let lk = ResolvedLook(profile: p, edits: e)
            return (lk, LookLUT.bake(lk, source: .sceneLinear, size: 64, gamut: .sRGB))
        }
        var files: [String: String] = [:]
        func save(_ name: String, _ rgb: [UInt8]) { let path = "\(outDir)/\(id)__\(name).ppm"; writePPM(path, w, h, rgb); files[name] = path }
        save("input", input)
        let (autoLook, autoLUT) = look(pick, edits)
        save("auto", renderScene(ref.px, w: w, h: h, look: autoLook, lut: autoLUT, grain: false, seedID: id))
        // BENCH_FAST=1 (calibration sweeps): only the before and auto look.
        let fast = ProcessInfo.processInfo.environment["BENCH_FAST"] == "1"
        if !fast {
        save("auto_grain", renderScene(ref.px, w: w, h: h, look: autoLook, lut: autoLUT, grain: true, seedID: id))
        let fused = fuse(frames.map(\.px))
        save("fused", renderScene(fused, w: w, h: h, look: autoLook, lut: autoLUT, grain: false, seedID: id))
        save("fused_grain", renderScene(fused, w: w, h: h, look: autoLook, lut: autoLUT, grain: true, seedID: id))
        for pid in compare {
            let (lk, l) = look(pid, EditParameters())
            save(pid, renderScene(ref.px, w: w, h: h, look: lk, lut: l, grain: false, seedID: id))
        }
        }
        let json: [String: Any] = ["id": id, "scene": scene.rawValue, "auto": pick, "meanLuma": hist.meanLuma,
                                   "sceneEV": sceneEV.map { $0 as Any } ?? NSNull(), "grainAmplitude": autoLook.effects.grain.amplitude, "files": files]
        if let d = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) { print(String(decoding: d, as: UTF8.self)) }
    }
    exit(0)
}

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
