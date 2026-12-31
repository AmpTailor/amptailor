import Foundation
import Accelerate
import CoreAudio
import CoreMIDI
import AVFoundation

// ============================================================================
// AmpTailor Universal 1 MΩ Guitar Bench Check — Native Swift + Accelerate Engine
//
// Works with ANY CoreAudio 1 MΩ Hi-Z audio interface (USB-C pocket interfaces,
// studio interfaces, or modelers; auto-selects FM9 -> Channel 5 only as a smart
// default when present and preserves FM9 Input 1 = ANALOG).
//
// Subcommands:
//   list-devices
//   capture-and-validate --device <id> --channel <ch> --step <stepId> --out <wavPath> [--context <jsonPath>] [--scale <in>] [--immediate]
//   validate-file --step <stepId> --wav <wavPath> [--context <jsonPath>] [--scale <in>]
//   score-session --dir <sessionDir> [--attempts <dir1,dir2,...>] [--out <outDir>] [--scale <in>] [--name <tag>] [--controls <les_paul|standard>]
//   run-cli --dir <sessionDir> [--device <id>] [--channel <ch>] [--scale <in>] [--name <tag>] [--controls <les_paul|standard>] [--voice <on|off>]
// ============================================================================

let TARGET_SR: Double = 48000.0
let NOTE_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
let STRING_ORDINALS = ["6th (Low E)", "5th (A)", "4th (D)", "3rd (G)", "2nd (B)", "1st (High E)"]
let STRING_SHORT = ["6th", "5th", "4th (D)", "3rd (G)", "2nd (B)", "1st"]

func midiToName(_ m: Int) -> String {
    let n = ((m % 12) + 12) % 12
    let oct = (m / 12) - 1
    return "\(NOTE_NAMES[n])\(oct)"
}

func roundTo(_ v: Double, _ places: Int) -> Double {
    guard v.isFinite else { return 0.0 }
    let p = pow(10.0, Double(places))
    return (v * p).rounded() / p
}

func medianVal(_ arr: [Double]) -> Double {
    guard !arr.isEmpty else { return 0.0 }
    let s = arr.sorted()
    if s.count % 2 == 1 { return s[s.count / 2] }
    return 0.5 * (s[s.count / 2 - 1] + s[s.count / 2])
}

// ============================================================================
// Canonical Step Registry & Legacy Filename Alias Resolution
// ============================================================================

struct StepSpec: Codable {
    let id: String
    let aliases: [String]
    let order: Int
    let title: String
    let triggerMode: String // "fixed" | "onset"
    let durationSec: Double
    let onsetThreshold: Float
    let lesPaulBadge: String
    let standardBadge: String
    let lesPaulPrompt: String
    let standardPrompt: String
}

let BENCH_STEPS: [StepSpec] = [
    StepSpec(
        id: "1a_treble_t10_muted",
        aliases: ["1a_bridge_t10_muted", "1a"],
        order: 1,
        title: "Quiet Baseline (Treble • Tone 10)",
        triggerMode: "fixed",
        durationSec: 5.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: TREBLE • All 4 Knobs: 10 • Palm Mute",
        standardBadge: "Switch: BRIDGE • Volume & Tone: 10 • Palm Mute",
        lesPaulPrompt: "Flip switch DOWN to Treble with all 4 knobs at 10. Rest your palm gently flat across all 6 strings to mute them.",
        standardPrompt: "Select Bridge pickup with Volume and Tone at 10. Rest your palm gently flat across all 6 strings to mute them."
    ),
    StepSpec(
        id: "1b_treble_handsoff",
        aliases: ["1b_bridge_handsoff", "1b"],
        order: 2,
        title: "Ground-Wire & Shielding Check (Hands Off)",
        triggerMode: "fixed",
        durationSec: 4.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: TREBLE • All 4 Knobs: 10 • Hands Off",
        standardBadge: "Switch: BRIDGE • Volume & Tone: 10 • Hands Off",
        lesPaulPrompt: "Take both hands completely off the guitar—do not touch any strings, bridge hardware, or metal.",
        standardPrompt: "Take both hands completely off the guitar—do not touch any strings, bridge hardware, or metal."
    ),
    StepSpec(
        id: "1c_treble_t0_muted",
        aliases: ["1c_bridge_t0_muted", "1c"],
        order: 3,
        title: "Treble Tone-Zero Capacitor Check",
        triggerMode: "fixed",
        durationSec: 5.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: TREBLE • Treble Tone: 0 • Palm Mute",
        standardBadge: "Switch: BRIDGE • Bridge Tone: 0 • Palm Mute",
        lesPaulPrompt: "Turn the bottom-right Treble Tone knob all the way down to 0, and rest your palm across all 6 strings.",
        standardPrompt: "Turn the Bridge Tone knob all the way down to 0, and rest your palm across all 6 strings."
    ),
    StepSpec(
        id: "1d_rhythm_t10_muted",
        aliases: ["1d_neck_t10_muted", "1d"],
        order: 4,
        title: "Rhythm Quiet Baseline (Tone 10)",
        triggerMode: "fixed",
        durationSec: 5.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: RHYTHM • All 4 Knobs: 10 • Palm Mute",
        standardBadge: "Switch: NECK • Volume & Tone: 10 • Palm Mute",
        lesPaulPrompt: "Turn Treble Tone back up to 10. Flip switch UP to Rhythm with all 4 knobs at 10, palm muting the strings.",
        standardPrompt: "Turn Tone back up to 10. Select the Neck pickup with Volume and Tone at 10, palm muting the strings."
    ),
    StepSpec(
        id: "1e_rhythm_t0_muted",
        aliases: ["1e_neck_t0_muted", "1e"],
        order: 5,
        title: "Rhythm Tone-Zero \"Woman Tone\" Check",
        triggerMode: "fixed",
        durationSec: 5.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: RHYTHM • Rhythm Tone: 0 • Palm Mute",
        standardBadge: "Switch: NECK • Neck Tone: 0 • Palm Mute",
        lesPaulPrompt: "Turn the top-right Rhythm Tone knob all the way down to 0, resting your palm across all 6 strings.",
        standardPrompt: "Turn the Neck Tone knob all the way down to 0, resting your palm across all 6 strings."
    ),
    StepSpec(
        id: "1f_muted_pick_scrape",
        aliases: ["1f_pick_scrape", "1f"],
        order: 6,
        title: "Muted Pick-Scrape Pickup Cutoff",
        triggerMode: "onset",
        durationSec: 8.0,
        onsetThreshold: 0.0035,
        lesPaulBadge: "All Knobs: 10 • Left-Hand Mute • Treble → Rhythm",
        standardBadge: "All Knobs: 10 • Left-Hand Mute • Bridge → Neck",
        lesPaulPrompt: "Turn Rhythm Tone back to 10! Hold your fretting hand flat across the strings so they cannot ring: brush your pick briskly across all 6 muted strings 4 times on Treble, then flip to Rhythm and brush 4 times.",
        standardPrompt: "Turn Tone back to 10! Hold your fretting hand flat across the strings so they cannot ring: brush your pick briskly across all 6 muted strings 4 times on Bridge, then switch to Neck and brush 4 times."
    ),
    StepSpec(
        id: "2a_toggle_switch_drycircuit",
        aliases: ["2a"],
        order: 7,
        title: "Toggle Switch Contact Bounce Audit",
        triggerMode: "onset",
        durationSec: 10.0,
        onsetThreshold: 0.0038,
        lesPaulBadge: "All 4 Knobs: 10 • Soft Open Chord • 5 Switch Flips",
        standardBadge: "Volume & Tone: 10 • Soft Open Chord • 5 Switch Flips",
        lesPaulPrompt: "Ensure all 4 knobs are at 10. Strum all open strings softly once, and while they ring, flip the toggle switch between Rhythm and Treble 5 times.",
        standardPrompt: "Ensure Volume and Tone are at 10. Strum all open strings softly once, and while they ring, flip the pickup selector between Neck and Bridge 5 times."
    ),
    StepSpec(
        id: "2b_treble_vol_sweep",
        aliases: ["2b_bridge_vol_sweep", "2b"],
        order: 8,
        title: "Treble Volume Pot Track & Ground Seal",
        triggerMode: "onset",
        durationSec: 8.5,
        onsetThreshold: 0.0038,
        lesPaulBadge: "Switch: TREBLE • Tone: 10 • Sweep Treble Vol 10 → 0 → 10",
        standardBadge: "Switch: BRIDGE • Tone: 10 • Sweep Volume 10 → 0 → 10",
        lesPaulPrompt: "Flip switch DOWN to Treble (Tone at 10). Strum open strings once, then smoothly roll the bottom-left Treble Volume knob from 10 down to 0 and back up to 10.",
        standardPrompt: "Select Bridge pickup (Tone at 10). Strum open strings once, then smoothly roll the Volume knob from 10 down to 0 and back up to 10."
    ),
    StepSpec(
        id: "2c_rhythm_vol_sweep",
        aliases: ["2c_neck_vol_sweep", "2c"],
        order: 9,
        title: "Rhythm Volume Pot Track & Ground Seal",
        triggerMode: "onset",
        durationSec: 8.5,
        onsetThreshold: 0.0038,
        lesPaulBadge: "Switch: RHYTHM • Tone: 10 • Sweep Rhythm Vol 10 → 0 → 10",
        standardBadge: "Switch: NECK • Tone: 10 • Sweep Volume 10 → 0 → 10",
        lesPaulPrompt: "Flip switch UP to Rhythm (Tone at 10). Strum open strings once, then smoothly roll the top-left Rhythm Volume knob from 10 down to 0 and back up to 10.",
        standardPrompt: "Select Neck pickup (Tone at 10). Strum open strings once, then smoothly roll the Neck/Master Volume knob from 10 down to 0 and back up to 10."
    ),
    StepSpec(
        id: "3a_microphonics_tap",
        aliases: ["3a"],
        order: 10,
        title: "Pickup Cover Microphonics Tap",
        triggerMode: "fixed",
        durationSec: 9.0,
        onsetThreshold: 0.0,
        lesPaulBadge: "Switch: MIDDLE • All Knobs: 10 • Strings Firmly Muted",
        standardBadge: "Switch: MIDDLE • All Knobs: 10 • Strings Firmly Muted",
        lesPaulPrompt: "Set toggle switch to Middle (all knobs at 10). Hold your fretting hand firmly over all 6 strings so they cannot ring, then tap the Treble pickup 3 times and Rhythm pickup 3 times with your pick.",
        standardPrompt: "Select Middle position (all knobs at 10). Hold your fretting hand firmly over all 6 strings so they cannot ring, then tap the Bridge pickup 3 times and Neck pickup 3 times with your pick."
    ),
    StepSpec(
        id: "4a_open_strings",
        aliases: ["4a"],
        order: 11,
        title: "Open Strings Baseline (6th → 1st)",
        triggerMode: "onset",
        durationSec: 20.5,
        onsetThreshold: 0.0045,
        lesPaulBadge: "Switch: TREBLE • All 4 Knobs: 10 • Open 6 → 1",
        standardBadge: "Switch: BRIDGE • Volume & Tone: 10 • Open 6 → 1",
        lesPaulPrompt: "Flip switch DOWN to Treble (all knobs at 10). Pluck each open string one by one from 6th (thickest) to 1st (thinnest), letting each ring for 2 seconds.",
        standardPrompt: "Select Bridge pickup (Volume and Tone at 10). Pluck each open string one by one from 6th (thickest) to 1st (thinnest), letting each ring for 2 seconds."
    ),
    StepSpec(
        id: "4b_nut_binding_postbend",
        aliases: ["4b"],
        order: 12,
        title: "Nut Slot Pinching (Post-Bend Return)",
        triggerMode: "onset",
        durationSec: 22.0,
        onsetThreshold: 0.0038,
        lesPaulBadge: "Switch: TREBLE • D, G & B Strings: Bend @ Fret 3 → Pluck Open",
        standardBadge: "Switch: BRIDGE • D, G & B Strings: Bend @ Fret 3 → Pluck Open",
        lesPaulPrompt: "Do not retune. On the 4th (D), 3rd (G), and 2nd (B) strings: bend each up a full step at Fret 3 and release, then pluck open D, open G, and open B cleanly for 2 seconds each.",
        standardPrompt: "Do not retune. On the 4th (D), 3rd (G), and 2nd (B) strings: bend each up a full step at Fret 3 and release, then pluck open D, open G, and open B cleanly for 2 seconds each."
    ),
    StepSpec(
        id: "5a_fret1_all6",
        aliases: ["5a"],
        order: 13,
        title: "Fret 1 Clearance & Nut Action (6th → 1st)",
        triggerMode: "onset",
        durationSec: 20.5,
        onsetThreshold: 0.0045,
        lesPaulBadge: "Switch: TREBLE • Fret 1 • Strings 6 → 1",
        standardBadge: "Switch: BRIDGE • Fret 1 • Strings 6 → 1",
        lesPaulPrompt: "Press cleanly at the 1st fret and pluck each string from 6th down to 1st, letting each note ring 2 seconds.",
        standardPrompt: "Press cleanly at the 1st fret and pluck each string from 6th down to 1st, letting each note ring 2 seconds."
    ),
    StepSpec(
        id: "5b_fret12_all6",
        aliases: ["5b"],
        order: 14,
        title: "12th-Fret Intonation & Octave Sustain",
        triggerMode: "onset",
        durationSec: 24.5,
        onsetThreshold: 0.0045,
        lesPaulBadge: "Switch: TREBLE • Fret 12 (Light Touch) • Strings 6 → 1",
        standardBadge: "Switch: BRIDGE • Fret 12 (Light Touch) • Strings 6 → 1",
        lesPaulPrompt: "Using feather-light finger pressure right behind the 12th fret (optional: 12th-fret harmonic first), pluck strings 6 down to 1, letting each ring 2 seconds.",
        standardPrompt: "Using feather-light finger pressure right behind the 12th fret (optional: 12th-fret harmonic first), pluck strings 6 down to 1, letting each ring 2 seconds."
    ),
    StepSpec(
        id: "5c_fret15_neck_stratitis",
        aliases: ["5c"],
        order: 15,
        title: "Fret 15 Neck-Pickup Magnetic Pull",
        triggerMode: "onset",
        durationSec: 12.0,
        onsetThreshold: 0.0038,
        lesPaulBadge: "Switch: RHYTHM • Fret 15 • G, B & High E Strings",
        standardBadge: "Switch: NECK • Fret 15 • G, B & High E Strings",
        lesPaulPrompt: "Flip switch UP to Rhythm. Play Fret 15 on the 3rd (G), 2nd (B), and 1st (High E) strings, letting each ring 2.5 seconds.",
        standardPrompt: "Select Neck pickup. Play Fret 15 on the 3rd (G), 2nd (B), and 1st (High E) strings, letting each ring 2.5 seconds."
    ),
    StepSpec(
        id: "6a_g_string_chromatic_1_14",
        aliases: ["6a"],
        order: 16,
        title: "G-String Neck Resonance Sweep (Frets 1 → 14)",
        triggerMode: "onset",
        durationSec: 44.0,
        onsetThreshold: 0.0045,
        lesPaulBadge: "Switch: TREBLE • 3rd (G) String • Frets 1 → 14",
        standardBadge: "Switch: BRIDGE • 3rd (G) String • Frets 1 → 14",
        lesPaulPrompt: "Flip switch DOWN to Treble. Seated normally, play Frets 1 through 14 one by one on the plain 3rd (G) string, letting each note ring 2 seconds.",
        standardPrompt: "Select Bridge pickup. Seated normally, play Frets 1 through 14 one by one on the plain 3rd (G) string, letting each note ring 2 seconds."
    ),
    StepSpec(
        id: "6b_d_string_chromatic_1_12",
        aliases: ["6b"],
        order: 17,
        title: "D-String Structural Cross-Check (Frets 1 → 12)",
        triggerMode: "onset",
        durationSec: 37.0,
        onsetThreshold: 0.0045,
        lesPaulBadge: "Switch: TREBLE • 4th (Wound D) String • Frets 1 → 12",
        standardBadge: "Switch: BRIDGE • 4th (Wound D) String • Frets 1 → 12",
        lesPaulPrompt: "Final step: move one string thicker to the wound 4th (D) string and play Frets 1 through 12 one by one, letting each note ring 2 seconds.",
        standardPrompt: "Final step: move one string thicker to the wound 4th (D) string and play Frets 1 through 12 one by one, letting each note ring 2 seconds."
    )
]

func resolveStepSpec(_ raw: String) -> StepSpec? {
    let key = raw.lowercased().replacingOccurrences(of: ".wav", with: "")
    for s in BENCH_STEPS {
        if s.id == key || s.aliases.contains(key) { return s }
    }
    for s in BENCH_STEPS {
        if key.hasPrefix(s.id) || s.aliases.contains(where: { key.hasPrefix($0 + "_") }) { return s }
    }
    return nil
}

// ============================================================================
// Session Context Model (Persisted Across Live Steps in gitignored memory/)
// ============================================================================

struct LockedOpenString: Codable {
    let stringNumber: Int // 6 down to 1
    let stringIndex: Int  // 0 (6th) .. 5 (1st)
    let midi: Int
    let name: String
    let f1: Double
    let inharmonicityB: Double
    let plainDiaMils: Double
    let hiHarmDb: Double
    let t60Energy: Double
    let etaStruct: Double
    let rmsDb: Double
}

struct QuietStepRef: Codable {
    let statFloorDb: Double
    let hum60Db: Double
    let buzz180_900Db: Double
    let combinedMainsDb: Double
}

struct BenchSessionContext: Codable {
    var guitarName: String = "Electric Guitar"
    var controlStyle: String = "les_paul" // "les_paul" | "standard"
    var scaleLengthInches: Double = 24.75
    var tuningLabel: String? = nil
    var openStrings: [LockedOpenString]? = nil // length 6, ordered 6th (idx 0) -> 1st (idx 5)
    var step1aRef: QuietStepRef? = nil
}

func loadSessionContext(_ path: String?) -> BenchSessionContext {
    guard let p = path, !p.isEmpty,
          let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
          let ctx = try? JSONDecoder().decode(BenchSessionContext.self, from: data) else {
        return BenchSessionContext()
    }
    return ctx
}

func saveSessionContext(_ ctx: BenchSessionContext, to path: String?) {
    guard let p = path, !p.isEmpty else { return }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(ctx) {
        let url = URL(fileURLWithPath: p)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
    }
}

// ============================================================================
// WAV Loader (Supports Float32, Int16, Int24, Int32 + Auto-Resample to 48 kHz)
// ============================================================================

func loadWavFloat32(_ path: String) -> [Float] {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return [] }
    let bytes = [UInt8](data)
    guard bytes.count > 44 else { return [] }

    var audioFormat: UInt16 = 3
    var numChannels: UInt16 = 1
    var sampleRate: UInt32 = 48000
    var bitsPerSample: UInt16 = 32
    var rawSamples: [Float] = []

    var idx = 12
    while idx + 8 <= bytes.count {
        let c0 = bytes[idx], c1 = bytes[idx+1], c2 = bytes[idx+2], c3 = bytes[idx+3]
        let chunkSz = Int(UInt32(bytes[idx+4]) | (UInt32(bytes[idx+5]) << 8) | (UInt32(bytes[idx+6]) << 16) | (UInt32(bytes[idx+7]) << 24))
        let start = idx + 8
        if c0 == 0x66 && c1 == 0x6D && c2 == 0x74 && c3 == 0x20 { // "fmt "
            if start + 16 <= bytes.count {
                audioFormat = UInt16(bytes[start]) | (UInt16(bytes[start+1]) << 8)
                numChannels = max(1, UInt16(bytes[start+2]) | (UInt16(bytes[start+3]) << 8))
                sampleRate = UInt32(bytes[start+4]) | (UInt32(bytes[start+5]) << 8) | (UInt32(bytes[start+6]) << 16) | (UInt32(bytes[start+7]) << 24)
                bitsPerSample = UInt16(bytes[start+14]) | (UInt16(bytes[start+15]) << 8)
            }
        } else if c0 == 0x64 && c1 == 0x61 && c2 == 0x74 && c3 == 0x61 { // "data"
            let avail = min(chunkSz, bytes.count - start)
            let ch = Int(numChannels)
            if (audioFormat == 3 || audioFormat == 0xFFFE) && bitsPerSample == 32 {
                let totalFloats = avail / 4
                let frames = totalFloats / ch
                var interleaved = [Float](repeating: 0, count: frames * ch)
                _ = interleaved.withUnsafeMutableBytes { dst in
                    data.copyBytes(to: dst, from: start..<(start + frames * ch * 4))
                }
                if ch == 1 {
                    rawSamples = interleaved
                } else {
                    rawSamples = [Float](repeating: 0, count: frames)
                    for i in 0..<frames { rawSamples[i] = interleaved[i * ch] }
                }
            } else if bitsPerSample == 16 {
                let frames = (avail / 2) / ch
                rawSamples = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let off = start + i * ch * 2
                    let u = UInt16(bytes[off]) | (UInt16(bytes[off+1]) << 8)
                    let s = Int16(bitPattern: u)
                    rawSamples[i] = Float(s) / 32768.0
                }
            } else if bitsPerSample == 24 {
                let frames = (avail / 3) / ch
                rawSamples = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let off = start + i * ch * 3
                    var v = Int32(bytes[off]) | (Int32(bytes[off+1]) << 8) | (Int32(bytes[off+2]) << 16)
                    if (v & 0x800000) != 0 { v |= ~0xFFFFFF }
                    rawSamples[i] = Float(v) / 8388608.0
                }
            } else if bitsPerSample == 32 && audioFormat == 1 {
                let frames = (avail / 4) / ch
                rawSamples = [Float](repeating: 0, count: frames)
                for i in 0..<frames {
                    let off = start + i * ch * 4
                    let u = UInt32(bytes[off]) | (UInt32(bytes[off+1]) << 8) | (UInt32(bytes[off+2]) << 16) | (UInt32(bytes[off+3]) << 24)
                    rawSamples[i] = Float(Int32(bitPattern: u)) / 2147483648.0
                }
            }
            break
        }
        idx += 8 + chunkSz + (chunkSz % 2)
    }

    if rawSamples.isEmpty || sampleRate == 48000 || sampleRate == 0 {
        return rawSamples
    }
    // Resample to 48000 Hz if captured on a 44.1 / 88.2 / 96 kHz interface
    let ratio = Double(sampleRate) / TARGET_SR
    let outCount = Int(Double(rawSamples.count) / ratio)
    guard outCount > 16 else { return rawSamples }
    var resampled = [Float](repeating: 0, count: outCount)
    for i in 0..<outCount {
        let srcPos = Double(i) * ratio
        let i0 = min(rawSamples.count - 1, Int(srcPos))
        let i1 = min(rawSamples.count - 1, i0 + 1)
        let frac = Float(srcPos - Double(i0))
        resampled[i] = rawSamples[i0] * (1.0 - frac) + rawSamples[i1] * frac
    }
    return resampled
}

// ============================================================================
// Parseval-Calibrated Accelerate vDSP Real FFT
// ============================================================================

final class RealFFT {
    let n: Int
    let log2n: vDSP_Length
    let setup: FFTSetupD
    let window: [Double]
    let winPower: Double

    init(n: Int) {
        self.n = n
        self.log2n = vDSP_Length(round(log2(Double(n))))
        self.setup = vDSP_create_fftsetupD(self.log2n, FFTRadix(kFFTRadix2))!
        var w = [Double](repeating: 0, count: n)
        vDSP_hann_windowD(&w, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        self.window = w
        var wp = 0.0
        for v in w { wp += v * v }
        self.winPower = wp
    }
    deinit { vDSP_destroy_fftsetupD(setup) }

    func psd(_ slice: ArraySlice<Float>) -> [Double] {
        var realIn = [Double](repeating: 0, count: n)
        let cnt = min(n, slice.count)
        var i = 0
        for v in slice.prefix(cnt) { realIn[i] = Double(v) * window[i]; i += 1 }
        let half = n / 2
        var re = [Double](repeating: 0, count: half)
        var im = [Double](repeating: 0, count: half)
        re.withUnsafeMutableBufferPointer { rePtr in
            im.withUnsafeMutableBufferPointer { imPtr in
                var split = DSPDoubleSplitComplex(realp: rePtr.baseAddress!, imagp: imPtr.baseAddress!)
                realIn.withUnsafeBytes { raw in
                    let cPtr = raw.bindMemory(to: DSPDoubleComplex.self).baseAddress!
                    vDSP_ctozD(cPtr, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zripD(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }
        let scale = 2.0 / (TARGET_SR * winPower * 4.0)
        var out = [Double](repeating: 0, count: half)
        out[0] = (re[0] * re[0]) * scale * 0.5
        for k in 1..<half { out[k] = (re[k] * re[k] + im[k] * im[k]) * scale }
        return out
    }
}

let fft64k = RealFFT(n: 65536)
let fft8k  = RealFFT(n: 8192)
let fft4k  = RealFFT(n: 4096)
let fft2k  = RealFFT(n: 2048)

// ============================================================================
// CoreAudio Universal Device Enumeration & Raw Float32 Capture
// ============================================================================

struct AudioDeviceInfo: Codable {
    let id: UInt32
    let uid: String
    let name: String
    let sampleRate: Double
    let inputChannels: Int
    let suggestedChannel: Int
    let suggestedChannelLabel: String
    let isBuiltInMic: Bool
}

struct ListDevicesResponse: Codable {
    let ok: Bool
    let defaultDeviceId: UInt32?
    let defaultDeviceUid: String?
    let defaultChannel: Int
    let devices: [AudioDeviceInfo]
}

func enumerateCoreAudioInputDevices() -> ListDevicesResponse {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var sz: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &sz) == noErr,
          sz > 0 else {
        return ListDevicesResponse(ok: true, defaultDeviceId: nil, defaultDeviceUid: nil, defaultChannel: 1, devices: [])
    }
    var devIds = [AudioDeviceID](repeating: 0, count: Int(sz) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &sz, &devIds)

    var infos: [AudioDeviceInfo] = []
    for d in devIds {
        // Count input channels
        var streamAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamSz: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(d, &streamAddr, 0, nil, &streamSz) == noErr,
              streamSz >= UInt32(MemoryLayout<AudioBufferList>.size) else { continue }
        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(streamSz), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        guard AudioObjectGetPropertyData(d, &streamAddr, 0, nil, &streamSz, rawPtr) == noErr else { continue }
        let abl = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
        var inCh = 0
        for b in abl { inCh += Int(b.mNumberChannels) }
        guard inCh >= 1 else { continue }

        // Name
        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var nameSz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let name: String
        if AudioObjectGetPropertyData(d, &nameAddr, 0, nil, &nameSz, &cfName) == noErr,
           let nm = cfName?.takeRetainedValue() as String? {
            name = nm
        } else {
            name = "Audio Device \(d)"
        }

        // UID
        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUid: Unmanaged<CFString>?
        var uidSz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let uid: String
        if AudioObjectGetPropertyData(d, &uidAddr, 0, nil, &uidSz, &cfUid) == noErr,
           let u = cfUid?.takeRetainedValue() as String? {
            uid = u
        } else {
            uid = "\(d)"
        }

        // Sample rate
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var sr: Float64 = 48000.0
        var srSz = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(d, &srAddr, 0, nil, &srSz, &sr)

        let lower = name.lowercased()
        let lowerUid = uid.lowercased()
        let isBuiltIn = lower.contains("macbook") || lower.contains("built-in") || lower.contains("imac") || lower.contains("iphone microphone") || lower.contains("airpods")
        let isVirtual = lower.contains("teams") || lower.contains("zoom") || lower.contains("blackhole") || lower.contains("soundflower") || lower.contains("loopback") || lowerUid.contains("loopback") || lowerUid.contains("aggregate")

        var sugCh = 1
        var sugLabel = "Channel 1 (1 MΩ Hi-Z DI)"
        if (name.contains("FM9") || name.contains("FM3") || name.contains("Axe-Fx")) && inCh >= 5 {
            sugCh = 5
            sugLabel = "Channel 5 (Raw 1 MΩ Guitar DI)"
        } else if lower.contains("helix") && inCh >= 7 {
            sugCh = 7
            sugLabel = "Channel 7 (Raw Guitar DI)"
        } else if inCh == 2 && !isBuiltIn {
            sugCh = 1
            sugLabel = "Channel 1 (1 MΩ Instrument)"
        }

        if isVirtual && inCh > 0 {
            sugLabel = "Channel 1 (Virtual Audio)"
        }

        infos.append(AudioDeviceInfo(
            id: UInt32(d),
            uid: uid,
            name: name,
            sampleRate: sr,
            inputChannels: inCh,
            suggestedChannel: sugCh,
            suggestedChannelLabel: sugLabel,
            isBuiltInMic: isBuiltIn || isVirtual
        ))
    }

    // Sort: FM9 / dedicated hardware audio interfaces first, built-in/virtual last
    infos.sort { a, b in
        let aFM9 = a.name.contains("FM9")
        let bFM9 = b.name.contains("FM9")
        if aFM9 != bFM9 { return aFM9 }
        if a.isBuiltInMic != b.isBuiltInMic { return !a.isBuiltInMic }
        return a.name < b.name
    }

    let defDev = infos.first
    return ListDevicesResponse(
        ok: true,
        defaultDeviceId: defDev?.id,
        defaultDeviceUid: defDev?.uid,
        defaultChannel: defDev?.suggestedChannel ?? 1,
        devices: infos
    )
}

func resolveAudioDevice(_ query: String?) -> AudioDeviceInfo? {
    let catalog = enumerateCoreAudioInputDevices()
    guard let q = query, !q.isEmpty else { return catalog.devices.first }
    if let numId = UInt32(q), let hit = catalog.devices.first(where: { $0.id == numId }) {
        return hit
    }
    if let hit = catalog.devices.first(where: { $0.uid == q || $0.name.caseInsensitiveCompare(q) == .orderedSame }) {
        return hit
    }
    return catalog.devices.first(where: { $0.name.localizedCaseInsensitiveContains(q) })
}

// Guardrail: Ensure FM9 Input 1 = ANALOG (0.0) when FM9 is used; no-op on any non-FM9 interface
func ensureFM9AnalogInput1IfPresent(deviceName: String) {
    guard deviceName.contains("FM9") else { return }
    var client = MIDIClientRef(), outPort = MIDIPortRef(), dest = MIDIEndpointRef()
    guard MIDIClientCreate("AmpTailorGuitarBench" as CFString, nil, nil, &client) == noErr,
          MIDIOutputPortCreate(client, "Out" as CFString, &outPort) == noErr else { return }
    defer { MIDIClientDispose(client) }
    for i in 0..<MIDIGetNumberOfDestinations() {
        let ep = MIDIGetDestination(i)
        var cf: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(ep, kMIDIPropertyName, &cf) == noErr,
           let nm = cf?.takeRetainedValue() as String?, nm.contains("FM9") {
            dest = ep; break
        }
    }
    guard dest != 0 else { return }
    let v = Float(0.0).bitPattern
    var msg: [UInt8] = [
        0xF0, 0x00, 0x01, 0x74, 0x12, 0x01,
        0x09, 0x00, 0x01, 0x00, 72, 0x00,
        UInt8(v & 0x7F), UInt8((v >> 7) & 0x7F), UInt8((v >> 14) & 0x7F), UInt8((v >> 21) & 0x7F), UInt8((v >> 28) & 0x0F),
        0, 0, 0, 0
    ]
    var cs: UInt8 = 0
    for b in msg { cs ^= b }
    msg.append(cs & 0x7F)
    msg.append(0xF7)
    var buf = [UInt8](repeating: 0, count: 128)
    buf.withUnsafeMutableBytes { raw in
        let pl = raw.baseAddress!.assumingMemoryBound(to: MIDIPacketList.self)
        var p = MIDIPacketListInit(pl)
        p = MIDIPacketListAdd(pl, 128, p, 0, msg.count, msg)
        MIDISend(outPort, dest, pl)
    }
    usleep(60_000)
}

final class UniversalDICaptureStream {
    let lock = NSLock()
    let channelZeroIdx: Int
    let hwSampleRate: Double
    var recording = false
    var waitingForOnset = false
    var onsetThreshold: Float = 0.004
    var onsetDetected = false
    var preRoll: [Float]
    var preIdx = 0
    var preCount = 0
    var buffer: [Float] = []
    var targetFrames: Int = 0
    var recentSq: Double = 0
    var recentPeak: Float = 0
    var recentCount: Int = 0

    init(channel1Indexed: Int, sampleRate: Double) {
        self.channelZeroIdx = max(0, channel1Indexed - 1)
        self.hwSampleRate = sampleRate > 8000 ? sampleRate : 48000.0
        self.preRoll = [Float](repeating: 0, count: Int(0.20 * self.hwSampleRate))
    }

    func beginFixed(seconds: Double) {
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        targetFrames = Int(seconds * hwSampleRate)
        buffer.reserveCapacity(targetFrames + 4096)
        waitingForOnset = false
        onsetDetected = true
        recording = true
        lock.unlock()
    }

    func beginOnsetTriggered(secondsAfterOnset: Double, threshold: Float) {
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        targetFrames = Int(secondsAfterOnset * hwSampleRate)
        buffer.reserveCapacity(targetFrames + preRoll.count + 4096)
        preIdx = 0
        preCount = 0
        onsetThreshold = threshold
        onsetDetected = false
        waitingForOnset = true
        recording = true
        lock.unlock()
    }

    func pollTelemetry() -> (done: Bool, triggered: Bool, progressSec: Double, targetSec: Double, windowRmsDb: Double, windowPeakDb: Double) {
        lock.lock()
        let d = !recording
        let trig = onsetDetected
        let prog = Double(buffer.count) / hwSampleRate
        let targ = Double(targetFrames) / hwSampleRate
        let n = max(1, recentCount)
        let rDb = 10.0 * log10(max(recentSq / Double(n), 1e-24))
        let pDb = 20.0 * log10(max(Double(recentPeak), 1e-12))
        recentSq = 0
        recentPeak = 0
        recentCount = 0
        lock.unlock()
        return (d, trig, prog, targ, rDb, pDb)
    }

    func saveTo48kFloatWav(path: String) throws {
        lock.lock()
        recording = false
        waitingForOnset = false
        let raw = buffer
        lock.unlock()

        let samples48k: [Float]
        if abs(hwSampleRate - TARGET_SR) < 1.0 || raw.isEmpty {
            samples48k = raw
        } else {
            let ratio = hwSampleRate / TARGET_SR
            let outLen = max(1, Int(Double(raw.count) / ratio))
            var out = [Float](repeating: 0, count: outLen)
            for i in 0..<outLen {
                let pos = Double(i) * ratio
                let i0 = min(raw.count - 1, Int(pos))
                let i1 = min(raw.count - 1, i0 + 1)
                let f = Float(pos - Double(i0))
                out[i] = raw[i0] * (1.0 - f) + raw[i1] * f
            }
            samples48k = out
        }

        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: TARGET_SR,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ]
        let outFile = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TARGET_SR, channels: 1, interleaved: false)!
        let cap = max(1, samples48k.count)
        let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(cap))!
        pcm.frameLength = AVAudioFrameCount(samples48k.count)
        if !samples48k.isEmpty {
            let dst = pcm.floatChannelData![0]
            for i in 0..<samples48k.count { dst[i] = samples48k[i] }
        }
        try outFile.write(from: pcm)
    }
}

func captureStepAudio(device: AudioDeviceInfo, channel: Int, spec: StepSpec, outPath: String, durationOverride: Double?, maxWaitSec: Double = 38.0, emitTelemetry: Bool = true) throws {
    guard channel >= 1 && channel <= device.inputChannels else {
        throw NSError(domain: "GuitarBench", code: 2, userInfo: [NSLocalizedDescriptionKey: "Requested channel \(channel) exceeds device '\(device.name)' input channels (\(device.inputChannels))."])
    }
    ensureFM9AnalogInput1IfPresent(deviceName: device.name)
    defer { ensureFM9AnalogInput1IfPresent(deviceName: device.name) }

    let stream = UniversalDICaptureStream(channel1Indexed: channel, sampleRate: device.sampleRate)
    var proc: AudioDeviceIOProcID?
    let st = AudioDeviceCreateIOProcID(AudioDeviceID(device.id), { (_, _, inData, _, outData, _, cd) -> OSStatus in
        let s = Unmanaged<UniversalDICaptureStream>.fromOpaque(cd!).takeUnretainedValue()
        let outAbl = UnsafeMutableAudioBufferListPointer(outData)
        for b in outAbl {
            if let m = b.mData { memset(m, 0, Int(b.mDataByteSize)) }
        }
        let inAbl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard !inAbl.isEmpty else { return noErr }

        // Support both single interleaved buffer and multi-buffer non-interleaved CoreAudio streams
        var totalChOffset = 0
        var targetBufIdx = -1
        var localCh = 0
        for (bIdx, buf) in inAbl.enumerated() {
            let nch = Int(buf.mNumberChannels)
            if s.channelZeroIdx >= totalChOffset && s.channelZeroIdx < totalChOffset + nch {
                targetBufIdx = bIdx
                localCh = s.channelZeroIdx - totalChOffset
                break
            }
            totalChOffset += nch
        }
        guard targetBufIdx >= 0,
              let ip = inAbl[targetBufIdx].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let nch = max(1, Int(inAbl[targetBufIdx].mNumberChannels))
        let fr = Int(inAbl[targetBufIdx].mDataByteSize) / (4 * nch)

        s.lock.lock()
        for i in 0..<fr {
            let x = ip[i * nch + localCh]
            let ax = abs(x)
            s.recentSq += Double(x) * Double(x)
            if ax > s.recentPeak { s.recentPeak = ax }
            s.recentCount += 1

            if s.recording {
                if s.waitingForOnset && !s.onsetDetected {
                    if !s.preRoll.isEmpty {
                        s.preRoll[s.preIdx] = x
                        s.preIdx = (s.preIdx + 1) % s.preRoll.count
                        if s.preCount < s.preRoll.count { s.preCount += 1 }
                    }
                    if ax >= s.onsetThreshold {
                        s.onsetDetected = true
                        s.waitingForOnset = false
                        if !s.preRoll.isEmpty {
                            let start = (s.preIdx - s.preCount + s.preRoll.count) % s.preRoll.count
                            for k in 0..<s.preCount {
                                s.buffer.append(s.preRoll[(start + k) % s.preRoll.count])
                            }
                        }
                    }
                } else if s.onsetDetected {
                    if s.buffer.count < s.targetFrames {
                        s.buffer.append(x)
                    }
                    if s.buffer.count >= s.targetFrames {
                        s.recording = false
                    }
                }
            }
        }
        s.lock.unlock()
        return noErr
    }, Unmanaged.passUnretained(stream).toOpaque(), &proc)

    guard st == noErr, let ioProc = proc else {
        throw NSError(domain: "GuitarBench", code: Int(st), userInfo: [NSLocalizedDescriptionKey: "CoreAudio IOProc creation failed (\(st)) on '\(device.name)'."])
    }

    let startStatus = AudioDeviceStart(AudioDeviceID(device.id), ioProc)
    guard startStatus == noErr else {
        AudioDeviceDestroyIOProcID(AudioDeviceID(device.id), ioProc)
        throw NSError(domain: "GuitarBench", code: Int(startStatus), userInfo: [NSLocalizedDescriptionKey: "CoreAudio failed to start '\(device.name)' (\(startStatus))."])
    }
    defer {
        AudioDeviceStop(AudioDeviceID(device.id), ioProc)
        AudioDeviceDestroyIOProcID(AudioDeviceID(device.id), ioProc)
    }

    let dur = durationOverride ?? spec.durationSec
    if spec.triggerMode == "onset" {
        stream.beginOnsetTriggered(secondsAfterOnset: dur, threshold: spec.onsetThreshold)
    } else {
        stream.beginFixed(seconds: dur)
    }

    let tStart = Date()
    while true {
        usleep(85_000)
        let tel = stream.pollTelemetry()
        if emitTelemetry {
            let phase = tel.triggered ? "recording" : "waiting_onset"
            let waited = Date().timeIntervalSince(tStart)
            let line = String(
                format: "TELEMETRY:{\"phase\":\"%@\",\"triggered\":%@,\"rmsDb\":%.1f,\"peakDb\":%.1f,\"elapsedSec\":%.2f,\"targetSec\":%.2f,\"waitedSec\":%.2f}",
                phase,
                tel.triggered ? "true" : "false",
                roundTo(tel.windowRmsDb, 1),
                roundTo(tel.windowPeakDb, 1),
                roundTo(tel.progressSec, 2),
                roundTo(tel.targetSec, 2),
                roundTo(waited, 2)
            )
            print(line)
            fflush(stdout)
        }
        if tel.done { break }
        if !tel.triggered && Date().timeIntervalSince(tStart) > maxWaitSec {
            // Timed out waiting for pluck — capture short window so validator emits clean silent-input prompt
            stream.beginFixed(seconds: min(2.0, dur))
        }
    }
    try stream.saveTo48kFloatWav(path: outPath)
}

// ============================================================================
// Core Physics Estimators (v4 Parseval + Pre-Onset Subtraction + 2-Pole Prony)
// ============================================================================

struct QuietAnalysis {
    let statFloorDb: Double
    let hum60Db: Double
    let buzz180_900Db: Double
    let combinedMainsDb: Double
    let quietFramesPct: Double
    let frameStdDb: Double
    let rawPeakHz: Double
    let rawRiseDb: Double
    let notchedLinPsd: [Double]
}

func analyzeQuietStep(_ x: [Float], minHz: Double, maxHz: Double) -> QuietAnalysis {
    let nfft = 8192, hop = 2048
    let df = TARGET_SR / Double(nfft)
    guard x.count >= nfft else {
        return QuietAnalysis(statFloorDb: -120, hum60Db: -120, buzz180_900Db: -120, combinedMainsDb: -120, quietFramesPct: 0, frameStdDb: 99, rawPeakHz: 0, rawRiseDb: 0, notchedLinPsd: [])
    }
    var frames: [(eDb: Double, eLin: Double, p: [Double])] = []
    var quietCount = 0
    var pos = 0
    let k100 = max(1, Int(100.0 / df))
    let k8k  = min(nfft / 2 - 1, Int(8000.0 / df))
    while pos + nfft <= x.count {
        let p = fft8k.psd(x[pos..<(pos + nfft)])
        var eBand = 0.0
        for k in k100...k8k { eBand += p[k] * df }
        let eDb = 10.0 * log10(max(eBand, 1e-28))
        if eDb < -88.0 { quietCount += 1 }
        frames.append((eDb, eBand, p))
        pos += hop
    }
    let quietPct = 100.0 * Double(quietCount) / Double(max(1, frames.count))
    let meanDb = frames.reduce(0.0) { $0 + $1.eDb } / Double(max(1, frames.count))
    let varDb = frames.reduce(0.0) { $0 + ($1.eDb - meanDb) * ($1.eDb - meanDb) } / Double(max(1, frames.count))
    let stdDb = sqrt(varDb)

    frames.sort { $0.eLin < $1.eLin }
    let keep = max(2, Int(Double(frames.count) * 0.50))
    var med = [Double](repeating: 0, count: nfft / 2)
    for k in 0..<med.count {
        var col = [Double](repeating: 0, count: keep)
        for i in 0..<keep { col[i] = frames[i].p[k] }
        col.sort()
        med[k] = col[keep / 2] / 0.693147
    }

    func bandPwr(_ f: Double, _ hw: Double) -> Double {
        let a = max(1, Int(round((f - hw)/df))), b = min(med.count - 1, Int(round((f + hw)/df)))
        var s = 0.0
        for k in a...b { s += med[k] * df }
        return s
    }
    let p60 = bandPwr(60, 9)
    let hum60 = 10.0 * log10(max(p60, 1e-26))
    var buzzS = 0.0
    for h in [180.0, 300.0, 420.0, 540.0, 660.0, 780.0, 900.0] { buzzS += bandPwr(h, 9) }
    let buzzDb = 10.0 * log10(max(buzzS, 1e-26))
    let mainsDb = 10.0 * log10(max(p60 + buzzS, 1e-26))

    var logP = med.map { 10.0 * log10(max($0, 1e-28)) }
    for m in 1...180 {
        let kc = Int(round(Double(m) * 60.0 / df))
        if kc - 3 >= 2 && kc + 3 < logP.count - 1 {
            let L = logP[kc - 3], R = logP[kc + 3]
            for k in (kc - 2)...(kc + 2) { logP[k] = L + (R - L) * Double(k - (kc - 3)) / 6.0 }
        }
    }
    var despiked = logP
    for k in 6..<(logP.count - 6) {
        var win = Array(logP[(k - 5)...(k + 5)]); win.sort()
        if logP[k] > win[5] + 1.8 { despiked[k] = win[5] }
    }
    let notchedLin = despiked.map { pow(10.0, $0 / 10.0) }
    var notchPwr = 0.0
    for k in Int(100.0/df)...Int(10000.0/df) { notchPwr += notchedLin[k] * df }
    let statDb = 10.0 * log10(max(notchPwr, 1e-26))

    var sm = despiked
    let hs = 16
    for k in (hs + 2)..<(despiked.count - hs - 2) {
        var acc = 0.0; for j in -hs...hs { acc += despiked[k + j] }
        sm[k] = acc / Double(2 * hs + 1)
    }
    let k0 = max(2, Int(round(minHz / df))), k1 = min(sm.count - 3, Int(round(maxHz / df)))
    var bestK = k0
    if k0 <= k1 {
        for k in k0...k1 { if sm[k] > sm[bestK] { bestK = k } }
    }
    var hfFloor = 0.0, cnt = 0
    for k in Int(7500.0/df)...Int(10500.0/df) { hfFloor += sm[k]; cnt += 1 }
    hfFloor /= Double(max(1, cnt))

    return QuietAnalysis(
        statFloorDb: statDb,
        hum60Db: hum60,
        buzz180_900Db: buzzDb,
        combinedMainsDb: mainsDb,
        quietFramesPct: quietPct,
        frameStdDb: stdDb,
        rawPeakHz: Double(bestK) * df,
        rawRiseDb: sm[bestK] - hfFloor,
        notchedLinPsd: notchedLin
    )
}

func computeWomanTonePeak(t10: QuietAnalysis, t0: QuietAnalysis) -> Double {
    let df = TARGET_SR / 8192.0
    let n = min(t10.notchedLinPsd.count, t0.notchedLinPsd.count)
    guard n > 200 else { return t0.rawPeakHz }
    var wDiff = [Double](repeating: -200, count: n)
    for k in 1..<n {
        let d = max(1e-24, t0.notchedLinPsd[k] - 0.85 * t10.notchedLinPsd[k])
        wDiff[k] = 10.0 * log10(d)
    }
    var wSm = wDiff
    for k in 8..<(n - 8) {
        var acc = 0.0; for j in -6...6 { acc += wDiff[k + j] }
        wSm[k] = acc / 13.0
    }
    var wBestK = Int(255.0 / df)
    for k in Int(255.0 / df)...Int(720.0 / df) {
        if wSm[k] > wSm[wBestK] { wBestK = k }
    }
    return Double(wBestK) * df
}

struct PickScrapeAnalysis {
    let scrapeCount: Int
    let peakRmsDb: Double
    let medianDecaySec: Double
    let spectralTiltDb: Double
    let trebleCutoffHz: Double
    let rhythmCutoffHz: Double
}

func analyzeMutedPickScrape(_ x: [Float]) -> PickScrapeAnalysis {
    let hop = 480 // 10ms
    let nb = x.count / hop
    guard nb > 25 else {
        return PickScrapeAnalysis(scrapeCount: 0, peakRmsDb: -120, medianDecaySec: 0, spectralTiltDb: -60, trebleCutoffHz: 0, rhythmCutoffHz: 0)
    }
    var env = [Double](repeating: -120, count: nb)
    for b in 0..<nb {
        var sq = 0.0
        for i in 0..<hop { let v = Double(x[b * hop + i]); sq += v * v }
        env[b] = 10.0 * log10(max(sq / Double(hop), 1e-26))
    }
    var events: [Int] = []
    var b = 3
    while b < nb - 15 {
        if env[b] > -60.0 && (env[b] - min(env[b - 1], env[b - 2])) > 6.5 {
            var pk = b
            for k in b...min(nb - 1, b + 6) { if env[k] > env[pk] { pk = k } }
            events.append(pk)
            b = pk + 22 // 220ms refractory
        } else { b += 1 }
    }
    guard !events.isEmpty else {
        return PickScrapeAnalysis(scrapeCount: 0, peakRmsDb: env.max() ?? -120, medianDecaySec: 0, spectralTiltDb: -60, trebleCutoffHz: 0, rhythmCutoffHz: 0)
    }

    var decaysT60: [Double] = []
    var tilts: [Double] = []
    let df = TARGET_SR / 4096.0
    var psdsFirst: [[Double]] = []
    var psdsSecond: [[Double]] = []
    let splitIdx = max(1, events.count / 2)

    for (idx, pk) in events.enumerated() {
        var drop20Blocks = 35
        for k in (pk + 1)..<min(nb, pk + 60) {
            if env[k] <= env[pk] - 20.0 {
                drop20Blocks = k - pk
                break
            }
        }
        // T60 extrapolated from -20 dB decay (3x T20)
        decaysT60.append(Double(drop20Blocks) * 0.010 * 3.0)

        let s0 = max(0, (pk - 1) * hop)
        if s0 + 4096 <= x.count {
            let p = fft4k.psd(x[s0..<(s0 + 4096)])
            var lo = 0.0, hi = 0.0
            for k in Int(150.0/df)...Int(450.0/df) { lo += p[k] * df }
            for k in Int(1500.0/df)...Int(3500.0/df) { hi += p[k] * df }
            tilts.append(10.0 * log10(max(hi, 1e-28)) - 10.0 * log10(max(lo, 1e-28)))
            if idx < splitIdx { psdsFirst.append(p) } else { psdsSecond.append(p) }
        }
    }

    func extractCutoff(_ list: [[Double]]) -> Double {
        guard !list.isEmpty else { return 0 }
        var avg = [Double](repeating: 0, count: 2048)
        for p in list {
            var ref = 0.0
            for k in Int(600.0/df)...Int(1600.0/df) { ref += p[k] }
            guard ref > 1e-20 else { continue }
            for k in 2..<2048 {
                let f = Double(k) * df
                // Pre-whiten 1/f pick frictional scrape slope
                avg[k] += (p[k] / ref) * (f / 1000.0)
            }
        }
        let db = avg.map { 10.0 * log10(max($0, 1e-24)) }
        for k in 10..<2030 {
            var s = 0.0; for j in -8...8 { s += db[k + j] }
            avg[k] = s / 17.0
        }
        var pkK = Int(1500.0 / df)
        for k in Int(1500.0 / df)...Int(5500.0 / df) { if avg[k] > avg[pkK] { pkK = k } }
        var cutK = pkK
        for k in pkK...Int(8500.0 / df) {
            if avg[k] <= avg[pkK] - 3.0 { cutK = k; break }
        }
        return Double(cutK) * df
    }

    let c1 = extractCutoff(psdsFirst)
    let c2 = psdsSecond.isEmpty ? c1 : extractCutoff(psdsSecond)
    let pkRms = events.map { env[$0] }.max() ?? -120.0
    return PickScrapeAnalysis(
        scrapeCount: events.count,
        peakRmsDb: pkRms,
        medianDecaySec: medianVal(decaysT60),
        spectralTiltDb: medianVal(tilts),
        trebleCutoffHz: c1,
        rhythmCutoffHz: c2
    )
}

struct SwitchAnalysis {
    let initChordRmsDb: Double
    let chordSnrDb: Double
    let fullSwitchFlips: Int
    let validSpectralFlips: Int
    let hasAlternatingPolarity: Bool
    let leafTransitions: Int
    let medianActiveChatterMs: Double
    let p90ContigBounceMs: Double
    let medianSpikeDbFS: Double
    let severeDropouts: Int
}

func analyzeToggleSwitchStep(_ x: [Float]) -> SwitchAnalysis {
    guard x.count > Int(1.4 * TARGET_SR) else {
        return SwitchAnalysis(initChordRmsDb: -120, chordSnrDb: 0, fullSwitchFlips: 0, validSpectralFlips: 0, hasAlternatingPolarity: false, leafTransitions: 0, medianActiveChatterMs: 0, p90ContigBounceMs: 0, medianSpikeDbFS: -120, severeDropouts: 0)
    }

    // Initial ringing chord RMS (0.05..0.65 s)
    let c0 = Int(0.05 * TARGET_SR), c1 = min(x.count, Int(0.65 * TARGET_SR))
    var sqInit = 0.0
    for i in c0..<c1 { let v = Double(x[i]); sqInit += v * v }
    let initChordDb = 10.0 * log10(max(sqInit / Double(max(1, c1 - c0)), 1e-26))

    let sub = 12 // 0.25 ms slices
    let start = Int(0.55 * TARGET_SR)
    let nSlices = (x.count - start - 4) / sub
    guard nSlices > 220 else {
        return SwitchAnalysis(initChordRmsDb: initChordDb, chordSnrDb: 0, fullSwitchFlips: 0, validSpectralFlips: 0, hasAlternatingPolarity: false, leafTransitions: 0, medianActiveChatterMs: 0, p90ContigBounceMs: 0, medianSpikeDbFS: -120, severeDropouts: 0)
    }

    var d2Db = [Double](repeating: -140, count: nSlices)
    var rmsSlice = [Double](repeating: -140, count: nSlices)
    for s in 0..<nSlices {
        let off = start + s * sub
        var md = 1e-13, sq = 0.0
        for j in 0..<sub {
            let v = Double(x[off + j])
            sq += v * v
            let d2 = abs(v - 2.0 * Double(x[off + j - 1]) + Double(x[off + j - 2]))
            if d2 > md { md = d2 }
        }
        d2Db[s] = 20.0 * log10(md)
        rmsSlice[s] = 10.0 * log10(max(sq / Double(sub), 1e-26))
    }

    let sortedRms = rmsSlice.sorted()
    let floorEst = sortedRms[max(0, sortedRms.count / 10)]
    let chordSnr = max(0.0, initChordDb - min(-90.0, floorEst))

    // Fast strided local background 2nd-diff median over +/- 15ms (+/- 60 slices, 25 samples)
    func localBgMedian(_ center: Int) -> Double {
        var win: [Double] = []
        win.reserveCapacity(25)
        var k = center - 60
        while k <= center + 60 {
            win.append(d2Db[k])
            k += 5
        }
        win.sort()
        return win[win.count / 2]
    }

    // 1. Individual leaf contact actuations (35 ms refractory = 140 slices) for sub-ms Holm bounce metrology
    var leafCenters: [Int] = []
    var s = 80
    var cachedBg = localBgMedian(80)
    var cachedAt = 80
    while s < nSlices - 100 {
        if s - cachedAt >= 8 {
            cachedBg = localBgMedian(s)
            cachedAt = s
        }
        if d2Db[s] > cachedBg + 12.0 && d2Db[s] > -52.0 {
            let bgExact = localBgMedian(s)
            if d2Db[s] > bgExact + 12.0 {
                var pk = s
                for k in s...min(nSlices - 1, s + 20) { if d2Db[k] > d2Db[pk] { pk = k } }
                leafCenters.append(pk)
                s = pk + 140
                if s < nSlices - 100 {
                    cachedBg = localBgMedian(s)
                    cachedAt = s
                }
                continue
            }
        }
        s += 1
    }

    var contigSpans: [Double] = []
    var activeTimes: [Double] = []
    var spikePeaks: [Double] = []
    var dropouts = 0

    for pk in leafCenters {
        let pre = Array(d2Db[max(0, pk - 80)...max(1, pk - 24)]).sorted()
        let pst = Array(d2Db[min(nSlices - 2, pk + 32)...min(nSlices - 1, pk + 88)]).sorted()
        let steady90 = max(pre[pre.count * 9 / 10], pst[pst.count * 9 / 10])
        let thresh = max(-54.0, steady90 + 7.5)

        var left = pk, right = pk
        while left > max(0, pk - 32) {
            var found = false
            for g in 1...5 where left - g >= 0 {
                if d2Db[left - g] > thresh { left -= g; found = true; break }
            }
            if !found { break }
        }
        while right < min(nSlices - 1, pk + 48) {
            var found = false
            for g in 1...5 where right + g < nSlices {
                if d2Db[right + g] > thresh { right += g; found = true; break }
            }
            if !found { break }
        }
        var activeCnt = 0
        for k in left...right { if d2Db[k] > thresh { activeCnt += 1 } }
        contigSpans.append(Double(right - left + 1) * 0.25)
        activeTimes.append(Double(activeCnt) * 0.25)
        spikePeaks.append(d2Db[pk])

        // Oxidized open-circuit leaf check AFTER switch finishes landing (+45..+110 ms = +180..+440 slices)
        if pk + 460 < nSlices {
            let preWindow = Array(rmsSlice[max(0, pk - 120)...max(1, pk - 32)]).sorted()
            let pstWindow = Array(rmsSlice[(pk + 180)...(pk + 440)]).sorted()
            let preRms = preWindow[preWindow.count / 2]
            let pstRms = pstWindow[pstWindow.count / 2]
            let laterRms = Array(rmsSlice[(pk + 440)..<min(nSlices, pk + 1600)]).max() ?? -140.0
            if preRms > -62.0 && pstRms < -82.0 && (preRms - pstRms) > 18.0 && laterRms > -66.0 {
                dropouts += 1
            }
        }
    }

    // 2. Full toggle transitions (210 ms refractory = 840 slices) + alternating 1.5-4 kHz spectral shift
    var fullFlips: [Int] = []
    s = 80
    cachedBg = localBgMedian(80)
    cachedAt = 80
    while s < nSlices - 120 {
        if s - cachedAt >= 8 {
            cachedBg = localBgMedian(s)
            cachedAt = s
        }
        if d2Db[s] > cachedBg + 11.0 && d2Db[s] > -54.0 {
            let bgExact = localBgMedian(s)
            if d2Db[s] > bgExact + 11.0 {
                var pk = s
                for k in s...min(nSlices - 1, s + 40) { if d2Db[k] > d2Db[pk] { pk = k } }
                fullFlips.append(start + pk * sub)
                s = pk + 840
                if s < nSlices - 120 {
                    cachedBg = localBgMedian(s)
                    cachedAt = s
                }
                continue
            }
        }
        s += 1
    }

    let df2 = TARGET_SR / 2048.0
    var validSpectral = 0
    var posShifts = 0
    var negShifts = 0
    for c in fullFlips {
        if c - 3600 >= 0 && c + 5300 <= x.count {
            let pPre = fft2k.psd(x[(c - 3600)..<(c - 3600 + 2048)])
            let pPst = fft2k.psd(x[(c + 3200)..<(c + 3200 + 2048)])
            var lo1 = 0.0, hi1 = 0.0, lo2 = 0.0, hi2 = 0.0
            for k in Int(150.0/df2)...Int(600.0/df2) { lo1 += pPre[k]; lo2 += pPst[k] }
            for k in Int(1500.0/df2)...Int(4000.0/df2) { hi1 += pPre[k]; hi2 += pPst[k] }
            let t1 = 10.0 * log10(max(hi1, 1e-28) / max(lo1, 1e-28))
            let t2 = 10.0 * log10(max(hi2, 1e-28) / max(lo2, 1e-28))
            let shift = t2 - t1
            if abs(shift) >= 1.1 {
                validSpectral += 1
                if shift > 0 { posShifts += 1 } else { negShifts += 1 }
            }
        }
    }

    contigSpans.sort(); activeTimes.sort(); spikePeaks.sort()
    let p90Span = contigSpans.isEmpty ? 0.25 : contigSpans[min(contigSpans.count - 1, contigSpans.count * 9 / 10)]
    let medAct  = activeTimes.isEmpty ? 0.25 : activeTimes[activeTimes.count / 2]
    let medSpk  = spikePeaks.isEmpty ? -120.0 : spikePeaks[spikePeaks.count / 2]

    return SwitchAnalysis(
        initChordRmsDb: initChordDb,
        chordSnrDb: chordSnr,
        fullSwitchFlips: fullFlips.count,
        validSpectralFlips: validSpectral,
        hasAlternatingPolarity: posShifts >= 1 && negShifts >= 1,
        leafTransitions: leafCenters.count,
        medianActiveChatterMs: medAct,
        p90ContigBounceMs: p90Span,
        medianSpikeDbFS: medSpk,
        severeDropouts: dropouts
    )
}

struct PotAnalysis {
    let startPeakDb: Double
    let startTiltDb: Double
    let tone10Valid: Bool
    let groundSealDbFS: Double
    let totalRangeDb: Double
    let postMinRiseDb: Double
    let mutedWiperCrackleDbFS: Double
    let trebleAtMinus6dB: Double
    let wiringType: String
}

func analyzePotStep(_ x: [Float]) -> PotAnalysis {
    let nfft = 4096, hop = 2048
    let df = TARGET_SR / Double(nfft)
    let start = Int(0.35 * TARGET_SR)
    guard x.count > start + nfft * 4 else {
        return PotAnalysis(startPeakDb: -120, startTiltDb: -60, tone10Valid: false, groundSealDbFS: -120, totalRangeDb: 0, postMinRiseDb: 0, mutedWiperCrackleDbFS: -120, trebleAtMinus6dB: 0, wiringType: "Unknown")
    }
    var times: [Double] = [], totDb: [Double] = [], tiltDb: [Double] = []
    var pos = start
    while pos + nfft <= x.count {
        let p = fft4k.psd(x[pos..<(pos + nfft)])
        var tot = 0.0, lo = 0.0, hi = 0.0
        for k in 2..<Int(8000.0/df) { tot += p[k] * df }
        for k in Int(150.0/df)...Int(450.0/df) { lo += p[k] * df }
        for k in Int(1500.0/df)...Int(3500.0/df) { hi += p[k] * df }
        times.append(Double(pos) / TARGET_SR)
        totDb.append(10.0 * log10(max(tot, 1e-28)))
        tiltDb.append(10.0 * log10(max(hi, 1e-28)) - 10.0 * log10(max(lo, 1e-28)))
        pos += hop
    }

    var pkStartIdx = 0
    for i in 0..<min(12, totDb.count) { if totDb[i] > totDb[pkStartIdx] { pkStartIdx = i } }
    let startPk = totDb[pkStartIdx]
    let initTilt = tiltDb[pkStartIdx]
    let toneOk = initTilt > -33.0

    let minVal = totDb.min() ?? -137.0
    let minIdx = totDb.firstIndex(of: minVal) ?? (totDb.count / 2)
    let postMax = totDb.suffix(from: minIdx).max() ?? minVal
    let postRise = postMax - minVal

    var downTiltDeltas: [Double] = []
    for i in (pkStartIdx + 1)..<min(minIdx, pkStartIdx + 35) {
        let atten = startPk - totDb[i]
        if atten >= 4.5 && atten <= 9.5 && totDb[i] > -75.0 {
            let dt = times[i] - times[pkStartIdx]
            downTiltDeltas.append((tiltDb[i] - initTilt) - (-2.2 * dt))
        }
    }
    let trebleRet = downTiltDeltas.isEmpty ? 0.0 : (downTiltDeltas.reduce(0, +) / Double(downTiltDeltas.count))
    let wiring: String
    if trebleRet > -2.5 {
        wiring = "Treble-Bleed Circuit"
    } else if trebleRet >= -8.5 {
        wiring = "1950s-Style Wiring"
    } else {
        wiring = "Modern Standard Wiring"
    }

    var maxMutedWiperD2 = 1e-12
    for i in 2..<totDb.count where totDb[i] < -75.0 {
        let s0 = start + i * hop, s1 = min(x.count - 2, s0 + hop)
        for k in max(4, s0)..<s1 {
            let d2 = abs(Double(x[k]) - 2.0 * Double(x[k - 1]) + Double(x[k - 2]))
            if d2 > maxMutedWiperD2 { maxMutedWiperD2 = d2 }
        }
    }

    return PotAnalysis(
        startPeakDb: startPk,
        startTiltDb: initTilt,
        tone10Valid: toneOk,
        groundSealDbFS: minVal,
        totalRangeDb: startPk - minVal,
        postMinRiseDb: postRise,
        mutedWiperCrackleDbFS: 20.0 * log10(maxMutedWiperD2),
        trebleAtMinus6dB: trebleRet,
        wiringType: wiring
    )
}

struct MicrophonicsAnalysis {
    let tapCount: Int
    let treblePeakDb: Double
    let rhythmPeakDb: Double
    let squealRatioDb: Double // (1.8 - 4.5 kHz) vs (150 - 900 Hz)
    let coverResHz: Double
    let decay20dBMs: Double
    let pitchedStringSustainDetected: Bool
}

func analyzeMicrophonicsStep(_ x: [Float], scaleLenM: Double) -> MicrophonicsAnalysis {
    let hop = 240 // 5 ms
    let nb = x.count / hop
    guard nb > 25 else {
        return MicrophonicsAnalysis(tapCount: 0, treblePeakDb: -120, rhythmPeakDb: -120, squealRatioDb: 0, coverResHz: 0, decay20dBMs: 0, pitchedStringSustainDetected: false)
    }
    var env = [Double](repeating: -120, count: nb)
    for b in 0..<nb {
        var sq = 0.0; for i in 0..<hop { let v = Double(x[b * hop + i]); sq += v * v }
        env[b] = 10.0 * log10(max(sq / Double(hop), 1e-26))
    }
    var taps: [Int] = []
    var b = 5
    while b < nb - 20 {
        if env[b] > -77.0 && (env[b] - min(env[b - 2], env[b - 3])) > 9.0 {
            var pk = b
            for k in b...min(nb - 1, b + 5) { if env[k] > env[pk] { pk = k } }
            taps.append(pk); b = pk + 60
        } else { b += 1 }
    }

    // Check if an unmuted open string rang out (> 0.60 s pitched string sustain whose 250..650 ms tail stays above -64 dBFS)
    var hasRingingOpenString = false
    let candNotes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.62, minFreq: 72.0, maxFreq: 420.0)
    for cn in candNotes where cn.durSec > 0.62 && cn.t60Energy > 1.2 {
        let t0Sample = Int((cn.onsetSec + 0.26) * TARGET_SR)
        let t1Sample = min(x.count, Int((cn.onsetSec + 0.64) * TARGET_SR))
        if t1Sample - t0Sample >= Int(0.25 * TARGET_SR) {
            var sqTail = 0.0
            for i in t0Sample..<t1Sample { let v = Double(x[i]); sqTail += v * v }
            let tailRmsDb = 10.0 * log10(max(sqTail / Double(t1Sample - t0Sample), 1e-26))
            if tailRmsDb > -64.0 {
                hasRingingOpenString = true
                break
            }
        }
    }

    guard !taps.isEmpty else {
        return MicrophonicsAnalysis(tapCount: 0, treblePeakDb: -120, rhythmPeakDb: -120, squealRatioDb: 0, coverResHz: 0, decay20dBMs: 0, pitchedStringSustainDetected: hasRingingOpenString)
    }

    // Focus squeal ratio on the primary intentional taps (up to strongest 8 taps) to exclude faint finger-lift noises
    let rankedTaps = taps.sorted { env[$0] > env[$1] }
    let coreTaps = Array(rankedTaps.prefix(8)).sorted()

    let half = max(1, coreTaps.count / 2)
    let first = coreTaps.prefix(half).map { env[$0] }.sorted()
    let second = coreTaps.suffix(coreTaps.count - half).map { env[$0] }.sorted()

    let df4 = TARGET_SR / 4096.0
    var freqs: [Double] = [], decs: [Double] = [], squealRatios: [Double] = []
    for t in coreTaps {
        let s0 = max(0, (t - 1) * hop)
        if s0 + 4096 <= x.count {
            let p = fft4k.psd(x[s0..<(s0 + 4096)])
            var bk = Int(700.0 / df4)
            for k in Int(700.0 / df4)...Int(4800.0 / df4) { if p[k] > p[bk] { bk = k } }
            freqs.append(Double(bk) * df4)

            var lo = 0.0, hi = 0.0
            for k in Int(150.0 / df4)...Int(900.0 / df4) { lo += p[k] * df4 }
            for k in Int(1800.0 / df4)...Int(4500.0 / df4) { hi += p[k] * df4 }
            squealRatios.append(10.0 * log10(max(hi, 1e-28) / max(lo, 1e-28)))
        }
        var dBlk = 1
        for k in (t + 1)..<min(nb, t + 65) {
            dBlk = k - t
            if env[k] <= env[t] - 20.0 { break }
        }
        decs.append(Double(dBlk) * 5.0)
    }

    return MicrophonicsAnalysis(
        tapCount: coreTaps.count,
        treblePeakDb: first[first.count / 2],
        rhythmPeakDb: second.isEmpty ? first[0] : second[second.count / 2],
        squealRatioDb: squealRatios.isEmpty ? -35.0 : (squealRatios.reduce(0, +) / Double(squealRatios.count)),
        coverResHz: medianVal(freqs),
        decay20dBMs: medianVal(decs),
        pitchedStringSustainDetected: hasRingingOpenString
    )
}

// ----------------------------------------------------------------------------
// Pre-Onset-Subtracted Plucked Note Analyzer (Immune to Undamped Previous Strings)
// ----------------------------------------------------------------------------

struct CapturedNote: Codable {
    let onsetSec: Double
    let durSec: Double
    let midi: Int
    let name: String
    let f1: Double
    let B: Double
    let plainDiaMils: Double
    let rmsDb: Double
    let t60Energy: Double
    let t60StructFast: Double
    let etaStruct: Double
    let polBeatHz: Double
    let hiHarmDb: Double
    let buzzFlat: Double
    let warbleDb: Double
    var targetSlot: Int? = nil       // stringIndex (0..5) or fret (1..14)
    var centsOffset: Double? = nil   // intonation or nut hysteresis cents
}

func extractCleanNotesV4(_ x: [Float], scaleLenM: Double, minDur: Double = 0.70, minFreq: Double = 65.0, maxFreq: Double = 640.0) -> [CapturedNote] {
    let hop = 1200 // 25 ms
    let nb = x.count / hop
    guard nb > 12 else { return [] }
    var env = [Double](repeating: -120, count: nb)
    for b in 0..<nb {
        var sq = 0.0; for i in 0..<hop { let v = Double(x[b * hop + i]); sq += v * v }
        env[b] = 10.0 * log10(max(sq / Double(hop), 1e-26))
    }

    var onsets: [Int] = []
    var b = 2
    while b < nb - 15 {
        let prev = min(env[b - 1], env[b - 2])
        if env[b] > -68.0 && (env[b] - prev) > 5.0 {
            var pk = b
            for k in b...min(nb - 1, b + 3) { if env[k] > env[pk] { pk = k } }
            onsets.append(max(0, (pk - 1) * hop))
            b = pk + 26
        } else { b += 1 }
    }

    var notes: [CapturedNote] = []
    let df = TARGET_SR / 65536.0

    for idx in 0..<onsets.count {
        let s = onsets[idx]
        var e = (idx + 1 < onsets.count) ? (onsets[idx + 1] - Int(0.05 * TARGET_SR)) : (x.count - Int(0.02 * TARGET_SR))
        let bS = s / hop + 8, bE = min(nb - 1, e / hop)
        if bS < bE {
            for kb in bS...bE { if env[kb] < -88.0 { e = kb * hop; break } }
        }
        if Double(e - s) / TARGET_SR < minDur { continue }
        let sSteady = s + Int(0.08 * TARGET_SR)
        if e - sSteady < Int(0.50 * TARGET_SR) { continue }

        let psd = fft64k.psd(x[sSteady..<(sSteady + min(65536, e - sSteady))])

        // Pre-onset background string carryover subtraction
        var cleanSearchPsd = psd
        if s >= 16384 {
            let preLen = min(32768, s - 600)
            if preLen >= 8192 {
                let preRaw = fft64k.psd(x[(s - 600 - preLen)..<(s - 600)])
                let scalePre = Double(65536) / Double(preLen)
                for k in 1..<cleanSearchPsd.count {
                    let preVal = preRaw[k] * scalePre
                    if psd[k] < preVal * 3.5 {
                        cleanSearchPsd[k] = max(0.0, psd[k] - preVal * 1.5) * 0.02
                    } else {
                        cleanSearchPsd[k] = max(0.0, psd[k] - preVal)
                    }
                }
            }
        }

        var nf = 0.0
        for k in Int(5200.0/df)...Int(6400.0/df) { nf += psd[k] }
        nf /= Double(Int(6400.0/df) - Int(5200.0/df) + 1)

        let kLo = max(4, Int(minFreq / df)), kHi = min(cleanSearchPsd.count / 4 - 2, Int(maxFreq / df))
        guard kLo < kHi else { continue }
        var bestK = kLo, bestSum = -1.0
        for k in kLo...kHi {
            let sumH = cleanSearchPsd[k] + 0.9 * cleanSearchPsd[2*k] + 0.75 * cleanSearchPsd[3*k] + 0.55 * cleanSearchPsd[4*k]
            if sumH > bestSum { bestSum = sumH; bestK = k }
        }

        let cand3 = bestK / 3
        if Double(cand3) * df >= minFreq {
            var pk1 = cand3
            for k in max(3, cand3 - 3)...min(cleanSearchPsd.count - 4, cand3 + 3) { if cleanSearchPsd[k] > cleanSearchPsd[pk1] { pk1 = k } }
            var pk2 = min(cleanSearchPsd.count - 4, 2 * pk1)
            for k in max(3, 2 * pk1 - 4)...min(cleanSearchPsd.count - 4, 2 * pk1 + 4) { if cleanSearchPsd[k] > cleanSearchPsd[pk2] { pk2 = k } }
            if cleanSearchPsd[pk1] > nf * 50.0 && cleanSearchPsd[pk2] > nf * 50.0 && cleanSearchPsd[pk1] > cleanSearchPsd[bestK] * 0.04 && cleanSearchPsd[pk2] > cleanSearchPsd[bestK] * 0.04 {
                bestK = pk1
            }
        }
        let cand2 = bestK / 2
        if Double(cand2) * df >= minFreq && bestK != cand3 {
            var pk1 = cand2
            for k in max(3, cand2 - 3)...min(cleanSearchPsd.count - 4, cand2 + 3) { if cleanSearchPsd[k] > cleanSearchPsd[pk1] { pk1 = k } }
            var pk3 = min(cleanSearchPsd.count - 4, 3 * pk1)
            for k in max(3, 3 * pk1 - 5)...min(cleanSearchPsd.count - 4, 3 * pk1 + 5) { if cleanSearchPsd[k] > cleanSearchPsd[pk3] { pk3 = k } }
            if cleanSearchPsd[pk1] > nf * 40.0 && cleanSearchPsd[pk3] > nf * 40.0 && cleanSearchPsd[pk1] > cleanSearchPsd[bestK] * 0.015 && (cleanSearchPsd[pk1] + cleanSearchPsd[pk3]) > cleanSearchPsd[bestK] * 0.04 {
                bestK = pk1
            }
        }
        let roughF1 = Double(bestK) * df

        var pN: [Double] = [], pF: [Double] = [], pP: [Double] = []
        for n in 1...14 {
            let expF = Double(n) * roughF1 * sqrt(1.0 + 3.5e-5 * Double(n * n))
            if expF > 7800.0 { break }
            let sb = max(4, Int(round(expF * 0.020 / df)))
            let kc = Int(round(expF / df))
            var pk = max(2, kc - sb)
            for k in max(2, kc - sb)...min(psd.count - 3, kc + sb) { if psd[k] > psd[pk] { pk = k } }
            if psd[pk] > nf * 30.0 {
                let yL = log(max(psd[pk - 1], 1e-28)), yC = log(max(psd[pk], 1e-28)), yR = log(max(psd[pk + 1], 1e-28))
                let den = yL - 2.0 * yC + yR
                let d = abs(den) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (yL - yR) / den)) : 0.0
                pN.append(Double(n)); pF.append((Double(pk) + d) * df); pP.append(psd[pk])
            }
        }
        guard pN.count >= 2 else { continue }

        var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0, cntFit = 0
        for i in 0..<pN.count where pN[i] <= 10.0 {
            let n = pN[i], fn = pF[i]
            let xv = n * n, yv = (fn / n) * (fn / n)
            let w = log10(max(10.0, pP[i] / max(nf, 1e-28)))
            sw += w; sx += w * xv; sy += w * yv; sxx += w * xv * xv; sxy += w * xv * yv
            cntFit += 1
        }
        var f1Exact = pF[0] / pN[0]
        var bEst = 2.0e-5
        let det = sw * sxx - sx * sx
        if cntFit >= 4 && det > 1e-9 {
            let A = (sxx * sy - sx * sxy) / det
            let C = (sw * sxy - sx * sy) / det
            if A > 500.0 {
                let bRaw = C / A
                if bRaw > 1e-6 && bRaw < 1.5e-3 {
                    bEst = bRaw
                    f1Exact = sqrt(A) * sqrt(1.0 + bEst)
                }
            }
        }
        if pN[0] == 1.0 && pP[0] > nf * 500.0 { f1Exact = pF[0] }

        let midi = Int(round(69.0 + 12.0 * log2(f1Exact / 440.0)))
        let dMeters = (8.0 * f1Exact * scaleLenM * scaleLenM / Double.pi) * sqrt(7850.0 * max(bEst, 1e-7) / 200.0e9)
        let dMils = (dMeters / 0.0254) * 1000.0

        var loH = 1e-26, hiH = 1e-26
        for i in 0..<pN.count {
            if pN[i] <= 3.0 { loH += pP[i] }
            else if pN[i] >= 6.0 && pN[i] <= 12.0 { hiH += pP[i] }
        }
        let hiDb = 10.0 * log10(hiH / loH)

        var sqI = 0.0
        let i0 = s + Int(0.04 * TARGET_SR), i1 = min(e, s + Int(0.18 * TARGET_SR))
        for i in i0..<i1 { let v = Double(x[i]); sqI += v * v }
        let rmsInit = 10.0 * log10(max(sqI / Double(max(1, i1 - i0)), 1e-26))

        var buzzF = 0.0
        if s + Int(0.035 * TARGET_SR) + 4096 <= e {
            let pb = fft4k.psd(x[(s + Int(0.035 * TARGET_SR))..<(s + Int(0.035 * TARGET_SR) + 4096)])
            let df4 = TARGET_SR / 4096.0
            var sL = 0.0, sV = 0.0, cB = 0
            for k in Int(2500.0/df4)...Int(7500.0/df4) {
                let v = max(pb[k], 1e-28); sL += log(v); sV += v; cB += 1
            }
            buzzF = exp(sL / Double(cB)) / (sV / Double(cB))
        }

        let step = 1200, win = 2400
        var ts: [Double] = [], amps: [Double] = [], cR: [Double] = [], cI: [Double] = []
        var pos = s + Int(0.09 * TARGET_SR)
        let useHarm = (pN.count >= 2 && pN[0] == 1.0 && pN[1] == 2.0 && pP[1] > pP[0] * 2.5) ? 2.0 : 1.0
        let fDemod = useHarm * f1Exact

        while pos + win <= e - Int(0.04 * TARGET_SR) && ts.count < 85 {
            let tRel = Double(pos - s) / TARGET_SR
            var r1 = 0.0, im1 = 0.0, r2 = 0.0, im2 = 0.0, rD = 0.0, imD = 0.0
            for j in 0..<win {
                let w = 0.5 * (1.0 - cos(2.0 * Double.pi * Double(j) / Double(win - 1)))
                let sv = Double(x[pos + j]) * w
                let tA = Double(pos + j - s) / TARGET_SR
                let p1 = 2.0 * Double.pi * f1Exact * tA
                r1 += sv * cos(p1); im1 -= sv * sin(p1)
                r2 += sv * cos(2.0 * p1); im2 -= sv * sin(2.0 * p1)
                let pD = 2.0 * Double.pi * fDemod * tA
                rD += sv * cos(pD); imD -= sv * sin(pD)
            }
            let m1 = hypot(r1, im1) / Double(win)
            let m2 = hypot(r2, im2) / Double(win)
            let mC = sqrt(m1 * m1 + 0.5 * m2 * m2)
            if 20.0 * log10(max(mC, 1e-12)) < -92.0 { break }
            ts.append(tRel); amps.append(mC)
            cR.append(rD / Double(win)); cI.append(imD / Double(win))
            pos += step
        }
        guard ts.count >= 9 else { continue }

        var st = 0.0, syL = 0.0, stt = 0.0, sty = 0.0, swT = 0.0
        for i in 0..<ts.count {
            let lA = log(max(amps[i], 1e-12))
            let w = max(0.15, amps[i] / amps[0])
            swT += w; st += w * ts[i]; syL += w * lA; stt += w * ts[i] * ts[i]; sty += w * ts[i] * lA
        }
        let dT = swT * stt - st * st
        let sl = dT > 1e-9 ? (swT * sty - st * syL) / dT : -1.0
        let aEff = max(0.15, -sl)
        let t60E = 6.907755 / aEff

        let lag = min(4, max(1, ts.count / 5))
        let dtL = Double(lag * step) / TARGET_SR
        var h00 = 0.0, h11 = 0.0, h01r = 0.0, h01i = 0.0, b0r = 0.0, b0i = 0.0, b1r = 0.0, b1i = 0.0
        for k in (2 * lag)..<cR.count {
            let x0r = cR[k - lag], x0i = cI[k - lag], x1r = cR[k - 2*lag], x1i = cI[k - 2*lag], yr = cR[k], yi = cI[k]
            h00 += x0r*x0r + x0i*x0i; h11 += x1r*x1r + x1i*x1i
            h01r += x0r*x1r + x0i*x1i; h01i += x0r*x1i - x0i*x1r
            b0r += x0r*yr + x0i*yi; b0i += x0r*yi - x0i*yr
            b1r += x1r*yr + x1i*yi; b1i += x1r*yi - x1i*yr
        }
        var aFast = aEff, polHz = 0.0
        let dH = h00 * h11 - (h01r*h01r + h01i*h01i)
        if dH > 1e-18 {
            let p0r = (h11*b0r - (h01r*b1r - h01i*b1i))/dH
            let p0i = (h11*b0i - (h01r*b1i + h01i*b1r))/dH
            let p1r = (-(h01r*b0r + h01i*b0i) + h00*b1r)/dH
            let p1i = (-(-h01i*b0r + h01r*b0i) + h00*b1i)/dH
            let dr = p0r*p0r - p0i*p0i + 4*p1r, di = 2*p0r*p0i + 4*p1i
            let dm = hypot(dr, di), da = atan2(di, dr)
            let srd = sqrt(dm)*cos(0.5*da), sid = sqrt(dm)*sin(0.5*da)
            let z1m = min(0.998, max(0.05, hypot(0.5*(p0r+srd), 0.5*(p0i+sid))))
            let z2m = min(0.998, max(0.05, hypot(0.5*(p0r-srd), 0.5*(p0i-sid))))
            let a1 = (-log(z1m)/dtL) / useHarm
            let a2 = (-log(z2m)/dtL) / useHarm
            let fO1 = atan2(0.5*(p0i+sid), 0.5*(p0r+srd)) / (2*Double.pi*dtL*useHarm)
            let fO2 = atan2(0.5*(p0i-sid), 0.5*(p0r-srd)) / (2*Double.pi*dtL*useHarm)
            let hiA = max(a1, a2)
            if hiA >= aEff * 0.7 && hiA <= aEff * 2.6 { aFast = hiA }
            polHz = min(8.0, abs(fO1 - fO2))
        }
        let t60F = 6.907755 / max(0.15, aFast)
        let eta = 2.20 / (f1Exact * t60E)

        var mxR = -99.0, mnR = 99.0
        let ic = (syL - sl * st) / swT
        for i in 0..<min(35, ts.count) {
            let rDb = 8.68589 * (log(max(amps[i], 1e-12)) - (ic + sl * ts[i]))
            if rDb > mxR { mxR = rDb }
            if rDb < mnR { mnR = rDb }
        }
        notes.append(CapturedNote(
            onsetSec: roundTo(Double(s)/TARGET_SR, 2),
            durSec: roundTo(Double(e - s)/TARGET_SR, 2),
            midi: midi,
            name: midiToName(midi),
            f1: roundTo(f1Exact, 3),
            B: bEst,
            plainDiaMils: roundTo(dMils, 2),
            rmsDb: roundTo(rmsInit, 1),
            t60Energy: roundTo(t60E, 2),
            t60StructFast: roundTo(t60F, 2),
            etaStruct: eta,
            polBeatHz: roundTo(polHz, 2),
            hiHarmDb: roundTo(hiDb, 1),
            buzzFlat: roundTo(buzzF, 5),
            warbleDb: roundTo(max(0, mxR - mnR), 2)
        ))
    }
    return notes
}

func noteQualityScore(_ n: CapturedNote) -> Double {
    return (n.rmsDb + 90.0) + 2.5 * min(n.t60Energy, 14.0) + 5.0 * min(n.durSec, 3.0)
}

// Pluck-attack whitened spectral corner fallback (when 1f_muted_pick_scrape is absent in legacy sessions)
func estimatePluckImpulseRollOff(_ wavPaths: [String]) -> Double {
    let df = TARGET_SR / 4096.0
    var acc = [Double](repeating: 0, count: 2048)
    var count = 0
    for path in wavPaths {
        let x = loadWavFloat32(path)
        let hop = 600
        let nb = x.count / hop
        guard nb > 10 else { continue }
        var env = [Double](repeating: -120, count: nb)
        for b in 0..<nb {
            var sq = 0.0
            for i in 0..<hop { let v = Double(x[b * hop + i]); sq += v * v }
            env[b] = 10.0 * log10(max(sq / Double(hop), 1e-26))
        }
        var b = 2
        while b < nb - 12 {
            if env[b] > -64.0 && (env[b] - min(env[b - 1], env[b - 2])) > 6.5 {
                let s = max(0, (b - 1) * hop)
                if s + 4096 <= x.count {
                    let p = fft4k.psd(x[s..<(s + 4096)])
                    var refE = 0.0
                    for k in Int(500.0/df)...Int(1500.0/df) { refE += p[k] }
                    if refE > 1e-18 {
                        for k in 1..<2048 { acc[k] += p[k] / refE }
                        count += 1
                    }
                }
                b += 30
            } else { b += 1 }
        }
    }
    guard count > 0 else { return 0 }
    var whitenedDb = [Double](repeating: -120, count: 2048)
    for k in 2..<2048 {
        let f = Double(k) * df
        let val = (acc[k] / Double(count)) * (f / 1000.0) * (f / 1000.0)
        whitenedDb[k] = 10.0 * log10(max(val, 1e-24))
    }
    var sm = whitenedDb
    let hs = 12
    for k in (hs + 2)..<(2048 - hs - 2) {
        var s = 0.0; for j in -hs...hs { s += whitenedDb[k + j] }
        sm[k] = s / Double(2 * hs + 1)
    }
    var bestK = Int(1500.0 / df)
    for k in Int(1500.0 / df)...Int(5200.0 / df) { if sm[k] > sm[bestK] { bestK = k } }
    return Double(bestK) * df
}

// ============================================================================
// Per-Step Live Physics Validator & Best-of-3 Quality Scorer (< 150 ms)
// ============================================================================

struct StepValidationResult: Codable {
    let ok: Bool
    let step: String
    let wavPath: String
    let valid: Bool
    let qualityScore: Double
    let errorCode: String?
    let retryPrompt: String?
    let metricsPreview: [String: Double]
    let summaryText: String
    let capturedNotes: [CapturedNote]
}

func formatMissedStrings(_ indices: [Int]) -> String {
    let labels = indices.map { STRING_ORDINALS[$0] }
    if labels.count == 1 { return "the \(labels[0]) string" }
    if labels.count == 2 { return "the \(labels[0]) and \(labels[1]) strings" }
    let head = labels.dropLast().joined(separator: ", ")
    return "the \(head), and \(labels.last!) strings"
}

func fitOpenStringTuning(_ notes: [CapturedNote]) -> (matchedBySlot: [Int: CapturedNote], expectedMidi: [Int], tuningName: String) {
    let stdBase = [40, 45, 50, 55, 59, 64]
    var bestSlots: [Int: CapturedNote] = [:]
    var bestExpected = stdBase
    var bestLabel = "E Standard"
    var bestScore = -1.0

    for offset in -4...4 {
        for isDrop in [false, true] {
            var exp = stdBase.map { $0 + offset }
            if isDrop { exp[0] -= 2 }
            var slots: [Int: CapturedNote] = [:]
            for n in notes where n.durSec >= 1.10 && n.rmsDb > -66.0 {
                let mf = 69.0 + 12.0 * log2(n.f1 / 440.0)
                var bestS = -1
                var bestDist = 0.62
                for s in 0..<6 {
                    let dist = abs(mf - Double(exp[s]))
                    if dist <= bestDist {
                        bestDist = dist
                        bestS = s
                    }
                }
                if bestS >= 0 {
                    if let cur = slots[bestS] {
                        if noteQualityScore(n) > noteQualityScore(cur) { slots[bestS] = n }
                    } else {
                        slots[bestS] = n
                    }
                }
            }
            let sc = Double(slots.count) * 1000.0 + slots.values.reduce(0.0) { $0 + noteQualityScore($1) }
            if sc > bestScore {
                bestScore = sc
                bestSlots = slots
                bestExpected = exp
                let rootName = NOTE_NAMES[((exp[0] % 12) + 12) % 12]
                if isDrop {
                    bestLabel = "Drop \(rootName)"
                } else if offset == 0 {
                    bestLabel = "E Standard"
                } else if offset == -1 {
                    bestLabel = "Eb Standard"
                } else if offset == -2 {
                    bestLabel = "D Standard"
                } else {
                    bestLabel = "\(rootName) Standard"
                }
            }
        }
    }
    return (bestSlots, bestExpected, bestLabel)
}

func defaultOpenStrings() -> [LockedOpenString] {
    let std = [40, 45, 50, 55, 59, 64]
    return (0..<6).map { idx in
        let m = std[idx]
        let f = 440.0 * pow(2.0, Double(m - 69) / 12.0)
        return LockedOpenString(stringNumber: 6 - idx, stringIndex: idx, midi: m, name: midiToName(m), f1: f, inharmonicityB: 5e-5, plainDiaMils: 10.0, hiHarmDb: -20.0, t60Energy: 10.0, etaStruct: 1e-3, rmsDb: -50.0)
    }
}

func validateStepWav(stepId: String, wavPath: String, context: inout BenchSessionContext) -> StepValidationResult {
    guard let spec = resolveStepSpec(stepId) else {
        return StepValidationResult(ok: false, step: stepId, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "UNKNOWN_STEP", retryPrompt: "Unknown bench step '\(stepId)'.", metricsPreview: [:], summaryText: "Unknown step", capturedNotes: [])
    }
    let canonical = spec.id
    let x = loadWavFloat32(wavPath)
    let scaleLenM = max(18.0, min(32.0, context.scaleLengthInches)) * 0.0254
    let isLP = context.controlStyle != "standard"
    let rhythmLbl = isLP ? "Rhythm" : "Neck"
    let trebleLbl = isLP ? "Treble" : "Bridge"

    guard x.count >= Int(0.8 * TARGET_SR) else {
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "NO_AUDIO", retryPrompt: "No guitar signal arrived—check your audio interface and DI input channel.", metricsPreview: [:], summaryText: "Audio clip empty or too short", capturedNotes: [])
    }

    switch canonical {
    // ------------------------------------------------------------------------
    // 1A..1E: Quiet Electrical & Shielding Steps
    // ------------------------------------------------------------------------
    case "1a_treble_t10_muted", "1b_treble_handsoff", "1c_treble_t0_muted", "1d_rhythm_t10_muted", "1e_rhythm_t0_muted":
        let isTone0 = canonical.contains("_t0_")
        let qa = analyzeQuietStep(x, minHz: isTone0 ? 220 : 1800, maxHz: isTone0 ? 750 : 5200)
        var preview: [String: Double] = [
            "statFloorDb": roundTo(qa.statFloorDb, 1),
            "hum60Db": roundTo(qa.hum60Db, 1),
            "buzz180_900Db": roundTo(qa.buzz180_900Db, 1),
            "quietFramesPct": roundTo(qa.quietFramesPct, 1),
            "peakHz": roundTo(qa.rawPeakHz, 0)
        ]

        if qa.quietFramesPct < 70.0 {
            let msg = canonical == "1b_treble_handsoff"
                ? "Strings rang out during the hands-off scan—mute the strings first, then take both hands cleanly off the guitar."
                : "Strings rang out during the quiet scan—rest your palm flat across all 6 strings without bumping them."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: max(1.0, qa.quietFramesPct * 0.3), errorCode: "QUIET_CONTAMINATED", retryPrompt: msg, metricsPreview: preview, summaryText: "Transient noise detected (\(Int(qa.quietFramesPct))% quiet frames)", capturedNotes: [])
        }

        if canonical == "1a_treble_t10_muted" {
            context.step1aRef = QuietStepRef(statFloorDb: qa.statFloorDb, hum60Db: qa.hum60Db, buzz180_900Db: qa.buzz180_900Db, combinedMainsDb: qa.combinedMainsDb)
        }

        if canonical == "1b_treble_handsoff", let ref1a = context.step1aRef {
            let touchDelta = ref1a.buzz180_900Db - qa.buzz180_900Db
            preview["touchBuzzDeltaDb"] = roundTo(touchDelta, 1)
            if qa.combinedMainsDb < ref1a.combinedMainsDb - 0.5 {
                return StepValidationResult(
                    ok: true,
                    step: canonical,
                    wavPath: wavPath,
                    valid: false,
                    qualityScore: 25.0,
                    errorCode: "HANDSOFF_QUIETER_THAN_HANDSON",
                    retryPrompt: "Hands-off noise measured quieter than hands-on—take both hands completely off the strings and metal hardware.",
                    metricsPreview: preview,
                    summaryText: "Hands-off mains noise dropped below 1A baseline",
                    capturedNotes: []
                )
            }
        }

        let qScore = roundTo(max(10.0, (-qa.statFloorDb - 75.0) * 1.8 - qa.frameStdDb * 3.5), 2)
        let summary = String(format: "Noise floor %.1f dBFS • 60 Hz hum %.1f dBFS", qa.statFloorDb, qa.hum60Db)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // 1F: Broadband Muted Pick-Scrape Pickup Cutoff Step
    // ------------------------------------------------------------------------
    case "1f_muted_pick_scrape":
        let ps = analyzeMutedPickScrape(x)
        let preview: [String: Double] = [
            "scrapeCount": Double(ps.scrapeCount),
            "peakRmsDb": roundTo(ps.peakRmsDb, 1),
            "medianDecaySec": roundTo(ps.medianDecaySec, 2),
            "spectralTiltDb": roundTo(ps.spectralTiltDb, 1),
            "trebleCutoffHz": roundTo(ps.trebleCutoffHz, 0),
            "rhythmCutoffHz": roundTo(ps.rhythmCutoffHz, 0)
        ]
        if ps.scrapeCount < 4 || ps.peakRmsDb < -55.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(ps.scrapeCount) * 10.0, errorCode: "TOO_FEW_SCRAPES", retryPrompt: "Only detected \(ps.scrapeCount) muted pick scrapes—hold the strings damped at the neck and brush your pick briskly across all 6 muted strings at least 4 times.", metricsPreview: preview, summaryText: "Insufficient muted pick scrapes", capturedNotes: [])
        }
        if ps.peakRmsDb > -18.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 25.0, errorCode: "SCRAPE_CLIPPING", retryPrompt: "Pick scrape was too hot—brush lightly across the muted strings without clipping your interface.", metricsPreview: preview, summaryText: "Scrape level above -18 dBFS", capturedNotes: [])
        }
        if ps.medianDecaySec >= 0.35 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 30.0, errorCode: "STRINGS_NOT_MUTED", retryPrompt: "Open strings rang out—hold all 4 fretting fingers flat across the strings so each pick click dies out immediately.", metricsPreview: preview, summaryText: "Sustained pitch detected during muted scrape", capturedNotes: [])
        }
        if ps.spectralTiltDb <= -32.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 20.0, errorCode: "TONE_ROLLED_DOWN", retryPrompt: "Looks like a Tone knob is rolled down—turn all Tone and Volume knobs up to 10 before scraping.", metricsPreview: preview, summaryText: "Tone=10 check failed (\(roundTo(ps.spectralTiltDb, 1)) dB)", capturedNotes: [])
        }
        let qScore = roundTo(100.0 + Double(min(10, ps.scrapeCount)) * 6.0 + max(0.0, ps.spectralTiltDb + 32.0), 2)
        let summary = String(format: "Loaded pickup roll-off %.0f Hz (%@) / %.0f Hz (%@)", ps.trebleCutoffHz, trebleLbl, ps.rhythmCutoffHz, rhythmLbl)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // 2A: Toggle Switch Contact Audit
    // ------------------------------------------------------------------------
    case "2a_toggle_switch_drycircuit":
        let sw = analyzeToggleSwitchStep(x)
        let preview: [String: Double] = [
            "initChordRmsDb": roundTo(sw.initChordRmsDb, 1),
            "validTransitions": Double(sw.validSpectralFlips),
            "leafTransitions": Double(sw.leafTransitions),
            "medianChatterMs": roundTo(sw.medianActiveChatterMs, 2),
            "severeDropouts": Double(sw.severeDropouts)
        ]
        if sw.initChordRmsDb < -58.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 10.0, errorCode: "CHORD_TOO_QUIET", retryPrompt: "Open chord was too faint—strum all 6 open strings softly once and flip the pickup switch 5 times while they ring.", metricsPreview: preview, summaryText: "Chord below -58 dBFS", capturedNotes: [])
        }
        if sw.initChordRmsDb > -24.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 20.0, errorCode: "CHORD_TOO_LOUD", retryPrompt: "Strummed a bit too hard—strum a gentle open chord so we test switch contact tarnish at low signal voltage.", metricsPreview: preview, summaryText: "Chord above -24 dBFS", capturedNotes: [])
        }
        let nFlips = sw.hasAlternatingPolarity ? sw.validSpectralFlips : min(2, sw.validSpectralFlips)
        if nFlips < 5 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: Double(nFlips) * 15.0,
                errorCode: "TOO_FEW_SWITCH_FLIPS",
                retryPrompt: "I only detected \(nFlips) switch flips—let a soft open chord ring and flip \(rhythmLbl) to \(trebleLbl) 5 times.",
                metricsPreview: preview,
                summaryText: "Detected \(nFlips)/5 switch transitions",
                capturedNotes: []
            )
        }
        let qScore = roundTo(Double(sw.validSpectralFlips) * 15.0 + sw.chordSnrDb, 2)
        let summary = String(format: "%d flips • %.2f ms contact bounce • %d dropouts", sw.validSpectralFlips, sw.medianActiveChatterMs, sw.severeDropouts)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // 2B & 2C: Volume Pot Sweeps
    // ------------------------------------------------------------------------
    case "2b_treble_vol_sweep", "2c_rhythm_vol_sweep":
        let pot = analyzePotStep(x)
        let preview: [String: Double] = [
            "startTiltDb": roundTo(pot.startTiltDb, 1),
            "groundSealDbFS": roundTo(pot.groundSealDbFS, 1),
            "totalRangeDb": roundTo(pot.totalRangeDb, 1),
            "postMinRiseDb": roundTo(pot.postMinRiseDb, 1),
            "wiperCrackleDbFS": roundTo(pot.mutedWiperCrackleDbFS, 1),
            "trebleAtMinus6dB": roundTo(pot.trebleAtMinus6dB, 2)
        ]
        if pot.startPeakDb < -66.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 5.0, errorCode: "NO_CHORD_AT_START", retryPrompt: "Didn't catch the initial chord at Volume 10—start with Volume and Tone at 10, strum once, then sweep Volume 10 → 0 → 10.", metricsPreview: preview, summaryText: "No chord detected at start", capturedNotes: [])
        }
        if !pot.tone10Valid {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: min(50.0, pot.totalRangeDb * 0.5),
                errorCode: "TONE_KNOB_AT_ZERO",
                retryPrompt: "Looks like your Tone knob is rolled down—turn Tone all the way up to 10 before sweeping Volume.",
                metricsPreview: preview,
                summaryText: String(format: "Tone rolled off (tilt %.1f dB < -33 dB)", pot.startTiltDb),
                capturedNotes: []
            )
        }
        if pot.groundSealDbFS >= -108.0 && pot.totalRangeDb < 48.0 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 40.0,
                errorCode: "NO_VOLUME_SHUTOFF",
                retryPrompt: "The guitar didn't mute at 0—make sure you're turning the active pickup's Volume knob all the way down to 0.",
                metricsPreview: preview,
                summaryText: String(format: "Incomplete shutoff (min %.1f dBFS)", pot.groundSealDbFS),
                capturedNotes: []
            )
        }
        if pot.postMinRiseDb < 18.0 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 60.0,
                errorCode: "NO_RETURN_TO_10",
                retryPrompt: "Volume stayed down at 0—roll Volume smoothly from 10 down to 0 and all the way back up to 10 while the chord rings.",
                metricsPreview: preview,
                summaryText: String(format: "Post-zero rise %.1f dB (< 18 dB)", pot.postMinRiseDb),
                capturedNotes: []
            )
        }
        let qScore = roundTo(100.0 + min(50.0, pot.totalRangeDb * 0.5), 2)
        let summary = String(format: "Shutoff %.1f dBFS • Wiper %.1f dBFS • %@ (%+.1f dB @ -6dB)", pot.groundSealDbFS, pot.mutedWiperCrackleDbFS, pot.wiringType, pot.trebleAtMinus6dB)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // 3A: Pickup Cover Microphonics Tap
    // ------------------------------------------------------------------------
    case "3a_microphonics_tap":
        let mic = analyzeMicrophonicsStep(x, scaleLenM: scaleLenM)
        let preview: [String: Double] = [
            "tapCount": Double(mic.tapCount),
            "squealRatioDb": roundTo(mic.squealRatioDb, 1),
            "decay20dBMs": roundTo(mic.decay20dBMs, 0),
            "coverResHz": roundTo(mic.coverResHz, 0)
        ]
        if mic.pitchedStringSustainDetected || (mic.tapCount >= 2 && mic.decay20dBMs >= 250.0) {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 20.0,
                errorCode: "OPEN_STRINGS_RANG",
                retryPrompt: "Open strings rang out—hold your palm firmly over all 6 strings while tapping the pickup covers.",
                metricsPreview: preview,
                summaryText: "Unmuted string sustain detected during cover tap",
                capturedNotes: []
            )
        }
        if mic.tapCount < 4 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: Double(mic.tapCount) * 15.0,
                errorCode: "TOO_FEW_TAPS",
                retryPrompt: "Only detected \(mic.tapCount) pickup taps—mute all 6 strings firmly and tap each pickup cover 3 times with your pick.",
                metricsPreview: preview,
                summaryText: "Detected \(mic.tapCount)/4 required taps",
                capturedNotes: []
            )
        }
        let qScore = roundTo(100.0 + Double(min(8, mic.tapCount)) * 6.0 + max(0.0, 120.0 - mic.decay20dBMs) * 0.2, 2)
        let summary = String(format: "%d taps • Squeal ratio %.1f dB • %.0f ms damping", mic.tapCount, mic.squealRatioDb, mic.decay20dBMs)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // 4A: Open Strings Baseline (6th -> 1st)
    // ------------------------------------------------------------------------
    case "4a_open_strings":
        let rawNotes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 1.10, minFreq: 65.0, maxFreq: 390.0)
        let fit = fitOpenStringTuning(rawNotes)
        var verified: [CapturedNote] = []
        var missedSlots: [Int] = []
        for s in 0..<6 {
            if var n = fit.matchedBySlot[s] {
                n.targetSlot = s
                verified.append(n)
            } else {
                missedSlots.append(s)
            }
        }

        // Verify strictly monotonically ascending f1 across captured slots
        var monotonic = true
        if verified.count >= 2 {
            for i in 1..<verified.count {
                if verified[i].f1 <= verified[i - 1].f1 * 1.12 { monotonic = false }
            }
        }

        let preview: [String: Double] = [
            "stringsCaptured": Double(verified.count),
            "expectedStrings": 6.0,
            "plainDiaSumMils": roundTo(verified.filter { ($0.targetSlot ?? 0) >= 3 }.reduce(0.0) { $0 + $1.plainDiaMils }, 1)
        ]

        if verified.count == 6 && monotonic {
            context.tuningLabel = fit.tuningName
            context.openStrings = verified.map { n in
                let s = n.targetSlot ?? 0
                return LockedOpenString(
                    stringNumber: 6 - s,
                    stringIndex: s,
                    midi: n.midi,
                    name: n.name,
                    f1: n.f1,
                    inharmonicityB: n.B,
                    plainDiaMils: n.plainDiaMils,
                    hiHarmDb: n.hiHarmDb,
                    t60Energy: n.t60Energy,
                    etaStruct: n.etaStruct,
                    rmsDb: n.rmsDb
                )
            }
            let qScore = roundTo(120.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.25, 2)
            let names = verified.map { $0.name }.joined(separator: " ")
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "Locked \(fit.tuningName) (\(names))", capturedNotes: verified)
        } else {
            let missedDesc = missedSlots.isEmpty ? "one or more strings" : formatMissedStrings(missedSlots)
            let prompt = verified.isEmpty
                ? "Didn't catch distinct open strings—pluck each open string from 6th (thickest) down to 1st (thinnest), letting each ring 2 seconds."
                : "Got \(verified.count) of 6 open strings—missed \(missedDesc); pluck each open string from 6th to 1st and let each ring 2 seconds."
            let qScore = roundTo(Double(verified.count) * 18.0, 2)
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: qScore, errorCode: "INCOMPLETE_OPEN_STRINGS", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 open strings", capturedNotes: verified)
        }

    // ------------------------------------------------------------------------
    // 4B: Nut Pinching Post-Bend (Strings 4=D, 3=G, 2=B)
    // ------------------------------------------------------------------------
    case "4b_nut_binding_postbend":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let targetIndices = [2, 3, 4] // 4th (D), 3rd (G), 2nd (B)

        // 1) Detect short-window fretted/bent pitch activity (>= +2 semitones above open) per target string
        let df4 = TARGET_SR / 4096.0
        var earliestBendSec: [Int: Double] = [:]
        var bendFrameCounts: [Int: Int] = [2: 0, 3: 0, 4: 0]
        var pos = 0
        while pos + 4096 <= x.count {
            let p = fft4k.psd(x[pos..<(pos + 4096)])
            var e = 0.0
            for k in 3..<Int(4200.0 / df4) { e += p[k] * df4 }
            let db = 10.0 * log10(max(e, 1e-26))
            if db > -66.0 {
                var bk = Int(120.0 / df4), bs = -1.0
                for k in Int(120.0 / df4)...Int(450.0 / df4) {
                    let s = p[k] + 0.9 * p[2*k] + 0.7 * p[3*k] - 1.4 * p[k/2]
                    if s > bs { bs = s; bk = k }
                }
                let f = Double(bk) * df4
                for sIdx in targetIndices {
                    let semi = 12.0 * log2(f / openRefs[sIdx].f1)
                    // Fretted at Fret 3 (+3) and bent up (+4..+6.5)
                    if semi >= 2.0 && semi <= 6.6 {
                        bendFrameCounts[sIdx, default: 0] += 1
                        if bendFrameCounts[sIdx, default: 0] == 2 && earliestBendSec[sIdx] == nil {
                            earliestBendSec[sIdx] = Double(pos) / TARGET_SR
                        }
                    }
                }
            }
            pos += 4800 // 0.10 s stride
        }

        // 2) Extract clean stationary notes (dur >= 0.80 s) and match post-bend open plucks within ±45 cents
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.80, minFreq: 110.0, maxFreq: 380.0)
        var postBendOpenBySlot: [Int: CapturedNote] = [:]
        for var n in notes {
            for sIdx in targetIndices {
                guard let tBend = earliestBendSec[sIdx], n.onsetSec > tBend + 0.35 else { continue }
                let cents = 1200.0 * log2(n.f1 / openRefs[sIdx].f1)
                if abs(cents) <= 45.0 {
                    n.targetSlot = sIdx
                    n.centsOffset = roundTo(cents, 2)
                    // Keep the latest clean open pluck for that string
                    postBendOpenBySlot[sIdx] = n
                }
            }
        }

        let bendsDetected = earliestBendSec.count
        let verifiedOpens = targetIndices.compactMap { postBendOpenBySlot[$0] }
        var preview: [String: Double] = [
            "bentStringsDetected": Double(bendsDetected),
            "postBendOpenStrings": Double(verifiedOpens.count)
        ]
        if let dNote = postBendOpenBySlot[2] { preview["dNutCents"] = dNote.centsOffset ?? 0 }
        if let gNote = postBendOpenBySlot[3] { preview["gNutCents"] = gNote.centsOffset ?? 0 }
        if let bNote = postBendOpenBySlot[4] { preview["bNutCents"] = bNote.centsOffset ?? 0 }

        if bendsDetected < 2 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 15.0,
                errorCode: "NO_BENDS_DETECTED",
                retryPrompt: "Didn't catch the Fret-3 bends—bend the D, G, and B strings up a full step at Fret 3, release, then pluck each open string cleanly.",
                metricsPreview: preview,
                summaryText: "Fewer than 2 string bends detected",
                capturedNotes: verifiedOpens
            )
        }

        if verifiedOpens.count < 2 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 25.0 + Double(verifiedOpens.count) * 20.0,
                errorCode: "NO_POSTBEND_OPEN_PLUCKS",
                retryPrompt: "I heard the bends, great—now remember to release each bend and pluck the OPEN string cleanly so I can measure nut return.",
                metricsPreview: preview,
                summaryText: "Bends detected (\(bendsDetected)) without post-bend open plucks (\(verifiedOpens.count)/3)",
                capturedNotes: verifiedOpens
            )
        }

        let qScore = roundTo(100.0 + Double(verifiedOpens.count) * 25.0 + verifiedOpens.reduce(0.0) { $0 + min(3.0, $1.durSec) * 4.0 }, 2)
        let parts = verifiedOpens.map { n -> String in
            let lbl = STRING_SHORT[n.targetSlot ?? 3]
            return String(format: "%@ %+.1fc", lbl, n.centsOffset ?? 0)
        }
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "Post-bend nut return: " + parts.joined(separator: " • "), capturedNotes: verifiedOpens)

    // ------------------------------------------------------------------------
    // 5A: Fret 1 All 6 Strings
    // ------------------------------------------------------------------------
    case "5a_fret1_all6":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.75, minFreq: 68.0, maxFreq: 410.0)

        var openPluckCount = 0
        var fret1BySlot: [Int: CapturedNote] = [:]

        for var n in notes where n.rmsDb > -66.0 {
            // Check if user accidentally plucked an open string
            var matchedOpen = false
            for s in 0..<6 {
                let semi = 12.0 * log2(n.f1 / openRefs[s].f1)
                if abs(semi) < 0.44 {
                    openPluckCount += 1
                    matchedOpen = true
                    break
                }
            }
            if matchedOpen { continue }

            // Match Fret 1 (allow up to +1.88 semitones above open for tall-nut / firm low-string Fret-1 press)
            var bestSlot = -1
            var bestDist = 99.0
            for s in 0..<6 {
                let semi = 12.0 * log2(n.f1 / openRefs[s].f1)
                if semi >= 0.55 && semi <= 1.88 {
                    let d = abs(semi - 1.0)
                    if d < bestDist { bestDist = d; bestSlot = s }
                }
            }
            if bestSlot >= 0 {
                n.targetSlot = bestSlot
                n.centsOffset = roundTo(1200.0 * log2(n.f1 / (openRefs[bestSlot].f1 * pow(2.0, 1.0 / 12.0))), 2)
                if let cur = fret1BySlot[bestSlot] {
                    if noteQualityScore(n) > noteQualityScore(cur) { fret1BySlot[bestSlot] = n }
                } else {
                    fret1BySlot[bestSlot] = n
                }
            }
        }

        let verified = (0..<6).compactMap { fret1BySlot[$0] }
        let missed = (0..<6).filter { fret1BySlot[$0] == nil }
        let preview: [String: Double] = [
            "fret1StringsCaptured": Double(verified.count),
            "openPlucksDetected": Double(openPluckCount)
        ]

        if openPluckCount >= 3 && verified.count <= 2 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 5.0,
                errorCode: "OPEN_STRINGS_INSTEAD_OF_FRET1",
                retryPrompt: "Those were open strings—press down at Fret 1 on each string from 6th to 1st.",
                metricsPreview: preview,
                summaryText: "Open strings plucked instead of Fret 1",
                capturedNotes: []
            )
        }

        if verified.count < 6 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret-1 notes—press down behind the 1st fret and pluck each string from 6th to 1st."
                : "Got \(verified.count) of 6 strings at Fret 1—missed \(formatMissedStrings(missed))."
            let qScore = roundTo(Double(verified.count) * 16.0, 2)
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: qScore, errorCode: "INCOMPLETE_FRET1", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 Fret-1 strings", capturedNotes: verified)
        }

        let qScore = roundTo(120.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.25, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "All 6 Fret-1 strings captured cleanly", capturedNotes: verified)

    // ------------------------------------------------------------------------
    // 5B: Fret 12 Intonation & Sustain (Supports Harmonic + Multi-Touch Protocol)
    // ------------------------------------------------------------------------
    case "5b_fret12_all6":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 1.00, minFreq: 130.0, maxFreq: 860.0)

        var touchesBySlot: [Int: [CapturedNote]] = [:]
        for var n in notes where n.rmsDb > -64.5 {
            var bestSlot = -1
            var bestAbsCents = 70.0
            var signedCents = 0.0
            for s in 0..<6 {
                let c = 1200.0 * log2(n.f1 / (2.0 * openRefs[s].f1))
                if abs(c) <= bestAbsCents {
                    bestAbsCents = abs(c)
                    signedCents = c
                    bestSlot = s
                }
            }
            if bestSlot >= 0 {
                n.targetSlot = bestSlot
                n.centsOffset = roundTo(signedCents, 2)
                touchesBySlot[bestSlot, default: []].append(n)
            }
        }

        var selectedBySlot: [Int: CapturedNote] = [:]
        for (s, list) in touchesBySlot {
            if list.count == 1 {
                selectedBySlot[s] = list[0]
            } else {
                // If user played natural harmonic first (within ±2.5c of 2*f1_open) followed by fretted touches, skip first harmonic and take minimum-pitch fretted touch!
                var candidates = list
                if candidates.count >= 2, let c0 = candidates[0].centsOffset, abs(c0) <= 2.5 {
                    let rest = Array(candidates.dropFirst())
                    if rest.contains(where: { abs(($0.centsOffset ?? 0) - c0) > 1.8 }) {
                        candidates = rest
                    }
                }
                // Minimum pitch among clean touches bounds finger over-pressure from below!
                selectedBySlot[s] = candidates.min(by: { ($0.centsOffset ?? 99) < ($1.centsOffset ?? 99) })
            }
        }

        let verified = (0..<6).compactMap { selectedBySlot[$0] }
        let missed = (0..<6).filter { selectedBySlot[$0] == nil }
        let meanCents = verified.isEmpty ? 0.0 : (verified.reduce(0.0) { $0 + ($1.centsOffset ?? 0) } / Double(verified.count))
        let preview: [String: Double] = [
            "fret12StringsCaptured": Double(verified.count),
            "meanIntonationCents": roundTo(meanCents, 2)
        ]

        if verified.count < 6 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret-12 notes—press lightly behind the 12th fret on each string from 6th to 1st and let each ring 2 seconds."
                : "Got \(verified.count) of 6 strings at Fret 12—missed \(formatMissedStrings(missed))."
            let qScore = roundTo(Double(verified.count) * 16.0, 2)
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: qScore, errorCode: "INCOMPLETE_FRET12", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 Fret-12 strings", capturedNotes: verified)
        }

        let qScore = roundTo(120.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.2 - abs(meanCents) * 0.5, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "6/6 Fret-12 strings • Mean intonation %+.1f cents", meanCents), capturedNotes: verified)

    // ------------------------------------------------------------------------
    // 5C: Fret 15 Neck-Pickup Magnetic Pull (Strings 3=G, 2=B, 1=High E)
    // ------------------------------------------------------------------------
    case "5c_fret15_neck_stratitis":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.80, minFreq: 310.0, maxFreq: 950.0)
        let targetSlots = [3, 4, 5] // 3rd (G), 2nd (B), 1st (High E)

        var bySlot: [Int: CapturedNote] = [:]
        for var n in notes where n.rmsDb > -66.0 {
            var bestS = -1
            var bestDist = 0.80
            for s in targetSlots {
                let semi = 12.0 * log2(n.f1 / openRefs[s].f1)
                let dist = abs(semi - 15.0)
                if dist <= bestDist {
                    bestDist = dist
                    bestS = s
                }
            }
            if bestS >= 0 {
                n.targetSlot = bestS
                if let cur = bySlot[bestS] {
                    if noteQualityScore(n) > noteQualityScore(cur) { bySlot[bestS] = n }
                } else {
                    bySlot[bestS] = n
                }
            }
        }

        let verified = targetSlots.compactMap { bySlot[$0] }
        let missed = targetSlots.filter { bySlot[$0] == nil }
        let medSplit = medianVal(verified.map { $0.polBeatHz })
        let meanT60 = verified.isEmpty ? 0 : (verified.reduce(0.0) { $0 + $1.t60Energy } / Double(verified.count))
        let preview: [String: Double] = [
            "fret15StringsCaptured": Double(verified.count),
            "medianPolBeatHz": roundTo(medSplit, 2),
            "meanSustainSec": roundTo(meanT60, 2)
        ]

        if verified.count < 3 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret 15 on G, B, and High E—select \(rhythmLbl) pickup and play the 15th fret on the 3rd, 2nd, and 1st strings."
                : "Got \(verified.count) of 3 strings at Fret 15—missed \(formatMissedStrings(missed))."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(verified.count) * 25.0, errorCode: "INCOMPLETE_FRET15", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/3 Fret-15 notes", capturedNotes: verified)
        }

        let qScore = roundTo(110.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.3, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "Fret-15 sustain %.2f s • Beat split %.2f Hz", meanT60, medSplit), capturedNotes: verified)

    // ------------------------------------------------------------------------
    // 6A (G-String Frets 1..14) & 6B (D-String Frets 1..12) Chromatic Sweeps
    // ------------------------------------------------------------------------
    case "6a_g_string_chromatic_1_14", "6b_d_string_chromatic_1_12":
        let is6A = canonical == "6a_g_string_chromatic_1_14"
        let strIdx = is6A ? 3 : 2 // 3 = G string, 2 = D string
        let maxFret = is6A ? 14 : 12
        let minRequired = is6A ? 11 : 10

        let openRefs = context.openStrings ?? defaultOpenStrings()
        let openF1 = openRefs[strIdx].f1
        let minHz = openF1 * 0.96
        let maxHz = openF1 * pow(2.0, Double(maxFret + 3) / 12.0)
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.70, minFreq: minHz, maxFreq: maxHz)

        // Wrong-string detector on the opening 2..4 plucks!
        let head = Array(notes.prefix(3))
        if !is6A && head.count >= 2 {
            // Check if user started on G (3rd) string Frets 1..4 instead of D (4th) string!
            let gF1 = openRefs[3].f1
            let gMatches = head.filter {
                let sG = 12.0 * log2($0.f1 / gF1)
                return sG >= 0.65 && sG <= 4.65
            }.count
            if gMatches >= 2 {
                return StepValidationResult(
                    ok: true,
                    step: canonical,
                    wavPath: wavPath,
                    valid: false,
                    qualityScore: 0.0,
                    errorCode: "WRONG_STRING_G_INSTEAD_OF_D",
                    retryPrompt: "Looks like you started on the G (3rd) string—move one string thicker to the wound D (4th) string and play Frets 1 through 12.",
                    metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)],
                    summaryText: "Started on G (3rd) string instead of wound D (4th) string",
                    capturedNotes: [] // Zero out so wrong-string notes NEVER contaminate D-string merges!
                )
            }
            // Check if user started on A (5th) string
            let aF1 = openRefs[1].f1
            let aMatches = head.filter {
                let sA = 12.0 * log2($0.f1 / aF1)
                return sA >= 0.65 && sA <= 4.40
            }.count
            if aMatches >= 2 {
                return StepValidationResult(
                    ok: true,
                    step: canonical,
                    wavPath: wavPath,
                    valid: false,
                    qualityScore: 0.0,
                    errorCode: "WRONG_STRING_A_INSTEAD_OF_D",
                    retryPrompt: "Looks like you started on the A (5th) string—move one string thinner to the D (4th) string and play Frets 1 through 12.",
                    metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)],
                    summaryText: "Started on A (5th) string instead of D (4th) string",
                    capturedNotes: []
                )
            }
        } else if is6A && head.count >= 2 {
            // Check if user started on B (2nd) string or D (4th) string instead of G (3rd) string
            let bF1 = openRefs[4].f1
            let bMatches = head.filter {
                let sB = 12.0 * log2($0.f1 / bF1)
                return sB >= 0.65 && sB <= 4.50
            }.count
            if bMatches >= 2 && (12.0 * log2(head[0].f1 / openF1)) > 4.6 {
                return StepValidationResult(
                    ok: true,
                    step: canonical,
                    wavPath: wavPath,
                    valid: false,
                    qualityScore: 0.0,
                    errorCode: "WRONG_STRING_B_INSTEAD_OF_G",
                    retryPrompt: "Looks like you started on the B (2nd) string—move one string thicker to the plain G (3rd) string and play Frets 1 through 14.",
                    metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)],
                    summaryText: "Started on B (2nd) string instead of G (3rd) string",
                    capturedNotes: []
                )
            }
            let dF1 = openRefs[2].f1
            let dMatches = head.filter {
                let sD = 12.0 * log2($0.f1 / dF1)
                return sD >= 0.65 && sD <= 4.30
            }.count
            if dMatches >= 2 && (12.0 * log2(head[0].f1 / openF1)) < 0.4 {
                return StepValidationResult(
                    ok: true,
                    step: canonical,
                    wavPath: wavPath,
                    valid: false,
                    qualityScore: 0.0,
                    errorCode: "WRONG_STRING_D_INSTEAD_OF_G",
                    retryPrompt: "Looks like you started on the D (4th) string—move one string thinner to the plain G (3rd) string and play Frets 1 through 14.",
                    metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)],
                    summaryText: "Started on D (4th) string instead of G (3rd) string",
                    capturedNotes: []
                )
            }
        }

        // Estimate uniform finger-pressure sharp bias (clamped to [0.0, +0.38] semitones) so notes pressed +45..+55c sharp still map to their true fret!
        var fracOffsets: [Double] = []
        for n in notes {
            let semi = 12.0 * log2(n.f1 / openF1)
            if semi >= 0.6 && semi <= Double(maxFret) + 0.7 {
                let fl = floor(semi)
                let rem = semi - fl
                // Typically notes sit at integer + 0.05..0.55 when pressed sharp
                if rem <= 0.62 { fracOffsets.append(rem) }
                else if rem >= 0.80 { fracOffsets.append(rem - 1.0) }
            }
        }
        let sharpBias = max(0.0, min(0.36, medianVal(fracOffsets)))

        var byFret: [Int: CapturedNote] = [:]
        for var n in notes where n.rmsDb > -66.0 {
            let semiAdj = 12.0 * log2(n.f1 / openF1) - sharpBias
            let fret = Int(round(semiAdj))
            if fret >= 1 && fret <= maxFret && abs(semiAdj - Double(fret)) <= 0.56 {
                // Guard against momentary harmonic octave jumps out of sequence (e.g. Fret 4 jumping to Fret 11 early in sweep)
                let expectedOrderFret = Double(byFret.count + 1)
                if fret > Int(expectedOrderFret) + 4 && notes.count >= minRequired {
                    continue
                }
                n.targetSlot = fret
                if let cur = byFret[fret] {
                    if noteQualityScore(n) > noteQualityScore(cur) { byFret[fret] = n }
                } else {
                    byFret[fret] = n
                }
            }
        }

        let verified = (1...maxFret).compactMap { byFret[$0] }
        let medT60 = medianVal(verified.map { $0.t60Energy })
        let minT60 = verified.map { $0.t60Energy }.min() ?? 0.0
        let preview: [String: Double] = [
            "fretsCaptured": Double(verified.count),
            "expectedFrets": Double(maxFret),
            "medianSustainSec": roundTo(medT60, 2),
            "minSustainSec": roundTo(minT60, 2)
        ]

        if verified.count < minRequired {
            let missedFrets = (1...maxFret).filter { byFret[$0] == nil }.map { String($0) }.joined(separator: ", ")
            let strName = is6A ? "3rd (G)" : "4th (D)"
            let prompt = "Only captured \(verified.count) of \(maxFret) frets on the \(strName) string (missed Frets \(missedFrets))—play Frets 1 through \(maxFret) steadily, 2 seconds per note."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(verified.count) * 8.0, errorCode: "INCOMPLETE_CHROMATIC_SWEEP", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/\(maxFret) frets", capturedNotes: verified)
        }

        let qScore = roundTo(100.0 + Double(verified.count) * 10.0 + medT60 * 3.0, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "%d/%d frets • Median sustain %.2f s (min %.2f s)", verified.count, maxFret, medT60, minT60), capturedNotes: verified)

    default:
        return StepValidationResult(ok: false, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "UNHANDLED_STEP", retryPrompt: nil, metricsPreview: [:], summaryText: "Unhandled step", capturedNotes: [])
    }
}

// ============================================================================
// Best-of-3 Session Scorer & 12-Metric Plain-English Guitar Store Scorecard
// ============================================================================

struct StepResolutionSummary: Codable {
    let stepId: String
    let title: String
    let attemptsFound: Int
    let selectedAttempt: Int?
    let mergedAcrossAttempts: Bool
    let status: String // "Valid" | "Merged" | "Inconclusive" | "OptionalSkipped"
    let qualityScore: Double
    let note: String
}

struct ScorecardMetric: Codable {
    let number: Int
    let id: String
    let group: String // "Neck & Wood Resonance" | "Electronics & Contact Health" | "Strings, Nut & Setup"
    let title: String
    let measuredValue: String
    let status: String // "Healthy" | "Attention" | "Inconclusive"
    let typicalRangeLabel: String
    let barPercent: Double // 0..100 visual position on store range bar
    let sweetSpotStartPct: Double
    let sweetSpotEndPct: Double
    let explanation: String
}

struct SessionScorecard: Codable {
    let ok: Bool
    let generatedAt: String
    let guitarName: String
    let controlStyle: String
    let scaleLengthInches: Double
    let detectedTuning: String
    let detectedStringSet: String
    let healthyCount: Int
    let attentionCount: Int
    let inconclusiveCount: Int
    let stepResolutions: [StepResolutionSummary]
    let metrics: [ScorecardMetric]
    let markdownPath: String?
    let jsonPath: String?
}

func findAttemptWavs(for spec: StepSpec, attemptDirs: [String], flatSessionDir: String?) -> [(attemptNum: Int, path: String)] {
    var out: [(Int, String)] = []
    let fm = FileManager.default
    let candidateStems = [spec.id] + spec.aliases

    if !attemptDirs.isEmpty {
        for (idx, dir) in attemptDirs.enumerated() {
            for stem in candidateStems {
                let p = "\(dir)/\(stem).wav"
                if fm.fileExists(atPath: p) {
                    out.append((idx + 1, p))
                    break
                }
            }
        }
        if !out.isEmpty { return out }
    }

    if let sDir = flatSessionDir {
        for tryNum in 1...3 {
            var found = false
            for stem in candidateStems {
                let p = "\(sDir)/\(stem)_try\(tryNum).wav"
                if fm.fileExists(atPath: p) {
                    out.append((tryNum, p))
                    found = true
                    break
                }
            }
            if !found && tryNum == 1 {
                for stem in candidateStems {
                    let p = "\(sDir)/\(stem).wav"
                    if fm.fileExists(atPath: p) {
                        out.append((1, p))
                        break
                    }
                }
            }
        }
    }
    return out
}

func clampPct(_ v: Double) -> Double {
    return roundTo(max(4.0, min(96.0, v)), 1)
}

func scoreBenchSession(sessionDir: String?, attemptDirsArg: [String], outDir: String, guitarName: String?, controlStyle: String?, scaleInches: Double?) -> SessionScorecard {
    let fm = FileManager.default
    var attemptDirs = attemptDirsArg
    if attemptDirs.isEmpty, let sDir = sessionDir {
        // Auto-detect subdirectories try1/try2/try3 or run1/run2/run3 if present
        var subRuns: [String] = []
        for prefix in ["try", "run"] {
            for k in 1...3 {
                let sub = "\(sDir)/\(prefix)\(k)"
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue {
                    subRuns.append(sub)
                }
            }
            if !subRuns.isEmpty { break }
        }
        attemptDirs = subRuns
    }

    var ctx = loadSessionContext(sessionDir != nil ? "\(sessionDir!)/context.json" : nil)
    if let gn = guitarName, !gn.isEmpty { ctx.guitarName = gn }
    if let cs = controlStyle, !cs.isEmpty { ctx.controlStyle = cs }
    if let sc = scaleInches, sc > 18.0 { ctx.scaleLengthInches = sc }
    let scaleLenM = ctx.scaleLengthInches * 0.0254
    let isLP = ctx.controlStyle != "standard"
    let rhythmLbl = isLP ? "Rhythm" : "Neck"
    let trebleLbl = isLP ? "Treble" : "Bridge"

    var resolutionsByStep: [String: StepResolutionSummary] = [:]

    // ------------------------------------------------------------------------
    // Pass 1: Resolve 4A Open Strings FIRST (plus per-attempt 4A open maps so
    // between-attempt minor tuning drift never biases 4B or 5B cent metrics!)
    // ------------------------------------------------------------------------
    let spec4A = resolveStepSpec("4a_open_strings")!
    let wavs4A = findAttemptWavs(for: spec4A, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
    var openMapByAttempt: [Int: [LockedOpenString]] = [:]
    var mergedOpenSlots: [Int: CapturedNote] = [:]
    var best4AAttempt: Int? = nil
    var best4AScore = -1.0
    var detectedTuning = "E Standard"
    var merged4A = false

    for (att, path) in wavs4A {
        var tmpCtx = ctx
        let res = validateStepWav(stepId: spec4A.id, wavPath: path, context: &tmpCtx)
        if let locked = tmpCtx.openStrings {
            openMapByAttempt[att] = locked
        }
        if res.valid && res.qualityScore > best4AScore {
            best4AScore = res.qualityScore
            best4AAttempt = att
            if let t = tmpCtx.tuningLabel { detectedTuning = t }
        }
        for n in res.capturedNotes {
            if let slot = n.targetSlot {
                if let cur = mergedOpenSlots[slot] {
                    if noteQualityScore(n) > noteQualityScore(cur) {
                        mergedOpenSlots[slot] = n
                        if best4AAttempt != att { merged4A = true }
                    }
                } else {
                    mergedOpenSlots[slot] = n
                }
            }
        }
    }

    if mergedOpenSlots.count == 6 {
        let ordered = (0..<6).compactMap { mergedOpenSlots[$0] }
        let fit = fitOpenStringTuning(ordered)
        detectedTuning = fit.tuningName
        ctx.tuningLabel = detectedTuning
        ctx.openStrings = ordered.map { n in
            let s = n.targetSlot ?? 0
            return LockedOpenString(stringNumber: 6 - s, stringIndex: s, midi: n.midi, name: n.name, f1: n.f1, inharmonicityB: n.B, plainDiaMils: n.plainDiaMils, hiHarmDb: n.hiHarmDb, t60Energy: n.t60Energy, etaStruct: n.etaStruct, rmsDb: n.rmsDb)
        }
        resolutionsByStep[spec4A.id] = StepResolutionSummary(
            stepId: spec4A.id,
            title: spec4A.title,
            attemptsFound: wavs4A.count,
            selectedAttempt: best4AAttempt ?? wavs4A.first?.attemptNum,
            mergedAcrossAttempts: best4AAttempt == nil || merged4A,
            status: best4AAttempt != nil ? "Valid" : "Merged",
            qualityScore: roundTo(max(best4AScore, 120.0), 1),
            note: "Locked \(detectedTuning) across 6/6 open strings"
        )
    } else {
        resolutionsByStep[spec4A.id] = StepResolutionSummary(
            stepId: spec4A.id,
            title: spec4A.title,
            attemptsFound: wavs4A.count,
            selectedAttempt: nil,
            mergedAcrossAttempts: false,
            status: "Inconclusive",
            qualityScore: 0,
            note: "Captured \(mergedOpenSlots.count)/6 open strings across \(wavs4A.count) attempt(s)"
        )
    }

    // ------------------------------------------------------------------------
    // Pass 2: Best-of-3 Selection for Single-Waveform Steps (1A..3A)
    // ------------------------------------------------------------------------
    func selectBestAttempt(_ stepId: String, optional: Bool = false) -> (attempt: Int, path: String, res: StepValidationResult)? {
        let spec = resolveStepSpec(stepId)!
        let wavs = findAttemptWavs(for: spec, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        if wavs.isEmpty && optional {
            resolutionsByStep[spec.id] = StepResolutionSummary(stepId: spec.id, title: spec.title, attemptsFound: 0, selectedAttempt: nil, mergedAcrossAttempts: false, status: "OptionalSkipped", qualityScore: 0, note: "Optional step not recorded; using pluck-attack spectral fallback")
            return nil
        }
        var best: (Int, String, StepValidationResult)? = nil
        var lastFailNote = "No files found"
        for (att, path) in wavs {
            var subCtx = ctx
            let res = validateStepWav(stepId: spec.id, wavPath: path, context: &subCtx)
            if spec.id == "1a_treble_t10_muted", res.valid {
                ctx.step1aRef = subCtx.step1aRef
            }
            if res.valid {
                if best == nil || res.qualityScore > best!.2.qualityScore {
                    best = (att, path, res)
                }
            } else {
                lastFailNote = res.retryPrompt ?? res.summaryText
            }
        }
        if let win = best {
            resolutionsByStep[spec.id] = StepResolutionSummary(
                stepId: spec.id,
                title: spec.title,
                attemptsFound: wavs.count,
                selectedAttempt: win.0,
                mergedAcrossAttempts: false,
                status: "Valid",
                qualityScore: win.2.qualityScore,
                note: "Selected Try \(win.0): \(win.2.summaryText)"
            )
            return win
        } else {
            resolutionsByStep[spec.id] = StepResolutionSummary(
                stepId: spec.id,
                title: spec.title,
                attemptsFound: wavs.count,
                selectedAttempt: nil,
                mergedAcrossAttempts: false,
                status: "Inconclusive",
                qualityScore: 0,
                note: "Quarantined after \(wavs.count) failed attempt(s): \(lastFailNote)"
            )
            return nil
        }
    }

    let best1A = selectBestAttempt("1a_treble_t10_muted")
    let best1B = selectBestAttempt("1b_treble_handsoff")
    let best1C = selectBestAttempt("1c_treble_t0_muted")
    let best1D = selectBestAttempt("1d_rhythm_t10_muted")
    let best1E = selectBestAttempt("1e_rhythm_t0_muted")
    let best1F = selectBestAttempt("1f_muted_pick_scrape", optional: true)
    let best2A = selectBestAttempt("2a_toggle_switch_drycircuit")
    let best2B = selectBestAttempt("2b_treble_vol_sweep")
    let best2C = selectBestAttempt("2c_rhythm_vol_sweep")
    let best3A = selectBestAttempt("3a_microphonics_tap")
    let best4B = selectBestAttempt("4b_nut_binding_postbend")

    // Re-evaluate 4B against its own attempt's 4A open strings if available for sub-0.1c precision
    var clean4BNotes: [CapturedNote] = []
    if let b4b = best4B {
        var attCtx = ctx
        if let attOpen = openMapByAttempt[b4b.attempt] { attCtx.openStrings = attOpen }
        let refined = validateStepWav(stepId: "4b_nut_binding_postbend", wavPath: b4b.path, context: &attCtx)
        clean4BNotes = refined.capturedNotes
    }

    // ------------------------------------------------------------------------
    // Pass 3: Multi-Note Merging Across Attempts (5A, 5B, 5C, 6A, 6B)
    // ------------------------------------------------------------------------
    func resolveMergedNotesStep(
        _ stepId: String,
        totalSlots: Int,
        minSlotsForScorecard: Int,
        preferLowerPitch: Bool = false
    ) -> (notesBySlot: [Int: CapturedNote], valid: Bool) {
        let spec = resolveStepSpec(stepId)!
        let wavs = findAttemptWavs(for: spec, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        var slots: [Int: CapturedNote] = [:]
        var slotAttemptOrigin: [Int: Int] = [:]
        var bestSingleAttempt: Int? = nil
        var bestSingleScore = -1.0
        var lastError = "No takes recorded"

        for (att, path) in wavs {
            var attCtx = ctx
            if let attOpen = openMapByAttempt[att] { attCtx.openStrings = attOpen }
            let res = validateStepWav(stepId: spec.id, wavPath: path, context: &attCtx)
            if res.valid && res.qualityScore > bestSingleScore {
                bestSingleScore = res.qualityScore
                bestSingleAttempt = att
            }
            if !res.valid {
                lastError = res.retryPrompt ?? res.summaryText
            }
            // Merge ONLY physics-verified target notes (wrong-string / open-mistake takes have capturedNotes == [])
            for n in res.capturedNotes {
                guard let slot = n.targetSlot else { continue }
                if let cur = slots[slot] {
                    let replace: Bool
                    if preferLowerPitch {
                        // Fret 12 intonation: prefer lower-pitch clean fretted touch to eliminate heavy finger-pressure sharp bias!
                        let cNew = n.centsOffset ?? 99.0
                        let cCur = cur.centsOffset ?? 99.0
                        replace = (n.rmsDb > -63.5) && (cNew < cCur - 0.5 || (abs(cNew - cCur) <= 0.5 && noteQualityScore(n) > noteQualityScore(cur)))
                    } else {
                        replace = noteQualityScore(n) > noteQualityScore(cur)
                    }
                    if replace {
                        slots[slot] = n
                        slotAttemptOrigin[slot] = att
                    }
                } else {
                    slots[slot] = n
                    slotAttemptOrigin[slot] = att
                }
            }
        }

        let distinctOrigins = Set(slotAttemptOrigin.values)
        let wasMerged = distinctOrigins.count > 1 || (bestSingleAttempt == nil && slots.count >= minSlotsForScorecard)
        let okForScore = slots.count >= minSlotsForScorecard && ctx.openStrings != nil

        if okForScore {
            resolutionsByStep[spec.id] = StepResolutionSummary(
                stepId: spec.id,
                title: spec.title,
                attemptsFound: wavs.count,
                selectedAttempt: bestSingleAttempt ?? distinctOrigins.sorted().last,
                mergedAcrossAttempts: wasMerged,
                status: wasMerged ? "Merged" : "Valid",
                qualityScore: roundTo(max(bestSingleScore, Double(slots.count) * 18.0), 1),
                note: wasMerged
                    ? "Merged \(slots.count)/\(totalSlots) verified notes across Try \(distinctOrigins.sorted().map(String.init).joined(separator: "+"))"
                    : "Selected Try \(bestSingleAttempt ?? 1) (\(slots.count)/\(totalSlots) verified notes)"
            )
        } else {
            resolutionsByStep[spec.id] = StepResolutionSummary(
                stepId: spec.id,
                title: spec.title,
                attemptsFound: wavs.count,
                selectedAttempt: nil,
                mergedAcrossAttempts: false,
                status: "Inconclusive",
                qualityScore: 0,
                note: "Quarantined (\(slots.count)/\(totalSlots) notes): \(lastError)"
            )
        }
        return (slots, okForScore)
    }

    let merged5A = resolveMergedNotesStep("5a_fret1_all6", totalSlots: 6, minSlotsForScorecard: 4)
    let merged5B = resolveMergedNotesStep("5b_fret12_all6", totalSlots: 6, minSlotsForScorecard: 5, preferLowerPitch: true)
    let merged5C = resolveMergedNotesStep("5c_fret15_neck_stratitis", totalSlots: 3, minSlotsForScorecard: 2)
    let merged6A = resolveMergedNotesStep("6a_g_string_chromatic_1_14", totalSlots: 14, minSlotsForScorecard: 10)
    let merged6B = resolveMergedNotesStep("6b_d_string_chromatic_1_12", totalSlots: 12, minSlotsForScorecard: 9)

    let orderedResolutions = BENCH_STEPS.compactMap { resolutionsByStep[$0.id] }

    // ------------------------------------------------------------------------
    // Pass 4: Synthesize the 12 Plain-English Store Scorecard Metrics
    // ------------------------------------------------------------------------
    var metrics: [ScorecardMetric] = []
    var detectedSetLabel = "Unknown Gauge"

    // 1. Neck Sustain (G-String Frets 1-12 median T60)
    if merged6A.valid {
        let frets1to12 = (1...12).compactMap { merged6A.notesBySlot[$0]?.t60Energy }
        let medSustain = medianVal(frets1to12)
        let status = medSustain >= 5.2 ? "Healthy" : "Attention"
        let pct = clampPct((medSustain - 2.5) / (10.5 - 2.5) * 100.0)
        metrics.append(ScorecardMetric(
            number: 1,
            id: "neck_sustain",
            group: "Neck & Wood Resonance",
            title: "Neck Sustain",
            measuredValue: String(format: "%.2f s", medSustain),
            status: status,
            typicalRangeLabel: "3.5–5.0 s damped/bolted budget • 6.5–8.5 s rigid set-neck • > 8.5 s exceptional",
            barPercent: pct,
            sweetSpotStartPct: 44.0,
            sweetSpotEndPct: 92.0,
            explanation: "Measures how long fretted notes keep ringing along the middle of the neck (G string, Frets 1–12) after factoring out pick force. Because a vibrating string loses energy primarily by flexing the neck and neck-to-body joint, longer times mean a stiffer, tighter neck assembly that wastes less string energy as internal heat. When comparing two guitars wearing similar string gauges, a difference larger than 0.6 seconds reflects a real physical difference in structural rigidity."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 1,
            id: "neck_sustain",
            group: "Neck & Wood Resonance",
            title: "Neck Sustain",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "3.5–5.0 s damped/bolted budget • 6.5–8.5 s rigid set-neck • > 8.5 s exceptional",
            barPercent: 50,
            sweetSpotStartPct: 44,
            sweetSpotEndPct: 92,
            explanation: "Requires a valid G-string chromatic sweep (Step 6A) to measure structural sustain across the neck."
        ))
    }

    // 2. Dead-Spot Check
    if merged6A.valid {
        let allChromatic = merged6A.notesBySlot.values.sorted { ($0.targetSlot ?? 0) < ($1.targetSlot ?? 0) }
        let wolfNotes = allChromatic.filter { $0.t60Energy < 2.2 }
        let weakest = allChromatic.min(by: { $0.t60Energy < $1.t60Energy })
        let weakText = weakest != nil
            ? String(format: " (Weakest: %@ Fret %d = %.2f s)", weakest!.name, weakest!.targetSlot ?? 12, weakest!.t60Energy)
            : ""
        let valStr = wolfNotes.isEmpty
            ? "0 Wolf Dead Spots\(weakText)"
            : "\(wolfNotes.count) Dead Spot(s)\(weakText)"
        let minT = weakest?.t60Energy ?? 0.0
        let status = (wolfNotes.isEmpty && minT >= 3.0) ? "Healthy" : "Attention"
        let pct = clampPct((minT - 1.0) / (7.0 - 1.0) * 100.0)
        metrics.append(ScorecardMetric(
            number: 2,
            id: "dead_spot_check",
            group: "Neck & Wood Resonance",
            title: "Dead-Spot Check",
            measuredValue: valStr,
            status: status,
            typicalRangeLabel: "0 dead spots (weakest > 3.5 s) healthy • < 2.0 s severe wolf dead spot",
            barPercent: pct,
            sweetSpotStartPct: 42.0,
            sweetSpotEndPct: 95.0,
            explanation: "Scans every half-step up the neck looking for a pitch that matches the neck's own mechanical bending resonance, where headstock motion sucks energy out of the string and chokes the note in under two seconds. Zero wolf dead spots with even the fastest-decaying structural dip ringing past 3.5 seconds confirms uniform modal balance across the fingerboard."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 2,
            id: "dead_spot_check",
            group: "Neck & Wood Resonance",
            title: "Dead-Spot Check",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "0 dead spots (weakest > 3.5 s) healthy • < 2.0 s severe wolf dead spot",
            barPercent: 50,
            sweetSpotStartPct: 42,
            sweetSpotEndPct: 95,
            explanation: "Requires a valid chromatic neck sweep (Step 6A) to scan every half-step for wolf resonances."
        ))
    }

    // 3. Toggle Switch Health
    if let b2a = best2A {
        let sw = analyzeToggleSwitchStep(loadWavFloat32(b2a.path))
        let status = (sw.medianActiveChatterMs <= 2.5 && sw.severeDropouts == 0) ? "Healthy" : "Attention"
        // Invert scale so faster sub-ms settling sits high in the green zone
        let pct = clampPct(95.0 - min(85.0, sw.medianActiveChatterMs * 8.0) - Double(sw.severeDropouts) * 35.0)
        metrics.append(ScorecardMetric(
            number: 3,
            id: "toggle_switch_health",
            group: "Electronics & Contact Health",
            title: "Toggle Switch Health",
            measuredValue: String(format: "%.2f ms Contact Bounce (%d Dropouts)", sw.medianActiveChatterMs, sw.severeDropouts),
            status: status,
            typicalRangeLabel: "Healthy: < 2.0 ms, 0 dropouts • Oxidized/Dirty: 5–80 ms chatter or dropouts",
            barPercent: pct,
            sweetSpotStartPct: 65.0,
            sweetSpotEndPct: 96.0,
            explanation: "Measures how fast the metal blades inside your pickup selector switch make solid electrical contact during a soft ringing chord, where voltage is too low (< 80 mV) to burn through tarnish. Settling under 2 ms with zero dropouts proves clean, springy contacts, whereas an oxidized switch betrays itself with 10+ ms of ragged static or sudden volume cuts."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 3,
            id: "toggle_switch_health",
            group: "Electronics & Contact Health",
            title: "Toggle Switch Health",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: < 2.0 ms, 0 dropouts • Oxidized/Dirty: 5–80 ms chatter or dropouts",
            barPercent: 50,
            sweetSpotStartPct: 65,
            sweetSpotEndPct: 96,
            explanation: "Toggle switch step (Step 2A) did not pass validation across attempts."
        ))
    }

    // 4. Volume Knob Track Health & Zero Shutoff
    let potB = best2B != nil ? analyzePotStep(loadWavFloat32(best2B!.path)) : nil
    let potC = best2C != nil ? analyzePotStep(loadWavFloat32(best2C!.path)) : nil
    if potB != nil || potC != nil {
        let pots = [potB, potC].compactMap { $0 }
        let avgCrackle = pots.reduce(0.0) { $0 + $1.mutedWiperCrackleDbFS } / Double(pots.count)
        let avgSeal = pots.reduce(0.0) { $0 + $1.groundSealDbFS } / Double(pots.count)
        let worstCrackle = pots.map { $0.mutedWiperCrackleDbFS }.max() ?? avgCrackle
        let worstSeal = pots.map { $0.groundSealDbFS }.max() ?? avgSeal
        let status = (worstCrackle < -76.0 && worstSeal < -108.0) ? "Healthy" : "Attention"
        let pct = clampPct((-avgCrackle - 50.0) / 55.0 * 100.0)
        metrics.append(ScorecardMetric(
            number: 4,
            id: "volume_pot_health",
            group: "Electronics & Contact Health",
            title: "Volume Knob Track Health & Zero Shutoff",
            measuredValue: String(format: "%.1f dBFS Wiper Noise / %.1f dBFS Shutoff", avgCrackle, avgSeal),
            status: status,
            typicalRangeLabel: "Healthy: < -80 dBFS crackle, < -110 dBFS shutoff • Dirty/Bad Ground: > -60 dBFS scratch or bleed at 0",
            barPercent: pct,
            sweetSpotStartPct: 55.0,
            sweetSpotEndPct: 96.0,
            explanation: "Listens for microscopic carbon-track scratching while turning each Volume knob and checks how completely the guitar signal disappears at zero. Ultra-quiet wiper motion below -80 dBFS and complete shutoff prove clean conductive tracks and rock-solid ground-lug solder joints on the pot casings."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 4,
            id: "volume_pot_health",
            group: "Electronics & Contact Health",
            title: "Volume Knob Track Health & Zero Shutoff",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: < -80 dBFS crackle, < -110 dBFS shutoff • Dirty/Bad Ground: > -60 dBFS scratch or bleed at 0",
            barPercent: 50,
            sweetSpotStartPct: 55,
            sweetSpotEndPct: 96,
            explanation: "Requires at least one valid Volume knob sweep with Tone at 10 (Steps 2B/2C)."
        ))
    }

    // 5. Volume Roll-Back Brightness (Wiring Type)
    if potB != nil || potC != nil {
        let primaryStyle = (potC ?? potB)!.wiringType
        var parts: [String] = []
        if let pc = potC { parts.append(String(format: "%+.1f dB (%@)", pc.trebleAtMinus6dB, rhythmLbl)) }
        if let pb = potB { parts.append(String(format: "%+.1f dB (%@)", pb.trebleAtMinus6dB, trebleLbl)) }
        let avgTilt = ([potC?.trebleAtMinus6dB, potB?.trebleAtMinus6dB].compactMap { $0 }).reduce(0.0, +) / Double([potC, potB].compactMap { $0 }.count)
        let pct = clampPct((avgTilt + 18.0) / 22.0 * 100.0)
        metrics.append(ScorecardMetric(
            number: 5,
            id: "volume_rollback_wiring",
            group: "Electronics & Contact Health",
            title: "Volume Roll-Back Brightness (Wiring Type)",
            measuredValue: "\(parts.joined(separator: " / ")) → \(primaryStyle)",
            status: "Healthy",
            typicalRangeLabel: "Treble-Bleed: -1 to +3 dB • 50s Wiring: -4 to -8 dB • Modern Wiring: -10 to -15 dB",
            barPercent: pct,
            sweetSpotStartPct: 15.0,
            sweetSpotEndPct: 92.0,
            explanation: "Measures how much high-end sparkle (1.5–3.5 kHz vs. 150–450 Hz) rolls off when you turn your Volume knob down by 6 dB to clean up an amp. Rolling down a 500 kΩ pot wired the modern way puts ~125 kΩ of resistance in series with your cable capacitance for a smooth, warm roll-off, whereas 1950s wiring or a treble-bleed capacitor preserves upper bite as you turn down."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 5,
            id: "volume_rollback_wiring",
            group: "Electronics & Contact Health",
            title: "Volume Roll-Back Brightness (Wiring Type)",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Treble-Bleed: -1 to +3 dB • 50s Wiring: -4 to -8 dB • Modern Wiring: -10 to -15 dB",
            barPercent: 50,
            sweetSpotStartPct: 15,
            sweetSpotEndPct: 92,
            explanation: "Requires a valid Tone=10 Volume sweep (Steps 2B/2C) to classify the internal wiring circuit."
        ))
    }

    // Helper to pick a matched same-attempt valid pair for differential quiet steps (avoids between-run thermal drift)
    func selectMatchedQuietPair(_ stepA: String, _ stepB: String) -> (pathA: String, pathB: String)? {
        let wavsA = findAttemptWavs(for: resolveStepSpec(stepA)!, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        let wavsB = findAttemptWavs(for: resolveStepSpec(stepB)!, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        var bestPair: (score: Double, pA: String, pB: String)? = nil
        for (attA, pA) in wavsA {
            guard let (_, pB) = wavsB.first(where: { $0.attemptNum == attA }) else { continue }
            var c = ctx
            let rA = validateStepWav(stepId: stepA, wavPath: pA, context: &c)
            let rB = validateStepWav(stepId: stepB, wavPath: pB, context: &c)
            if rA.valid && rB.valid {
                let sc = rA.qualityScore + rB.qualityScore
                if bestPair == nil || sc > bestPair!.score {
                    bestPair = (sc, pA, pB)
                }
            }
        }
        return bestPair.map { ($0.pA, $0.pB) }
    }

    // 6. Hum Shielding & Ground-Wire Safety
    if let b1a = best1A, let b1b = best1B {
        let pair1AB = selectMatchedQuietPair("1a_treble_t10_muted", "1b_treble_handsoff") ?? (b1a.path, b1b.path)
        let qOn = analyzeQuietStep(loadWavFloat32(pair1AB.0), minHz: 1800, maxHz: 5200)
        let qOff = analyzeQuietStep(loadWavFloat32(pair1AB.1), minHz: 1800, maxHz: 5200)
        let touchBuzzDelta = qOn.buzz180_900Db - qOff.buzz180_900Db
        let verdict: String
        let status: String
        if touchBuzzDelta > 3.0 {
            verdict = "Polarity Warning (Louder on Touch!)"
            status = "Attention"
        } else if abs(touchBuzzDelta) < 0.8 && qOff.buzz180_900Db > -106.0 {
            verdict = "Check Bridge Ground Wire"
            status = "Attention"
        } else if qOn.hum60Db < -96.0 {
            verdict = "Safe & Shielded"
            status = "Healthy"
        } else {
            verdict = "Grounded (High Ambient Hum)"
            status = "Attention"
        }
        let pct = clampPct((-qOn.hum60Db - 75.0) / 55.0 * 100.0)
        metrics.append(ScorecardMetric(
            number: 6,
            id: "hum_shielding_ground",
            group: "Electronics & Contact Health",
            title: "Hum Shielding & Ground-Wire Safety",
            measuredValue: String(format: "%.1f dBFS Hum / %+.1f dB Touch Buzz Drop → %@", qOn.hum60Db, touchBuzzDelta, verdict),
            status: status,
            typicalRangeLabel: "Safe shielded humbucker: < -105 dBFS, drops on touch • Broken ground: 0 dB change • Reversed jack: +10 dB louder",
            barPercent: pct,
            sweetSpotStartPct: 52.0,
            sweetSpotEndPct: 96.0,
            explanation: "Compares 60 Hz power-line hum and 180–900 Hz electrical buzz with your hands off the guitar versus touching the strings. When buzz drops cleanly on string touch, it proves your bridge-ground wire is connected to the hardware and your output jack polarity is wired safely, catching broken bridge grounds or reversed hot/ground wiring immediately."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 6,
            id: "hum_shielding_ground",
            group: "Electronics & Contact Health",
            title: "Hum Shielding & Ground-Wire Safety",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Safe shielded humbucker: < -105 dBFS, drops on touch • Broken ground: 0 dB change • Reversed jack: +10 dB louder",
            barPercent: 50,
            sweetSpotStartPct: 52,
            sweetSpotEndPct: 96,
            explanation: "Requires clean quiet hands-on (Step 1A) and hands-off (Step 1B) scans."
        ))
    }

    // 7. Tone-Zero "Woman Tone" Peak (& Loaded Pickup Roll-Off if 1F recorded)
    if (best1A != nil && best1C != nil) || (best1D != nil && best1E != nil) {
        var parts: [String] = []
        var peaks: [Double] = []
        if let b1d = best1D, let b1e = best1E {
            let pairDE = selectMatchedQuietPair("1d_rhythm_t10_muted", "1e_rhythm_t0_muted") ?? (b1d.path, b1e.path)
            let q10 = analyzeQuietStep(loadWavFloat32(pairDE.0), minHz: 1800, maxHz: 5200)
            let q0  = analyzeQuietStep(loadWavFloat32(pairDE.1), minHz: 255, maxHz: 750)
            let fw = q0.rawRiseDb >= 6.0 ? q0.rawPeakHz : computeWomanTonePeak(t10: q10, t0: q0)
            parts.append(String(format: "%.0f Hz (%@)", fw, rhythmLbl))
            peaks.append(fw)
        }
        if let b1a = best1A, let b1c = best1C {
            let pairAC = selectMatchedQuietPair("1a_treble_t10_muted", "1c_treble_t0_muted") ?? (b1a.path, b1c.path)
            let q10 = analyzeQuietStep(loadWavFloat32(pairAC.0), minHz: 1800, maxHz: 5200)
            let q0  = analyzeQuietStep(loadWavFloat32(pairAC.1), minHz: 255, maxHz: 750)
            let fw = computeWomanTonePeak(t10: q10, t0: q0)
            parts.append(String(format: "%.0f Hz (%@)", fw, trebleLbl))
            peaks.append(fw)
        }
        if let b1f = best1F {
            let ps = analyzeMutedPickScrape(loadWavFloat32(b1f.path))
            if ps.trebleCutoffHz > 1200 {
                parts.append(String(format: "Tone-10 Cutoff %.2f kHz", ps.trebleCutoffHz / 1000.0))
            }
        }
        let avgPeak = peaks.reduce(0.0, +) / Double(max(1, peaks.count))
        let status = (avgPeak >= 160.0 && avgPeak <= 620.0) ? "Healthy" : "Attention"
        let pct = clampPct((avgPeak - 140.0) / (560.0 - 140.0) * 100.0)
        metrics.append(ScorecardMetric(
            number: 7,
            id: "tone_zero_woman_tone",
            group: "Electronics & Contact Health",
            title: "Tone-Zero \"Woman Tone\" Peak",
            measuredValue: parts.joined(separator: " / "),
            status: status,
            typicalRangeLabel: "Typical 0.022 µF humbucker: 240–430 Hz • 0.047 µF cap: 170–260 Hz • Disconnected cap: no shift",
            barPercent: pct,
            sweetSpotStartPct: 22.0,
            sweetSpotEndPct: 75.0,
            explanation: "Measures the warm resonant bass-mid hump created when rolling each Tone knob to 0 places the tone capacitor directly across the pickup coil. Lower frequencies indicate a larger capacitor or higher-inductance coil for a thicker 'Woman Tone', while higher frequencies give a tighter vocal midrange—verifying both Tone pots and capacitors are electrically active without opening the back plate."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 7,
            id: "tone_zero_woman_tone",
            group: "Electronics & Contact Health",
            title: "Tone-Zero \"Woman Tone\" Peak",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Typical 0.022 µF humbucker: 240–430 Hz • 0.047 µF cap: 170–260 Hz",
            barPercent: 50,
            sweetSpotStartPct: 22,
            sweetSpotEndPct: 75,
            explanation: "Requires paired Tone=10 and Tone=0 quiet scans (Steps 1A/1C and 1D/1E)."
        ))
    }

    // 8. Pickup Cover Squeal Resistance (Microphonics)
    if let b3a = best3A {
        let mic = analyzeMicrophonicsStep(loadWavFloat32(b3a.path), scaleLenM: scaleLenM)
        let status = (mic.squealRatioDb <= -26.0 && mic.decay20dBMs <= 140.0) ? "Healthy" : "Attention"
        let pct = clampPct((-mic.squealRatioDb - 12.0) / 40.0 * 100.0)
        metrics.append(ScorecardMetric(
            number: 8,
            id: "pickup_microphonics",
            group: "Electronics & Contact Health",
            title: "Pickup Cover Squeal Resistance (Microphonics)",
            measuredValue: String(format: "%.1f dB Squeal Ratio (%.0f ms Fast Damping)", mic.squealRatioDb, mic.decay20dBMs),
            status: status,
            typicalRangeLabel: "Potted / Tight Cover: < -30 dB, < 100 ms • Loose Microphonic Cover: > -20 dB, rings > 200 ms",
            barPercent: pct,
            sweetSpotStartPct: 45.0,
            sweetSpotEndPct: 96.0,
            explanation: "Compares high-pitched metallic cover ringing (1.8–4.5 kHz) against low wooden body thump (150–900 Hz) when you tap each pickup cover with your pick—a force-invariant ratio that cancels out how hard you tapped. Strong high-frequency suppression below -30 dB with sub-100 ms damping means the covers sit snug against the bobbins and won't whistle into microphonic feedback at loud stage volume."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 8,
            id: "pickup_microphonics",
            group: "Electronics & Contact Health",
            title: "Pickup Cover Squeal Resistance (Microphonics)",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Potted / Tight Cover: < -30 dB, < 100 ms • Loose Microphonic Cover: > -20 dB, rings > 200 ms",
            barPercent: 50,
            sweetSpotStartPct: 45,
            sweetSpotEndPct: 96,
            explanation: "Requires a valid muted-string pickup cover tap test (Step 3A)."
        ))
    }

    // 9. String Gauge & Freshness Baseline
    if let opens = ctx.openStrings, opens.count == 6 {
        let plainSum = opens[3].plainDiaMils + opens[4].plainDiaMils + opens[5].plainDiaMils
        if plainSum < 36.2 {
            detectedSetLabel = ".009–.042 Super Light Set"
        } else if plainSum <= 42.8 {
            detectedSetLabel = ".010–.046 Regular Set"
        } else {
            detectedSetLabel = ".011–.049 Medium Set"
        }
        let lowCrisp = opens[0].hiHarmDb
        let status = lowCrisp >= -16.5 ? "Healthy" : "Attention"
        let pct = clampPct((lowCrisp + 28.0) / 24.0 * 100.0)
        metrics.append(ScorecardMetric(
            number: 9,
            id: "string_gauge_freshness",
            group: "Strings, Nut & Setup",
            title: "String Gauge & Freshness Baseline",
            measuredValue: String(format: "%@ / %.1f dB Low-String Crispness", detectedSetLabel, lowCrisp),
            status: status,
            typicalRangeLabel: "Fresh wound 6th string: -6 to -12 dB • Dead/corroded wound string: -18 to -28 dB",
            barPercent: pct,
            sweetSpotStartPct: 58.0,
            sweetSpotEndPct: 95.0,
            explanation: "Calculates physical string diameter directly from harmonic stretching (inharmonicity B across your scale length) and checks upper-harmonic brightness (H6–H12 vs. H1–H3) on the wound bass strings. Measuring string gauge and freshness first prevents you from mistaking dead, corroded shop strings for dark pickups or dull tonewood."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 9,
            id: "string_gauge_freshness",
            group: "Strings, Nut & Setup",
            title: "String Gauge & Freshness Baseline",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Fresh wound 6th string: -6 to -12 dB • Dead/corroded wound string: -18 to -28 dB",
            barPercent: 50,
            sweetSpotStartPct: 58,
            sweetSpotEndPct: 95,
            explanation: "Requires all 6 open strings (Step 4A) to calculate string gauge and freshness."
        ))
    }

    // 10. Nut Slot Pinching (Post-Bend Tuning Return)
    if !clean4BNotes.isEmpty {
        let sortedBySlot = clean4BNotes.sorted { ($0.targetSlot ?? 0) > ($1.targetSlot ?? 0) } // G/B first
        let parts = sortedBySlot.map { n -> String in
            let sName = (n.targetSlot == 2) ? "D String" : ((n.targetSlot == 3) ? "G String" : "B String")
            return String(format: "%.1f cents (%@)", abs(n.centsOffset ?? 0), sName)
        }
        let maxAbs = sortedBySlot.map { abs($0.centsOffset ?? 0) }.max() ?? 0.0
        let status = maxAbs <= 4.0 ? "Healthy" : "Attention"
        let pct = clampPct(95.0 - min(88.0, maxAbs * 7.5))
        metrics.append(ScorecardMetric(
            number: 10,
            id: "nut_slot_pinching",
            group: "Strings, Nut & Setup",
            title: "Nut Slot Pinching (Post-Bend Tuning Return)",
            measuredValue: parts.joined(separator: " / "),
            status: status,
            typicalRangeLabel: "Lubricated Bone/TUSQ: < 1.5 cents • Mild slot drag: 1.5–4.0 cents • Pinching nut: 5–15 cents",
            barPercent: pct,
            sweetSpotStartPct: 62.0,
            sweetSpotEndPct: 96.0,
            explanation: "Measures how many hundredths of a semitone (cents) an open string stays out of tune after a whole-step bend pulls tension across the nut slot and releases. Return within 1.5 cents confirms a smooth, well-angled nut slot, whereas guitars scoring above 5 cents will bind and ping out of tune whenever you bend strings."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 10,
            id: "nut_slot_pinching",
            group: "Strings, Nut & Setup",
            title: "Nut Slot Pinching (Post-Bend Tuning Return)",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Lubricated Bone/TUSQ: < 1.5 cents • Mild slot drag: 1.5–4.0 cents • Pinching nut: 5–15 cents",
            barPercent: 50,
            sweetSpotStartPct: 62,
            sweetSpotEndPct: 96,
            explanation: "Requires Fret-3 string bends followed by clean open-string plucks (Step 4B)."
        ))
    }

    // 11. Neck-Pickup Magnetic Pull ("Stratitis" Check)
    if merged5C.valid {
        let notes5C = Array(merged5C.notesBySlot.values)
        let medBeat = medianVal(notes5C.map { $0.polBeatHz })
        let meanT60 = notes5C.reduce(0.0) { $0 + $1.t60Energy } / Double(notes5C.count)
        let status = (medBeat <= 2.8 && meanT60 >= 3.2) ? "Healthy" : "Attention"
        let pct = clampPct(94.0 - min(84.0, medBeat * 14.0))
        metrics.append(ScorecardMetric(
            number: 11,
            id: "neck_magnetic_pull",
            group: "Strings, Nut & Setup",
            title: "Neck-Pickup Magnetic Pull (\"Stratitis\" Check)",
            measuredValue: String(format: "%.1f Hz Beat Split / %.2f s Fret-15 Sustain", medBeat, meanT60),
            status: status,
            typicalRangeLabel: "Healthy clearance: < 2.5 Hz split, > 3.5 s sustain • Pickup too close: > 4.0 Hz warble & choked sustain",
            barPercent: pct,
            sweetSpotStartPct: 56.0,
            sweetSpotEndPct: 96.0,
            explanation: "Checks high notes at Fret 15 on the neck/rhythm pickup, where an overly high magnet pulls asymmetrically on the vibrating string, choking sustain and splitting the note into an out-of-tune beating warble. Low beat splitting under 2.5 Hz with multi-second sustain confirms healthy pickup-to-string clearance."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 11,
            id: "neck_magnetic_pull",
            group: "Strings, Nut & Setup",
            title: "Neck-Pickup Magnetic Pull (\"Stratitis\" Check)",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy clearance: < 2.5 Hz split • Pickup too close: > 4.0 Hz warble",
            barPercent: 50,
            sweetSpotStartPct: 56,
            sweetSpotEndPct: 96,
            explanation: "Requires Fret-15 treble string plucks on the neck/rhythm pickup (Step 5C)."
        ))
    }

    // 12. Fret Clearance & 12th-Fret Intonation
    if merged5B.valid {
        var buzzSamples: [Double] = []
        if merged6A.valid { buzzSamples.append(contentsOf: merged6A.notesBySlot.values.map { $0.buzzFlat }) }
        if merged6B.valid { buzzSamples.append(contentsOf: merged6B.notesBySlot.values.map { $0.buzzFlat }) }
        if merged5A.valid { buzzSamples.append(contentsOf: merged5A.notesBySlot.values.map { $0.buzzFlat }) }
        if buzzSamples.isEmpty { buzzSamples.append(contentsOf: merged5B.notesBySlot.values.map { $0.buzzFlat }) }
        let medBuzz = medianVal(buzzSamples)
        let buzzLabel = medBuzz < 0.015 ? "Zero Fret Buzz" : "Audible Fret Sizzle"

        let notes5B = (0..<6).compactMap { merged5B.notesBySlot[$0] }
        let meanSigned = notes5B.reduce(0.0) { $0 + ($1.centsOffset ?? 0) } / Double(max(1, notes5B.count))
        let meanAbs = notes5B.reduce(0.0) { $0 + abs($1.centsOffset ?? 0) } / Double(max(1, notes5B.count))
        let status = (medBuzz < 0.018 && meanAbs <= 6.5) ? "Healthy" : "Attention"
        let pct = clampPct(95.0 - min(85.0, meanAbs * 6.5) - (medBuzz >= 0.018 ? 25.0 : 0.0))
        metrics.append(ScorecardMetric(
            number: 12,
            id: "fret_clearance_intonation",
            group: "Strings, Nut & Setup",
            title: "Fret Clearance & 12th-Fret Intonation",
            measuredValue: String(format: "%@ (%.4f) / %+.1f cents Light-Touch Intonation", buzzLabel, medBuzz, meanSigned),
            status: status,
            typicalRangeLabel: "Clean frets: < 0.015 flatness • Spot-on intonation: ±4 cents • Audible saddle error: > ±8 cents",
            barPercent: pct,
            sweetSpotStartPct: 58.0,
            sweetSpotEndPct: 96.0,
            explanation: "Checks the 2.5–7.5 kHz metallic rattle signature across fretted notes and compares each 12th-fret pitch against exact octave doubling of the open string (selecting the lightest clean fretted touch to eliminate heavy finger-pressure bias). Clean clearance and low cent offset confirm level fretwork and properly compensated bridge saddles."
        ))
    } else {
        metrics.append(ScorecardMetric(
            number: 12,
            id: "fret_clearance_intonation",
            group: "Strings, Nut & Setup",
            title: "Fret Clearance & 12th-Fret Intonation",
            measuredValue: "Inconclusive",
            status: "Inconclusive",
            typicalRangeLabel: "Clean frets: < 0.015 flatness • Spot-on intonation: ±4 cents • Audible saddle error: > ±8 cents",
            barPercent: 50,
            sweetSpotStartPct: 58,
            sweetSpotEndPct: 96,
            explanation: "Requires 12th-fret notes across the strings (Step 5B) compared against open strings (Step 4A)."
        ))
    }

    let healthyCnt = metrics.filter { $0.status == "Healthy" }.count
    let attentionCnt = metrics.filter { $0.status == "Attention" }.count
    let inconclusiveCnt = metrics.filter { $0.status == "Inconclusive" }.count

    // Write Markdown + JSON into outDir (gitignored memory/)
    try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let mdPath = "\(outDir)/scorecard.md"
    let jsonPath = "\(outDir)/scorecard.json"

    let iso = ISO8601DateFormatter().string(from: Date())
    var md = "# Universal 1 MΩ Guitar Bench Scorecard — \(ctx.guitarName)\n\n"
    md += "- **Scale Length:** `\(String(format: "%.2f", ctx.scaleLengthInches))\"`  •  **Tuning:** `\(detectedTuning)`  •  **Detected Strings:** `\(detectedSetLabel)`\n"
    md += "- **Summary:** `\(healthyCnt)` Healthy  •  `\(attentionCnt)` Attention  •  `\(inconclusiveCnt)` Inconclusive\n\n"

    for grp in ["Neck & Wood Resonance", "Electronics & Contact Health", "Strings, Nut & Setup"] {
        md += "## \(grp)\n\n"
        for m in metrics where m.group == grp {
            md += "### \(m.number). \(m.title) — **\(m.measuredValue)** [`\(m.status)`]\n"
            md += "*(Typical store range: \(m.typicalRangeLabel))*\n\n"
            md += "\(m.explanation)\n\n"
        }
    }

    md += "## Step Validation & Best-of-3 Resolution Log\n\n"
    for r in orderedResolutions where r.status != "OptionalSkipped" {
        md += "- **\(r.stepId)** (`\(r.status)`): \(r.note)\n"
    }

    try? md.write(toFile: mdPath, atomically: true, encoding: .utf8)

    let scorecard = SessionScorecard(
        ok: true,
        generatedAt: iso,
        guitarName: ctx.guitarName,
        controlStyle: ctx.controlStyle,
        scaleLengthInches: ctx.scaleLengthInches,
        detectedTuning: detectedTuning,
        detectedStringSet: detectedSetLabel,
        healthyCount: healthyCnt,
        attentionCount: attentionCnt,
        inconclusiveCount: inconclusiveCnt,
        stepResolutions: orderedResolutions,
        metrics: metrics,
        markdownPath: mdPath,
        jsonPath: jsonPath
    )

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let jData = try? enc.encode(scorecard) {
        try? jData.write(to: URL(fileURLWithPath: jsonPath))
    }
    saveSessionContext(ctx, to: "\(outDir)/context.json")

    return scorecard
}

// ============================================================================
// Interactive Voice Talkback CLI Mode (`run-cli`)
// ============================================================================

func speakIfEnabled(_ text: String, enabled: Bool, rate: Int = 165, postWaitMs: UInt32 = 300) {
    fputs("[BENCH] \(text)\n", stderr)
    guard enabled else {
        usleep(postWaitMs * 1000)
        return
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = ["-r", "\(rate)", text]
    try? p.run()
    p.waitUntilExit()
    usleep(postWaitMs * 1000)
}

func runInteractiveCli(sessionDir: String, deviceQuery: String?, channelArg: Int?, scaleInches: Double, guitarName: String, controlStyle: String, voiceOn: Bool) -> Int32 {
    guard let dev = resolveAudioDevice(deviceQuery) else {
        fputs("ERROR: No CoreAudio input device found.\n", stderr)
        return 1
    }
    let ch = channelArg ?? dev.suggestedChannel
    let ctxPath = "\(sessionDir)/context.json"
    var ctx = loadSessionContext(ctxPath)
    ctx.guitarName = guitarName
    ctx.controlStyle = controlStyle
    ctx.scaleLengthInches = scaleInches
    saveSessionContext(ctx, to: ctxPath)

    speakIfEnabled("Starting Universal 1 Megohm Guitar Bench Check on \(dev.name), channel \(ch).", enabled: voiceOn, postWaitMs: 600)

    for spec in BENCH_STEPS {
        let prompt = (controlStyle == "standard") ? spec.standardPrompt : spec.lesPaulPrompt
        var passed = false
        for tryNum in 1...3 {
            if tryNum == 1 {
                speakIfEnabled("Step \(spec.order) of \(BENCH_STEPS.count): \(spec.title). \(prompt)", enabled: voiceOn, postWaitMs: spec.triggerMode == "fixed" ? 2200 : 400)
            }
            if spec.triggerMode == "fixed" {
                speakIfEnabled("3, 2, 1, recording.", enabled: voiceOn, rate: 172, postWaitMs: 250)
            }
            let outPath = "\(sessionDir)/\(spec.id)_try\(tryNum).wav"
            do {
                try captureStepAudio(device: dev, channel: ch, spec: spec, outPath: outPath, durationOverride: nil, emitTelemetry: false)
            } catch {
                fputs("ERROR capturing \(spec.id): \(error.localizedDescription)\n", stderr)
                return 1
            }
            let res = validateStepWav(stepId: spec.id, wavPath: outPath, context: &ctx)
            saveSessionContext(ctx, to: ctxPath)
            if res.valid {
                speakIfEnabled("Captured cleanly.", enabled: voiceOn, rate: 175, postWaitMs: 600)
                passed = true
                break
            } else if tryNum < 3 {
                let fix = res.retryPrompt ?? "Let's retry that step."
                speakIfEnabled("Retry \(tryNum + 1) of 3: \(fix)", enabled: voiceOn, rate: 165, postWaitMs: 2800)
            } else {
                speakIfEnabled("Moving to next step after 3 tries.", enabled: voiceOn, rate: 170, postWaitMs: 700)
            }
        }
        _ = passed
    }

    let card = scoreBenchSession(sessionDir: sessionDir, attemptDirsArg: [], outDir: sessionDir, guitarName: guitarName, controlStyle: controlStyle, scaleInches: scaleInches)
    speakIfEnabled("Bench check complete. \(card.healthyCount) metrics healthy.", enabled: voiceOn, postWaitMs: 100)
    printJSON(card)
    return 0
}

// ============================================================================
// CLI Argument Parser & Entrypoint
// ============================================================================

func printJSON<T: Encodable>(_ value: T, pretty: Bool = false) {
    let enc = JSONEncoder()
    if pretty {
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    } else {
        enc.outputFormatting = [.sortedKeys]
    }
    if let data = try? enc.encode(value), let s = String(data: data, encoding: .utf8) {
        print(s)
        fflush(stdout)
    }
}

func parseFlags(_ args: [String]) -> [String: String] {
    var out: [String: String] = [:]
    var i = 0
    while i < args.count {
        let a = args[i]
        if a.hasPrefix("--") {
            let key = String(a.dropFirst(2))
            if i + 1 < args.count && !args[i + 1].hasPrefix("--") {
                out[key] = args[i + 1]
                i += 2
            } else {
                out[key] = "true"
                i += 1
            }
        } else {
            i += 1
        }
    }
    return out
}

struct StepsCatalogResponse: Codable {
    let ok: Bool
    let steps: [StepSpec]
}

let argv = Array(CommandLine.arguments.dropFirst())
let subcmd = argv.first ?? "help"
let flags = parseFlags(Array(argv.dropFirst()))

switch subcmd {
case "list-devices":
    printJSON(enumerateCoreAudioInputDevices())

case "list-steps":
    printJSON(StepsCatalogResponse(ok: true, steps: BENCH_STEPS))

case "validate-file":
    guard let stepId = flags["step"], let wavPath = flags["wav"] else {
        print("{\"ok\":false,\"error\":\"Usage: guitar_bench validate-file --step <stepId> --wav <wavPath> [--context <jsonPath>] [--scale <inches>]\"}")
        exit(1)
    }
    let ctxPath = flags["context"]
    var ctx = loadSessionContext(ctxPath)
    if let scStr = flags["scale"], let sc = Double(scStr) { ctx.scaleLengthInches = sc }
    if let cs = flags["controls"] { ctx.controlStyle = cs }
    let res = validateStepWav(stepId: stepId, wavPath: wavPath, context: &ctx)
    saveSessionContext(ctx, to: ctxPath)
    printJSON(res)

case "capture-and-validate":
    guard let stepId = flags["step"], let outPath = flags["out"] else {
        print("{\"ok\":false,\"error\":\"Usage: guitar_bench capture-and-validate --device <id> --channel <ch> --step <stepId> --out <wavPath> [--context <jsonPath>]\"}")
        exit(1)
    }
    guard let spec = resolveStepSpec(stepId) else {
        print("{\"ok\":false,\"error\":\"Unknown stepId '\(stepId)'\"}")
        exit(1)
    }
    guard let dev = resolveAudioDevice(flags["device"]) else {
        print("{\"ok\":false,\"error\":\"Requested CoreAudio input device not found.\"}")
        exit(1)
    }
    let ch = Int(flags["channel"] ?? "") ?? dev.suggestedChannel
    let durOverride = flags["duration"] != nil ? Double(flags["duration"]!) : nil
    let maxWait = Double(flags["max-wait"] ?? "") ?? 38.0
    let ctxPath = flags["context"]
    var ctx = loadSessionContext(ctxPath)
    if let scStr = flags["scale"], let sc = Double(scStr) { ctx.scaleLengthInches = sc }
    if let cs = flags["controls"] { ctx.controlStyle = cs }

    do {
        try captureStepAudio(device: dev, channel: ch, spec: spec, outPath: outPath, durationOverride: durOverride, maxWaitSec: maxWait, emitTelemetry: flags["quiet"] != "true")
        let res = validateStepWav(stepId: spec.id, wavPath: outPath, context: &ctx)
        saveSessionContext(ctx, to: ctxPath)
        printJSON(res)
    } catch {
        let msg = error.localizedDescription.replacingOccurrences(of: "\"", with: "'")
        print("{\"ok\":false,\"error\":\"\(msg)\"}")
        exit(1)
    }

case "score-session":
    let dirArg = flags["dir"]
    let attemptsRaw = flags["attempts"] ?? ""
    let attemptList = attemptsRaw.isEmpty ? [] : attemptsRaw.split(separator: ",").map { String($0) }
    guard dirArg != nil || !attemptList.isEmpty else {
        print("{\"ok\":false,\"error\":\"Usage: guitar_bench score-session --dir <sessionDir> [--attempts <dir1,dir2>] [--out <outDir>]\"}")
        exit(1)
    }
    let outDir = flags["out"] ?? dirArg ?? attemptList.last!
    let scale = flags["scale"] != nil ? Double(flags["scale"]!) : nil
    let card = scoreBenchSession(
        sessionDir: dirArg,
        attemptDirsArg: attemptList,
        outDir: outDir,
        guitarName: flags["name"],
        controlStyle: flags["controls"],
        scaleInches: scale
    )
    printJSON(card, pretty: flags["pretty"] == "true")

case "run-cli", "--cli":
    let binUrl = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    let repoRoot = binUrl.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
    let sDir = flags["dir"] ?? "\(repoRoot)/memory/bench_runs/cli_\(Int(Date().timeIntervalSince1970))"
    let scale = Double(flags["scale"] ?? "") ?? 24.75
    let gName = flags["name"] ?? "Studio Bench Guitar"
    let cStyle = flags["controls"] ?? "les_paul"
    let voice = (flags["voice"] ?? "on").lowercased() != "off"
    exit(runInteractiveCli(sessionDir: sDir, deviceQuery: flags["device"], channelArg: Int(flags["channel"] ?? ""), scaleInches: scale, guitarName: gName, controlStyle: cStyle, voiceOn: voice))

default:
    print("""
    AmpTailor Universal 1 MΩ Guitar Bench Engine
    Subcommands:
      list-devices
      list-steps
      capture-and-validate --device <id> --channel <ch> --step <stepId> --out <wavPath> [--context <jsonPath>]
      validate-file --step <stepId> --wav <wavPath> [--context <jsonPath>]
      score-session --dir <sessionDir> [--attempts <dir1,dir2>] [--out <outDir>] [--name <guitarName>] [--scale <inches>]
      run-cli --dir <sessionDir> [--device <id>] [--channel <ch>] [--voice <on|off>]
    """)
}
