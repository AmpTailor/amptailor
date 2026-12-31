import Foundation
import Accelerate
import CoreAudio
import CoreMIDI
import AVFoundation
import Darwin

// ============================================================================
// AmpTailor Universal 1 MΩ Guitar Bench Check (v2 — Event-Driven 11-Step Engine)
//
// Works with ANY CoreAudio 1 MΩ Hi-Z audio interface (USB-C pocket interfaces,
// studio interfaces, or modelers; auto-selects FM9 -> Channel 5 only as a smart
// default when present and preserves FM9 Input 1 = ANALOG).
//
// v2 Highlights:
// - 11 zero-trap, event-driven default live steps (~2–2.5 min) + full legacy
//   1a..6b backward compatibility for v1 trial regression & scoring
// - Real-time `checkedSlots` TELEMETRY check-off + `SIGUSR1` graceful early finish
// - 16 Standardized Single-Metric Scorecard Items (13 Health Checks + 3 Specs)
//   including Upper-Fret Lead Sustain & Heel Clearance (Frets 15–21)
// - Dual-condition '50s vs. Modern vs. Treble-Bleed AC wiring classifier
// - Tone=10 / Tone=0 muted pick-scrape spectral ratio for loaded f0 & Woman Tone
// - 12th-fret natural harmonic + multi-touch minimum-pitch intonation
// - Pluck-position (u0 = x0/L) comb-notch deconvolution on wound-string brightness
// ============================================================================

let TARGET_SR: Double = 48000.0
let NOTE_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
let STRING_ORDINALS = ["6th (Low E)", "5th (A)", "4th (D)", "3rd (G)", "2nd (B)", "1st (High E)"]
let STRING_SHORT = ["6th", "5th", "4th (D)", "3rd (G)", "2nd (B)", "1st"]

var gEarlyFinishRequested: sig_atomic_t = 0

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

func percentileVal(_ arr: [Double], _ q: Double) -> Double {
    guard !arr.isEmpty else { return 0.0 }
    let s = arr.sorted()
    let idx = max(0, min(s.count - 1, Int(round(q * Double(s.count - 1)))))
    return s[idx]
}

// ============================================================================
// Canonical v2 Step Registry (11 Default Live Steps) + Legacy v1 Aliases
// ============================================================================

struct StepSpec: Codable {
    let id: String
    let aliases: [String]
    let order: Int
    let title: String
    let triggerMode: String // "fixed" | "onset" | "event_notes"
    let durationSec: Double
    let onsetThreshold: Float
    let slotLabels: [String]
    let badge: String
    let prompt: String
    let lesPaulBadge: String
    let standardBadge: String
    let lesPaulPrompt: String
    let standardPrompt: String

    init(
        id: String,
        aliases: [String],
        order: Int,
        title: String,
        triggerMode: String,
        durationSec: Double,
        onsetThreshold: Float,
        slotLabels: [String],
        badge: String? = nil,
        prompt: String? = nil,
        lesPaulBadge: String,
        standardBadge: String,
        lesPaulPrompt: String,
        standardPrompt: String
    ) {
        self.id = id
        self.aliases = aliases
        self.order = order
        self.title = title
        self.triggerMode = triggerMode
        self.durationSec = durationSec
        self.onsetThreshold = onsetThreshold
        self.slotLabels = slotLabels
        self.badge = badge ?? lesPaulBadge
        self.prompt = prompt ?? lesPaulPrompt
        self.lesPaulBadge = lesPaulBadge
        self.standardBadge = standardBadge
        self.lesPaulPrompt = lesPaulPrompt
        self.standardPrompt = standardPrompt
    }
}

let V2_BENCH_STEPS: [StepSpec] = [
    StepSpec(
        id: "s1_shielding_safety",
        aliases: ["s1"],
        order: 1,
        title: "Hum Shielding & Ground-Wire Safety",
        triggerMode: "fixed",
        durationSec: 7.5,
        onsetThreshold: 0.0,
        slotLabels: ["Hands Off (0–3.5s)", "Palm on Strings (3.8–7.5s)"],
        lesPaulBadge: "Switch: TREBLE • All 4 Knobs: 10 • 3.5s Hands Off → 4.0s Palm on Strings",
        standardBadge: "Switch: BRIDGE • Volume & Tone: 10 • 3.5s Hands Off → 4.0s Palm on Strings",
        lesPaulPrompt: "Flip switch DOWN to Treble with all 4 knobs at 10. Start with BOTH HANDS OFF the guitar—when the banner flips at 3.5s, rest your palm flat across all 6 strings.",
        standardPrompt: "Select Bridge pickup with Volume and Tone at 10. Start with BOTH HANDS OFF the guitar—when the banner flips at 3.5s, rest your palm flat across all 6 strings."
    ),
    StepSpec(
        id: "s2_pickup_scrape_t10_t0",
        aliases: ["s2"],
        order: 2,
        title: "Muted Pick-Scrape Pickup Resonance (Tone 10 → Tone 0)",
        triggerMode: "onset",
        durationSec: 11.0,
        onsetThreshold: 0.0032,
        slotLabels: ["4 Scrapes @ Tone 10", "Roll Tone → 0", "4 Scrapes @ Tone 0"],
        lesPaulBadge: "Switch: TREBLE • Left-Hand Firm Mute • 4 Scrapes @ Tone 10 → Roll Tone to 0 → 4 Scrapes @ Tone 0",
        standardBadge: "Switch: BRIDGE • Left-Hand Firm Mute • 4 Scrapes @ Tone 10 → Roll Tone to 0 → 4 Scrapes @ Tone 0",
        lesPaulPrompt: "Hold your fretting hand flat across all 6 strings so they cannot ring: brush your pick briskly across the muted strings 4 times at Tone 10, then roll Treble Tone to 0 and brush 4 more times.",
        standardPrompt: "Hold your fretting hand flat across all 6 strings so they cannot ring: brush your pick briskly across the muted strings 4 times at Tone 10, then roll Bridge Tone to 0 and brush 4 more times."
    ),
    StepSpec(
        id: "s3_treble_wiring_and_pot",
        aliases: ["s3"],
        order: 3,
        title: "'50s vs. Modern Wiring & Treble Pot Health",
        triggerMode: "onset",
        durationSec: 11.0,
        onsetThreshold: 0.0035,
        slotLabels: ["Strum @ Tone 0", "Roll Vol 10 → 0", "Turn Vol & Tone → 10"],
        lesPaulBadge: "Switch: TREBLE • KEEP Treble Tone at 0! • Strum → Roll Treble Vol 10 → 0 → Turn BOTH Vol & Tone to 10",
        standardBadge: "Switch: BRIDGE • KEEP Tone at 0! • Strum → Roll Volume 10 → 0 → Turn BOTH Vol & Tone to 10",
        lesPaulPrompt: "Keep Treble Tone at 0! Strum open strings once and roll Treble Volume smoothly from 10 down to 0, then turn BOTH Treble Volume AND Treble Tone back up to 10.",
        standardPrompt: "Keep Bridge Tone at 0! Strum open strings once and roll Volume smoothly from 10 down to 0, then turn BOTH Volume AND Tone back up to 10."
    ),
    StepSpec(
        id: "s4_rhythm_pot_and_bleed",
        aliases: ["s4", "2c_rhythm_vol_sweep", "2c_neck_vol_sweep", "2c"],
        order: 4,
        title: "Rhythm Volume Pot Health & Treble-Bleed Check",
        triggerMode: "onset",
        durationSec: 9.5,
        onsetThreshold: 0.0038,
        slotLabels: ["Strum @ All Knobs 10", "Sweep Vol 10 → 0 → 10"],
        lesPaulBadge: "Switch: RHYTHM • ALL 4 Knobs at 10 • Strum → Sweep Rhythm Vol 10 → 0 → 10",
        standardBadge: "Switch: NECK • ALL Knobs at 10 • Strum → Sweep Volume 10 → 0 → 10",
        lesPaulPrompt: "Flip switch UP to Rhythm and confirm ALL 4 knobs are at 10. Strum open strings once, then smoothly roll the top-left Rhythm Volume knob from 10 down to 0 and back up to 10.",
        standardPrompt: "Select Neck pickup and confirm Volume and Tone are at 10. Strum open strings once, then smoothly roll Volume from 10 down to 0 and back up to 10."
    ),
    StepSpec(
        id: "s5_toggle_switch",
        aliases: ["s5", "2a_toggle_switch_drycircuit", "2a"],
        order: 5,
        title: "Toggle Switch Contact Bounce Audit",
        triggerMode: "onset",
        durationSec: 10.0,
        onsetThreshold: 0.0038,
        slotLabels: ["Flip 1", "Flip 2", "Flip 3", "Flip 4", "Flip 5"],
        lesPaulBadge: "All 4 Knobs: 10 • Soft Open Chord • 5 Switch Flips",
        standardBadge: "Volume & Tone: 10 • Soft Open Chord • 5 Switch Flips",
        lesPaulPrompt: "Keep all 4 knobs at 10. Strum all open strings softly once, and while they ring, flip the toggle switch between Rhythm and Treble 5 times.",
        standardPrompt: "Keep Volume and Tone at 10. Strum all open strings softly once, and while they ring, flip the pickup selector between Neck and Bridge 5 times."
    ),
    StepSpec(
        id: "s6_cover_microphonics",
        aliases: ["s6", "3a_microphonics_tap", "3a"],
        order: 6,
        title: "Pickup Microphonics Tap",
        triggerMode: "event_notes",
        durationSec: 25.0,
        onsetThreshold: 0.0009,
        slotLabels: ["Treble 1", "Treble 2", "Treble 3", "Rhythm 1", "Rhythm 2", "Rhythm 3"],
        lesPaulBadge: "Switch: MIDDLE • All 4 Knobs: 10 • Strings Firmly Muted • 6 Pickup Taps",
        standardBadge: "Switch: MIDDLE • All Knobs: 10 • Strings Firmly Muted • 6 Pickup Taps",
        lesPaulPrompt: "Set toggle switch to Middle (all 4 knobs at 10). Hold your fretting hand firmly over all 6 strings so they cannot ring, then lightly tap the Treble pickup 3 times and Rhythm pickup 3 times with your pick.",
        standardPrompt: "Select Middle position (all knobs at 10). Hold your fretting hand firmly over all 6 strings so they cannot ring, then lightly tap the Bridge pickup 3 times and Neck pickup 3 times with your pick."
    ),
    StepSpec(
        id: "s7_open_strings",
        aliases: ["s7", "4a_open_strings", "4a"],
        order: 7,
        title: "Open Strings Baseline (6th → 1st)",
        triggerMode: "event_notes",
        durationSec: 50.0,
        onsetThreshold: 0.0042,
        slotLabels: ["6th", "5th", "4th", "3rd", "2nd", "1st"],
        lesPaulBadge: "Switch: TREBLE • All 4 Knobs: 10 • Open Strings 6th → 1st",
        standardBadge: "Switch: BRIDGE • Volume & Tone: 10 • Open Strings 6th → 1st",
        lesPaulPrompt: "Flip switch DOWN to Treble (all knobs stay at 10). Pluck each open string from 6th (thickest) down to 1st (thinnest), letting each ring about 2 seconds until its box checks off.",
        standardPrompt: "Select Bridge pickup (all knobs stay at 10). Pluck each open string from 6th (thickest) down to 1st (thinnest), letting each ring about 2 seconds until its box checks off."
    ),
    StepSpec(
        id: "s9_fret12_intonation",
        aliases: ["s9", "5b_fret12_all6", "5b"],
        order: 8,
        title: "12th-Fret Intonation",
        triggerMode: "event_notes",
        durationSec: 60.0,
        onsetThreshold: 0.0042,
        slotLabels: ["6th", "5th", "4th", "3rd", "2nd", "1st"],
        lesPaulBadge: "Switch: TREBLE • 12th Fret (Feather-Light Touch) • Strings 6th → 1st",
        standardBadge: "Switch: BRIDGE • 12th Fret (Feather-Light Touch) • Strings 6th → 1st",
        lesPaulPrompt: "Do not retune. At the 12th fret from 6th string down to 1st: fret each string with a feather-light touch right behind the 12th fret wire—just enough pressure for a clean note—and let each ring about 2 seconds.",
        standardPrompt: "Do not retune. At the 12th fret from 6th string down to 1st: fret each string with a feather-light touch right behind the 12th fret wire—just enough pressure for a clean note—and let each ring about 2 seconds."
    ),
    StepSpec(
        id: "s8_nut_postbend",
        aliases: ["s8", "4b_nut_binding_postbend", "4b"],
        order: 9,
        title: "Nut Slot Pinching (Post-Bend Return)",
        triggerMode: "event_notes",
        durationSec: 50.0,
        onsetThreshold: 0.0038,
        slotLabels: ["4th D Bend→Open", "3rd G Bend→Open", "2nd B Bend→Open"],
        lesPaulBadge: "Switch: TREBLE • D, G & B Strings: Full-Step Bend @ Fret 3 → Pluck Open",
        standardBadge: "Switch: BRIDGE • D, G & B Strings: Full-Step Bend @ Fret 3 → Pluck Open",
        lesPaulPrompt: "Do not retune. On the 4th (D), 3rd (G), and 2nd (B) strings: bend each string up a full step at Fret 3, release completely, then pluck that open string cleanly for about 2 seconds until its box checks off.",
        standardPrompt: "Do not retune. On the 4th (D), 3rd (G), and 2nd (B) strings: bend each string up a full step at Fret 3, release completely, then pluck that open string cleanly for about 2 seconds until its box checks off."
    ),
    StepSpec(
        id: "s10_mid_neck_sustain",
        aliases: ["s10", "6a_g_string_chromatic_1_14", "6a"],
        order: 10,
        title: "Mid-Neck Sustain & Dead-Spot Sweep (G-String Frets 1 → 14)",
        triggerMode: "event_notes",
        durationSec: 75.0,
        onsetThreshold: 0.0042,
        slotLabels: ["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "F13", "F14"],
        lesPaulBadge: "Switch: TREBLE • 3rd (G) String • Frets 1 → 14",
        standardBadge: "Switch: BRIDGE • 3rd (G) String • Frets 1 → 14",
        lesPaulPrompt: "Seated normally on Treble pickup, play Frets 1 through 14 one by one on the plain 3rd (G) string, letting each note ring about 2 seconds until its fret box lights green.",
        standardPrompt: "Seated normally on Bridge pickup, play Frets 1 through 14 one by one on the plain 3rd (G) string, letting each note ring about 2 seconds until its fret box lights green."
    ),
    StepSpec(
        id: "s11_upper_lead_and_stratitis",
        aliases: ["s11"],
        order: 11,
        title: "Upper-Register Lead Sustain (15–21) & Neck Magnetic Pull",
        triggerMode: "event_notes",
        durationSec: 65.0,
        onsetThreshold: 0.0036,
        slotLabels: ["G15", "B15", "B17", "B19", "B21", "E15", "E17", "E19", "E21"],
        lesPaulBadge: "Switch: RHYTHM • G-15 → B String 15, 17, 19, 21 → High-E 15, 17, 19, 21",
        standardBadge: "Switch: NECK • G-15 → B String 15, 17, 19, 21 → High-E 15, 17, 19, 21",
        lesPaulPrompt: "Final step—flip switch UP to Rhythm. Play Fret 15 on the G string, then Frets 15, 17, 19, and 21 on the B string, then Frets 15, 17, 19, and 21 on the High-E string (about 2 seconds each).",
        standardPrompt: "Final step—select Neck pickup. Play Fret 15 on the G string, then Frets 15, 17, 19, and 21 on the B string, then Frets 15, 17, 19, and 21 on the High-E string (about 2 seconds each)."
    )
]

// Legacy v1-only steps retained so offline validation & scoring of v1 sessions remain 100% supported
let LEGACY_V1_STEPS: [StepSpec] = [
    StepSpec(id: "1a_treble_t10_muted", aliases: ["1a_bridge_t10_muted", "1a"], order: 101, title: "Quiet Baseline (Treble • Tone 10)", triggerMode: "fixed", durationSec: 5.0, onsetThreshold: 0, slotLabels: [], lesPaulBadge: "Treble • Tone 10 • Mute", standardBadge: "Bridge • Tone 10 • Mute", lesPaulPrompt: "Treble Tone 10 palm muted.", standardPrompt: "Bridge Tone 10 palm muted."),
    StepSpec(id: "1b_treble_handsoff", aliases: ["1b_bridge_handsoff", "1b"], order: 102, title: "Hands-Off Shielding Scan", triggerMode: "fixed", durationSec: 4.0, onsetThreshold: 0, slotLabels: [], lesPaulBadge: "Hands Off", standardBadge: "Hands Off", lesPaulPrompt: "Hands off guitar.", standardPrompt: "Hands off guitar."),
    StepSpec(id: "1c_treble_t0_muted", aliases: ["1c_bridge_t0_muted", "1c"], order: 103, title: "Treble Tone-Zero Quiet Scan", triggerMode: "fixed", durationSec: 5.0, onsetThreshold: 0, slotLabels: [], lesPaulBadge: "Treble • Tone 0 • Mute", standardBadge: "Bridge • Tone 0 • Mute", lesPaulPrompt: "Treble Tone 0 palm muted.", standardPrompt: "Bridge Tone 0 palm muted."),
    StepSpec(id: "1d_rhythm_t10_muted", aliases: ["1d_neck_t10_muted", "1d"], order: 104, title: "Rhythm Tone-10 Quiet Scan", triggerMode: "fixed", durationSec: 5.0, onsetThreshold: 0, slotLabels: [], lesPaulBadge: "Rhythm • Tone 10 • Mute", standardBadge: "Neck • Tone 10 • Mute", lesPaulPrompt: "Rhythm Tone 10 palm muted.", standardPrompt: "Neck Tone 10 palm muted."),
    StepSpec(id: "1e_rhythm_t0_muted", aliases: ["1e_neck_t0_muted", "1e"], order: 105, title: "Rhythm Tone-Zero Quiet Scan", triggerMode: "fixed", durationSec: 5.0, onsetThreshold: 0, slotLabels: [], lesPaulBadge: "Rhythm • Tone 0 • Mute", standardBadge: "Neck • Tone 0 • Mute", lesPaulPrompt: "Rhythm Tone 0 palm muted.", standardPrompt: "Neck Tone 0 palm muted."),
    StepSpec(id: "1f_muted_pick_scrape", aliases: ["1f_pick_scrape", "1f"], order: 106, title: "Muted Pick-Scrape Cutoff", triggerMode: "onset", durationSec: 8.0, onsetThreshold: 0.0035, slotLabels: [], lesPaulBadge: "Tone 10 • Muted Scrape", standardBadge: "Tone 10 • Muted Scrape", lesPaulPrompt: "Muted pick scrape at Tone 10.", standardPrompt: "Muted pick scrape at Tone 10."),
    StepSpec(id: "2b_treble_vol_sweep", aliases: ["2b_bridge_vol_sweep", "2b"], order: 108, title: "Treble Volume Pot Sweep (Tone 10)", triggerMode: "onset", durationSec: 8.5, onsetThreshold: 0.0038, slotLabels: [], lesPaulBadge: "Treble • Tone 10 • Vol 10→0→10", standardBadge: "Bridge • Tone 10 • Vol 10→0→10", lesPaulPrompt: "Sweep Treble Volume 10 to 0 to 10 with Tone at 10.", standardPrompt: "Sweep Bridge Volume 10 to 0 to 10 with Tone at 10."),
    StepSpec(id: "5a_fret1_all6", aliases: ["5a"], order: 113, title: "Fret 1 All 6 Strings", triggerMode: "onset", durationSec: 20.5, onsetThreshold: 0.0045, slotLabels: ["6th", "5th", "4th", "3rd", "2nd", "1st"], lesPaulBadge: "Fret 1 • 6 → 1", standardBadge: "Fret 1 • 6 → 1", lesPaulPrompt: "Play Fret 1 across strings 6 to 1.", standardPrompt: "Play Fret 1 across strings 6 to 1."),
    StepSpec(id: "5c_fret15_neck_stratitis", aliases: ["5c"], order: 115, title: "Fret 15 Neck Magnetic Pull", triggerMode: "onset", durationSec: 12.0, onsetThreshold: 0.0038, slotLabels: ["G15", "B15", "E15"], lesPaulBadge: "Rhythm • Fret 15 • G, B, E", standardBadge: "Neck • Fret 15 • G, B, E", lesPaulPrompt: "Play Fret 15 on G, B, and High E.", standardPrompt: "Play Fret 15 on G, B, and High E."),
    StepSpec(id: "6b_d_string_chromatic_1_12", aliases: ["6b"], order: 117, title: "D-String Chromatic Sweep (1 → 12)", triggerMode: "onset", durationSec: 37.0, onsetThreshold: 0.0045, slotLabels: [], lesPaulBadge: "D String • Frets 1 → 12", standardBadge: "D String • Frets 1 → 12", lesPaulPrompt: "Play Frets 1 through 12 on the D string.", standardPrompt: "Play Frets 1 through 12 on the D string.")
]

let ALL_BENCH_STEPS: [StepSpec] = V2_BENCH_STEPS + LEGACY_V1_STEPS

func resolveStepSpec(_ raw: String) -> StepSpec? {
    var key = raw.lowercased().replacingOccurrences(of: ".wav", with: "")
    if let r = key.range(of: "_try[0-9]+$", options: .regularExpression) {
        key.removeSubrange(r)
    }
    for s in ALL_BENCH_STEPS {
        if s.id == key || s.aliases.contains(key) { return s }
    }
    for s in ALL_BENCH_STEPS {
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
    var f1: Double
    let inharmonicityB: Double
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
    var controlStyle: String = "les_paul"   // "les_paul" | "standard"
    var pickupSelector: String? = nil       // "3way_lp" | "3way_std" | "5way_strat" | "single_pickup"
    var knobLayout: String? = nil           // "2v2t" | "1v1t" | "1v2t_strat_vintage" | "1v2t_strat_modern" | "1v0t"
    var fretCount: Int? = nil               // 20 | 21 | 22 | 24
    var scaleLengthInches: Double = 24.75
    var tuningLabel: String? = nil
    var openStrings: [LockedOpenString]? = nil // length 6, ordered 6th (idx 0) -> 1st (idx 5)
    var step1aRef: QuietStepRef? = nil
    var step1bRef: QuietStepRef? = nil
}

struct ResolvedGuitarHardware {
    let pickupSelector: String
    let knobLayout: String
    let fretCount: Int
    let bridgePosLabel: String
    let neckPosLabel: String
    let middlePosLabel: String
    let bridgeSwitchCmd: String
    let neckSwitchCmd: String
    let middleSwitchCmd: String
    let toneStepPickupLabel: String
    let toneStepSwitchCmd: String
    let toneKnobName: String
    let toneStepVolName: String
    let bleedStepPickupLabel: String
    let bleedStepSwitchCmd: String
    let bleedStepVolName: String
    let allKnobs10Label: String
}

func resolveGuitarHardware(_ ctx: BenchSessionContext) -> ResolvedGuitarHardware {
    let isLPFallback = ctx.controlStyle != "standard"
    let rawSel = (ctx.pickupSelector ?? (isLPFallback ? "3way_lp" : "3way_std")).lowercased()
    let sel: String
    if ["3way_lp", "3way_std", "5way_strat", "single_pickup"].contains(rawSel) {
        sel = rawSel
    } else {
        sel = isLPFallback ? "3way_lp" : "3way_std"
    }

    let rawKnobs = (ctx.knobLayout ?? (sel == "3way_lp" ? "2v2t" : "1v1t")).lowercased()
    let knobs: String
    if ["2v2t", "1v1t", "1v2t_strat_vintage", "1v2t_strat_modern", "1v0t"].contains(rawKnobs) {
        knobs = rawKnobs
    } else {
        knobs = (sel == "3way_lp") ? "2v2t" : "1v1t"
    }

    let rawFrets = ctx.fretCount ?? 22
    let frets = max(19, min(27, rawFrets))

    let bridgePos: String
    let neckPos: String
    let midPos: String
    let bridgeCmd: String
    let neckCmd: String
    let midCmd: String

    switch sel {
    case "3way_lp":
        bridgePos = "Treble"
        neckPos = "Rhythm"
        midPos = "Middle"
        bridgeCmd = "Flip switch DOWN to Treble"
        neckCmd = "Flip switch UP to Rhythm"
        midCmd = "Set toggle switch to Middle"
    case "5way_strat":
        bridgePos = "Bridge (pos 1)"
        neckPos = "Neck (pos 5)"
        midPos = "Middle (pos 3)"
        bridgeCmd = "Select Bridge pickup (position 1)"
        neckCmd = "Select Neck pickup (position 5)"
        midCmd = "Select Middle pickup (position 3)"
    case "single_pickup":
        bridgePos = "Pickup"
        neckPos = "Pickup"
        midPos = "Pickup"
        bridgeCmd = "On your pickup"
        neckCmd = "On your pickup"
        midCmd = "On your pickup"
    default:
        bridgePos = "Bridge"
        neckPos = "Neck"
        midPos = "Middle"
        bridgeCmd = "Select Bridge pickup"
        neckCmd = "Select Neck pickup"
        midCmd = "Select Middle position"
    }

    let all10: String
    switch knobs {
    case "2v2t": all10 = "All 4 Knobs: 10"
    case "1v2t_strat_vintage", "1v2t_strat_modern": all10 = "All 3 Knobs: 10"
    case "1v0t": all10 = "Volume: 10"
    default: all10 = "Volume & Tone: 10"
    }

    // Classic vintage Strat has NO tone knob on Bridge — run Tone-0 steps on Neck pickup + Neck Tone, then Bridge on Step 4!
    let tonePic: String
    let toneCmd: String
    let toneKnob: String
    let toneVol: String
    let bleedPic: String
    let bleedCmd: String
    let bleedVol: String

    switch knobs {
    case "2v2t":
        let bShort = (sel == "3way_lp") ? "Treble" : "Bridge"
        let nShort = (sel == "3way_lp") ? "Rhythm" : "Neck"
        tonePic = bridgePos
        toneCmd = bridgeCmd
        toneKnob = "\(bShort) Tone"
        toneVol = "\(bShort) Volume"
        bleedPic = neckPos
        bleedCmd = neckCmd
        bleedVol = "\(nShort) Volume"
    case "1v2t_strat_vintage":
        tonePic = neckPos
        toneCmd = neckCmd
        toneKnob = "Neck Tone"
        toneVol = "Master Volume"
        bleedPic = bridgePos
        bleedCmd = bridgeCmd
        bleedVol = "Master Volume"
    case "1v2t_strat_modern":
        tonePic = bridgePos
        toneCmd = bridgeCmd
        toneKnob = "Bridge Tone"
        toneVol = "Master Volume"
        bleedPic = neckPos
        bleedCmd = neckCmd
        bleedVol = "Master Volume"
    case "1v0t":
        tonePic = bridgePos
        toneCmd = bridgeCmd
        toneKnob = "Tone"
        toneVol = "Volume knob"
        bleedPic = (sel == "single_pickup") ? bridgePos : neckPos
        bleedCmd = (sel == "single_pickup") ? bridgeCmd : neckCmd
        bleedVol = "Volume knob"
    default: // "1v1t"
        tonePic = bridgePos
        toneCmd = bridgeCmd
        toneKnob = "Tone knob"
        toneVol = "Volume knob"
        bleedPic = (sel == "single_pickup") ? bridgePos : neckPos
        bleedCmd = (sel == "single_pickup") ? bridgeCmd : neckCmd
        bleedVol = "Volume knob"
    }

    return ResolvedGuitarHardware(
        pickupSelector: sel,
        knobLayout: knobs,
        fretCount: frets,
        bridgePosLabel: bridgePos,
        neckPosLabel: neckPos,
        middlePosLabel: midPos,
        bridgeSwitchCmd: bridgeCmd,
        neckSwitchCmd: neckCmd,
        middleSwitchCmd: midCmd,
        toneStepPickupLabel: tonePic,
        toneStepSwitchCmd: toneCmd,
        toneKnobName: toneKnob,
        toneStepVolName: toneVol,
        bleedStepPickupLabel: bleedPic,
        bleedStepSwitchCmd: bleedCmd,
        bleedStepVolName: bleedVol,
        allKnobs10Label: all10
    )
}

func buildAdaptedSteps(for ctx: BenchSessionContext, stepSubsetIds: [String]? = nil) -> [StepSpec] {
    let hw = resolveGuitarHardware(ctx)
    let isSingle = hw.pickupSelector == "single_pickup"
    let noTone = hw.knobLayout == "1v0t"
    let knobsAt10: String
    let knobsAreAt10: String
    switch hw.knobLayout {
    case "2v2t":
        knobsAt10 = "all 4 knobs at 10"
        knobsAreAt10 = "all 4 knobs are at 10"
    case "1v2t_strat_vintage", "1v2t_strat_modern":
        knobsAt10 = "all 3 knobs at 10"
        knobsAreAt10 = "all 3 knobs are at 10"
    case "1v0t":
        knobsAt10 = "Volume at 10"
        knobsAreAt10 = "Volume is at 10"
    default:
        knobsAt10 = "Volume and Tone at 10"
        knobsAreAt10 = "Volume and Tone are at 10"
    }

    var orderedIds: [String] = ["s1_shielding_safety", "s2_pickup_scrape_t10_t0"]
    if !noTone { orderedIds.append("s3_treble_wiring_and_pot") }
    orderedIds.append("s4_rhythm_pot_and_bleed")
    if !isSingle { orderedIds.append("s5_toggle_switch") }
    orderedIds += [
        "s6_cover_microphonics",
        "s7_open_strings",
        "s9_fret12_intonation",
        "s8_nut_postbend",
        "s10_mid_neck_sustain",
        "s11_upper_lead_and_stratitis"
    ]

    if let subset = stepSubsetIds, !subset.isEmpty {
        var allowed = Set<String>()
        for rawId in subset {
            let clean = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty { continue }
            allowed.insert(resolveStepSpec(clean)?.id ?? clean)
        }
        let filtered = orderedIds.filter { allowed.contains($0) }
        if !filtered.isEmpty {
            orderedIds = filtered
        }
    }

    let totalSelected = orderedIds.count
    let tonePickupKey = (hw.knobLayout == "1v2t_strat_vintage") ? "neck" : "bridge"
    let bleedPickupKey: String = {
        if isSingle { return "bridge" }
        return (hw.knobLayout == "1v2t_strat_vintage") ? "bridge" : "neck"
    }()

    func switchCommand(for pickupKey: String) -> String {
        switch pickupKey {
        case "neck": return hw.neckSwitchCmd
        case "middle": return hw.middleSwitchCmd
        default: return hw.bridgeSwitchCmd
        }
    }

    // Track exact physical pickup & knob state across whichever steps are actually executing
    // (starts nil/unknown so Step 1 of ANY full run or partial re-test always states pickup & knobs explicitly!)
    var currentPickup: String? = nil // "bridge" | "neck" | "middle" | nil (unknown)
    var currentKnobs: String? = nil  // "all10" | "tone0" | nil (unknown)
    var prevStepId: String? = nil

    func entrySetupPrefix(targetPickup: String, confirmAfterToneSweep: Bool = false) -> String {
        if isSingle {
            if confirmAfterToneSweep { return "Confirm \(knobsAreAt10). " }
            if currentKnobs != "all10" { return "Turn \(knobsAt10). " }
            return ""
        }
        if currentPickup != targetPickup {
            let cmd = switchCommand(for: targetPickup)
            if confirmAfterToneSweep {
                return "\(cmd) and confirm \(knobsAreAt10). "
            } else if currentKnobs != "all10" {
                return "\(cmd) with \(knobsAt10). "
            } else {
                return "\(cmd) (\(knobsAt10)). "
            }
        } else {
            if confirmAfterToneSweep { return "Confirm \(knobsAreAt10). " }
            if currentKnobs != "all10" { return "Turn \(knobsAt10). " }
            return ""
        }
    }

    var raw: [StepSpec] = []

    for stepId in orderedIds {
        switch stepId {
        case "s1_shielding_safety":
            let s1Badge = isSingle
                ? "\(hw.allKnobs10Label) • 3.5s Hands Off → 4.0s Palm on Strings"
                : "Pickup: \(hw.bridgePosLabel.uppercased()) • \(hw.allKnobs10Label) • 3.5s Hands Off → 4.0s Palm on Strings"
            let prefix = entrySetupPrefix(targetPickup: "bridge")
            let s1Prompt = "\(prefix)Start with both hands off the guitar—when the banner flips, rest your palm flat across all 6 strings."
            raw.append(StepSpec(
                id: "s1_shielding_safety",
                aliases: ["s1"],
                order: raw.count + 1,
                title: "Hum Shielding & Ground-Wire Safety",
                triggerMode: "fixed",
                durationSec: 7.5,
                onsetThreshold: 0.0,
                slotLabels: ["Hands Off (0–3.5s)", "Palm on Strings (3.8–7.5s)"],
                badge: s1Badge,
                prompt: s1Prompt,
                lesPaulBadge: s1Badge,
                standardBadge: s1Badge,
                lesPaulPrompt: s1Prompt,
                standardPrompt: s1Prompt
            ))
            currentPickup = "bridge"
            currentKnobs = "all10"

        case "s2_pickup_scrape_t10_t0":
            if noTone {
                let s2Badge = isSingle
                    ? "Volume: 10 • Strings Muted • 4 Brisk Pick Scrapes"
                    : "Pickup: \(hw.bridgePosLabel.uppercased()) • Volume: 10 • Strings Muted • 4 Pick Scrapes"
                let prefix = entrySetupPrefix(targetPickup: "bridge")
                let s2Prompt = "\(prefix)Hold your fretting hand flat across all 6 strings so they cannot ring, and brush your pick briskly across the muted strings 4 times with Volume at 10."
                raw.append(StepSpec(
                    id: "s2_pickup_scrape_t10_t0",
                    aliases: ["s2"],
                    order: raw.count + 1,
                    title: "Muted Pick-Scrape Pickup Resonance",
                    triggerMode: "onset",
                    durationSec: 6.5,
                    onsetThreshold: 0.0032,
                    slotLabels: ["Scrape 1", "Scrape 2", "Scrape 3", "Scrape 4"],
                    badge: s2Badge,
                    prompt: s2Prompt,
                    lesPaulBadge: s2Badge,
                    standardBadge: s2Badge,
                    lesPaulPrompt: s2Prompt,
                    standardPrompt: s2Prompt
                ))
                currentPickup = "bridge"
                currentKnobs = "all10"
            } else {
                let s2Badge = isSingle
                    ? "Left-Hand Mute • 4 Scrapes @ \(hw.toneKnobName) 10 → Roll to 0 → 4 Scrapes"
                    : "Pickup: \(hw.toneStepPickupLabel.uppercased()) • Mute Strings • 4 Scrapes @ \(hw.toneKnobName) 10 → Roll to 0 → 4 Scrapes"
                let prefix = entrySetupPrefix(targetPickup: tonePickupKey)
                let s2Prompt = "\(prefix)Hold your fretting hand flat across all 6 strings so they cannot ring: brush your pick briskly across the muted strings 4 times with \(hw.toneKnobName) at 10, then roll \(hw.toneKnobName) to 0 and brush 4 more times."
                raw.append(StepSpec(
                    id: "s2_pickup_scrape_t10_t0",
                    aliases: ["s2"],
                    order: raw.count + 1,
                    title: "Muted Pick-Scrape Pickup Resonance",
                    triggerMode: "onset",
                    durationSec: 11.0,
                    onsetThreshold: 0.0032,
                    slotLabels: ["4 Scrapes @ Tone 10", "Roll \(hw.toneKnobName) → 0", "4 Scrapes @ Tone 0"],
                    badge: s2Badge,
                    prompt: s2Prompt,
                    lesPaulBadge: s2Badge,
                    standardBadge: s2Badge,
                    lesPaulPrompt: s2Prompt,
                    standardPrompt: s2Prompt
                ))
                currentPickup = tonePickupKey
                currentKnobs = "tone0"
            }

        case "s3_treble_wiring_and_pot":
            let alreadyAtTone0 = (currentPickup == tonePickupKey && currentKnobs == "tone0") || (isSingle && currentKnobs == "tone0")
            let verbBadge = alreadyAtTone0 ? "KEEP" : "SET"
            let prepWord = alreadyAtTone0 ? "at" : "to"
            let s3Badge = isSingle
                ? "\(verbBadge) \(hw.toneKnobName) \(prepWord) 0 • Strum → Roll \(hw.toneStepVolName) 10 → 0 → Both to 10"
                : "Pickup: \(hw.toneStepPickupLabel.uppercased()) • \(verbBadge) \(hw.toneKnobName) \(prepWord) 0 • Strum → Roll \(hw.toneStepVolName) 10 → 0 → Both to 10"
            let s3Setup: String
            if alreadyAtTone0 {
                s3Setup = "Keep \(hw.toneKnobName) at 0. "
            } else if !isSingle && currentPickup != tonePickupKey {
                s3Setup = "\(switchCommand(for: tonePickupKey)), set \(hw.toneStepVolName) to 10, and turn \(hw.toneKnobName) down to 0. "
            } else {
                s3Setup = "Set \(hw.toneStepVolName) to 10 and turn \(hw.toneKnobName) down to 0. "
            }
            let s3Prompt = "\(s3Setup)Strum open strings once and roll \(hw.toneStepVolName) smoothly from 10 down to 0, then turn BOTH \(hw.toneStepVolName) and \(hw.toneKnobName) back up to 10."
            raw.append(StepSpec(
                id: "s3_treble_wiring_and_pot",
                aliases: ["s3"],
                order: raw.count + 1,
                title: "Control Wiring & Volume Sweep (Tone at 0)",
                triggerMode: "onset",
                durationSec: 11.0,
                onsetThreshold: 0.0035,
                slotLabels: ["Strum @ Tone 0", "Roll Vol 10 → 0", "Turn Vol & Tone → 10"],
                badge: s3Badge,
                prompt: s3Prompt,
                lesPaulBadge: s3Badge,
                standardBadge: s3Badge,
                lesPaulPrompt: s3Prompt,
                standardPrompt: s3Prompt
            ))
            currentPickup = tonePickupKey
            currentKnobs = "all10"

        case "s4_rhythm_pot_and_bleed":
            let s4Badge = isSingle
                ? "\(hw.allKnobs10Label) • Strum → Sweep \(hw.bleedStepVolName) 10 → 0 → 10"
                : "Pickup: \(hw.bleedStepPickupLabel.uppercased()) • \(hw.allKnobs10Label) • Strum → Sweep \(hw.bleedStepVolName) 10 → 0 → 10"
            let afterToneSweep = (prevStepId == "s3_treble_wiring_and_pot")
            let prefix = entrySetupPrefix(targetPickup: bleedPickupKey, confirmAfterToneSweep: afterToneSweep)
            let s4Prompt = "\(prefix)Strum open strings once, then smoothly roll \(hw.bleedStepVolName) from 10 down to 0 and back up to 10."
            raw.append(StepSpec(
                id: "s4_rhythm_pot_and_bleed",
                aliases: ["s4", "2c_rhythm_vol_sweep", "2c_neck_vol_sweep", "2c"],
                order: raw.count + 1,
                title: noTone ? "Volume Knob Health & Treble-Bleed Check" : "\(isSingle ? "Volume" : hw.bleedStepVolName) & Treble-Bleed Check",
                triggerMode: "onset",
                durationSec: 9.5,
                onsetThreshold: 0.0038,
                slotLabels: ["Strum @ Full 10", "Sweep Vol 10 → 0 → 10"],
                badge: s4Badge,
                prompt: s4Prompt,
                lesPaulBadge: s4Badge,
                standardBadge: s4Badge,
                lesPaulPrompt: s4Prompt,
                standardPrompt: s4Prompt
            ))
            currentPickup = bleedPickupKey
            currentKnobs = "all10"

        case "s5_toggle_switch":
            let s5Badge = "\(hw.allKnobs10Label) • Soft Open Chord • 5 Selector Flips (\(hw.neckPosLabel) ↔ \(hw.bridgePosLabel))"
            let knobLead = (currentKnobs == "all10") ? "Keep \(knobsAt10)." : "Turn \(knobsAt10)."
            let s5Prompt = "\(knobLead) Strum all open strings softly once, and while they ring, flip the pickup selector between \(hw.neckPosLabel) and \(hw.bridgePosLabel) 5 times."
            raw.append(StepSpec(
                id: "s5_toggle_switch",
                aliases: ["s5", "2a_toggle_switch_drycircuit", "2a"],
                order: raw.count + 1,
                title: "Pickup Selector Contact Health",
                triggerMode: "onset",
                durationSec: 10.0,
                onsetThreshold: 0.0038,
                slotLabels: ["Flip 1", "Flip 2", "Flip 3", "Flip 4", "Flip 5"],
                badge: s5Badge,
                prompt: s5Prompt,
                lesPaulBadge: s5Badge,
                standardBadge: s5Badge,
                lesPaulPrompt: s5Prompt,
                standardPrompt: s5Prompt
            ))
            // After 5 back-and-forth flips, selector position is unknown—force next step to state its target pickup explicitly!
            currentPickup = nil
            currentKnobs = "all10"

        case "s6_cover_microphonics":
            let s6Badge = isSingle
                ? "\(hw.allKnobs10Label) • Strings Firmly Muted • 6 Pickup Taps"
                : "Pickup: \(hw.middlePosLabel.uppercased()) • \(hw.allKnobs10Label) • Strings Firmly Muted • 6 Pickup Taps"
            let s6Slots = isSingle
                ? ["Tap 1", "Tap 2", "Tap 3", "Tap 4", "Tap 5", "Tap 6"]
                : [
                    "\(hw.bridgePosLabel) 1",
                    "\(hw.bridgePosLabel) 2",
                    "\(hw.bridgePosLabel) 3",
                    "\(hw.neckPosLabel) 1",
                    "\(hw.neckPosLabel) 2",
                    "\(hw.neckPosLabel) 3"
                  ]
            let prefix = entrySetupPrefix(targetPickup: "middle")
            let s6Prompt = isSingle
                ? "\(prefix)Hold your fretting hand firmly over all 6 strings so they cannot ring, then tap your pickup 6 times lightly with the edge of your pick."
                : "\(prefix)Hold your fretting hand firmly over all 6 strings so they cannot ring, then lightly tap the \(hw.bridgePosLabel) pickup 3 times and \(hw.neckPosLabel) pickup 3 times with your pick."
            raw.append(StepSpec(
                id: "s6_cover_microphonics",
                aliases: ["s6", "3a_microphonics_tap", "3a"],
                order: raw.count + 1,
                title: "Pickup Microphonics Tap",
                triggerMode: "event_notes",
                durationSec: 25.0,
                onsetThreshold: 0.0009,
                slotLabels: s6Slots,
                badge: s6Badge,
                prompt: s6Prompt,
                lesPaulBadge: s6Badge,
                standardBadge: s6Badge,
                lesPaulPrompt: s6Prompt,
                standardPrompt: s6Prompt
            ))
            currentPickup = "middle"
            currentKnobs = "all10"

        case "s7_open_strings":
            let s7Badge = isSingle
                ? "\(hw.allKnobs10Label) • Open Strings 6th → 1st"
                : "Pickup: \(hw.bridgePosLabel.uppercased()) • \(hw.allKnobs10Label) • Open Strings 6th → 1st"
            let prefix = entrySetupPrefix(targetPickup: "bridge")
            let s7Prompt = "\(prefix)Pluck each open string from 6th (thickest) down to 1st (thinnest), letting each ring about 2 seconds until its box checks off."
            raw.append(StepSpec(
                id: "s7_open_strings",
                aliases: ["s7", "4a_open_strings", "4a"],
                order: raw.count + 1,
                title: "Open Strings Baseline (6th → 1st)",
                triggerMode: "event_notes",
                durationSec: 50.0,
                onsetThreshold: 0.0042,
                slotLabels: ["6th", "5th", "4th", "3rd", "2nd", "1st"],
                badge: s7Badge,
                prompt: s7Prompt,
                lesPaulBadge: s7Badge,
                standardBadge: s7Badge,
                lesPaulPrompt: s7Prompt,
                standardPrompt: s7Prompt
            ))
            currentPickup = "bridge"
            currentKnobs = "all10"

        case "s9_fret12_intonation":
            let s9Badge = isSingle
                ? "12th Fret (Feather-Light Touch) • Strings 6th → 1st"
                : "Pickup: \(hw.bridgePosLabel.uppercased()) • 12th Fret (Feather-Light Touch) • Strings 6th → 1st"
            let prefix = entrySetupPrefix(targetPickup: "bridge")
            let s9Prompt = "\(prefix)Do not retune. At the 12th fret from 6th string down to 1st: fret each string with a feather-light touch right behind the 12th fret wire—just enough pressure for a clean note—and let each ring about 2 seconds."
            raw.append(StepSpec(
                id: "s9_fret12_intonation",
                aliases: ["s9", "5b_fret12_all6", "5b"],
                order: raw.count + 1,
                title: "12th-Fret Intonation",
                triggerMode: "event_notes",
                durationSec: 60.0,
                onsetThreshold: 0.0042,
                slotLabels: ["6th", "5th", "4th", "3rd", "2nd", "1st"],
                badge: s9Badge,
                prompt: s9Prompt,
                lesPaulBadge: s9Badge,
                standardBadge: s9Badge,
                lesPaulPrompt: s9Prompt,
                standardPrompt: s9Prompt
            ))
            currentPickup = "bridge"
            currentKnobs = "all10"

        case "s8_nut_postbend":
            let s8Badge = isSingle
                ? "D, G & B Strings: Full-Step Bend @ Fret 3 → Pluck Open"
                : "Pickup: \(hw.bridgePosLabel.uppercased()) • D, G & B: Full-Step Bend @ Fret 3 → Pluck Open"
            let prefix = entrySetupPrefix(targetPickup: "bridge")
            let s8Prompt = "\(prefix)Do not retune. On the 4th (D), 3rd (G), and 2nd (B) strings: bend each string up a full step at Fret 3, release completely, then pluck that open string cleanly for about 2 seconds until its box checks off."
            raw.append(StepSpec(
                id: "s8_nut_postbend",
                aliases: ["s8", "4b_nut_binding_postbend", "4b"],
                order: raw.count + 1,
                title: "Nut Slot Pinching (Post-Bend Return)",
                triggerMode: "event_notes",
                durationSec: 50.0,
                onsetThreshold: 0.0038,
                slotLabels: ["4th D Bend→Open", "3rd G Bend→Open", "2nd B Bend→Open"],
                badge: s8Badge,
                prompt: s8Prompt,
                lesPaulBadge: s8Badge,
                standardBadge: s8Badge,
                lesPaulPrompt: s8Prompt,
                standardPrompt: s8Prompt
            ))
            currentPickup = "bridge"
            currentKnobs = "all10"

        case "s10_mid_neck_sustain":
            let s10Badge = isSingle
                ? "3rd (G) String • Frets 1 → 14"
                : "Pickup: \(hw.bridgePosLabel.uppercased()) • 3rd (G) String • Frets 1 → 14"
            let prefix = entrySetupPrefix(targetPickup: "bridge")
            let s10Prompt = "\(prefix)Seated normally, play Frets 1 through 14 one by one on the plain 3rd (G) string, letting each note ring about 2 seconds until its fret box lights green."
            raw.append(StepSpec(
                id: "s10_mid_neck_sustain",
                aliases: ["s10", "6a_g_string_chromatic_1_14", "6a"],
                order: raw.count + 1,
                title: "Mid-Neck Sustain & Dead-Spot Sweep (G-String Frets 1 → 14)",
                triggerMode: "event_notes",
                durationSec: 75.0,
                onsetThreshold: 0.0042,
                slotLabels: ["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12", "F13", "F14"],
                badge: s10Badge,
                prompt: s10Prompt,
                lesPaulBadge: s10Badge,
                standardBadge: s10Badge,
                lesPaulPrompt: s10Prompt,
                standardPrompt: s10Prompt
            ))
            currentPickup = "bridge"
            currentKnobs = "all10"

        case "s11_upper_lead_and_stratitis":
            let has21 = hw.fretCount >= 21
            let s11Slots = has21
                ? ["G15", "B15", "B17", "B19", "B21", "E15", "E17", "E19", "E21"]
                : ["G15", "B15", "B17", "B19", "E15", "E17", "E19"]
            let fretSeqText = has21 ? "15, 17, 19, and 21" : "15, 17, and 19"
            let fretBadgeSeq = has21 ? "15, 17, 19, 21" : "15, 17, 19"
            let s11Badge = isSingle
                ? "G-15 → B String \(fretBadgeSeq) → High-E \(fretBadgeSeq)"
                : "Pickup: \(hw.neckPosLabel.uppercased()) • G-15 → B String \(fretBadgeSeq) → High-E \(fretBadgeSeq)"
            let s11Lead: String
            if isSingle {
                if totalSelected > 1 {
                    s11Lead = currentKnobs == "all10" ? "Final step—" : "Final step—turn \(knobsAt10). "
                } else {
                    s11Lead = entrySetupPrefix(targetPickup: "bridge")
                }
            } else if totalSelected == 1 {
                s11Lead = entrySetupPrefix(targetPickup: "neck")
            } else if currentPickup == "neck" {
                let knobClause = (currentKnobs == "all10") ? "" : " with \(knobsAt10)"
                s11Lead = "Final step—keep switch on \(hw.neckPosLabel)\(knobClause). "
            } else {
                let neckClause = hw.neckSwitchCmd.prefix(1).lowercased() + hw.neckSwitchCmd.dropFirst()
                let knobClause = (currentKnobs == "all10") ? "" : " with \(knobsAt10)"
                s11Lead = "Final step—\(neckClause)\(knobClause). "
            }
            let s11Prompt = "\(s11Lead)Play Fret 15 on the G string, then Frets \(fretSeqText) on the B string, then Frets \(fretSeqText) on the High-E string (about 2 seconds each)."
            raw.append(StepSpec(
                id: "s11_upper_lead_and_stratitis",
                aliases: ["s11"],
                order: raw.count + 1,
                title: has21 ? "Upper-Fret Lead Sustain (15–21) & Magnetic Pull" : "Upper-Fret Lead Sustain (15–19) & Magnetic Pull",
                triggerMode: "event_notes",
                durationSec: 65.0,
                onsetThreshold: 0.0036,
                slotLabels: s11Slots,
                badge: s11Badge,
                prompt: s11Prompt,
                lesPaulBadge: s11Badge,
                standardBadge: s11Badge,
                lesPaulPrompt: s11Prompt,
                standardPrompt: s11Prompt
            ))
            currentPickup = "neck"
            currentKnobs = "all10"

        default:
            break
        }
        prevStepId = stepId
    }

    return raw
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
        if c0 == 0x66 && c1 == 0x6D && c2 == 0x74 && c3 == 0x20 {
            if start + 16 <= bytes.count {
                audioFormat = UInt16(bytes[start]) | (UInt16(bytes[start+1]) << 8)
                numChannels = max(1, UInt16(bytes[start+2]) | (UInt16(bytes[start+3]) << 8))
                sampleRate = UInt32(bytes[start+4]) | (UInt32(bytes[start+5]) << 8) | (UInt32(bytes[start+6]) << 16) | (UInt32(bytes[start+7]) << 24)
                bitsPerSample = UInt16(bytes[start+14]) | (UInt16(bytes[start+15]) << 8)
            }
        } else if c0 == 0x64 && c1 == 0x61 && c2 == 0x74 && c3 == 0x61 {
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
                    rawSamples[i] = Float(Int16(bitPattern: u)) / 32768.0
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
    return resampleTo48k(rawSamples, fromRate: Double(sampleRate))
}

func resampleTo48k(_ raw: [Float], fromRate: Double) -> [Float] {
    if abs(fromRate - TARGET_SR) < 1.0 || raw.isEmpty { return raw }
    let ratio = fromRate / TARGET_SR
    let outCount = max(1, Int(Double(raw.count) / ratio))
    var out = [Float](repeating: 0, count: outCount)
    for i in 0..<outCount {
        let pos = Double(i) * ratio
        let i0 = min(raw.count - 1, Int(pos))
        let i1 = min(raw.count - 1, i0 + 1)
        let f = Float(pos - Double(i0))
        out[i] = raw[i0] * (1.0 - f) + raw[i1] * f
    }
    return out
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
        buffer.reserveCapacity(min(targetFrames, Int(25.0 * hwSampleRate)) + preRoll.count + 4096)
        preIdx = 0
        preCount = 0
        onsetThreshold = threshold
        onsetDetected = false
        waitingForOnset = true
        recording = true
        lock.unlock()
    }

    func stopRecordingEarly() {
        lock.lock()
        recording = false
        waitingForOnset = false
        lock.unlock()
    }

    func snapshotSamples48k() -> [Float] {
        lock.lock()
        let snap = buffer
        lock.unlock()
        return resampleTo48k(snap, fromRate: hwSampleRate)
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

        let samples48k = resampleTo48k(raw, fromRate: hwSampleRate)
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

// ============================================================================
// Live Incremental Event-Driven Slot Check-Off Engine (`triggerMode == "event_notes"`)
// ============================================================================

let UPPER_LEAD_TARGET_DEFS: [(slot: Int, label: String, stringIdx: Int, fret: Int)] = [
    (0, "G15", 3, 15),
    (1, "B15", 4, 15),
    (2, "B17", 4, 17),
    (3, "B19", 4, 19),
    (4, "B21", 4, 21),
    (5, "E15", 5, 15),
    (6, "E17", 5, 17),
    (7, "E19", 5, 19),
    (8, "E21", 5, 21)
]

func upperLeadDefs(for fretCount: Int) -> [(slot: Int, label: String, stringIdx: Int, fret: Int)] {
    if fretCount >= 21 {
        return UPPER_LEAD_TARGET_DEFS
    }
    return [
        (0, "G15", 3, 15),
        (1, "B15", 4, 15),
        (2, "B17", 4, 17),
        (3, "B19", 4, 19),
        (4, "E15", 5, 15),
        (5, "E17", 5, 17),
        (6, "E19", 5, 19)
    ]
}

struct LiveDiagPayload: Codable {
    let stepId: String
    let elapsedSec: Double
    let checkedSlots: [Int]
    let detail: String
}

// Measures instantaneous pitch stability (max-to-min pitch span in cents across 160 ms windows
// from onset+0.06s to onset+1.15s). True untouched open strings measure 0.5-3.0 cents, whereas
// picked Fret-3 bends (whose peak pitch on D/G crosses Open G/B!) glide 135-480+ cents.
func measureNotePitchGlideSpanCents(_ x: [Float], onsetSec: Double, durSec: Double, centerHz: Double) -> Double {
    guard centerHz > 40.0 else { return 999.0 }
    let win = Int(0.16 * TARGET_SR)
    let hop = Int(0.10 * TARGET_SR)
    let s0 = max(0, Int((onsetSec + 0.06) * TARGET_SR))
    let endSec = onsetSec + min(max(0.25, durSec - 0.06), 1.15)
    let sEnd = min(x.count - win, Int(endSec * TARGET_SR))
    guard s0 <= sEnd else { return 999.0 }

    func dualHarmGoertzel(_ segStart: Int, freq: Double) -> Double {
        let w1 = 2.0 * Double.pi * freq / TARGET_SR
        let c1 = 2.0 * cos(w1)
        let w2 = 2.0 * w1
        let c2 = 2.0 * cos(w2)
        var a1 = 0.0, a2 = 0.0, b1 = 0.0, b2 = 0.0
        for i in 0..<win {
            let v = Double(x[segStart + i])
            let a0 = v + c1 * a1 - a2
            a2 = a1; a1 = a0
            let b0 = v + c2 * b1 - b2
            b2 = b1; b1 = b0
        }
        let p1 = a1 * a1 + a2 * a2 - c1 * a1 * a2
        let p2 = b1 * b1 + b2 * b2 - c2 * b1 * b2
        return p1 + 0.80 * p2
    }

    var trackedHz: [Double] = []
    var pos = s0
    while pos <= sEnd {
        var sq = 0.0
        for i in 0..<win {
            let v = Double(x[pos + i])
            sq += v * v
        }
        if 10.0 * log10(max(sq / Double(win), 1e-26)) >= -72.0 {
            var bestF = centerHz
            var bestP = -1.0
            var c = -320
            while c <= 320 {
                let fc = centerHz * pow(2.0, Double(c) / 1200.0)
                let p = dualHarmGoertzel(pos, freq: fc)
                if p > bestP { bestP = p; bestF = fc }
                c += 6
            }
            let coarseF = bestF
            var fineStep = -14
            while fineStep <= 14 {
                let fc = coarseF * pow(2.0, (Double(fineStep) * 0.5) / 1200.0)
                let p = dualHarmGoertzel(pos, freq: fc)
                if p > bestP { bestP = p; bestF = fc }
                fineStep += 1
            }
            trackedHz.append(bestF)
        }
        pos += hop
    }
    guard trackedHz.count >= 3, let lo = trackedHz.min(), let hi = trackedHz.max(), lo > 10.0 else {
        return 999.0
    }
    return roundTo(1200.0 * log2(hi / lo), 2)
}

// Matches post-bend open-string plucks on 4th (D, idx 2), 3rd (G, idx 3), and 2nd (B, idx 4).
// Rejects active/picked Fret-3 bends (even when a full-step bend on D hits Open G's pitch or a bend on G hits Open B's pitch!)
// using three orthogonal gates:
//   1. Sub-window pitch-glide stability (`pitchSpan <= 10.0` cents; true open strings = 0.5-3.0c, bends = 135-480c)
//   2. Physical open-string cent window `[-125, +38]` cents
//   3. Strict sequential progression (`D -> G -> B`) during live UI check-off so an untouched string can never light green early.
func matchNutPostBendOpenNotes(
    _ notes: [CapturedNote],
    audio x: [Float],
    openRefs: [LockedOpenString],
    requireSequential: Bool
) -> (matched: [Int: CapturedNote], diagTrace: [String]) {
    let targetIndices = [2, 3, 4] // D (ui0), G (ui1), B (ui2)
    var postBendOpenBySlot: [Int: CapturedNote] = [:]
    var trace: [String] = []
    var maxCompletedUiIdx = -1
    var lastCompletedOnset: [Int: Double] = [:]

    let chronological = notes.sorted { $0.onsetSec < $1.onsetSec }
    for var n in chronological where n.durSec >= 0.80 && n.rmsDb > -65.5 {
        let spanCents = measureNotePitchGlideSpanCents(x, onsetSec: n.onsetSec, durSec: n.durSec, centerHz: n.f1)
        if spanCents > 10.0 {
            trace.append(String(format: "BEND_REJECT@%.2fs:%.1fHz(span=%.1fc)", n.onsetSec, n.f1, spanCents))
            continue
        }
        var matchedUi = -1
        var matchedSlot = -1
        var matchedCents = 0.0
        var bestAbs = 999.0
        for (uiIdx, sIdx) in targetIndices.enumerated() {
            let cents = 1200.0 * log2(n.f1 / openRefs[sIdx].f1)
            if cents >= -125.0 && cents <= 38.0 && abs(cents) < bestAbs {
                bestAbs = abs(cents)
                matchedUi = uiIdx
                matchedSlot = sIdx
                matchedCents = cents
            }
        }
        guard matchedSlot >= 0 else {
            trace.append(String(format: "OUT_OF_WIN@%.2fs:%.1fHz(span=%.1fc)", n.onsetSec, n.f1, spanCents))
            continue
        }
        if requireSequential {
            // Cannot jump to ui1 (G) before ui0 (D) is recorded, or ui2 (B) before ui1 (G) is recorded!
            if matchedUi > maxCompletedUiIdx + 1 {
                trace.append(String(format: "ORDER_HOLD_ui%d@%.2fs:%.1fHz(max=%d)", matchedUi, n.onsetSec, n.f1, maxCompletedUiIdx))
                continue
            }
            if matchedUi == maxCompletedUiIdx + 1 && matchedUi > 0 {
                let prevOnset = lastCompletedOnset[matchedUi - 1] ?? -10.0
                if n.onsetSec < prevOnset + 0.60 {
                    continue
                }
            }
        }
        n.targetSlot = matchedSlot
        n.centsOffset = roundTo(matchedCents, 2)
        postBendOpenBySlot[matchedSlot] = n
        if matchedUi > maxCompletedUiIdx {
            maxCompletedUiIdx = matchedUi
        }
        if lastCompletedOnset[matchedUi] == nil {
            lastCompletedOnset[matchedUi] = n.onsetSec
        }
        trace.append(String(format: "OK_ui%d@%.2fs:%.1fHz(%+.1fc,span=%.1fc)", matchedUi, n.onsetSec, n.f1, matchedCents, spanCents))
    }
    return (postBendOpenBySlot, trace)
}

func computeLiveEventSlots(stepId: String, x: [Float], context: BenchSessionContext) -> (checkedSlots: [Int], readyToAutoFinish: Bool, diagDetail: String) {
    let totalSec = Double(x.count) / TARGET_SR
    let scaleLenM = max(18.0, min(32.0, context.scaleLengthInches)) * 0.0254

    if stepId == "s6_cover_microphonics" {
        guard totalSec >= 0.25 else { return ([], false, "") }
        let mic = analyzeMicrophonicsStep(x, scaleLenM: scaleLenM)
        let cnt = min(6, max(0, mic.tapCount))
        let checked = cnt > 0 ? Array(0..<cnt) : []
        return (checked, mic.tapCount >= 6, "taps=\(mic.tapCount)")
    }

    guard totalSec >= 1.35 else { return ([], false, "") }
    let openRefs = context.openStrings ?? defaultOpenStrings()

    switch stepId {
    case "s7_open_strings":
        let raw = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 1.25, minFreq: 65.0, maxFreq: 390.0)
        // Only check off notes that have already rung for >= 1.50 s
        let settled = raw.filter { (totalSec - $0.onsetSec) >= 1.50 }
        let fit = fitOpenStringTuning(settled)
        let checked = fit.matchedBySlot.keys.sorted()
        let detail = checked.compactMap { s -> String? in
            guard let n = fit.matchedBySlot[s] else { return nil }
            return String(format: "s%d@%.2fs:%.1fHz", s, n.onsetSec, n.f1)
        }.joined(separator: " ")
        return (checked, checked.count == 6, detail)

    case "s8_nut_postbend":
        let targetIndices = [2, 3, 4] // D, G, B -> UI slots 0, 1, 2
        let settled = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.80, minFreq: 110.0, maxFreq: 390.0)
            .filter { (totalSec - $0.onsetSec) >= 1.15 }
        let res = matchNutPostBendOpenNotes(settled, audio: x, openRefs: openRefs, requireSequential: true)
        var checked: [Int] = []
        for (uiSlot, sIdx) in targetIndices.enumerated() {
            if res.matched[sIdx] != nil {
                checked.append(uiSlot)
            }
        }
        return (checked, checked.count == 3, res.diagTrace.joined(separator: " "))

    case "s9_fret12_intonation":
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 1.15, minFreq: 130.0, maxFreq: 860.0)
            .filter { (totalSec - $0.onsetSec) >= 1.50 && $0.rmsDb > -64.5 }
        var touchesBySlot: [Int: [CapturedNote]] = [:]
        for n in notes {
            for s in 0..<6 {
                let c = 1200.0 * log2(n.f1 / (2.0 * openRefs[s].f1))
                if abs(c) <= 72.0 {
                    touchesBySlot[s, default: []].append(n)
                    break
                }
            }
        }
        let checked = touchesBySlot.keys.sorted()
        var ready = false
        if checked.count == 6, let lastList = touchesBySlot[5], let latestTouch = lastList.last {
            // Allow time for optional harmonic + 2nd feather-light touch on 1st string
            if lastList.count >= 2 && (totalSec - latestTouch.onsetSec) >= 1.55 {
                ready = true
            } else if (totalSec - latestTouch.onsetSec) >= 2.15 {
                ready = true
            }
        }
        let detail = checked.compactMap { s -> String? in
            guard let n = touchesBySlot[s]?.last else { return nil }
            return String(format: "s%d@%.2fs:%.1fHz", s, n.onsetSec, n.f1)
        }.joined(separator: " ")
        return (checked, ready, detail)

    case "s10_mid_neck_sustain":
        let openF1 = openRefs[3].f1
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 1.15, minFreq: openF1 * 0.96, maxFreq: openF1 * pow(2.0, 17.0 / 12.0))
            .filter { (totalSec - $0.onsetSec) >= 1.70 && $0.rmsDb > -66.0 }
            .sorted { $0.onsetSec < $1.onsetSec }
        var fracOffsets: [Double] = []
        for n in notes {
            let semi = 12.0 * log2(n.f1 / openF1)
            if semi >= 0.6 && semi <= 14.7 {
                let rem = semi - floor(semi)
                if rem <= 0.62 { fracOffsets.append(rem) }
                else if rem >= 0.80 { fracOffsets.append(rem - 1.0) }
            }
        }
        let sharpBias = max(0.0, min(0.36, medianVal(fracOffsets)))
        var checkedSet = Set<Int>()
        var maxSequentialFret = 0
        var parts: [String] = []
        for n in notes {
            let semiAdj = 12.0 * log2(n.f1 / openF1) - sharpBias
            let fret = Int(round(semiAdj))
            if fret >= 1 && fret <= 14 && abs(semiAdj - Double(fret)) <= 0.56 {
                // Guard against jumping >4 frets ahead of chronological progress
                if fret <= maxSequentialFret + 4 {
                    checkedSet.insert(fret - 1)
                    if fret > maxSequentialFret { maxSequentialFret = fret }
                    parts.append(String(format: "F%d@%.2fs:%.1fHz", fret, n.onsetSec, n.f1))
                } else {
                    parts.append(String(format: "SKIP_JUMP_F%d@%.2fs:%.1fHz(max=%d)", fret, n.onsetSec, n.f1, maxSequentialFret))
                }
            }
        }
        let checked = checkedSet.sorted()
        return (checked, checked.count == 14, parts.joined(separator: " "))

    case "s11_upper_lead_and_stratitis":
        let targetDefs = upperLeadDefs(for: context.fretCount ?? 22)
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.95, minFreq: 310.0, maxFreq: 1350.0)
            .filter { (totalSec - $0.onsetSec) >= 1.65 && $0.rmsDb > -68.0 }
        var checkedSet = Set<Int>()
        var parts: [String] = []
        for n in notes {
            var bestSlot = -1
            var bestDist = 0.66
            for def in targetDefs {
                let targetF = openRefs[def.stringIdx].f1 * pow(2.0, Double(def.fret) / 12.0)
                let semiErr = abs(12.0 * log2(n.f1 / targetF))
                if semiErr <= bestDist {
                    bestDist = semiErr
                    bestSlot = def.slot
                }
            }
            if bestSlot >= 0 {
                checkedSet.insert(bestSlot)
                parts.append(String(format: "slot%d@%.2fs:%.1fHz", bestSlot, n.onsetSec, n.f1))
            }
        }
        let checked = checkedSet.sorted()
        return (checked, checked.count == targetDefs.count, parts.joined(separator: " "))

    default:
        return ([], false, "")
    }
}

func captureStepAudio(
    device: AudioDeviceInfo,
    channel: Int,
    spec: StepSpec,
    outPath: String,
    context: BenchSessionContext,
    durationOverride: Double?,
    maxWaitSec: Double = 42.0,
    emitTelemetry: Bool = true,
    cliCue: Bool = false
) throws {
    guard channel >= 1 && channel <= device.inputChannels else {
        throw NSError(domain: "GuitarBench", code: 2, userInfo: [NSLocalizedDescriptionKey: "Requested channel \(channel) exceeds device '\(device.name)' input channels (\(device.inputChannels))."])
    }
    ensureFM9AnalogInput1IfPresent(deviceName: device.name)
    defer { ensureFM9AnalogInput1IfPresent(deviceName: device.name) }

    gEarlyFinishRequested = 0
    signal(SIGUSR1) { _ in
        gEarlyFinishRequested = 1
    }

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
    if spec.triggerMode == "onset" || spec.triggerMode == "event_notes" {
        stream.beginOnsetTriggered(secondsAfterOnset: dur, threshold: spec.onsetThreshold)
    } else {
        stream.beginFixed(seconds: dur)
    }

    let tStart = Date()
    var tickCount = 0
    var liveCheckedSlots: [Int] = []
    var prevLoggedDiagDetail = ""
    var autoFinishAt: Date? = nil
    var s1Cued = false

    while true {
        usleep(85_000)
        tickCount += 1

        if gEarlyFinishRequested != 0 {
            stream.stopRecordingEarly()
        }

        let tel = stream.pollTelemetry()
        var subPhase = ""

        if spec.id == "s1_shielding_safety" {
            if tel.progressSec >= 3.5 {
                subPhase = "touch_strings"
                liveCheckedSlots = tel.done ? [0, 1] : [0]
                if cliCue && !s1Cued {
                    s1Cued = true
                    fputs("\n>>> [3.5s] NOW REST PALM FLAT ON ALL 6 STRINGS <<<\n", stderr)
                }
            } else {
                subPhase = "hands_off"
                liveCheckedSlots = []
            }
        } else if spec.triggerMode == "event_notes" && tel.triggered && !tel.done && tickCount % 4 == 0 && tel.progressSec >= (spec.id == "s6_cover_microphonics" ? 0.25 : 1.35) {
            let snap = stream.snapshotSamples48k()
            let ev = computeLiveEventSlots(stepId: spec.id, x: snap, context: context)
            let prevSlots = liveCheckedSlots
            liveCheckedSlots = ev.checkedSlots
            if emitTelemetry && (ev.checkedSlots != prevSlots || (!ev.diagDetail.isEmpty && ev.diagDetail != prevLoggedDiagDetail)) {
                prevLoggedDiagDetail = ev.diagDetail
                let payload = LiveDiagPayload(stepId: spec.id, elapsedSec: roundTo(tel.progressSec, 2), checkedSlots: ev.checkedSlots, detail: ev.diagDetail)
                if let d = try? JSONEncoder().encode(payload), let s = String(data: d, encoding: .utf8) {
                    print("LIVE_DIAG:\(s)")
                    fflush(stdout)
                }
            }
            if ev.readyToAutoFinish && autoFinishAt == nil {
                autoFinishAt = Date().addingTimeInterval(spec.id == "s6_cover_microphonics" ? 0.45 : 0.32)
            }
        }

        if let finTime = autoFinishAt, Date() >= finTime {
            stream.stopRecordingEarly()
        }

        if emitTelemetry {
            let phase = tel.triggered ? "recording" : "waiting_onset"
            let waited = Date().timeIntervalSince(tStart)
            let slotsStr = liveCheckedSlots.map(String.init).joined(separator: ",")
            let line = String(
                format: "TELEMETRY:{\"phase\":\"%@\",\"subPhase\":\"%@\",\"triggered\":%@,\"rmsDb\":%.1f,\"peakDb\":%.1f,\"elapsedSec\":%.2f,\"targetSec\":%.2f,\"waitedSec\":%.2f,\"checkedSlots\":[%@]}",
                phase,
                subPhase,
                tel.triggered ? "true" : "false",
                roundTo(tel.windowRmsDb, 1),
                roundTo(tel.windowPeakDb, 1),
                roundTo(tel.progressSec, 2),
                roundTo(tel.targetSec, 2),
                roundTo(waited, 2),
                slotsStr
            )
            print(line)
            fflush(stdout)
        }

        if tel.done || gEarlyFinishRequested != 0 || (autoFinishAt != nil && Date() >= autoFinishAt!) {
            break
        }
        if !tel.triggered && Date().timeIntervalSince(tStart) > maxWaitSec {
            stream.beginFixed(seconds: min(2.0, dur))
        }
    }
    try stream.saveTo48kFloatWav(path: outPath)
}

// ============================================================================
// Core Physics Estimators (v2 Upgraded Metrology)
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

func analyzeQuietStep(_ x: [Float], minHz: Double, maxHz: Double, quietCeilDb: Double = -88.0) -> QuietAnalysis {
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
        if eDb < quietCeilDb { quietCount += 1 }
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

// ----------------------------------------------------------------------------
// Upgrade #4: Dual Tone=10 / Tone=0 Muted Pick-Scrape Spectral Ratio Analyzer
// ----------------------------------------------------------------------------

struct DualScrapeAnalysis {
    let totalScrapes: Int
    let t10ScrapeCount: Int
    let t0ScrapeCount: Int
    let peakRmsDb: Double
    let medianDecaySec: Double
    let t10TiltDb: Double
    let t0TiltDb: Double
    let loadedF0Hz: Double
    let womanToneHz: Double
}

func analyzeDualTonePickScrape(_ x: [Float]) -> DualScrapeAnalysis {
    let hop = 480 // 10 ms
    let nb = x.count / hop
    guard nb > 25 else {
        return DualScrapeAnalysis(totalScrapes: 0, t10ScrapeCount: 0, t0ScrapeCount: 0, peakRmsDb: -120, medianDecaySec: 0, t10TiltDb: -60, t0TiltDb: -60, loadedF0Hz: 0, womanToneHz: 0)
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
        if env[b] > -62.0 && (env[b] - min(env[b - 1], env[b - 2])) > 6.0 {
            var pk = b
            for k in b...min(nb - 1, b + 6) { if env[k] > env[pk] { pk = k } }
            events.append(pk)
            b = pk + 20 // 200ms refractory
        } else { b += 1 }
    }
    guard !events.isEmpty else {
        return DualScrapeAnalysis(totalScrapes: 0, t10ScrapeCount: 0, t0ScrapeCount: 0, peakRmsDb: env.max() ?? -120, medianDecaySec: 0, t10TiltDb: -60, t0TiltDb: -60, loadedF0Hz: 0, womanToneHz: 0)
    }

    let df = TARGET_SR / 4096.0
    var decaysT60: [Double] = []
    var scrapeItems: [(tilt: Double, normPsd: [Double])] = []

    for pk in events {
        var drop20Blocks = 35
        for k in (pk + 1)..<min(nb, pk + 60) {
            if env[k] <= env[pk] - 20.0 {
                drop20Blocks = k - pk
                break
            }
        }
        decaysT60.append(Double(drop20Blocks) * 0.010 * 3.0)

        let s0 = max(0, (pk - 1) * hop)
        if s0 + 4096 <= x.count {
            let p = fft4k.psd(x[s0..<(s0 + 4096)])
            var lo = 0.0, hi = 0.0, anchor = 0.0
            for k in Int(150.0/df)...Int(450.0/df) { lo += p[k] * df }
            for k in Int(1500.0/df)...Int(3500.0/df) { hi += p[k] * df }
            // Anchor normalization in 110..210 Hz where Tone=10 and Tone=0 have unity passband gain
            for k in Int(110.0/df)...Int(210.0/df) { anchor += p[k] * df }
            let tilt = 10.0 * log10(max(hi, 1e-28)) - 10.0 * log10(max(lo, 1e-28))
            let normRef = max(anchor, 1e-20)
            let normP = p.map { $0 / normRef }
            scrapeItems.append((tilt, normP))
        }
    }

    let allTilts = scrapeItems.map { $0.tilt }
    let p75Tilt = percentileVal(allTilts, 0.75)
    let p25Tilt = percentileVal(allTilts, 0.25)
    let tiltSpread = p75Tilt - p25Tilt

    let t10Scrapes: [(tilt: Double, normPsd: [Double])]
    let t0Scrapes: [(tilt: Double, normPsd: [Double])]
    if scrapeItems.count >= 4 && tiltSpread >= 10.0 && p75Tilt > -31.0 {
        let splitThresh = 0.5 * (p75Tilt + p25Tilt)
        t10Scrapes = scrapeItems.filter { $0.tilt > splitThresh }
        t0Scrapes  = scrapeItems.filter { $0.tilt <= splitThresh }
    } else if medianVal(allTilts) > -28.5 {
        t10Scrapes = scrapeItems
        t0Scrapes  = []
    } else {
        t10Scrapes = []
        t0Scrapes  = scrapeItems
    }

    var avgT10 = [Double](repeating: 1e-20, count: 2048)
    var avgT0  = [Double](repeating: 1e-20, count: 2048)
    if !t10Scrapes.isEmpty {
        for item in t10Scrapes {
            for k in 0..<2048 { avgT10[k] += item.normPsd[k] / Double(t10Scrapes.count) }
        }
    }
    if !t0Scrapes.isEmpty {
        for item in t0Scrapes {
            for k in 0..<2048 { avgT0[k] += item.normPsd[k] / Double(t0Scrapes.count) }
        }
    }

    var loadedF0 = 0.0
    var womanHz = 0.0

    if !t10Scrapes.isEmpty && !t0Scrapes.isEmpty {
        // 1) S_T10(f) / S_T0(f) cancels unknown pick-scrape friction spectrum S_pick(f) 100%!
        var rawRatioDb = [Double](repeating: 0, count: 2048)
        for k in 1..<2048 {
            rawRatioDb[k] = 10.0 * log10(max(avgT10[k], 1e-24) / max(avgT0[k], 1e-24))
        }

        // 2) In 180..700 Hz (f << f0, where |H_T10(f)|^2 == 1), -rawRatioDb = S_T0 / S_T10 == |H_T0(f)|^2 directly!
        var smLo = rawRatioDb.map { -$0 }
        let rawLo = smLo
        for k in 5..<2040 {
            var acc = 0.0; for j in -3...3 { acc += rawLo[k + j] }
            smLo[k] = acc / 7.0
        }
        var bestLoK = Int(180.0 / df)
        for k in Int(180.0 / df)...Int(700.0 / df) {
            if smLo[k] > smLo[bestLoK] { bestLoK = k }
        }
        womanHz = Double(bestLoK) * df

        // 3) Above 1.2 kHz (f >> f_woman), |H_T0(f)|^2 rolls off as (f_woman / f)^4 (-40 log10 f).
        // Multiplying S_T10/S_T0 by |H_T0_model(f)|^2 reconstructs pure |H_T10(f)|^2 free of pick spectrum AND free of +12 dB/oct f^4 tilt!
        let fW = max(200.0, min(650.0, womanHz))
        var h10ReconDb = [Double](repeating: -120, count: 2048)
        for k in 2..<2048 {
            let f = Double(k) * df
            let u = f / fW
            let h0AsympDb = -10.0 * log10(pow(1.0 - u * u, 2) + (u / 1.4) * (u / 1.4))
            h10ReconDb[k] = rawRatioDb[k] + h0AsympDb
        }
        var smHi = h10ReconDb
        for k in 10..<2035 {
            var acc = 0.0; for j in -6...6 { acc += h10ReconDb[k + j] }
            smHi[k] = acc / 13.0
        }
        var bestHiK = Int(1400.0 / df)
        for k in Int(1400.0 / df)...Int(6500.0 / df) {
            if smHi[k] > smHi[bestHiK] { bestHiK = k }
        }
        let passband1k = smHi[Int(1000.0 / df)]
        if smHi[bestHiK] >= passband1k + 1.2 {
            loadedF0 = Double(bestHiK) * df
        } else {
            // Overdamped coil (Q < 0.75): report -3 dB cutoff corner
            var cutK = bestHiK
            for k in Int(1400.0 / df)...Int(7500.0 / df) {
                if smHi[k] <= passband1k - 3.0 { cutK = k; break }
            }
            loadedF0 = Double(cutK) * df
        }
    } else if !t10Scrapes.isEmpty {
        // Single-condition Tone=10 fallback (legacy 1f_muted_pick_scrape)
        var wh = [Double](repeating: -120, count: 2048)
        for k in 2..<2048 {
            let f = Double(k) * df
            wh[k] = 10.0 * log10(max(avgT10[k] * (f / 1000.0), 1e-24))
        }
        var sm = wh
        for k in 10..<2030 {
            var s = 0.0; for j in -8...8 { s += wh[k + j] }
            sm[k] = s / 17.0
        }
        var pkK = Int(1500.0 / df)
        for k in Int(1500.0 / df)...Int(5500.0 / df) { if sm[k] > sm[pkK] { pkK = k } }
        var cutK = pkK
        for k in pkK...Int(8500.0 / df) {
            if sm[k] <= sm[pkK] - 3.0 { cutK = k; break }
        }
        loadedF0 = Double(cutK) * df
    }

    let pkRms = events.map { env[$0] }.max() ?? -120.0
    return DualScrapeAnalysis(
        totalScrapes: events.count,
        t10ScrapeCount: t10Scrapes.count,
        t0ScrapeCount: t0Scrapes.count,
        peakRmsDb: pkRms,
        medianDecaySec: medianVal(decaysT60),
        t10TiltDb: medianVal(t10Scrapes.map { $0.tilt }),
        t0TiltDb: medianVal(t0Scrapes.map { $0.tilt }),
        loadedF0Hz: loadedF0,
        womanToneHz: womanHz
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

    let c0 = Int(0.05 * TARGET_SR), c1 = min(x.count, Int(0.65 * TARGET_SR))
    var sqInit = 0.0
    for i in c0..<c1 { let v = Double(x[i]); sqInit += v * v }
    let initChordDb = 10.0 * log10(max(sqInit / Double(max(1, c1 - c0)), 1e-26))

    let sub = 12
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
    var validSpectral = 0, posShifts = 0, negShifts = 0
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

// ----------------------------------------------------------------------------
// Upgrade #3: Dual-Condition '50s vs. Modern vs. Treble-Bleed Pot Analyzer
// ----------------------------------------------------------------------------

struct PotAnalysis {
    let startPeakDb: Double
    let startTiltDb: Double
    let endReturnTiltDb: Double
    let tone10Valid: Bool
    let tone0StartValid: Bool
    let groundSealDbFS: Double
    let totalRangeDb: Double
    let postMinRiseDb: Double
    let mutedWiperCrackleDbFS: Double
    let trebleAtMinus6dB: Double
    let tone0RollbackTiltDeltaDb: Double
    let wiringType: String
}

func analyzePotStep(_ x: [Float]) -> PotAnalysis {
    let nfft = 4096, hop = 2048
    let df = TARGET_SR / Double(nfft)
    let start = Int(0.35 * TARGET_SR)
    guard x.count > start + nfft * 4 else {
        return PotAnalysis(startPeakDb: -120, startTiltDb: -60, endReturnTiltDb: -60, tone10Valid: false, tone0StartValid: false, groundSealDbFS: -120, totalRangeDb: 0, postMinRiseDb: 0, mutedWiperCrackleDbFS: -120, trebleAtMinus6dB: 0, tone0RollbackTiltDeltaDb: 0, wiringType: "Unknown")
    }
    var times: [Double] = [], totDb: [Double] = [], loDb: [Double] = [], hiDb: [Double] = [], tiltDb: [Double] = []
    var pos = start
    while pos + nfft <= x.count {
        let p = fft4k.psd(x[pos..<(pos + nfft)])
        var tot = 0.0, lo = 0.0, hi = 0.0
        for k in 2..<Int(8000.0/df) { tot += p[k] * df }
        for k in Int(150.0/df)...Int(450.0/df) { lo += p[k] * df }
        for k in Int(1500.0/df)...Int(3500.0/df) { hi += p[k] * df }
        times.append(Double(pos) / TARGET_SR)
        totDb.append(10.0 * log10(max(tot, 1e-28)))
        let lD = 10.0 * log10(max(lo, 1e-28))
        let hD = 10.0 * log10(max(hi, 1e-28))
        loDb.append(lD)
        hiDb.append(hD)
        tiltDb.append(hD - lD)
        pos += hop
    }

    var pkStartIdx = 0
    for i in 0..<min(12, totDb.count) { if totDb[i] > totDb[pkStartIdx] { pkStartIdx = i } }
    let startPk = totDb[pkStartIdx]
    let initTilt = tiltDb[pkStartIdx]
    let tone10Ok = initTilt > -33.0

    let minVal = totDb.min() ?? -137.0
    let minIdx = totDb.firstIndex(of: minVal) ?? (totDb.count / 2)
    let minHiFloor = hiDb[minIdx]

    var postMax = minVal
    var postMaxIdx = minIdx
    for i in minIdx..<totDb.count {
        if totDb[i] > postMax { postMax = totDb[i]; postMaxIdx = i }
    }
    let postRise = postMax - minVal
    let returnTilt = tiltDb[postMaxIdx]

    // Tone=10 downward sweep tilt change at -6 dB attenuation
    var downTiltDeltas: [Double] = []
    for i in (pkStartIdx + 1)..<min(minIdx, pkStartIdx + 35) {
        let atten = startPk - totDb[i]
        if atten >= 4.5 && atten <= 9.5 && totDb[i] > -75.0 {
            let dt = times[i] - times[pkStartIdx]
            downTiltDeltas.append((tiltDb[i] - initTilt) - (-2.2 * dt))
        }
    }
    let trebleRet = downTiltDeltas.isEmpty ? 0.0 : (downTiltDeltas.reduce(0, +) / Double(downTiltDeltas.count))

    // Tone=0 downward sweep AC circuit classifier ('50s vs Modern):
    // Settle across the initial Vol=10 bass plateau (within 2.5 dB of max start loDb) so slow downstrokes settle across all 6 strings
    let startWinEnd = min(minIdx, 16)
    let maxStartLo = loDb.prefix(max(1, startWinEnd)).max() ?? loDb[0]
    var plateauIndices: [Int] = []
    for i in 0..<startWinEnd where loDb[i] >= maxStartLo - 2.5 {
        plateauIndices.append(i)
    }
    let settledTone0Tilt = plateauIndices.isEmpty ? initTilt : percentileVal(plateauIndices.map { tiltDb[$0] }, 0.75)
    let settledTone0Lo   = plateauIndices.isEmpty ? maxStartLo : medianVal(plateauIndices.map { loDb[$0] })
    let settledTime      = plateauIndices.isEmpty ? times[0] : times[plateauIndices[plateauIndices.count / 2]]
    let tone0StartOk     = settledTone0Tilt < -32.0

    var tone0Deltas: [Double] = []
    let searchStart = (plateauIndices.last ?? 0) + 1
    if searchStart < minIdx {
        for i in searchStart..<minIdx {
            let loDrop = settledTone0Lo - loDb[i]
            // Measure when 150-450 Hz drops by 5..10 dB while 1.5-3.5 kHz stays > 25 dB above ADC noise floor!
            if loDrop >= 5.0 && loDrop <= 10.5 && hiDb[i] > minHiFloor + 25.0 {
                let dt = max(0.0, times[i] - settledTime)
                let decayComp = min(2.2, 1.4 * dt)
                tone0Deltas.append((tiltDb[i] - settledTone0Tilt) + decayComp)
            }
        }
    }
    let tone0Delta = medianVal(tone0Deltas)

    let wiring: String
    if tone10Ok {
        if trebleRet >= -2.2 {
            wiring = "Treble-Bleed Circuit"
        } else if trebleRet >= -8.5 {
            wiring = "1950s-Style Wiring"
        } else {
            wiring = "Modern Standard Wiring"
        }
    } else {
        // Tone=0 wiring topology separation ('50s jumps +3.5..+9 dB brighter; Modern stays -5..+1.8 dB flat/darker)
        if tone0Delta >= 2.8 {
            wiring = "1950s Vintage Wiring"
        } else {
            wiring = "Modern Standard Wiring"
        }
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
        startTiltDb: tone10Ok ? initTilt : settledTone0Tilt,
        endReturnTiltDb: returnTilt,
        tone10Valid: tone10Ok,
        tone0StartValid: tone0StartOk,
        groundSealDbFS: minVal,
        totalRangeDb: startPk - minVal,
        postMinRiseDb: postRise,
        mutedWiperCrackleDbFS: 20.0 * log10(maxMutedWiperD2),
        trebleAtMinus6dB: trebleRet,
        tone0RollbackTiltDeltaDb: tone0Delta,
        wiringType: wiring
    )
}

struct MicrophonicsAnalysis {
    let tapCount: Int
    let treblePeakDb: Double
    let rhythmPeakDb: Double
    let squealRatioDb: Double
    let coverResHz: Double
    let decay20dBMs: Double
    let pitchedStringSustainDetected: Bool
}

func analyzeMicrophonicsStep(_ x: [Float], scaleLenM: Double) -> MicrophonicsAnalysis {
    let hop = 240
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
// Pre-Onset-Subtracted Plucked Note Analyzer (Upgrades #2 & #7: Clamped-End
// Theil-Sen Dispersion on cleanSearchPsd + Wound Comb-Notch Deconvolution)
// ----------------------------------------------------------------------------

struct CapturedNote: Codable {
    let onsetSec: Double
    let durSec: Double
    let midi: Int
    let name: String
    let f1: Double
    let B: Double
    let rmsDb: Double
    let t60Energy: Double
    let t60StructFast: Double
    let etaStruct: Double
    let polBeatHz: Double
    let hiHarmDb: Double
    let buzzFlat: Double
    let warbleDb: Double
    var targetSlot: Int? = nil
    var centsOffset: Double? = nil
}

func extractCleanNotesV4(_ x: [Float], scaleLenM: Double, minDur: Double = 0.70, minFreq: Double = 65.0, maxFreq: Double = 640.0) -> [CapturedNote] {
    let hop = 1200
    let nb = x.count / hop
    guard nb > 12 else { return [] }
    var env = [Double](repeating: -120, count: nb)
    for b in 0..<nb {
        var sq = 0.0; for i in 0..<hop { let v = Double(x[b * hop + i]); sq += v * v }
        env[b] = 10.0 * log10(max(sq / Double(hop), 1e-26))
    }

    var onsets: [Int] = []
    var lastOnsetPeakBlock = -100
    var lastOnsetPeakEnv = -120.0
    var b = 2
    while b < nb - 15 {
        let prev = min(env[b - 1], env[b - 2])
        let sinceLast = b - lastOnsetPeakBlock
        let isNormalOnset = sinceLast >= 26 && env[b] > -68.0 && (env[b] - prev) > 5.0
        // Prevent a faint finger/bend-release bump (~ -65 dB) from blinding a real open pluck (+10..25 dB louder) 150-650 ms later
        let isStrongOverrideOnset = sinceLast >= 6 && sinceLast < 26 && env[b] > -64.0 && (env[b] - prev) > 5.0 && ((env[b] - prev) > 8.5 || env[b] > lastOnsetPeakEnv + 5.0)
        if isNormalOnset || isStrongOverrideOnset {
            var pk = b
            for k in b...min(nb - 1, b + 3) { if env[k] > env[pk] { pk = k } }
            onsets.append(max(0, (pk - 1) * hop))
            lastOnsetPeakBlock = pk
            lastOnsetPeakEnv = env[pk]
            b = pk + 6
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

        // Pre-onset background string carryover subtraction (proven v4 32k pre-window + same-pitch re-pluck fallback)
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

        let kLo = max(4, Int(minFreq / df)), kHi = min(cleanSearchPsd.count / 4 - 2, Int(maxFreq / df))
        guard kLo < kHi else { continue }

        var rawBestSum = -1.0
        for k in kLo...kHi {
            let sRaw = psd[k] + 0.9 * psd[2*k] + 0.75 * psd[3*k] + 0.55 * psd[4*k]
            if sRaw > rawBestSum { rawBestSum = sRaw }
        }

        var activePsd = cleanSearchPsd
        var bestK = kLo, bestSum = -1.0
        for k in kLo...kHi {
            let sumH = activePsd[k] + 0.9 * activePsd[2*k] + 0.75 * activePsd[3*k] + 0.55 * activePsd[4*k]
            if sumH > bestSum { bestSum = sumH; bestK = k }
        }
        // Same-pitch re-pluck fallback (e.g. s9 12th-fret harmonic followed by 2 feather-light touches on the same string):
        // if onset detection saw a >5 dB fresh pluck jump, yet pre-onset subtraction suppressed the entire spectrum because
        // no DIFFERENT pitch appeared, analyze the fresh post-onset psd directly.
        if rawBestSum > 0 && bestSum < rawBestSum * 0.06 {
            activePsd = psd
            bestK = kLo; bestSum = -1.0
            for k in kLo...kHi {
                let sumH = activePsd[k] + 0.9 * activePsd[2*k] + 0.75 * activePsd[3*k] + 0.55 * activePsd[4*k]
                if sumH > bestSum { bestSum = sumH; bestK = k }
            }
        }

        // Median high-frequency noise floor (immune to isolated upper harmonics on Fret 15-21 notes)
        var nfBins: [Double] = []
        let nfK0 = Int(6400.0 / df), nfK1 = Int(7900.0 / df)
        nfBins.reserveCapacity((nfK1 - nfK0) / 4 + 2)
        var nk = nfK0
        while nk <= nfK1 { nfBins.append(activePsd[nk]); nk += 4 }
        let nf = max(1e-26, medianVal(nfBins))

        let cand3 = bestK / 3
        if Double(cand3) * df >= minFreq {
            var pk1 = cand3
            for k in max(3, cand3 - 3)...min(activePsd.count - 4, cand3 + 3) { if activePsd[k] > activePsd[pk1] { pk1 = k } }
            var pk2 = min(activePsd.count - 4, 2 * pk1)
            for k in max(3, 2 * pk1 - 4)...min(activePsd.count - 4, 2 * pk1 + 4) { if activePsd[k] > activePsd[pk2] { pk2 = k } }
            if activePsd[pk1] > nf * 45.0 && activePsd[pk2] > nf * 45.0 && activePsd[pk1] > activePsd[bestK] * 0.04 && activePsd[pk2] > activePsd[bestK] * 0.04 {
                bestK = pk1
            }
        }
        let cand2 = Int(round(Double(bestK) * 0.5))
        if Double(cand2) * df >= minFreq && bestK != cand3 {
            var pk1 = cand2
            for k in max(3, cand2 - 3)...min(activePsd.count - 4, cand2 + 3) { if activePsd[k] > activePsd[pk1] { pk1 = k } }
            let cand3Half = Int(round(Double(bestK) * 1.5))
            var pk3 = min(activePsd.count - 4, cand3Half)
            for k in max(3, cand3Half - 6)...min(activePsd.count - 4, cand3Half + 6) { if activePsd[k] > activePsd[pk3] { pk3 = k } }
            // Bridge humbuckers near the saddle frequently excite H2 +20..+26 dB above H1 on low frets & open G,
            // while odd partials H1 (0.5x) and H3 (1.5x) remain far above noise floor (unlike 12th-fret natural harmonics where both H1 & H3 sit on nodes).
            let bothOddPresent = activePsd[pk1] > nf * 35.0 && activePsd[pk3] > nf * 35.0 && activePsd[pk1] > activePsd[bestK] * 0.0010 && (activePsd[pk1] + activePsd[pk3]) > activePsd[bestK] * 0.015
            let strongSubFund = activePsd[pk1] > nf * 120.0 && activePsd[pk1] > activePsd[bestK] * 0.020
            if bothOddPresent || strongSubFund {
                bestK = pk1
            }
        }
        let roughF1 = Double(bestK) * df

        // Upgrade #2: Extract harmonic partial peaks pF[n] directly from pre-onset-subtracted activePsd!
        var pN: [Double] = [], pF: [Double] = [], pP: [Double] = []
        for n in 1...12 {
            let expF = Double(n) * roughF1 * sqrt(1.0 + 3.5e-5 * Double(n * n))
            if expF > 8200.0 { break }
            let sb = max(4, Int(round(expF * 0.020 / df)))
            let kc = Int(round(expF / df))
            var pk = max(2, kc - sb)
            for k in max(2, kc - sb)...min(activePsd.count - 3, kc + sb) {
                if activePsd[k] > activePsd[pk] { pk = k }
            }
            if activePsd[pk] > nf * 25.0 {
                // Exact Grandke Hann-window mainlobe interpolator: |W(1-d)| / |W(-d)| = (1+d)/(2-d) => d = (2r - 1)/(r + 1)
                let aL = sqrt(max(activePsd[pk - 1], 1e-28))
                let aC = sqrt(max(activePsd[pk], 1e-28))
                let aR = sqrt(max(activePsd[pk + 1], 1e-28))
                let r = max(aL, aR) / max(aC, 1e-14)
                let dMag = max(0.0, min(0.5, (2.0 * r - 1.0) / (r + 1.0)))
                let d = (aR >= aL) ? dMag : -dMag
                pN.append(Double(n))
                pF.append((Double(pk) + d) * df)
                pP.append(activePsd[pk])
            }
        }
        guard pN.count >= 2 else { continue }

        var f1Exact = pF[0] / pN[0]
        if pN[0] == 1.0 && pP[0] > nf * 400.0 { f1Exact = pF[0] }

        // Upgrade #2: Uncensored Theil-Sen pairwise median slope across wide lever-arm pairs (xj - xi >= 8)
        var wideSlopes: [Double] = []
        var allSlopes: [Double] = []
        for i in 0..<pN.count where pN[i] <= 10.0 {
            for j in (i + 1)..<pN.count where pN[j] <= 10.0 {
                let xi = pN[i] * pN[i], xj = pN[j] * pN[j]
                let yi = (pF[i] / pN[i]) * (pF[i] / pN[i])
                let yj = (pF[j] / pN[j]) * (pF[j] / pN[j])
                let sl = (yj - yi) / (xj - xi)
                allSlopes.append(sl)
                if (xj - xi) >= 8.0 { wideSlopes.append(sl) }
            }
        }
        let chosenSlopes = wideSlopes.count >= 4 ? wideSlopes : allSlopes
        var bEst = 2.0e-5
        if !chosenSlopes.isEmpty {
            let medSlope = medianVal(chosenSlopes)
            bEst = min(1.5e-3, max(1.0e-6, medSlope / (f1Exact * f1Exact)))
            if (pN[0] != 1.0 || pP[0] <= nf * 400.0) && medSlope > 0.0 {
                // Anchor f1 from median intercept y_i - medSlope * x_i
                var intercepts: [Double] = []
                for i in 0..<pN.count where pN[i] <= 10.0 {
                    let yi = (pF[i] / pN[i]) * (pF[i] / pN[i])
                    intercepts.append(yi - medSlope * pN[i] * pN[i])
                }
                let medA = medianVal(intercepts)
                if medA > 400.0 {
                    f1Exact = sqrt(medA) * sqrt(1.0 + bEst)
                }
            }
        }

        let midi = Int(round(69.0 + 12.0 * log2(f1Exact / 440.0)))

        // Upgrade #7: Pluck-position (u0 = x0 / L in [0.07, 0.28]) comb-notch deconvolution on wound strings (f1 < 175 Hz)
        var loH = 1e-26, hiH = 1e-26
        if f1Exact < 175.0 && pN.count >= 4 {
            var bestU = 0.14
            var bestVar = 1e18
            for uStep in 7...28 {
                let u = Double(uStep) * 0.01
                var xs: [Double] = [], ys: [Double] = []
                for i in 0..<pN.count where pN[i] <= 10.0 {
                    let s2 = max(0.14, pow(sin(Double.pi * pN[i] * u), 2))
                    xs.append(pN[i])
                    ys.append(log(max(pP[i], 1e-28)) - log(s2))
                }
                if xs.count >= 4 {
                    let mx = xs.reduce(0, +) / Double(xs.count)
                    let my = ys.reduce(0, +) / Double(ys.count)
                    var num = 0.0, den = 0.0
                    for k in 0..<xs.count {
                        num += (xs[k] - mx) * (ys[k] - my)
                        den += (xs[k] - mx) * (xs[k] - mx)
                    }
                    let sl = den > 1e-9 ? (num / den) : 0.0
                    var rv = 0.0
                    for k in 0..<xs.count {
                        let r = ys[k] - (my + sl * (xs[k] - mx))
                        rv += r * r
                    }
                    if rv < bestVar { bestVar = rv; bestU = u }
                }
            }
            for i in 0..<pN.count {
                let combGain = max(0.14, pow(sin(Double.pi * pN[i] * bestU), 2)) / 0.5
                let pDeconv = pP[i] / combGain
                if pN[i] <= 3.0 { loH += pDeconv }
                else if pN[i] >= 6.0 && pN[i] <= 12.0 { hiH += pDeconv }
            }
        } else {
            for i in 0..<pN.count {
                if pN[i] <= 3.0 { loH += pP[i] }
                else if pN[i] >= 6.0 && pN[i] <= 12.0 { hiH += pP[i] }
            }
        }
        let hiDb = 10.0 * log10(hiH / loH)

        var sqI = 0.0
        let i0 = s + Int(0.04 * TARGET_SR), i1 = min(e, s + Int(0.18 * TARGET_SR))
        for i in i0..<i1 { let v = Double(x[i]); sqI += v * v }
        let noteLinPwr = max(sqI / Double(max(1, i1 - i0)), 1e-26)
        let rmsInit = 10.0 * log10(noteLinPwr)

        var buzzF = 0.0
        if s + Int(0.035 * TARGET_SR) + 4096 <= e {
            let pb = fft4k.psd(x[(s + Int(0.035 * TARGET_SR))..<(s + Int(0.035 * TARGET_SR) + 4096)])
            let df4 = TARGET_SR / 4096.0
            var sL = 0.0, sV = 0.0, cB = 0
            for k in Int(2500.0/df4)...Int(7500.0/df4) {
                let v = max(pb[k], 1e-28); sL += log(v); sV += v; cB += 1
            }
            let rawFlat = exp(sL / Double(cB)) / (sV / Double(cB))
            // Gate against silent ADC thermal white noise when 2.5-7.5 kHz band is >40 dB below the plucked note
            let hfBandPwr = sV * df4
            let hfGate = min(1.0, hfBandPwr / max(1e-26, noteLinPwr * 1.0e-4))
            buzzF = rawFlat * hfGate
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

        var mxR = -99.0, mnR = 99.0
        let ic = (syL - sl * st) / swT
        for i in 0..<min(35, ts.count) {
            let rDb = 8.68589 * (log(max(amps[i], 1e-12)) - (ic + sl * ts[i]))
            if rDb > mxR { mxR = rDb }
            if rDb < mnR { mnR = rDb }
        }
        let warbleSpanDb = max(0.0, mxR - mnR)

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
        let relDet = dH / max(1e-30, h00 * h11)
        if dH > 1e-18 && relDet > 1.2e-3 && warbleSpanDb > 0.45 {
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
        notes.append(CapturedNote(
            onsetSec: roundTo(Double(s)/TARGET_SR, 2),
            durSec: roundTo(Double(e - s)/TARGET_SR, 2),
            midi: midi,
            name: midiToName(midi),
            f1: roundTo(f1Exact, 3),
            B: bEst,
            rmsDb: roundTo(rmsInit, 1),
            t60Energy: roundTo(t60E, 2),
            t60StructFast: roundTo(t60F, 2),
            etaStruct: eta,
            polBeatHz: roundTo(polHz, 2),
            hiHarmDb: roundTo(hiDb, 1),
            buzzFlat: roundTo(buzzF, 5),
            warbleDb: roundTo(warbleSpanDb, 2)
        ))
    }
    return notes
}

func noteQualityScore(_ n: CapturedNote) -> Double {
    return (n.rmsDb + 90.0) + 2.5 * min(n.t60Energy, 14.0) + 5.0 * min(n.durSec, 3.0)
}

func modalVibrationCyclesQ(_ n: CapturedNote) -> Double {
    return (Double.pi * n.f1 * n.t60Energy) / 6.907755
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
    var rawNotes: [CapturedNote]? = nil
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
        return LockedOpenString(stringNumber: 6 - idx, stringIndex: idx, midi: m, name: midiToName(m), f1: f, inharmonicityB: 5e-5, hiHarmDb: -20.0, t60Energy: 10.0, etaStruct: 1e-3, rmsDb: -50.0)
    }
}

func validateStepWav(stepId: String, wavPath: String, context: inout BenchSessionContext) -> StepValidationResult {
    guard let spec = resolveStepSpec(stepId) else {
        return StepValidationResult(ok: false, step: stepId, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "UNKNOWN_STEP", retryPrompt: "Unknown bench step '\(stepId)'.", metricsPreview: [:], summaryText: "Unknown step", capturedNotes: [])
    }
    let canonical = spec.id
    let x = loadWavFloat32(wavPath)
    let scaleLenM = max(18.0, min(32.0, context.scaleLengthInches)) * 0.0254
    let hw = resolveGuitarHardware(context)
    let rhythmLbl = hw.neckPosLabel
    let trebleLbl = hw.bridgePosLabel

    guard x.count >= Int(0.8 * TARGET_SR) else {
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "NO_AUDIO", retryPrompt: "No guitar signal arrived—check your audio interface and DI input channel.", metricsPreview: [:], summaryText: "Audio clip empty or too short", capturedNotes: [])
    }

    switch canonical {
    // ------------------------------------------------------------------------
    // v2 Step 1: Combined Hands-Off (0.2..3.3s) -> Palm-On (4.1..7.3s) Shielding
    // ------------------------------------------------------------------------
    case "s1_shielding_safety":
        guard x.count >= Int(6.2 * TARGET_SR) else {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "CLIP_TOO_SHORT", retryPrompt: "Shielding scan ended early—let the full 7.5-second scan complete (hands off first, then palm on strings).", metricsPreview: [:], summaryText: "Clip shorter than 6.2s", capturedNotes: [])
        }
        let off0 = Int(0.20 * TARGET_SR), off1 = min(x.count, Int(3.30 * TARGET_SR))
        let on0  = Int(4.10 * TARGET_SR), on1  = min(x.count, Int(7.30 * TARGET_SR))
        let qOff = analyzeQuietStep(Array(x[off0..<off1]), minHz: 1800, maxHz: 5200, quietCeilDb: -86.0)
        let qOn  = analyzeQuietStep(Array(x[on0..<on1]), minHz: 1800, maxHz: 5200, quietCeilDb: -86.0)
        let touchBuzzDelta = qOn.buzz180_900Db - qOff.buzz180_900Db

        let preview: [String: Double] = [
            "handsOffFloorDb": roundTo(qOff.statFloorDb, 1),
            "handsOnFloorDb": roundTo(qOn.statFloorDb, 1),
            "hum60Db": roundTo(qOn.hum60Db, 1),
            "touchBuzzDeltaDb": roundTo(touchBuzzDelta, 1),
            "quietOffPct": roundTo(qOff.quietFramesPct, 1),
            "quietOnPct": roundTo(qOn.quietFramesPct, 1)
        ]

        if qOff.quietFramesPct < 68.0 || qOn.quietFramesPct < 68.0 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 20.0,
                errorCode: "QUIET_CONTAMINATED",
                retryPrompt: "Strings rang out during the quiet scan—keep hands off for the first 3.5s, then rest your palm gently across all 6 strings without plucking them.",
                metricsPreview: preview,
                summaryText: "String vibration detected during quiet scan",
                capturedNotes: []
            )
        }
        if qOff.combinedMainsDb < qOn.combinedMainsDb - 0.5 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 25.0,
                errorCode: "HANDSOFF_QUIETER_THAN_HANDSON",
                retryPrompt: "First half measured quieter than second half—make sure BOTH hands are completely off the guitar during the first 3.5 seconds, then touch the strings.",
                metricsPreview: preview,
                summaryText: "Hands-off noise below hands-on baseline",
                capturedNotes: []
            )
        }

        context.step1aRef = QuietStepRef(statFloorDb: qOn.statFloorDb, hum60Db: qOn.hum60Db, buzz180_900Db: qOn.buzz180_900Db, combinedMainsDb: qOn.combinedMainsDb)
        context.step1bRef = QuietStepRef(statFloorDb: qOff.statFloorDb, hum60Db: qOff.hum60Db, buzz180_900Db: qOff.buzz180_900Db, combinedMainsDb: qOff.combinedMainsDb)
        let qScore = roundTo(max(15.0, (-qOn.statFloorDb - 75.0) * 1.8 - (qOn.frameStdDb + qOff.frameStdDb) * 2.0), 2)
        let summary = String(format: "Hum %.1f dBFS • Touch buzz change %+.1f dB", qOn.hum60Db, touchBuzzDelta)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // Legacy v1 1A..1E: Quiet Electrical & Shielding Steps
    // ------------------------------------------------------------------------
    case "1a_treble_t10_muted", "1b_treble_handsoff", "1c_treble_t0_muted", "1d_rhythm_t10_muted", "1e_rhythm_t0_muted":
        let isTone0 = canonical.contains("_t0_")
        let qa = analyzeQuietStep(x, minHz: isTone0 ? 255 : 1800, maxHz: isTone0 ? 750 : 5200)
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
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 25.0, errorCode: "HANDSOFF_QUIETER_THAN_HANDSON", retryPrompt: "Hands-off noise measured quieter than hands-on—take both hands completely off the strings and metal hardware.", metricsPreview: preview, summaryText: "Hands-off mains noise dropped below 1A baseline", capturedNotes: [])
            }
        }
        let qScore = roundTo(max(10.0, (-qa.statFloorDb - 75.0) * 1.8 - qa.frameStdDb * 3.5), 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "Noise floor %.1f dBFS • 60 Hz hum %.1f dBFS", qa.statFloorDb, qa.hum60Db), capturedNotes: [])

    // ------------------------------------------------------------------------
    // v2 Step 2: Dual Tone=10 / Tone=0 Muted Pick-Scrape Resonance Ratio
    // (or Single-Tone Muted Scrape on 1-Volume / No-Tone guitars!)
    // ------------------------------------------------------------------------
    case "s2_pickup_scrape_t10_t0":
        let ds = analyzeDualTonePickScrape(x)
        let preview: [String: Double] = [
            "totalScrapes": Double(ds.totalScrapes),
            "t10ScrapeCount": Double(ds.t10ScrapeCount),
            "t0ScrapeCount": Double(ds.t0ScrapeCount),
            "loadedF0Hz": roundTo(ds.loadedF0Hz, 0),
            "womanToneHz": roundTo(ds.womanToneHz, 0),
            "medianDecaySec": roundTo(ds.medianDecaySec, 2)
        ]
        if ds.medianDecaySec >= 0.38 && ds.totalScrapes >= 2 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 20.0, errorCode: "STRINGS_NOT_MUTED", retryPrompt: "Open strings rang out—hold all 4 fretting fingers flat across the strings so each pick brush dies out immediately.", metricsPreview: preview, summaryText: "Strings rang during muted pick scrape", capturedNotes: [])
        }
        if hw.knobLayout == "1v0t" {
            if ds.totalScrapes < 3 || ds.peakRmsDb < -56.0 {
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(ds.totalScrapes) * 12.0, errorCode: "TOO_FEW_SCRAPES", retryPrompt: "Only caught \(ds.totalScrapes) muted scrapes—brush your pick briskly across all 6 muted strings 4 times with Volume at 10.", metricsPreview: preview, summaryText: "Insufficient muted scrapes", capturedNotes: [])
            }
            let qScore = roundTo(115.0 + Double(min(8, ds.totalScrapes)) * 5.0, 2)
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "Loaded f0 %.2f kHz", ds.loadedF0Hz / 1000.0), capturedNotes: [])
        }
        if ds.t10ScrapeCount >= 3 && ds.t0ScrapeCount < 3 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 45.0,
                errorCode: "MISSING_TONE0_SCRAPES",
                retryPrompt: "Caught the Tone-10 scrapes—remember to roll \(hw.toneKnobName) down to 0 for the second 4 scrapes.",
                metricsPreview: preview,
                summaryText: "Captured \(ds.t10ScrapeCount) Tone-10 scrapes, \(ds.t0ScrapeCount) Tone-0 scrapes",
                capturedNotes: []
            )
        }
        if ds.t0ScrapeCount >= 3 && ds.t10ScrapeCount < 3 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 45.0,
                errorCode: "MISSING_TONE10_SCRAPES",
                retryPrompt: "Tone started at 0—turn \(hw.toneKnobName) up to 10 for the first 4 muted scrapes, then roll it to 0 for 4 more.",
                metricsPreview: preview,
                summaryText: "Tone=10 scrapes missing at start",
                capturedNotes: []
            )
        }
        if ds.t10ScrapeCount < 3 || ds.t0ScrapeCount < 3 || ds.peakRmsDb < -56.0 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: Double(ds.totalScrapes) * 8.0,
                errorCode: "TOO_FEW_SCRAPES",
                retryPrompt: "Only caught \(ds.t10ScrapeCount) Tone-10 and \(ds.t0ScrapeCount) Tone-0 scrapes—brush briskly across all 6 muted strings 4 times at Tone 10, then 4 times at Tone 0.",
                metricsPreview: preview,
                summaryText: "Insufficient Tone-10 / Tone-0 scrapes",
                capturedNotes: []
            )
        }
        let qScore = roundTo(110.0 + Double(min(10, ds.totalScrapes)) * 5.0 + max(0.0, ds.t10TiltDb - ds.t0TiltDb), 2)
        let summary = String(format: "Loaded f0 %.2f kHz • Woman-Tone Peak %.0f Hz", ds.loadedF0Hz / 1000.0, ds.womanToneHz)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // Legacy 1F single-tone muted scrape
    case "1f_muted_pick_scrape":
        let ds = analyzeDualTonePickScrape(x)
        let preview: [String: Double] = ["scrapeCount": Double(ds.totalScrapes), "loadedF0Hz": roundTo(ds.loadedF0Hz, 0)]
        if ds.t10ScrapeCount < 4 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 20.0, errorCode: "TOO_FEW_SCRAPES", retryPrompt: "Brush briskly across all 6 muted strings at least 4 times with Tone at 10.", metricsPreview: preview, summaryText: "Insufficient Tone=10 scrapes", capturedNotes: [])
        }
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: 120.0, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "Loaded roll-off %.0f Hz", ds.loadedF0Hz), capturedNotes: [])

    // ------------------------------------------------------------------------
    // v2 Step 3: '50s vs. Modern Wiring (Tone = 0 Vol Sweep) + Treble Pot Health
    // ------------------------------------------------------------------------
    case "s3_treble_wiring_and_pot":
        let pot = analyzePotStep(x)
        let preview: [String: Double] = [
            "startTiltDb": roundTo(pot.startTiltDb, 1),
            "tone0RollbackTiltDeltaDb": roundTo(pot.tone0RollbackTiltDeltaDb, 2),
            "groundSealDbFS": roundTo(pot.groundSealDbFS, 1),
            "totalRangeDb": roundTo(pot.totalRangeDb, 1),
            "postMinRiseDb": roundTo(pot.postMinRiseDb, 1),
            "wiperCrackleDbFS": roundTo(pot.mutedWiperCrackleDbFS, 1)
        ]
        if pot.startPeakDb < -66.0 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 5.0, errorCode: "NO_CHORD_AT_START", retryPrompt: "Didn't catch the initial chord—keep \(hw.toneKnobName) at 0, strum open strings with \(hw.toneStepVolName) at 10, roll to 0, then turn both to 10.", metricsPreview: preview, summaryText: "No chord detected at start", capturedNotes: [])
        }
        if !pot.tone0StartValid {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 30.0,
                errorCode: "TONE_NOT_AT_ZERO",
                retryPrompt: "Keep \(hw.toneKnobName) at 0 at the start of this sweep so we can test '50s vs. Modern wiring.",
                metricsPreview: preview,
                summaryText: String(format: "Tone knob was not at 0 (start tilt %.1f dB)", pot.startTiltDb),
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
                retryPrompt: "The guitar didn't mute at 0—make sure you're rolling \(hw.toneStepVolName) all the way down to 0.",
                metricsPreview: preview,
                summaryText: "Incomplete Volume=0 shutoff",
                capturedNotes: []
            )
        }
        if pot.postMinRiseDb < 14.0 {
            return StepValidationResult(
                ok: true,
                step: canonical,
                wavPath: wavPath,
                valid: false,
                qualityScore: 55.0,
                errorCode: "NO_RETURN_TO_10",
                retryPrompt: "Remember to turn BOTH \(hw.toneStepVolName) and \(hw.toneKnobName) back up to 10 right after hitting 0.",
                metricsPreview: preview,
                summaryText: "Volume did not return to 10 after shutoff",
                capturedNotes: []
            )
        }
        let qScore = roundTo(110.0 + min(50.0, pot.totalRangeDb * 0.5), 2)
        let summary = String(format: "%@ (Tone-0 rollback %+.1f dB) • Shutoff %.1f dBFS • Wiper %.1f dBFS", pot.wiringType, pot.tone0RollbackTiltDeltaDb, pot.groundSealDbFS, pot.mutedWiperCrackleDbFS)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // v2 Step 4 (alias 2C) & Legacy 2B: Tone=10 Volume Pot Sweeps & Treble-Bleed
    // ------------------------------------------------------------------------
    case "s4_rhythm_pot_and_bleed", "2b_treble_vol_sweep":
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
        let bleedLabel = pot.trebleAtMinus6dB >= -2.2 ? "Treble-Bleed Cap Detected" : "No Treble-Bleed (\(String(format: "%+.1f dB", pot.trebleAtMinus6dB)) @ -6dB)"
        let summary = String(format: "Shutoff %.1f dBFS • Wiper %.1f dBFS • %@", pot.groundSealDbFS, pot.mutedWiperCrackleDbFS, bleedLabel)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // v2 Step 5 (alias 2A): Toggle Switch Contact Audit
    // ------------------------------------------------------------------------
    case "s5_toggle_switch":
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
        let qScore = roundTo(Double(sw.validSpectralFlips) * 15.0 + sw.chordSnrDb - Double(sw.severeDropouts) * 60.0, 2)
        let summary = String(format: "%d flips • %.2f ms contact bounce • %d dropouts", sw.validSpectralFlips, sw.medianActiveChatterMs, sw.severeDropouts)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: [])

    // ------------------------------------------------------------------------
    // v2 Step 6 (alias 3A): Pickup Cover Microphonics Tap
    // ------------------------------------------------------------------------
    case "s6_cover_microphonics":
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
    // v2 Step 7 (alias 4A): Open Strings Baseline (6th -> 1st)
    // ------------------------------------------------------------------------
    case "s7_open_strings":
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

        var monotonic = true
        if verified.count >= 2 {
            for i in 1..<verified.count {
                if verified[i].f1 <= verified[i - 1].f1 * 1.12 { monotonic = false }
            }
        }

        let preview: [String: Double] = [
            "stringsCaptured": Double(verified.count),
            "expectedStrings": 6.0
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
                    hiHarmDb: n.hiHarmDb,
                    t60Energy: n.t60Energy,
                    etaStruct: n.etaStruct,
                    rmsDb: n.rmsDb
                )
            }
            let qScore = roundTo(120.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.25, 2)
            let names = verified.map { $0.name }.joined(separator: " ")
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "Locked \(fit.tuningName) (\(names))", capturedNotes: verified, rawNotes: rawNotes)
        } else {
            let missedDesc = missedSlots.isEmpty ? "one or more strings" : formatMissedStrings(missedSlots)
            let prompt = verified.isEmpty
                ? "Didn't catch distinct open strings—pluck each open string from 6th (thickest) down to 1st (thinnest), letting each ring 2 seconds."
                : "Got \(verified.count) of 6 open strings—missed \(missedDesc); pluck each open string from 6th to 1st and let each ring 2 seconds."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: roundTo(Double(verified.count) * 18.0, 2), errorCode: "INCOMPLETE_OPEN_STRINGS", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 open strings", capturedNotes: verified, rawNotes: rawNotes)
        }

    // ------------------------------------------------------------------------
    // v2 Step 9 (id s8_nut_postbend, alias 4B): Nut Pinching Post-Bend (Strings 4=D, 3=G, 2=B)
    // ------------------------------------------------------------------------
    case "s8_nut_postbend":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let targetIndices = [2, 3, 4]
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.80, minFreq: 110.0, maxFreq: 390.0)
        // Prefer sequential D -> G -> B match; fall back to pitch-glide-filtered non-sequential only if player skipped D and did G+B
        var postBendOpenBySlot = matchNutPostBendOpenNotes(notes, audio: x, openRefs: openRefs, requireSequential: true).matched
        if postBendOpenBySlot.count < 2 {
            let nonSeq = matchNutPostBendOpenNotes(notes, audio: x, openRefs: openRefs, requireSequential: false).matched
            if nonSeq.count > postBendOpenBySlot.count {
                postBendOpenBySlot = nonSeq
            }
        }

        let verifiedOpens = targetIndices.compactMap { postBendOpenBySlot[$0] }
        let missedTargetIndices = targetIndices.filter { postBendOpenBySlot[$0] == nil }
        var preview: [String: Double] = [
            "rawNotesDetected": Double(notes.count),
            "postBendOpenStrings": Double(verifiedOpens.count)
        ]
        if let dNote = postBendOpenBySlot[2] { preview["dNutCents"] = dNote.centsOffset ?? 0 }
        if let gNote = postBendOpenBySlot[3] { preview["gNutCents"] = gNote.centsOffset ?? 0 }
        if let bNote = postBendOpenBySlot[4] { preview["bNutCents"] = bNote.centsOffset ?? 0 }

        if verifiedOpens.count < 2 {
            let missedLbl = missedTargetIndices.isEmpty ? "the D, G, and B strings" : formatMissedStrings(missedTargetIndices)
            let prompt = verifiedOpens.isEmpty
                ? "Didn't catch the released open plucks—on the 4th (D), 3rd (G), and 2nd (B) strings, bend up at Fret 3, release completely, then pluck each OPEN string cleanly for 2 seconds."
                : "Caught \(verifiedOpens.count) of 3 post-bend open strings (missed \(missedLbl))—bend at Fret 3, release completely, then pluck each open string and let it ring 2 seconds."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 25.0 + Double(verifiedOpens.count) * 20.0, errorCode: "NO_POSTBEND_OPEN_PLUCKS", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verifiedOpens.count)/3 post-bend open strings", capturedNotes: verifiedOpens, rawNotes: notes)
        }

        let qScore = roundTo(100.0 + Double(verifiedOpens.count) * 35.0 + verifiedOpens.reduce(0.0) { $0 + min(3.0, $1.durSec) * 4.0 }, 2)
        let parts = verifiedOpens.map { n -> String in
            String(format: "%@ %+.1fc", STRING_SHORT[n.targetSlot ?? 3], n.centsOffset ?? 0)
        }
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "Post-bend nut return: " + parts.joined(separator: " • "), capturedNotes: verifiedOpens, rawNotes: notes)

    // ------------------------------------------------------------------------
    // Legacy 5A: Fret 1 All 6 Strings
    // ------------------------------------------------------------------------
    case "5a_fret1_all6":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.75, minFreq: 68.0, maxFreq: 410.0)
        var openPluckCount = 0
        var fret1BySlot: [Int: CapturedNote] = [:]

        for var n in notes where n.rmsDb > -66.0 {
            var matchedOpen = false
            for s in 0..<6 {
                if abs(12.0 * log2(n.f1 / openRefs[s].f1)) < 0.44 {
                    openPluckCount += 1; matchedOpen = true; break
                }
            }
            if matchedOpen { continue }
            var bestSlot = -1, bestDist = 99.0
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
        let preview: [String: Double] = ["fret1StringsCaptured": Double(verified.count), "openPlucksDetected": Double(openPluckCount)]

        if openPluckCount >= 3 && verified.count <= 2 {
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 5.0, errorCode: "OPEN_STRINGS_INSTEAD_OF_FRET1", retryPrompt: "Those were open strings—press down at Fret 1 on each string from 6th to 1st.", metricsPreview: preview, summaryText: "Open strings plucked instead of Fret 1", capturedNotes: [])
        }
        if verified.count < 6 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret-1 notes—press down behind the 1st fret and pluck each string from 6th to 1st."
                : "Got \(verified.count) of 6 strings at Fret 1—missed \(formatMissedStrings(missed))."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: roundTo(Double(verified.count) * 16.0, 2), errorCode: "INCOMPLETE_FRET1", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 Fret-1 strings", capturedNotes: verified)
        }
        let qScore = roundTo(120.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.25, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: "All 6 Fret-1 strings captured cleanly", capturedNotes: verified)

    // ------------------------------------------------------------------------
    // v2 Step 9 (alias 5B): 12th-Fret Natural Harmonic + Multi-Touch Intonation
    // ------------------------------------------------------------------------
    case "s9_fret12_intonation":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.95, minFreq: 130.0, maxFreq: 860.0)

        var rawTouchesBySlot: [Int: [CapturedNote]] = [:]
        for var n in notes where n.rmsDb > -64.5 {
            var bestSlot = -1
            var bestAbsCents = 72.0
            for s in 0..<6 {
                let c = 1200.0 * log2(n.f1 / (2.0 * openRefs[s].f1))
                if abs(c) <= bestAbsCents {
                    bestAbsCents = abs(c)
                    bestSlot = s
                }
            }
            if bestSlot >= 0 {
                n.targetSlot = bestSlot
                rawTouchesBySlot[bestSlot, default: []].append(n)
            }
        }

        var selectedBySlot: [Int: CapturedNote] = [:]
        var harmonicLockedCount = 0
        for (s, list) in rawTouchesBySlot {
            let bOpen = openRefs[s].inharmonicityB
            // Upgrade #5: Check if first note on string s is a chimed 12th-fret natural harmonic
            // (within ±3.5 cents of n=2 stiff-string partial 2*f1*sqrt(1 + 3*B), followed by >= 1 fretted touch)
            var octaveRefHz = 2.0 * openRefs[s].f1
            var frettedCandidates = list
            if list.count >= 2 {
                let expectedHarmHz = 2.0 * openRefs[s].f1 * sqrt(1.0 + 3.0 * bOpen)
                let harmDiffCents = 1200.0 * log2(list[0].f1 / expectedHarmHz)
                let rest = Array(list.dropFirst())
                let maxRestHiHarm = rest.map { $0.hiHarmDb }.max() ?? -99.0
                // A chimed 12th-fret harmonic (fleshy finger pad at the string midpoint node) damps H6..H12
                // by >= 6 dB relative to metal-fretted touches and sits within ±4.5 cents of 2*f_open*sqrt(1 + 3*B)
                if abs(harmDiffCents) <= 4.5 && list[0].hiHarmDb < maxRestHiHarm - 6.0 {
                    // Instantaneous temperature-locked 2*f_open reference derived directly from chimed harmonic!
                    octaveRefHz = list[0].f1 / sqrt(1.0 + 3.0 * bOpen)
                    frettedCandidates = rest
                    harmonicLockedCount += 1
                }
            }
            var scored: [CapturedNote] = []
            for var cand in frettedCandidates where cand.durSec >= 1.00 {
                cand.centsOffset = roundTo(1200.0 * log2(cand.f1 / octaveRefHz), 2)
                scored.append(cand)
            }
            if scored.isEmpty {
                var fallback = frettedCandidates[0]
                fallback.centsOffset = roundTo(1200.0 * log2(fallback.f1 / octaveRefHz), 2)
                selectedBySlot[s] = fallback
            } else {
                // Minimum-pitch clean fretted touch bounds finger squeeze tension from below!
                selectedBySlot[s] = scored.min(by: { ($0.centsOffset ?? 99) < ($1.centsOffset ?? 99) })
            }
        }

        let verified = (0..<6).compactMap { selectedBySlot[$0] }
        let missed = (0..<6).filter { selectedBySlot[$0] == nil }
        let rawMeanCents = verified.isEmpty ? 0.0 : (verified.reduce(0.0) { $0 + ($1.centsOffset ?? 0) } / Double(verified.count))
        let meanCents = abs(rawMeanCents) < 0.05 ? 0.0 : rawMeanCents
        let preview: [String: Double] = [
            "fret12StringsCaptured": Double(verified.count),
            "harmonicLockedStrings": Double(harmonicLockedCount),
            "meanIntonationCents": roundTo(meanCents, 2)
        ]

        if verified.count < 6 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret-12 notes—press lightly behind the 12th fret on each string from 6th to 1st and let each ring 2 seconds."
                : "Got \(verified.count) of 6 strings at Fret 12—missed \(formatMissedStrings(missed))."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: roundTo(Double(verified.count) * 16.0, 2), errorCode: "INCOMPLETE_FRET12", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/6 Fret-12 strings", capturedNotes: verified, rawNotes: notes)
        }

        let qScore = roundTo(120.0 + Double(harmonicLockedCount) * 4.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.2 - abs(meanCents) * 0.5, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "6/6 Fret-12 strings • Mean intonation %+.1f cents", meanCents), capturedNotes: verified, rawNotes: notes)

    // ------------------------------------------------------------------------
    // v2 Step 11: Upper-Register Lead Sustain (Frets 15-21 or 15-19) & Magnetic Pull
    // ------------------------------------------------------------------------
    case "s11_upper_lead_and_stratitis":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let targetDefs = upperLeadDefs(for: hw.fretCount)
        let has21 = hw.fretCount >= 21
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.78, minFreq: 310.0, maxFreq: 1350.0)

        var bySlot: [Int: CapturedNote] = [:]
        for var n in notes where n.rmsDb > -68.0 {
            var bestSlot = -1
            var bestDist = 0.66
            for def in targetDefs {
                let targetF = openRefs[def.stringIdx].f1 * pow(2.0, Double(def.fret) / 12.0)
                let semiErr = abs(12.0 * log2(n.f1 / targetF))
                if semiErr <= bestDist {
                    bestDist = semiErr
                    bestSlot = def.slot
                }
            }
            if bestSlot >= 0 {
                n.targetSlot = bestSlot
                if let cur = bySlot[bestSlot] {
                    if noteQualityScore(n) > noteQualityScore(cur) { bySlot[bestSlot] = n }
                } else {
                    bySlot[bestSlot] = n
                }
            }
        }

        let verified = targetDefs.compactMap { bySlot[$0.slot] }
        let stratSlotIndices = has21 ? [0, 1, 5] : [0, 1, 4]
        let upperLeadSlotIndices = has21 ? [2, 3, 4, 6, 7, 8] : [2, 3, 5, 6]
        let stratSlots = stratSlotIndices.compactMap { bySlot[$0] }
        let upperLeadSlots = upperLeadSlotIndices.compactMap { bySlot[$0] }
        let missedLabels = targetDefs.filter { bySlot[$0.slot] == nil }.map { $0.label }

        let medLeadT60 = medianVal(upperLeadSlots.map { $0.t60Energy })
        let medPolSplit = medianVal(stratSlots.map { $0.polBeatHz })
        let expectedTotal = targetDefs.count
        let minTotal = has21 ? 7 : 5
        let minUpper = has21 ? 4 : 3
        let preview: [String: Double] = [
            "notesCaptured": Double(verified.count),
            "expectedNotes": Double(expectedTotal),
            "upperLeadHangT20Sec": roundTo(medLeadT60 / 3.0, 2),
            "upperLeadT60Sec": roundTo(medLeadT60, 2),
            "medianPolBeatHz": roundTo(medPolSplit, 2)
        ]

        if verified.count < minTotal || stratSlots.count < 2 || upperLeadSlots.count < minUpper {
            let missedStr = missedLabels.joined(separator: ", ")
            let fretList = has21 ? "15/17/19/21" : "15/17/19"
            let prompt = "Captured \(verified.count) of \(expectedTotal) upper-fret notes (missed \(missedStr))—play G-15, B-\(fretList), and High-E \(fretList) (~2 seconds each)."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(verified.count) * 14.0, errorCode: "INCOMPLETE_UPPER_LEAD", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/\(expectedTotal) upper-register notes", capturedNotes: verified, rawNotes: notes)
        }

        let qScore = roundTo(115.0 + Double(verified.count) * 10.0 + medLeadT60 * 3.0, 2)
        let summary = String(format: "%d/%d lead notes • Hang %.2f s (%.2f s T60) • Beat split %.2f Hz", verified.count, expectedTotal, medLeadT60 / 3.0, medLeadT60, medPolSplit)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: summary, capturedNotes: verified, rawNotes: notes)

    // Legacy 5C: Fret 15 Neck Magnetic Pull (3 notes: G15, B15, E15)
    case "5c_fret15_neck_stratitis":
        let openRefs = context.openStrings ?? defaultOpenStrings()
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.80, minFreq: 310.0, maxFreq: 950.0)
        let targetSlots = [3, 4, 5]
        var bySlot: [Int: CapturedNote] = [:]
        for var n in notes where n.rmsDb > -66.0 {
            var bestS = -1, bestDist = 0.80
            for s in targetSlots {
                let dist = abs(12.0 * log2(n.f1 / openRefs[s].f1) - 15.0)
                if dist <= bestDist { bestDist = dist; bestS = s }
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
        let preview: [String: Double] = ["fret15StringsCaptured": Double(verified.count), "medianPolBeatHz": roundTo(medSplit, 2), "meanSustainSec": roundTo(meanT60, 2)]

        if verified.count < 3 {
            let prompt = verified.isEmpty
                ? "Didn't catch Fret 15 on G, B, and High E—select \(rhythmLbl) pickup and play the 15th fret on the 3rd, 2nd, and 1st strings."
                : "Got \(verified.count) of 3 strings at Fret 15—missed \(formatMissedStrings(missed))."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(verified.count) * 25.0, errorCode: "INCOMPLETE_FRET15", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/3 Fret-15 notes", capturedNotes: verified)
        }
        let qScore = roundTo(110.0 + verified.reduce(0.0) { $0 + noteQualityScore($1) } * 0.3, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "Fret-15 sustain %.2f s • Beat split %.2f Hz", meanT60, medSplit), capturedNotes: verified)

    // ------------------------------------------------------------------------
    // v2 Step 10 (alias 6A) & Legacy 6B: Chromatic Neck Structural Sweeps
    // ------------------------------------------------------------------------
    case "s10_mid_neck_sustain", "6b_d_string_chromatic_1_12":
        let is6A = canonical == "s10_mid_neck_sustain"
        let strIdx = is6A ? 3 : 2
        let maxFret = is6A ? 14 : 12
        let minRequired = is6A ? 11 : 10

        let openRefs = context.openStrings ?? defaultOpenStrings()
        let openF1 = openRefs[strIdx].f1
        let minHz = openF1 * 0.96
        let maxHz = openF1 * pow(2.0, Double(maxFret + 3) / 12.0)
        let notes = extractCleanNotesV4(x, scaleLenM: scaleLenM, minDur: 0.70, minFreq: minHz, maxFreq: maxHz)

        let head = Array(notes.prefix(3))
        if !is6A && head.count >= 2 {
            let gF1 = openRefs[3].f1
            let gMatches = head.filter { let sG = 12.0 * log2($0.f1 / gF1); return sG >= 0.65 && sG <= 4.65 }.count
            if gMatches >= 2 {
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0.0, errorCode: "WRONG_STRING_G_INSTEAD_OF_D", retryPrompt: "Looks like you started on the G (3rd) string—move one string thicker to the wound D (4th) string and play Frets 1 through 12.", metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)], summaryText: "Started on G (3rd) string instead of wound D (4th) string", capturedNotes: [])
            }
            let aF1 = openRefs[1].f1
            let aMatches = head.filter { let sA = 12.0 * log2($0.f1 / aF1); return sA >= 0.65 && sA <= 4.40 }.count
            if aMatches >= 2 {
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0.0, errorCode: "WRONG_STRING_A_INSTEAD_OF_D", retryPrompt: "Looks like you started on the A (5th) string—move one string thinner to the D (4th) string and play Frets 1 through 12.", metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)], summaryText: "Started on A (5th) string instead of D (4th) string", capturedNotes: [])
            }
        } else if is6A && head.count >= 2 {
            let bF1 = openRefs[4].f1
            let bMatches = head.filter { let sB = 12.0 * log2($0.f1 / bF1); return sB >= 0.65 && sB <= 4.50 }.count
            if bMatches >= 2 && (12.0 * log2(head[0].f1 / openF1)) > 4.6 {
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0.0, errorCode: "WRONG_STRING_B_INSTEAD_OF_G", retryPrompt: "Looks like you started on the B (2nd) string—move one string thicker to the plain G (3rd) string and play Frets 1 through 14.", metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)], summaryText: "Started on B (2nd) string instead of G (3rd) string", capturedNotes: [])
            }
            let dF1 = openRefs[2].f1
            let dMatches = head.filter { let sD = 12.0 * log2($0.f1 / dF1); return sD >= 0.65 && sD <= 4.30 }.count
            if dMatches >= 2 && (12.0 * log2(head[0].f1 / openF1)) < 0.4 {
                return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0.0, errorCode: "WRONG_STRING_D_INSTEAD_OF_G", retryPrompt: "Looks like you started on the D (4th) string—move one string thinner to the plain G (3rd) string and play Frets 1 through 14.", metricsPreview: ["fretsCaptured": 0.0, "expectedFrets": Double(maxFret)], summaryText: "Started on D (4th) string instead of G (3rd) string", capturedNotes: [])
            }
        }

        var fracOffsets: [Double] = []
        for n in notes {
            let semi = 12.0 * log2(n.f1 / openF1)
            if semi >= 0.6 && semi <= Double(maxFret) + 0.7 {
                let rem = semi - floor(semi)
                if rem <= 0.62 { fracOffsets.append(rem) }
                else if rem >= 0.80 { fracOffsets.append(rem - 1.0) }
            }
        }
        let sharpBias = max(0.0, min(0.36, medianVal(fracOffsets)))

        var byFret: [Int: CapturedNote] = [:]
        var maxSequentialFret = 0
        for var n in notes.sorted(by: { $0.onsetSec < $1.onsetSec }) where n.rmsDb > -66.0 {
            let semiAdj = 12.0 * log2(n.f1 / openF1) - sharpBias
            let fret = Int(round(semiAdj))
            if fret >= 1 && fret <= maxFret && abs(semiAdj - Double(fret)) <= 0.56 {
                if fret > maxSequentialFret + 4 {
                    continue
                }
                if fret > maxSequentialFret { maxSequentialFret = fret }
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
            "medianHangT20Sec": roundTo(medT60 / 3.0, 2),
            "medianSustainSec": roundTo(medT60, 2),
            "minSustainSec": roundTo(minT60, 2)
        ]

        if verified.count < minRequired {
            let missedFrets = (1...maxFret).filter { byFret[$0] == nil }.map { String($0) }.joined(separator: ", ")
            let strName = is6A ? "3rd (G)" : "4th (D)"
            let prompt = "Only captured \(verified.count) of \(maxFret) frets on the \(strName) string (missed Frets \(missedFrets))—play Frets 1 through \(maxFret) steadily, 2 seconds per note."
            return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: false, qualityScore: Double(verified.count) * 8.0, errorCode: "INCOMPLETE_CHROMATIC_SWEEP", retryPrompt: prompt, metricsPreview: preview, summaryText: "Captured \(verified.count)/\(maxFret) frets", capturedNotes: verified, rawNotes: notes)
        }

        let qScore = roundTo(100.0 + Double(verified.count) * 10.0 + medT60 * 3.0, 2)
        return StepValidationResult(ok: true, step: canonical, wavPath: wavPath, valid: true, qualityScore: qScore, errorCode: nil, retryPrompt: nil, metricsPreview: preview, summaryText: String(format: "%d/%d frets • Hang %.2f s (%.2f s T60, min %.2f s)", verified.count, maxFret, medT60 / 3.0, medT60, minT60), capturedNotes: verified, rawNotes: notes)

    default:
        return StepValidationResult(ok: false, step: canonical, wavPath: wavPath, valid: false, qualityScore: 0, errorCode: "UNHANDLED_STEP", retryPrompt: nil, metricsPreview: [:], summaryText: "Unhandled step", capturedNotes: [])
    }
}

// ============================================================================
// Best-of-3 Session Scorer & 13-Metric Plain-English Guitar Store Scorecard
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
    let scaleLeftLabel: String
    let scaleRightLabel: String
    let barPercent: Double
    let sweetSpotStartPct: Double
    let sweetSpotEndPct: Double
    let explanation: String
}

struct CalibratedScaleBar {
    let barPercent: Double
    let sweetSpotStartPct: Double
    let sweetSpotEndPct: Double
}

func makeCalibratedBar(
    value: Double,
    leftValue: Double,
    rightValue: Double,
    healthyFrom: Double,
    healthyTo: Double
) -> CalibratedScaleBar {
    let span = rightValue - leftValue
    guard abs(span) > 1e-9 else {
        return CalibratedScaleBar(barPercent: 50.0, sweetSpotStartPct: 40.0, sweetSpotEndPct: 95.0)
    }
    func toZonePct(_ x: Double) -> Double {
        let raw = ((x - leftValue) / span) * 100.0
        return roundTo(max(0.0, min(100.0, raw)), 1)
    }
    let pA = toZonePct(healthyFrom)
    let pB = toZonePct(healthyTo)
    let sStart = min(pA, pB)
    let sEnd = max(pA, pB)
    let rawPin = ((value - leftValue) / span) * 100.0
    let pin = roundTo(max(2.5, min(97.5, rawPin)), 1)
    return CalibratedScaleBar(barPercent: pin, sweetSpotStartPct: sStart, sweetSpotEndPct: sEnd)
}

struct ScorecardScalars: Codable {
    var neckSustainT60Sec: Double? = nil
    var neckSustainT20Sec: Double? = nil
    var neckLossEta: Double? = nil

    var wolfDeadSpotCount: Int? = nil
    var weakestNoteT60Sec: Double? = nil
    var weakestFret: Int? = nil

    var upperLeadT60Sec: Double? = nil
    var fret19T60Sec: Double? = nil
    var upperCycleQRatio: Double? = nil
    var upperBuzzRatio: Double? = nil

    var switchBounceMs: Double? = nil
    var switchDropouts: Int? = nil

    var potWiperCrackleDbFS: Double? = nil
    var potGroundSealDbFS: Double? = nil

    var wiringType: String? = nil // "50s" | "modern" | "treble_bleed"
    var tone0RollbackTiltDb: Double? = nil
    var tone10RollbackTiltDb: Double? = nil

    var hum60DbFS: Double? = nil
    var touchBuzzDeltaDb: Double? = nil
    var groundSafe: Bool? = nil

    var pickupCutoffHz: Double? = nil
    var womanToneRhythmHz: Double? = nil
    var womanToneTrebleHz: Double? = nil

    var coverSquealRatioDb: Double? = nil
    var coverDecayMs: Double? = nil

    var detectedTuning: String? = nil
    var woundCrispnessDb: Double? = nil
    var openMedianRmsDb: Double? = nil

    var nutMaxAbsCents: Double? = nil
    var nutGCents: Double? = nil
    var nutDCents: Double? = nil
    var nutBCents: Double? = nil

    var neckMagBeatHz: Double? = nil
    var fret15T60Sec: Double? = nil

    var fretBuzzIndex: Double? = nil
    var fret12MeanIntonationCents: Double? = nil
    var fret12SpreadCents: Double? = nil
}

struct SessionScorecard: Codable {
    let ok: Bool
    let protocolVersion: Int
    let generatedAt: String
    let guitarName: String
    let controlStyle: String
    let scaleLengthInches: Double
    let detectedTuning: String
    let healthyCount: Int
    let specCount: Int
    let attentionCount: Int
    let inconclusiveCount: Int
    let scalars: ScorecardScalars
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

func scoreBenchSession(
    sessionDir: String?,
    attemptDirsArg: [String],
    outDir: String,
    guitarName: String?,
    controlStyle: String?,
    pickupSelector: String? = nil,
    knobLayout: String? = nil,
    fretCount: Int? = nil,
    scaleInches: Double?
) -> SessionScorecard {
    let fm = FileManager.default
    var attemptDirs = attemptDirsArg
    if attemptDirs.isEmpty, let sDir = sessionDir {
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
    if let ps = pickupSelector, !ps.isEmpty { ctx.pickupSelector = ps }
    if let kl = knobLayout, !kl.isEmpty { ctx.knobLayout = kl }
    if let fc = fretCount, fc >= 19 { ctx.fretCount = fc }
    if let sc = scaleInches, sc > 18.0 { ctx.scaleLengthInches = sc }
    let hw = resolveGuitarHardware(ctx)
    let has21Frets = hw.fretCount >= 21
    let scaleLenM = ctx.scaleLengthInches * 0.0254

    var resolutionsByStep: [String: StepResolutionSummary] = [:]

    // ------------------------------------------------------------------------
    // Pass 1: Resolve Open Strings (`s7_open_strings` / `4a_open_strings`) FIRST
    // ------------------------------------------------------------------------
    let specS7 = resolveStepSpec("s7_open_strings")!
    let wavsS7 = findAttemptWavs(for: specS7, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
    var openMapByAttempt: [Int: [LockedOpenString]] = [:]
    var mergedOpenSlots: [Int: CapturedNote] = [:]
    var bestS7Attempt: Int? = nil
    var bestS7Score = -1.0
    var detectedTuning = "E Standard"
    var mergedS7 = false

    for (att, path) in wavsS7 {
        var tmpCtx = ctx
        let res = validateStepWav(stepId: specS7.id, wavPath: path, context: &tmpCtx)
        if let locked = tmpCtx.openStrings {
            openMapByAttempt[att] = locked
        }
        if res.valid && res.qualityScore > bestS7Score {
            bestS7Score = res.qualityScore
            bestS7Attempt = att
            if let t = tmpCtx.tuningLabel { detectedTuning = t }
        }
        for n in res.capturedNotes {
            if let slot = n.targetSlot {
                if let cur = mergedOpenSlots[slot] {
                    if noteQualityScore(n) > noteQualityScore(cur) {
                        mergedOpenSlots[slot] = n
                        if bestS7Attempt != att { mergedS7 = true }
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
            return LockedOpenString(stringNumber: 6 - s, stringIndex: s, midi: n.midi, name: n.name, f1: n.f1, inharmonicityB: n.B, hiHarmDb: n.hiHarmDb, t60Energy: n.t60Energy, etaStruct: n.etaStruct, rmsDb: n.rmsDb)
        }
        resolutionsByStep[specS7.id] = StepResolutionSummary(
            stepId: specS7.id,
            title: specS7.title,
            attemptsFound: wavsS7.count,
            selectedAttempt: bestS7Attempt ?? wavsS7.first?.attemptNum,
            mergedAcrossAttempts: bestS7Attempt == nil || mergedS7,
            status: bestS7Attempt != nil ? "Valid" : "Merged",
            qualityScore: roundTo(max(bestS7Score, 120.0), 1),
            note: "Locked \(detectedTuning) across 6/6 open strings"
        )
    } else {
        resolutionsByStep[specS7.id] = StepResolutionSummary(
            stepId: specS7.id,
            title: specS7.title,
            attemptsFound: wavsS7.count,
            selectedAttempt: nil,
            mergedAcrossAttempts: false,
            status: "Inconclusive",
            qualityScore: 0,
            note: "Captured \(mergedOpenSlots.count)/6 open strings across \(wavsS7.count) attempt(s)"
        )
    }

    // ------------------------------------------------------------------------
    // Pass 2: Best-of-3 Selection for Single-Waveform Steps (v2 + Legacy v1)
    // ------------------------------------------------------------------------
    func selectBestAttempt(_ stepId: String, optional: Bool = false) -> (attempt: Int, path: String, res: StepValidationResult)? {
        let spec = resolveStepSpec(stepId)!
        let wavs = findAttemptWavs(for: spec, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        if wavs.isEmpty {
            if !optional {
                resolutionsByStep[spec.id] = StepResolutionSummary(stepId: spec.id, title: spec.title, attemptsFound: 0, selectedAttempt: nil, mergedAcrossAttempts: false, status: "Inconclusive", qualityScore: 0, note: "Step not recorded")
            } else {
                resolutionsByStep[spec.id] = StepResolutionSummary(stepId: spec.id, title: spec.title, attemptsFound: 0, selectedAttempt: nil, mergedAcrossAttempts: false, status: "OptionalSkipped", qualityScore: 0, note: "Not present in this session version")
            }
            return nil
        }
        var best: (Int, String, StepValidationResult)? = nil
        var lastFailNote = "No files found"
        for (att, path) in wavs {
            var subCtx = ctx
            let res = validateStepWav(stepId: spec.id, wavPath: path, context: &subCtx)
            if (spec.id == "1a_treble_t10_muted" || spec.id == "s1_shielding_safety"), res.valid {
                ctx.step1aRef = subCtx.step1aRef
                if let b1 = subCtx.step1bRef { ctx.step1bRef = b1 }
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

    // v2 steps
    let bestS1 = selectBestAttempt("s1_shielding_safety", optional: true)
    let bestS2 = selectBestAttempt("s2_pickup_scrape_t10_t0", optional: true)
    let bestS3 = selectBestAttempt("s3_treble_wiring_and_pot", optional: true)
    let bestS4 = selectBestAttempt("s4_rhythm_pot_and_bleed", optional: true)
    let bestS5 = selectBestAttempt("s5_toggle_switch", optional: true)
    let bestS6 = selectBestAttempt("s6_cover_microphonics", optional: true)
    let bestS8 = selectBestAttempt("s8_nut_postbend", optional: true)

    // Legacy v1 fallbacks (used automatically when scoring run1/run2!)
    let best1A = bestS1 == nil ? selectBestAttempt("1a_treble_t10_muted", optional: true) : nil
    let best1B = bestS1 == nil ? selectBestAttempt("1b_treble_handsoff", optional: true) : nil
    let best1C = bestS2 == nil ? selectBestAttempt("1c_treble_t0_muted", optional: true) : nil
    let best1D = bestS2 == nil ? selectBestAttempt("1d_rhythm_t10_muted", optional: true) : nil
    let best1E = bestS2 == nil ? selectBestAttempt("1e_rhythm_t0_muted", optional: true) : nil
    let best1F = bestS2 == nil ? selectBestAttempt("1f_muted_pick_scrape", optional: true) : nil
    let best2B = bestS3 == nil ? selectBestAttempt("2b_treble_vol_sweep", optional: true) : nil

    var cleanNutNotes: [CapturedNote] = []
    if let b8 = bestS8 {
        var attCtx = ctx
        if let attOpen = openMapByAttempt[b8.attempt] { attCtx.openStrings = attOpen }
        let refined = validateStepWav(stepId: "s8_nut_postbend", wavPath: b8.path, context: &attCtx)
        cleanNutNotes = refined.capturedNotes
    }

    func wavMtime(_ p: String?) -> Date? {
        guard let p = p, let attrs = try? fm.attributesOfItem(atPath: p) else { return nil }
        return attrs[.modificationDate] as? Date
    }
    let latestS7Mtime = wavsS7.compactMap { wavMtime($0.path) }.max()
    let bestS8Mtime = wavMtime(bestS8?.path)

    // ------------------------------------------------------------------------
    // Pass 3: Multi-Note Merging Across Attempts (s9/5B, s10/6A, s11, + v1 5A/5C/6B)
    // ------------------------------------------------------------------------
    func resolveMergedNotesStep(
        _ stepId: String,
        totalSlots: Int,
        minSlotsForScorecard: Int,
        preferLowerPitch: Bool = false,
        optional: Bool = false
    ) -> (notesBySlot: [Int: CapturedNote], valid: Bool, recorded: Bool) {
        let spec = resolveStepSpec(stepId)!
        let wavs = findAttemptWavs(for: spec, attemptDirs: attemptDirs, flatSessionDir: sessionDir)
        if wavs.isEmpty {
            resolutionsByStep[spec.id] = StepResolutionSummary(
                stepId: spec.id,
                title: spec.title,
                attemptsFound: 0,
                selectedAttempt: nil,
                mergedAcrossAttempts: false,
                status: optional ? "OptionalSkipped" : "Inconclusive",
                qualityScore: 0,
                note: optional ? "Not present in this session version" : "No files recorded"
            )
            return ([:], false, false)
        }
        var slots: [Int: CapturedNote] = [:]
        var slotAttemptOrigin: [Int: Int] = [:]
        var bestSingleAttempt: Int? = nil
        var bestSingleScore = -1.0
        var lastError = "No takes recorded"

        for (att, path) in wavs {
            var attCtx = ctx
            if let attOpen = openMapByAttempt[att] { attCtx.openStrings = attOpen }
            // If Nut Post-Bend (`s8_nut_postbend`) was recorded after Open Strings (`s7`) and BEFORE
            // 12th-Fret Intonation (`s9_fret12_intonation`), carry over the verified post-bend open
            // string pitches so string-bend detuning is not misattributed to bridge saddle intonation!
            if spec.id == "s9_fret12_intonation",
               !cleanNutNotes.isEmpty,
               let t8 = bestS8Mtime,
               let t9 = wavMtime(path),
               t8 < t9,
               (latestS7Mtime == nil || latestS7Mtime! <= t8),
               var updatedOpens = attCtx.openStrings {
                for nutN in cleanNutNotes {
                    if let sIdx = nutN.targetSlot, sIdx >= 0 && sIdx < updatedOpens.count {
                        updatedOpens[sIdx].f1 = nutN.f1
                    }
                }
                attCtx.openStrings = updatedOpens
            }
            let res = validateStepWav(stepId: spec.id, wavPath: path, context: &attCtx)
            if res.valid && res.qualityScore > bestSingleScore {
                bestSingleScore = res.qualityScore
                bestSingleAttempt = att
            }
            if !res.valid {
                lastError = res.retryPrompt ?? res.summaryText
            }
            for n in res.capturedNotes {
                guard let slot = n.targetSlot else { continue }
                if let cur = slots[slot] {
                    let replace: Bool
                    if preferLowerPitch {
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
        return (slots, okForScore, true)
    }

    let mergedS9  = resolveMergedNotesStep("s9_fret12_intonation", totalSlots: 6, minSlotsForScorecard: 5, preferLowerPitch: true)
    let mergedS10 = resolveMergedNotesStep("s10_mid_neck_sustain", totalSlots: 14, minSlotsForScorecard: 10)
    let mergedS11 = resolveMergedNotesStep("s11_upper_lead_and_stratitis", totalSlots: has21Frets ? 9 : 7, minSlotsForScorecard: has21Frets ? 6 : 5, optional: true)

    let merged5A  = resolveMergedNotesStep("5a_fret1_all6", totalSlots: 6, minSlotsForScorecard: 4, optional: true)
    let merged5C  = !mergedS11.recorded ? resolveMergedNotesStep("5c_fret15_neck_stratitis", totalSlots: 3, minSlotsForScorecard: 2, optional: true) : (notesBySlot: [Int: CapturedNote](), valid: false, recorded: false)
    let merged6B  = resolveMergedNotesStep("6b_d_string_chromatic_1_12", totalSlots: 12, minSlotsForScorecard: 9, optional: true)

    let orderedResolutions = ALL_BENCH_STEPS.compactMap { resolutionsByStep[$0.id] }.filter { $0.status != "OptionalSkipped" }

    // ------------------------------------------------------------------------
    // Pass 4: Synthesize Single-Metric Standardized Scorecard & Scalars
    // Every card displays ONE quantity in ONE unit with calibrated scale bounds
    // and an always-visible 2-sentence plain-English explanation.
    // ------------------------------------------------------------------------
    var metrics: [ScorecardMetric] = []
    var scalars = ScorecardScalars()

    func appendStandardMetric(
        id: String,
        group: String,
        title: String,
        measuredValue: String,
        status: String,
        typicalRangeLabel: String,
        scaleLeftLabel: String,
        scaleRightLabel: String,
        bar: CalibratedScaleBar,
        explanation: String
    ) {
        metrics.append(ScorecardMetric(
            number: metrics.count + 1,
            id: id,
            group: group,
            title: title,
            measuredValue: measuredValue,
            status: status,
            typicalRangeLabel: typicalRangeLabel,
            scaleLeftLabel: scaleLeftLabel,
            scaleRightLabel: scaleRightLabel,
            barPercent: bar.barPercent,
            sweetSpotStartPct: bar.sweetSpotStartPct,
            sweetSpotEndPct: bar.sweetSpotEndPct,
            explanation: explanation
        ))
    }

    let defaultMidBar = CalibratedScaleBar(barPercent: 50.0, sweetSpotStartPct: 40.0, sweetSpotEndPct: 100.0)

    // 1. Mid-Neck Sustain (seconds)
    if mergedS10.valid {
        let notes1to12 = (1...12).compactMap { mergedS10.notesBySlot[$0] }
        let frets1to12 = notes1to12.map { $0.t60Energy }
        let medT60 = medianVal(frets1to12)
        let medT20 = medT60 / 3.0
        let medEta = medianVal(notes1to12.map { $0.etaStruct })

        scalars.neckSustainT60Sec = roundTo(medT60, 3)
        scalars.neckSustainT20Sec = roundTo(medT20, 3)
        scalars.neckLossEta = roundTo(medEta, 6)

        let isHealthy = medT60 >= 5.0
        let bar = makeCalibratedBar(value: medT60, leftValue: 2.0, rightValue: 10.0, healthyFrom: 5.0, healthyTo: 10.0)
        let explain = isHealthy
            ? String(format: "Measures how many seconds a fretted note rings along the middle of the neck (Frets 1–12) before decaying by 60 dB. At %.2f seconds, your neck, frets, and bridge hold note energy solidly without choking out.", medT60)
            : String(format: "Measures how many seconds a fretted note rings along the middle of the neck (Frets 1–12) before decaying by 60 dB. At %.2f seconds, notes fade quicker than average—check string height, fret seating, or bridge saddle contact.", medT60)
        appendStandardMetric(
            id: "neck_sustain",
            group: "Neck & Wood Resonance",
            title: "Mid-Neck Sustain",
            measuredValue: String(format: "%.2f s", medT60),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 5.00 – 10.00 s",
            scaleLeftLabel: "2.0 s · Short",
            scaleRightLabel: "10.0 s · Long",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "neck_sustain",
            group: "Neck & Wood Resonance",
            title: "Mid-Neck Sustain",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 5.00 – 10.00 s",
            scaleLeftLabel: "2.0 s · Short",
            scaleRightLabel: "10.0 s · Long",
            bar: defaultMidBar,
            explanation: "Measures how many seconds a fretted note rings along the middle of the neck before decaying by 60 dB. Record the G-string sweep (Step 10) to measure mid-neck sustain."
        )
    }

    // 2. Lowest Fret Sustain — Dead-Spot Check (seconds)
    if mergedS10.valid {
        let allChromatic = mergedS10.notesBySlot.values.sorted { ($0.targetSlot ?? 0) < ($1.targetSlot ?? 0) }
        let wolfNotes = allChromatic.filter { $0.t60Energy < 2.2 }
        let weakest = allChromatic.min(by: { $0.t60Energy < $1.t60Energy })
        let minT = weakest?.t60Energy ?? 0.0
        let weakFret = weakest?.targetSlot ?? 12
        scalars.wolfDeadSpotCount = wolfNotes.count
        scalars.weakestNoteT60Sec = roundTo(minT, 3)
        scalars.weakestFret = weakFret

        let isHealthy = wolfNotes.isEmpty && minT >= 3.0
        let bar = makeCalibratedBar(value: minT, leftValue: 0.5, rightValue: 7.0, healthyFrom: 3.0, healthyTo: 7.0)
        let explain = isHealthy
            ? String(format: "Checks the quickest-fading single fret on the neck to catch dead spots, where neck resonance drains energy from one pitch and kills it under 2.0 seconds. Your lowest fret (Fret %d) still rang for %.2f seconds, confirming even sustain with zero dead spots.", weakFret, minT)
            : String(format: "Checks the quickest-fading single fret on the neck to catch dead spots, where neck resonance drains energy from one specific pitch. Fret %d dropped off early at %.2f seconds, pointing to a localized resonance dip or high adjacent fret.", weakFret, minT)
        appendStandardMetric(
            id: "dead_spot_check",
            group: "Neck & Wood Resonance",
            title: "Lowest Fret Sustain (Dead-Spot Check)",
            measuredValue: String(format: "%.2f s", minT),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 3.00 – 7.00 s",
            scaleLeftLabel: "0.5 s · Dead Spot",
            scaleRightLabel: "7.0 s · Even",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "dead_spot_check",
            group: "Neck & Wood Resonance",
            title: "Lowest Fret Sustain (Dead-Spot Check)",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 3.00 – 7.00 s",
            scaleLeftLabel: "0.5 s · Dead Spot",
            scaleRightLabel: "7.0 s · Even",
            bar: defaultMidBar,
            explanation: "Checks the quickest-fading single fret along the neck to catch localized dead spots. Record the G-string sweep (Step 10) to check every half-step."
        )
    }

    // 3. Upper-Fret Lead Sustain (seconds)
    let upperSlotIdxs = has21Frets ? [2, 3, 4, 6, 7, 8] : [2, 3, 5, 6]
    let fret19SlotIdxs = has21Frets ? [3, 7] : [3, 6]
    let upperLeadNotes = upperSlotIdxs.compactMap { mergedS11.notesBySlot[$0] }
    let upperSpanLbl = has21Frets ? "Frets 15–21" : "Frets 15–19"
    if mergedS11.valid && upperLeadNotes.count >= 3 {
        let medLeadT60 = medianVal(upperLeadNotes.map { $0.t60Energy })
        let fret19Notes = fret19SlotIdxs.compactMap { mergedS11.notesBySlot[$0] }
        let fret19T60 = fret19Notes.isEmpty ? medLeadT60 : medianVal(fret19Notes.map { $0.t60Energy })

        let qLead = medianVal(upperLeadNotes.map { modalVibrationCyclesQ($0) })
        let midNotes = (1...12).compactMap { mergedS10.notesBySlot[$0] }
        let qMid = midNotes.isEmpty ? qLead : medianVal(midNotes.map { modalVibrationCyclesQ($0) })
        let qRatio = qMid > 10 ? (qLead / qMid) : 1.0

        let leadBuzz = medianVal(upperLeadNotes.map { $0.buzzFlat })
        let midBuzz = midNotes.isEmpty ? 0.002 : max(0.0008, medianVal(midNotes.map { $0.buzzFlat }))
        let heelBuzzRatio = leadBuzz / midBuzz
        let heelChoked = (fret19T60 < 2.1) || (leadBuzz > 0.020 && heelBuzzRatio > 3.5)

        scalars.upperLeadT60Sec = roundTo(medLeadT60, 3)
        scalars.fret19T60Sec = roundTo(fret19T60, 3)
        scalars.upperCycleQRatio = roundTo(qRatio, 3)
        scalars.upperBuzzRatio = roundTo(heelBuzzRatio, 3)

        let isHealthy = medLeadT60 >= 2.6
        let bar = makeCalibratedBar(value: medLeadT60, leftValue: 1.0, rightValue: 6.5, healthyFrom: 2.6, healthyTo: 6.5)
        let heelNote = heelChoked
            ? String(format: " Fret 19 faded faster (%.2f seconds), so check upper-fret clearance over the neck heel.", fret19T60)
            : String(format: " Averaging %.2f seconds (%.2f seconds at Fret 19) shows solid upper-fret sustain and clean string clearance over the neck heel.", medLeadT60, fret19T60)
        let explain = isHealthy
            ? "Measures how many seconds high solo notes (\(upperSpanLbl)) ring out, where the shorter speaking string length naturally decays faster than lower frets." + heelNote
            : String(format: "Measures how many seconds high solo notes (%@) ring out over the upper fretboard. High notes faded early (%.2f seconds average, %.2f seconds at Fret 19), which usually points to low action or slightly proud frets over the neck heel.", upperSpanLbl, medLeadT60, fret19T60)
        appendStandardMetric(
            id: "upper_lead_sustain",
            group: "Neck & Wood Resonance",
            title: "Upper-Fret Lead Sustain",
            measuredValue: String(format: "%.2f s", medLeadT60),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 2.60 – 6.50 s",
            scaleLeftLabel: "1.0 s · Choked",
            scaleRightLabel: "6.5 s · Singing",
            bar: bar,
            explanation: explain
        )
    } else if merged5C.valid {
        let n5c = Array(merged5C.notesBySlot.values)
        let medT60 = medianVal(n5c.map { $0.t60Energy })
        let q15 = medianVal(n5c.map { modalVibrationCyclesQ($0) })
        let midNotes = (1...12).compactMap { mergedS10.notesBySlot[$0] }
        let qMid = midNotes.isEmpty ? q15 : medianVal(midNotes.map { modalVibrationCyclesQ($0) })
        scalars.upperLeadT60Sec = roundTo(medT60, 3)
        scalars.upperCycleQRatio = qMid > 10 ? roundTo(q15 / qMid, 3) : 1.0
        let isHealthy = medT60 >= 2.6
        let bar = makeCalibratedBar(value: medT60, leftValue: 1.0, rightValue: 6.5, healthyFrom: 2.6, healthyTo: 6.5)
        appendStandardMetric(
            id: "upper_lead_sustain",
            group: "Neck & Wood Resonance",
            title: "Upper-Fret Lead Sustain",
            measuredValue: String(format: "%.2f s", medT60),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 2.60 – 6.50 s",
            scaleLeftLabel: "1.0 s · Choked",
            scaleRightLabel: "6.5 s · Singing",
            bar: bar,
            explanation: String(format: "Measures how many seconds upper-register solo notes ring out before decaying by 60 dB. Fret-15 notes averaged %.2f seconds of sustain.", medT60)
        )
    } else {
        appendStandardMetric(
            id: "upper_lead_sustain",
            group: "Neck & Wood Resonance",
            title: "Upper-Fret Lead Sustain",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 2.60 – 6.50 s",
            scaleLeftLabel: "1.0 s · Choked",
            scaleRightLabel: "6.5 s · Singing",
            bar: defaultMidBar,
            explanation: "Measures how many seconds high solo notes ring out over the upper fretboard. Record Step 11 to measure upper-register sustain and Fret-19 clearance."
        )
    }

    // 4. Fret Buzz Level (%)
    var allBuzzSamples: [Double] = []
    if mergedS10.valid { allBuzzSamples.append(contentsOf: mergedS10.notesBySlot.values.map { $0.buzzFlat }) }
    if mergedS11.valid { allBuzzSamples.append(contentsOf: mergedS11.notesBySlot.values.map { $0.buzzFlat }) }
    if merged6B.valid  { allBuzzSamples.append(contentsOf: merged6B.notesBySlot.values.map { $0.buzzFlat }) }
    if merged5A.valid  { allBuzzSamples.append(contentsOf: merged5A.notesBySlot.values.map { $0.buzzFlat }) }
    if allBuzzSamples.isEmpty && mergedS9.valid {
        allBuzzSamples.append(contentsOf: mergedS9.notesBySlot.values.map { $0.buzzFlat })
    }
    if !allBuzzSamples.isEmpty {
        let medBuzz = medianVal(allBuzzSamples)
        let buzzPct = min(10.0, medBuzz * 100.0)
        scalars.fretBuzzIndex = roundTo(medBuzz, 5)
        let isHealthy = buzzPct <= 1.8
        let bar = makeCalibratedBar(value: buzzPct, leftValue: 4.5, rightValue: 0.0, healthyFrom: 1.8, healthyTo: 0.0)
        let explain = isHealthy
            ? String(format: "Measures high-frequency metallic fret rattle right after each fretted note is picked. At %.1f%%, your strings clear the frets cleanly without audible buzz.", buzzPct)
            : String(format: "Measures high-frequency metallic fret rattle right after each fretted note is picked. At %.1f%%, strings are grazing adjacent frets—check neck relief, action height, or high frets.", buzzPct)
        appendStandardMetric(
            id: "fret_buzz",
            group: "Neck & Wood Resonance",
            title: "Fret Buzz Level",
            measuredValue: String(format: "%.1f%%", buzzPct),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 0.0 – 1.8%",
            scaleLeftLabel: "4.5% · Buzzing",
            scaleRightLabel: "0.0% · Clean",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "fret_buzz",
            group: "Neck & Wood Resonance",
            title: "Fret Buzz Level",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 0.0 – 1.8%",
            scaleLeftLabel: "4.5% · Buzzing",
            scaleRightLabel: "0.0% · Clean",
            bar: defaultMidBar,
            explanation: "Measures high-frequency metallic fret rattle right after each fretted note is picked. Record fretted note steps (Steps 9–11) to check fret clearance."
        )
    }

    // 5. Pickup Selector Switch Bounce (ms)
    if let b5 = bestS5 {
        let sw = analyzeToggleSwitchStep(loadWavFloat32(b5.path))
        scalars.switchBounceMs = roundTo(sw.medianActiveChatterMs, 3)
        scalars.switchDropouts = sw.severeDropouts
        let isHealthy = sw.medianActiveChatterMs <= 2.5 && sw.severeDropouts == 0
        let plotVal = sw.severeDropouts > 0 ? max(sw.medianActiveChatterMs, 5.5) : sw.medianActiveChatterMs
        let bar = makeCalibratedBar(value: plotVal, leftValue: 8.0, rightValue: 0.0, healthyFrom: 2.5, healthyTo: 0.0)
        let explain: String
        if isHealthy {
            explain = String(format: "Measures how many milliseconds the metal blades inside your pickup switch chatter before making solid contact. Settling in %.2f ms with zero dropouts confirms clean, oxidation-free switch contacts.", sw.medianActiveChatterMs)
        } else if sw.severeDropouts > 0 {
            explain = String(format: "Measures how fast the metal blades inside your pickup switch make solid contact. Detected %d signal dropout(s) and %.2f ms of chatter—cleaning or replacing the switch will prevent volume cuts.", sw.severeDropouts, sw.medianActiveChatterMs)
        } else {
            explain = String(format: "Measures how many milliseconds the metal blades inside your pickup switch chatter before making solid contact. At %.2f ms, the contacts show mild oxidation and would benefit from electronic contact cleaner.", sw.medianActiveChatterMs)
        }
        appendStandardMetric(
            id: "toggle_switch_health",
            group: "Electronics & Contact Health",
            title: "Pickup Selector Bounce",
            measuredValue: String(format: "%.2f ms", sw.medianActiveChatterMs),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 0.00 – 2.50 ms",
            scaleLeftLabel: "8.0 ms · Dirty",
            scaleRightLabel: "0.0 ms · Clean",
            bar: bar,
            explanation: explain
        )
    } else if hw.pickupSelector == "single_pickup" {
        scalars.switchDropouts = 0
        scalars.switchBounceMs = 0.0
        let bar = makeCalibratedBar(value: 0.0, leftValue: 8.0, rightValue: 0.0, healthyFrom: 2.5, healthyTo: 0.0)
        appendStandardMetric(
            id: "toggle_switch_health",
            group: "Electronics & Contact Health",
            title: "Pickup Selector Bounce",
            measuredValue: "0.00 ms",
            status: "Healthy",
            typicalRangeLabel: "Healthy: 0.00 – 2.50 ms",
            scaleLeftLabel: "8.0 ms · Dirty",
            scaleRightLabel: "0.0 ms · Clean",
            bar: bar,
            explanation: "Measures switch contact chatter in the pickup selector circuit. Your single-pickup guitar wires the pickup directly without a selector switch, giving zero switch bounce or dropout risk."
        )
    } else {
        appendStandardMetric(
            id: "toggle_switch_health",
            group: "Electronics & Contact Health",
            title: "Pickup Selector Bounce",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 0.00 – 2.50 ms",
            scaleLeftLabel: "8.0 ms · Dirty",
            scaleRightLabel: "0.0 ms · Clean",
            bar: defaultMidBar,
            explanation: "Measures how many milliseconds the metal contacts inside your pickup switch chatter when flipped. Record Step 5 to check switch health."
        )
    }

    // 6. Volume Knob Noise (dBFS)
    let potTreble = (bestS3 ?? best2B) != nil ? analyzePotStep(loadWavFloat32((bestS3 ?? best2B)!.path)) : nil
    let potRhythm = bestS4 != nil ? analyzePotStep(loadWavFloat32(bestS4!.path)) : nil
    if potTreble != nil || potRhythm != nil {
        let pots = [potTreble, potRhythm].compactMap { $0 }
        let avgCrackle = pots.reduce(0.0) { $0 + $1.mutedWiperCrackleDbFS } / Double(pots.count)
        let avgSeal = pots.reduce(0.0) { $0 + $1.groundSealDbFS } / Double(pots.count)
        let worstCrackle = pots.map { $0.mutedWiperCrackleDbFS }.max() ?? avgCrackle
        let worstSeal = pots.map { $0.groundSealDbFS }.max() ?? avgSeal
        scalars.potWiperCrackleDbFS = roundTo(avgCrackle, 2)
        scalars.potGroundSealDbFS = roundTo(avgSeal, 2)

        let isHealthy = worstCrackle <= -76.0 && worstSeal <= -108.0
        let plotVal = worstSeal > -108.0 ? max(worstCrackle, -66.0) : worstCrackle
        let bar = makeCalibratedBar(value: plotVal, leftValue: -50.0, rightValue: -110.0, healthyFrom: -76.0, healthyTo: -110.0)
        let explain: String
        if isHealthy {
            explain = String(format: "Measures scratchy static from the internal wiper track while turning your Volume controls from 10 down to 0 and back. Staying down at %.1f dBFS with full silence at zero confirms clean, quiet volume pots.", worstCrackle)
        } else if worstSeal > -108.0 {
            explain = String(format: "Measures Volume control track noise and shutoff when turned all the way down to 0. Signal did not mute completely at zero (%.1f dBFS), which points to a loose ground-lug solder joint on a Volume pot.", worstSeal)
        } else {
            explain = String(format: "Measures scratchy static from the internal wiper track while turning your Volume controls. Noise reached %.1f dBFS during the sweep, meaning dust or wear on a Volume pot track needs contact cleaner.", worstCrackle)
        }
        appendStandardMetric(
            id: "volume_pot_health",
            group: "Electronics & Contact Health",
            title: "Volume Knob Noise",
            measuredValue: String(format: "%.1f dBFS", worstCrackle),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: -110 to -76 dBFS",
            scaleLeftLabel: "-50 dBFS · Scratchy",
            scaleRightLabel: "-110 dBFS · Silent",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "volume_pot_health",
            group: "Electronics & Contact Health",
            title: "Volume Knob Noise",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: -110 to -76 dBFS",
            scaleLeftLabel: "-50 dBFS · Scratchy",
            scaleRightLabel: "-110 dBFS · Silent",
            bar: defaultMidBar,
            explanation: "Measures scratchy static from the internal wiper track while sweeping your Volume controls. Record Steps 3–4 to check Volume pot health."
        )
    }

    // 7. Volume Roll-Back Treble Shift (dB) — Modern vs. '50s Wiring
    let potS3Tone0 = bestS3 != nil ? analyzePotStep(loadWavFloat32(bestS3!.path)) : nil
    let potTone10  = potRhythm ?? (best2B != nil ? analyzePotStep(loadWavFloat32(best2B!.path)) : nil)
    if potS3Tone0 != nil || potTone10 != nil {
        let hasTrebleBleed = (potTone10?.trebleAtMinus6dB ?? -99.0) >= -2.2
        var wiringCode = "modern"
        let shiftDb: Double
        let bar: CalibratedScaleBar
        let rangeLbl: String
        let leftLbl: String
        let rightLbl: String

        if let p0 = potS3Tone0 {
            let is50s = p0.tone0RollbackTiltDeltaDb >= 2.8
            scalars.tone0RollbackTiltDb = roundTo(p0.tone0RollbackTiltDeltaDb, 2)
            wiringCode = hasTrebleBleed ? "treble_bleed" : (is50s ? "50s" : "modern")
            shiftDb = p0.tone0RollbackTiltDeltaDb
            if wiringCode == "modern" {
                bar = makeCalibratedBar(value: shiftDb, leftValue: -9.0, rightValue: 9.0, healthyFrom: -8.5, healthyTo: 2.5)
                rangeLbl = "Modern range: -8.5 to +2.5 dB"
            } else {
                bar = makeCalibratedBar(value: shiftDb, leftValue: -9.0, rightValue: 9.0, healthyFrom: 2.8, healthyTo: 9.0)
                rangeLbl = "'50s / Bleed range: +2.8 to +9.0 dB"
            }
            leftLbl = "-9 dB · Modern"
            rightLbl = "+9 dB · '50s Wiring"
        } else {
            let t10Val = potTone10!.trebleAtMinus6dB
            wiringCode = hasTrebleBleed ? "treble_bleed" : (t10Val >= -8.5 ? "50s" : "modern")
            shiftDb = t10Val
            if wiringCode == "modern" {
                bar = makeCalibratedBar(value: shiftDb, leftValue: -16.0, rightValue: 2.0, healthyFrom: -15.5, healthyTo: -8.6)
                rangeLbl = "Modern range: -15.5 to -8.6 dB"
            } else {
                bar = makeCalibratedBar(value: shiftDb, leftValue: -16.0, rightValue: 2.0, healthyFrom: -8.5, healthyTo: 2.0)
                rangeLbl = "'50s / Bleed range: -8.5 to +2.0 dB"
            }
            leftLbl = "-16 dB · Modern"
            rightLbl = "+2 dB · Treble-Bleed"
        }
        if let p10 = potTone10 {
            scalars.tone10RollbackTiltDb = roundTo(p10.trebleAtMinus6dB, 2)
        }
        scalars.wiringType = wiringCode

        let t10Tilt = potTone10?.trebleAtMinus6dB ?? -10.0
        let swappedLugsFault = t10Tilt < -17.0
        let oversizedBleedFault = t10Tilt > 4.5
        let isWiringFault = swappedLugsFault || oversizedBleedFault

        let explain: String
        if swappedLugsFault {
            explain = String(format: "Measures how treble changes as you roll Volume down, checking both wiring style and lug wiring order. Treble collapsed by %.1f dB on slight rollback, which points to swapped Volume pot lugs (pickup wired to the center wiper instead of outer Lug 1).", t10Tilt)
        } else if oversizedBleedFault {
            explain = String(format: "Measures how treble changes as you roll Volume down, checking both wiring style and capacitor sizing. Treble jumped %+.1f dB brighter at Tone 10, indicating an oversized or undamped treble-bleed capacitor.", t10Tilt)
        } else {
            switch wiringCode {
            case "50s":
                explain = String(format: "Measures how treble changes as you roll Volume down, which identifies your control wiring style. Your %+.1f dB shift matches 1950s Vintage Wiring, keeping rolled-back volumes clearer and more open.", shiftDb)
            case "treble_bleed":
                explain = String(format: "Measures how treble changes as you roll Volume down, which identifies your control wiring style. Your %+.1f dB reading matches a Treble-Bleed circuit across the Volume pot that preserves highs as you turn down.", shiftDb)
            default:
                explain = String(format: "Measures how treble changes as you roll Volume down, which identifies your control wiring style. Your %+.1f dB shift matches Modern Standard Wiring—identical to '50s wiring at full Volume 10, with a smoother, darker roll-off when turning Volume down.", shiftDb)
            }
        }
        appendStandardMetric(
            id: "volume_rollback_wiring",
            group: "Electronics & Contact Health",
            title: "Volume Roll-Back Treble Shift",
            measuredValue: String(format: "%+.1f dB", shiftDb),
            status: isWiringFault ? "Attention" : "Spec",
            typicalRangeLabel: rangeLbl,
            scaleLeftLabel: leftLbl,
            scaleRightLabel: rightLbl,
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "volume_rollback_wiring",
            group: "Electronics & Contact Health",
            title: "Volume Roll-Back Treble Shift",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Modern: -9 to +2.5 dB · '50s: +3 to +9 dB",
            scaleLeftLabel: "-9 dB · Modern",
            scaleRightLabel: "+9 dB · '50s Wiring",
            bar: defaultMidBar,
            explanation: "Measures how treble changes when rolling Volume down to identify Modern versus 1950s control wiring. Record Steps 3–4 to classify your guitar's wiring."
        )
    }

    // 8 & 9. 60 Hz Hum Floor (dBFS) AND String-Touch Buzz Drop (dB) — two separate single-value cards!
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
                if bestPair == nil || sc > bestPair!.score { bestPair = (sc, pA, pB) }
            }
        }
        return bestPair.map { ($0.pA, $0.pB) }
    }

    var qHandsOn: QuietAnalysis? = nil
    var qHandsOff: QuietAnalysis? = nil
    if let b1 = bestS1 {
        let x1 = loadWavFloat32(b1.path)
        let off0 = Int(0.20 * TARGET_SR), off1 = min(x1.count, Int(3.30 * TARGET_SR))
        let on0  = Int(4.10 * TARGET_SR), on1  = min(x1.count, Int(7.30 * TARGET_SR))
        qHandsOff = analyzeQuietStep(Array(x1[off0..<off1]), minHz: 1800, maxHz: 5200, quietCeilDb: -86.0)
        qHandsOn  = analyzeQuietStep(Array(x1[on0..<on1]), minHz: 1800, maxHz: 5200, quietCeilDb: -86.0)
    } else if let b1a = best1A, let b1b = best1B {
        let pair1AB = selectMatchedQuietPair("1a_treble_t10_muted", "1b_treble_handsoff") ?? (b1a.path, b1b.path)
        qHandsOn  = analyzeQuietStep(loadWavFloat32(pair1AB.0), minHz: 1800, maxHz: 5200)
        qHandsOff = analyzeQuietStep(loadWavFloat32(pair1AB.1), minHz: 1800, maxHz: 5200)
    }

    if let qOn = qHandsOn, let qOff = qHandsOff {
        let touchBuzzDelta = qOn.buzz180_900Db - qOff.buzz180_900Db
        var isGroundSafe = true
        if touchBuzzDelta > 3.0 {
            isGroundSafe = false
        } else if abs(touchBuzzDelta) < 0.8 && qOff.buzz180_900Db > -106.0 {
            isGroundSafe = false
        }
        scalars.hum60DbFS = roundTo(qOn.hum60Db, 2)
        scalars.touchBuzzDeltaDb = roundTo(touchBuzzDelta, 2)
        scalars.groundSafe = isGroundSafe

        // Card 8: 60 Hz Hum Floor (dBFS)
        let humHealthy = qOn.hum60Db <= -96.0
        let humBar = makeCalibratedBar(value: qOn.hum60Db, leftValue: -75.0, rightValue: -120.0, healthyFrom: -96.0, healthyTo: -120.0)
        let humExplain = humHealthy
            ? String(format: "Measures steady 60 Hz power-line hum from your pickups and control cavity while your hand rests on the strings. At %.1f dBFS, your hum floor is very quiet and won't turn into loud buzz under high amp gain.", qOn.hum60Db)
            : String(format: "Measures steady 60 Hz power-line hum from your pickups and control cavity while your hand rests on the strings. At %.1f dBFS, ambient hum is elevated—common with single-coil pickups or sitting near a power supply.", qOn.hum60Db)
        appendStandardMetric(
            id: "hum_floor",
            group: "Electronics & Contact Health",
            title: "60 Hz Hum Floor",
            measuredValue: String(format: "%.1f dBFS", qOn.hum60Db),
            status: humHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: -120 to -96 dBFS",
            scaleLeftLabel: "-75 dBFS · Hummy",
            scaleRightLabel: "-120 dBFS · Quiet",
            bar: humBar,
            explanation: humExplain
        )

        // Card 9: Bridge Ground-Wire Drop (dB)
        let gPlot = (isGroundSafe && touchBuzzDelta > -0.8) ? -1.2 : touchBuzzDelta
        let groundBar = makeCalibratedBar(value: gPlot, leftValue: 5.0, rightValue: -15.0, healthyFrom: -0.8, healthyTo: -15.0)
        let groundExplain: String
        if isGroundSafe {
            groundExplain = String(format: "Measures how much electrical buzz drops the instant your hand touches the metal strings compared to hands off. A %+.1f dB drop confirms your bridge ground wire and output jack polarity are wired safely.", touchBuzzDelta)
        } else if touchBuzzDelta > 3.0 {
            groundExplain = String(format: "Measures how electrical buzz changes when your hand touches the metal strings. Buzz jumped louder by %+.1f dB on touch, warning that hot and ground leads at the output jack may be reversed.", touchBuzzDelta)
        } else {
            groundExplain = String(format: "Measures how electrical buzz changes when your hand touches the metal strings. Almost no drop on touch (%+.1f dB) suggests the ground wire to your bridge or tailpiece stud may be disconnected.", touchBuzzDelta)
        }
        appendStandardMetric(
            id: "hum_shielding_ground",
            group: "Electronics & Contact Health",
            title: "Bridge Ground-Wire Drop",
            measuredValue: String(format: "%+.1f dB", touchBuzzDelta),
            status: isGroundSafe ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: -15.0 to -0.8 dB",
            scaleLeftLabel: "+5 dB · Ungrounded",
            scaleRightLabel: "-15 dB · Grounded",
            bar: groundBar,
            explanation: groundExplain
        )
    } else {
        appendStandardMetric(
            id: "hum_floor",
            group: "Electronics & Contact Health",
            title: "60 Hz Hum Floor",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: -120 to -96 dBFS",
            scaleLeftLabel: "-75 dBFS · Hummy",
            scaleRightLabel: "-120 dBFS · Quiet",
            bar: defaultMidBar,
            explanation: "Measures steady 60 Hz power-line hum while your hand rests on the strings. Record Step 1 to measure your guitar's hum floor."
        )
        appendStandardMetric(
            id: "hum_shielding_ground",
            group: "Electronics & Contact Health",
            title: "Bridge Ground-Wire Drop",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: -15.0 to -0.8 dB",
            scaleLeftLabel: "+5 dB · Ungrounded",
            scaleRightLabel: "-15 dB · Grounded",
            bar: defaultMidBar,
            explanation: "Measures how much electrical buzz drops when your hand touches the strings to verify bridge grounding. Record Step 1 to check ground safety."
        )
    }

    // 10 & 11. Pickup Treble Peak (kHz) AND Tone-Zero Peak (Hz) — two separate single-value cards!
    var measuredF0Hz: Double? = nil
    var measuredWomanHz: Double? = nil
    if let b2 = bestS2 {
        let ds = analyzeDualTonePickScrape(loadWavFloat32(b2.path))
        if ds.loadedF0Hz > 900 {
            measuredF0Hz = ds.loadedF0Hz
            scalars.pickupCutoffHz = roundTo(ds.loadedF0Hz, 1)
        }
        if hw.knobLayout != "1v0t" && ds.womanToneHz > 80 {
            measuredWomanHz = ds.womanToneHz
            scalars.womanToneTrebleHz = roundTo(ds.womanToneHz, 1)
        }
    } else {
        if let b1f = best1F {
            let ds = analyzeDualTonePickScrape(loadWavFloat32(b1f.path))
            if ds.loadedF0Hz > 1200 {
                measuredF0Hz = ds.loadedF0Hz
                scalars.pickupCutoffHz = roundTo(ds.loadedF0Hz, 1)
            }
        }
        var peaks: [Double] = []
        if let b1d = best1D, let b1e = best1E {
            let pairDE = selectMatchedQuietPair("1d_rhythm_t10_muted", "1e_rhythm_t0_muted") ?? (b1d.path, b1e.path)
            let q10 = analyzeQuietStep(loadWavFloat32(pairDE.0), minHz: 1800, maxHz: 5200)
            let q0  = analyzeQuietStep(loadWavFloat32(pairDE.1), minHz: 255, maxHz: 750)
            let fw = q0.rawRiseDb >= 6.0 ? q0.rawPeakHz : computeWomanTonePeak(t10: q10, t0: q0)
            scalars.womanToneRhythmHz = roundTo(fw, 1)
            peaks.append(fw)
        }
        if let b1a = best1A, let b1c = best1C {
            let pairAC = selectMatchedQuietPair("1a_treble_t10_muted", "1c_treble_t0_muted") ?? (b1a.path, b1c.path)
            let q10 = analyzeQuietStep(loadWavFloat32(pairAC.0), minHz: 1800, maxHz: 5200)
            let q0  = analyzeQuietStep(loadWavFloat32(pairAC.1), minHz: 255, maxHz: 750)
            let fw = computeWomanTonePeak(t10: q10, t0: q0)
            scalars.womanToneTrebleHz = roundTo(fw, 1)
            peaks.append(fw)
        }
        if !peaks.isEmpty {
            measuredWomanHz = peaks.reduce(0.0, +) / Double(peaks.count)
        }
    }

    // Card 10: Pickup Treble Peak (Tone at 10) in kHz — Guitar Spec (flags Attention only if < 1.45 kHz coil/load fault)
    if let f0Hz = measuredF0Hz {
        let f0Khz = f0Hz / 1000.0
        let f0Ok = f0Khz >= 1.45 && f0Khz <= 5.20
        let f0Bar = makeCalibratedBar(value: f0Khz, leftValue: 1.20, rightValue: 5.20, healthyFrom: 1.45, healthyTo: 5.00)
        let f0Explain = f0Ok
            ? String(format: "Measures the natural treble resonant peak of your pickup loaded by your guitar's pots and cable. Peaking at %.2f kHz defines your pickup's voice—humbuckers typically sit around 2.0–2.8 kHz while single-coils sit brighter around 3.2–4.5 kHz.", f0Khz)
            : String(format: "Measures the natural treble resonant peak of your pickup loaded by your guitar's pots and cable. An unusually low %.2f kHz peak suggests heavy capacitive cable loading, wrong pot values, or a partially shorted coil.", f0Khz)
        appendStandardMetric(
            id: "pickup_resonance",
            group: "Electronics & Contact Health",
            title: "Pickup Treble Peak (Tone at 10)",
            measuredValue: String(format: "%.2f kHz", f0Khz),
            status: f0Ok ? "Spec" : "Attention",
            typicalRangeLabel: "Spec: 1.50 – 5.00 kHz",
            scaleLeftLabel: "1.2 kHz · Warm",
            scaleRightLabel: "5.2 kHz · Bright",
            bar: f0Bar,
            explanation: f0Explain
        )
    } else {
        appendStandardMetric(
            id: "pickup_resonance",
            group: "Electronics & Contact Health",
            title: "Pickup Treble Peak (Tone at 10)",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Spec: 1.50 – 5.00 kHz",
            scaleLeftLabel: "1.2 kHz · Warm",
            scaleRightLabel: "5.2 kHz · Bright",
            bar: defaultMidBar,
            explanation: "Measures the natural treble resonant peak of your pickup loaded by your guitar's pots and cable. Record Step 2 to measure your pickup's treble peak."
        )
    }

    // Card 11: Tone-Zero Peak ("Woman Tone") in Hz — Guitar Spec (flags Attention only if tone cap fails to engage)
    if hw.knobLayout != "1v0t" {
        if let womanHz = measuredWomanHz {
            let wOk = womanHz >= 170.0 && womanHz <= 620.0
            let wBar = makeCalibratedBar(value: womanHz, leftValue: 130.0, rightValue: 680.0, healthyFrom: 170.0, healthyTo: 620.0)
            let wExplain = wOk
                ? String(format: "Measures the warm midrange resonant peak set by your pickup inductance and tone capacitor when Tone is at 0. Peaking at %.0f Hz is normal for a working tone circuit (0.022 µF typically sits higher than 0.047 µF).", womanHz)
                : String(format: "Measures the resonant peak set by your tone capacitor when Tone is rolled to 0. A reading of %.0f Hz falls outside normal capacitor values—check for a cold solder joint on the tone capacitor or tone pot ground.", womanHz)
            appendStandardMetric(
                id: "tone_zero_woman_tone",
                group: "Electronics & Contact Health",
                title: "Tone-Zero Peak (\"Woman Tone\")",
                measuredValue: String(format: "%.0f Hz", womanHz),
                status: wOk ? "Spec" : "Attention",
                typicalRangeLabel: "Spec: 170 – 620 Hz",
                scaleLeftLabel: "130 Hz · 0.047 µF",
                scaleRightLabel: "680 Hz · 0.015 µF",
                bar: wBar,
                explanation: wExplain
            )
        } else {
            appendStandardMetric(
                id: "tone_zero_woman_tone",
                group: "Electronics & Contact Health",
                title: "Tone-Zero Peak (\"Woman Tone\")",
                measuredValue: "Not Measured",
                status: "Inconclusive",
                typicalRangeLabel: "Spec: 170 – 620 Hz",
                scaleLeftLabel: "130 Hz · 0.047 µF",
                scaleRightLabel: "680 Hz · 0.015 µF",
                bar: defaultMidBar,
                explanation: "Measures the warm midrange resonant peak created by your tone capacitor when Tone is rolled to 0. Record Step 2 to measure your tone capacitor circuit."
            )
        }
    }

    // 12. Pickup Microphonic Squeal (dB)
    if let b6 = bestS6 {
        let mic = analyzeMicrophonicsStep(loadWavFloat32(b6.path), scaleLenM: scaleLenM)
        scalars.coverSquealRatioDb = roundTo(mic.squealRatioDb, 2)
        scalars.coverDecayMs = roundTo(mic.decay20dBMs, 1)
        let isHealthy = mic.squealRatioDb <= -26.0 && mic.decay20dBMs <= 140.0
        let plotVal = (!isHealthy && mic.squealRatioDb <= -26.0) ? -23.0 : mic.squealRatioDb
        let bar = makeCalibratedBar(value: plotVal, leftValue: -12.0, rightValue: -48.0, healthyFrom: -26.0, healthyTo: -48.0)
        let explain = isHealthy
            ? String(format: "Measures high-pitched metallic pickup ringing relative to low body thump when you tap each pickup with your pick. At %.1f dB, your coils and covers are well damped and won't whistle into microphonic squeal under high amp gain.", mic.squealRatioDb)
            : String(format: "Measures high-pitched metallic pickup ringing relative to low body thump when tapped. At %.1f dB, a loose cover or unpotted coil is ringing and may squeal at high stage volume or heavy distortion.", mic.squealRatioDb)
        appendStandardMetric(
            id: "pickup_microphonics",
            group: "Electronics & Contact Health",
            title: "Pickup Microphonic Squeal",
            measuredValue: String(format: "%.1f dB", mic.squealRatioDb),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: -48.0 to -26.0 dB",
            scaleLeftLabel: "-12 dB · Ringing",
            scaleRightLabel: "-48 dB · Potted",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "pickup_microphonics",
            group: "Electronics & Contact Health",
            title: "Pickup Microphonic Squeal",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: -48.0 to -26.0 dB",
            scaleLeftLabel: "-12 dB · Ringing",
            scaleRightLabel: "-48 dB · Potted",
            bar: defaultMidBar,
            explanation: "Measures high-pitched metallic pickup ringing relative to low body thump when tapped. Record Step 6 to check microphonic squeal resistance."
        )
    }

    // 13. Wound-String Brightness (Health, dB)
    if let opens = ctx.openStrings, opens.count == 6 {
        let lowCrisp = opens[0].hiHarmDb
        let medOpenRms = medianVal(opens.map { $0.rmsDb })
        scalars.detectedTuning = detectedTuning
        scalars.woundCrispnessDb = roundTo(lowCrisp, 2)
        scalars.openMedianRmsDb = roundTo(medOpenRms, 2)

        let isHealthy = lowCrisp >= -17.5
        let bar = makeCalibratedBar(value: lowCrisp, leftValue: -28.0, rightValue: -4.0, healthyFrom: -17.5, healthyTo: -4.0)
        let explain = isHealthy
            ? String(format: "Measures the strength of upper harmonics on your low wound 6th string relative to its fundamental note. At %.1f dB, your wound strings still have fresh harmonic bite rather than worn-out dullness.", lowCrisp)
            : String(format: "Measures the strength of upper harmonics on your low wound 6th string relative to its fundamental note. At %.1f dB, the wound strings have lost high-harmonic snap—putting on fresh strings will restore clarity before adjusting amp EQ.", lowCrisp)
        appendStandardMetric(
            id: "wound_string_brightness",
            group: "Strings, Nut & Setup",
            title: "Wound-String Brightness",
            measuredValue: String(format: "%.1f dB", lowCrisp),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: -17.5 to -4.0 dB",
            scaleLeftLabel: "-28 dB · Dull",
            scaleRightLabel: "-4 dB · Crisp",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "wound_string_brightness",
            group: "Strings, Nut & Setup",
            title: "Wound-String Brightness",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: -17.5 to -4.0 dB",
            scaleLeftLabel: "-28 dB · Dull",
            scaleRightLabel: "-4 dB · Crisp",
            bar: defaultMidBar,
            explanation: "Measures upper-harmonic brightness on your low wound 6th string to tell fresh strings apart from dull ones. Record Step 7 to measure string brightness."
        )
    }

    // 14. Nut Post-Bend Return (cents)
    if !cleanNutNotes.isEmpty {
        let sortedBySlot = cleanNutNotes.sorted { ($0.targetSlot ?? 0) > ($1.targetSlot ?? 0) }
        var worstStringName = "G"
        var maxAbs = 0.0
        for n in sortedBySlot {
            let v = roundTo(abs(n.centsOffset ?? 0), 2)
            let sLbl = (n.targetSlot == 2) ? "D" : ((n.targetSlot == 3) ? "G" : "B")
            if v >= maxAbs {
                maxAbs = v
                worstStringName = sLbl
            }
            if n.targetSlot == 2 { scalars.nutDCents = v }
            else if n.targetSlot == 3 { scalars.nutGCents = v }
            else if n.targetSlot == 4 { scalars.nutBCents = v }
        }
        scalars.nutMaxAbsCents = roundTo(maxAbs, 2)

        let isHealthy = maxAbs <= 4.0
        let bar = makeCalibratedBar(value: maxAbs, leftValue: 14.0, rightValue: 0.0, healthyFrom: 4.0, healthyTo: 0.0)
        let explain = isHealthy
            ? String(format: "Measures the largest tuning error (in cents, or hundredths of a semitone) left on an open string after releasing a full-step bend. Returning within %.1f cents confirms your nut slots let the strings glide back to pitch smoothly.", maxAbs)
            : String(format: "Measures the largest tuning error (in cents, or hundredths of a semitone) left on an open string after releasing a full-step bend. Your %@ string stayed %.1f cents off pitch after bending, meaning that nut slot is pinching the string and needs nut lubricant or light slot polishing.", worstStringName, maxAbs)
        appendStandardMetric(
            id: "nut_slot_pinching",
            group: "Strings, Nut & Setup",
            title: "Nut Post-Bend Return",
            measuredValue: String(format: "%.1f cents", maxAbs),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 0.0 – 4.0 cents",
            scaleLeftLabel: "14 c · Pinching",
            scaleRightLabel: "0 c · Smooth",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "nut_slot_pinching",
            group: "Strings, Nut & Setup",
            title: "Nut Post-Bend Return",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 0.0 – 4.0 cents",
            scaleLeftLabel: "14 c · Pinching",
            scaleRightLabel: "0 c · Smooth",
            bar: defaultMidBar,
            explanation: "Measures how many cents an open string stays out of tune after releasing a full-step bend. Record Step 9 to check for nut slot friction."
        )
    }

    // 15. Neck-Pickup Magnetic Pull (Hz)
    let stratSlotIdxs = has21Frets ? [0, 1, 5] : [0, 1, 4]
    let stratNotesS11 = stratSlotIdxs.compactMap { mergedS11.notesBySlot[$0] }
    let stratNotes: [CapturedNote] = stratNotesS11.count >= 2 ? stratNotesS11 : (merged5C.valid ? Array(merged5C.notesBySlot.values) : [])
    if stratNotes.count >= 2 {
        let medBeat = medianVal(stratNotes.map { $0.polBeatHz })
        let meanT60 = stratNotes.reduce(0.0) { $0 + $1.t60Energy } / Double(stratNotes.count)
        scalars.neckMagBeatHz = roundTo(medBeat, 2)
        scalars.fret15T60Sec = roundTo(meanT60, 3)

        let isHealthy = medBeat <= 2.8 && meanT60 >= 2.8
        let plotVal = (!isHealthy && medBeat <= 2.8) ? 3.3 : medBeat
        let bar = makeCalibratedBar(value: plotVal, leftValue: 6.0, rightValue: 0.0, healthyFrom: 2.8, healthyTo: 0.0)
        let explain = isHealthy
            ? String(format: "Measures out-of-tune warble (in beats per second) at Fret 15 caused by the neck pickup magnet pulling on the vibrating string. At %.2f Hz, your neck pickup has plenty of string clearance so high notes ring pure.", medBeat)
            : String(format: "Measures out-of-tune warble (in beats per second) at Fret 15 caused by the neck pickup magnet pulling on the vibrating string. Warbling at %.2f Hz indicates the neck pickup sits too close to the strings and should be lowered slightly.", medBeat)
        appendStandardMetric(
            id: "neck_magnetic_pull",
            group: "Strings, Nut & Setup",
            title: "Neck-Pickup Magnetic Pull",
            measuredValue: String(format: "%.2f Hz", medBeat),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 0.00 – 2.80 Hz",
            scaleLeftLabel: "6.0 Hz · Warbling",
            scaleRightLabel: "0.0 Hz · Clear",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "neck_magnetic_pull",
            group: "Strings, Nut & Setup",
            title: "Neck-Pickup Magnetic Pull",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 0.00 – 2.80 Hz",
            scaleLeftLabel: "6.0 Hz · Warbling",
            scaleRightLabel: "0.0 Hz · Clear",
            bar: defaultMidBar,
            explanation: "Measures out-of-tune warble on high notes caused by the neck pickup magnet pulling too close to the strings. Record Step 11 to check pickup clearance."
        )
    }

    // 16. 12th-Fret Intonation Error (cents — largest single-string error across all 6 strings)
    if mergedS9.valid {
        let notes12 = (0..<6).compactMap { mergedS9.notesBySlot[$0] }
        let rawMeanSigned = notes12.reduce(0.0) { $0 + ($1.centsOffset ?? 0) } / Double(max(1, notes12.count))
        let meanSigned = abs(rawMeanSigned) < 0.05 ? 0.0 : rawMeanSigned
        let meanAbs = notes12.reduce(0.0) { $0 + abs($1.centsOffset ?? 0) } / Double(max(1, notes12.count))
        let cVals = notes12.compactMap { $0.centsOffset }
        let spreadCents = (cVals.max() ?? 0.0) - (cVals.min() ?? 0.0)
        scalars.fret12MeanIntonationCents = roundTo(meanSigned, 2)
        scalars.fret12SpreadCents = roundTo(spreadCents, 2)

        let worstNote = notes12.max(by: { abs($0.centsOffset ?? 0) < abs($1.centsOffset ?? 0) })
        let worstAbs = abs(worstNote?.centsOffset ?? 0)
        let worstSigned = worstNote?.centsOffset ?? 0
        let worstStr = STRING_ORDINALS[worstNote?.targetSlot ?? 3]

        let isHealthy = worstAbs <= 8.0
        let bar = makeCalibratedBar(value: worstAbs, leftValue: 18.0, rightValue: 0.0, healthyFrom: 8.0, healthyTo: 0.0)
        let dirWord = worstSigned >= 0 ? "sharp" : "flat"
        let explain = isHealthy
            ? String(format: "Measures the largest pitch error among all 6 strings at the 12th fret compared to an exact octave above each open string (0 cents is exact). Even your furthest string (%@) stayed within %.1f cents (6-string average: %.1f cents), keeping chords in tune up the neck.", worstStr, worstAbs, meanAbs)
            : String(format: "Measures the largest pitch error among all 6 strings at the 12th fret compared to an exact octave above each open string (0 cents is exact). Your %@ string was %.1f cents %@ at the 12th fret (6-string average: %.1f cents)—re-check open tuning and adjust that bridge saddle.", worstStr, worstAbs, dirWord, meanAbs)
        appendStandardMetric(
            id: "fret_clearance_intonation",
            group: "Strings, Nut & Setup",
            title: "12th-Fret Intonation Error",
            measuredValue: String(format: "%.1f cents", worstAbs),
            status: isHealthy ? "Healthy" : "Attention",
            typicalRangeLabel: "Healthy: 0.0 – 8.0 cents",
            scaleLeftLabel: "18 c · Off",
            scaleRightLabel: "0 c · Spot-On",
            bar: bar,
            explanation: explain
        )
    } else {
        appendStandardMetric(
            id: "fret_clearance_intonation",
            group: "Strings, Nut & Setup",
            title: "12th-Fret Intonation Error",
            measuredValue: "Not Measured",
            status: "Inconclusive",
            typicalRangeLabel: "Healthy: 0.0 – 8.0 cents",
            scaleLeftLabel: "18 c · Off",
            scaleRightLabel: "0 c · Spot-On",
            bar: defaultMidBar,
            explanation: "Measures the largest 12th-fret pitch error across all 6 strings relative to their open strings. Record Steps 7 and 8 to check bridge intonation."
        )
    }

    let healthyCnt = metrics.filter { $0.status == "Healthy" }.count
    let specCnt = metrics.filter { $0.status == "Spec" }.count
    let attentionCnt = metrics.filter { $0.status == "Attention" }.count
    let inconclusiveCnt = metrics.filter { $0.status == "Inconclusive" }.count

    try? fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    let mdPath = "\(outDir)/scorecard.md"
    let jsonPath = "\(outDir)/scorecard.json"

    let iso = ISO8601DateFormatter().string(from: Date())
    var md = "# Universal 1 MΩ Guitar Bench Scorecard (v2) — \(ctx.guitarName)\n\n"
    md += "- **Scale Length:** `\(String(format: "%.2f", ctx.scaleLengthInches))\"`  •  **Tuning:** `\(detectedTuning)`\n"
    md += "- **Summary:** `\(healthyCnt)` Healthy  •  `\(specCnt)` Specs  •  `\(attentionCnt)` Attention  •  `\(inconclusiveCnt)` Inconclusive\n\n"

    for grp in ["Neck & Wood Resonance", "Electronics & Contact Health", "Strings, Nut & Setup"] {
        md += "## \(grp)\n\n"
        for m in metrics where m.group == grp {
            md += "### \(m.number). \(m.title) — **\(m.measuredValue)** [`\(m.status)`]\n"
            md += "*(\(m.typicalRangeLabel))*\n\n"
            md += "\(m.explanation)\n\n"
        }
    }

    md += "## Step Validation & Best-of-3 Resolution Log\n\n"
    for r in orderedResolutions {
        md += "- **\(r.stepId)** (`\(r.status)`): \(r.note)\n"
    }

    try? md.write(toFile: mdPath, atomically: true, encoding: .utf8)

    let scorecard = SessionScorecard(
        ok: true,
        protocolVersion: 2,
        generatedAt: iso,
        guitarName: ctx.guitarName,
        controlStyle: ctx.controlStyle,
        scaleLengthInches: ctx.scaleLengthInches,
        detectedTuning: detectedTuning,
        healthyCount: healthyCnt,
        specCount: specCnt,
        attentionCount: attentionCnt,
        inconclusiveCount: inconclusiveCnt,
        scalars: scalars,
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
// Interactive Voice Talkback CLI Mode (`run-cli`) — v2 11-Step Default Flow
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

func runInteractiveCli(
    sessionDir: String,
    deviceQuery: String?,
    channelArg: Int?,
    scaleInches: Double,
    guitarName: String,
    controlStyle: String,
    pickupSelector: String?,
    knobLayout: String?,
    fretCount: Int?,
    voiceOn: Bool
) -> Int32 {
    guard let dev = resolveAudioDevice(deviceQuery) else {
        fputs("ERROR: No CoreAudio input device found.\n", stderr)
        return 1
    }
    let ch = channelArg ?? dev.suggestedChannel
    let ctxPath = "\(sessionDir)/context.json"
    var ctx = loadSessionContext(ctxPath)
    ctx.guitarName = guitarName
    ctx.controlStyle = controlStyle
    if let ps = pickupSelector { ctx.pickupSelector = ps }
    if let kl = knobLayout { ctx.knobLayout = kl }
    if let fc = fretCount { ctx.fretCount = fc }
    ctx.scaleLengthInches = scaleInches
    saveSessionContext(ctx, to: ctxPath)

    let activeSteps = buildAdaptedSteps(for: ctx)
    speakIfEnabled("Starting Guitar Bench Check on \(dev.name), channel \(ch). \(activeSteps.count) steps.", enabled: voiceOn, postWaitMs: 600)

    for spec in activeSteps {
        let prompt = spec.prompt
        for tryNum in 1...3 {
            if tryNum == 1 {
                speakIfEnabled("Step \(spec.order) of \(activeSteps.count): \(spec.title). \(prompt)", enabled: voiceOn, postWaitMs: spec.triggerMode == "fixed" ? 2000 : 350)
            }
            if spec.triggerMode == "fixed" {
                speakIfEnabled("3, 2, 1, recording.", enabled: voiceOn, rate: 172, postWaitMs: 250)
            }
            let outPath = "\(sessionDir)/\(spec.id)_try\(tryNum).wav"
            do {
                try captureStepAudio(device: dev, channel: ch, spec: spec, outPath: outPath, context: ctx, durationOverride: nil, emitTelemetry: false, cliCue: true)
            } catch {
                fputs("ERROR capturing \(spec.id): \(error.localizedDescription)\n", stderr)
                return 1
            }
            let res = validateStepWav(stepId: spec.id, wavPath: outPath, context: &ctx)
            saveSessionContext(ctx, to: ctxPath)
            if res.valid {
                speakIfEnabled("Captured cleanly.", enabled: voiceOn, rate: 176, postWaitMs: 550)
                break
            } else if tryNum < 3 {
                let fix = res.retryPrompt ?? "Let's retry that step."
                speakIfEnabled("Retry \(tryNum + 1) of 3: \(fix)", enabled: voiceOn, rate: 165, postWaitMs: 2800)
            } else {
                speakIfEnabled("Moving to next step after 3 tries.", enabled: voiceOn, rate: 170, postWaitMs: 650)
            }
        }
    }

    let card = scoreBenchSession(
        sessionDir: sessionDir,
        attemptDirsArg: [],
        outDir: sessionDir,
        guitarName: guitarName,
        controlStyle: controlStyle,
        pickupSelector: pickupSelector,
        knobLayout: knobLayout,
        fretCount: fretCount,
        scaleInches: scaleInches
    )
    speakIfEnabled("Bench check complete. \(card.healthyCount) of \(card.metrics.count) metrics healthy.", enabled: voiceOn, postWaitMs: 100)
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
    let protocolVersion: Int
    let steps: [StepSpec]
}

let argv = Array(CommandLine.arguments.dropFirst())
let subcmd = argv.first ?? "help"
let flags = parseFlags(Array(argv.dropFirst()))

switch subcmd {
case "list-devices":
    printJSON(enumerateCoreAudioInputDevices())

case "list-steps":
    var ctx = BenchSessionContext()
    if let cs = flags["controls"] { ctx.controlStyle = cs }
    if let ps = flags["pickup-selector"] { ctx.pickupSelector = ps }
    if let kl = flags["knob-layout"] { ctx.knobLayout = kl }
    if let fcStr = flags["frets"], let fc = Int(fcStr) { ctx.fretCount = fc }
    let subset: [String]? = flags["steps"].map { raw in
        raw.split(separator: ",").map { String($0) }
    }
    printJSON(StepsCatalogResponse(ok: true, protocolVersion: 2, steps: buildAdaptedSteps(for: ctx, stepSubsetIds: subset)))

case "validate-file":
    guard let stepId = flags["step"], let wavPath = flags["wav"] else {
        print("{\"ok\":false,\"error\":\"Usage: guitar_bench validate-file --step <stepId> --wav <wavPath> [--context <jsonPath>] [--scale <inches>]\"}")
        exit(1)
    }
    let ctxPath = flags["context"]
    var ctx = loadSessionContext(ctxPath)
    if let scStr = flags["scale"], let sc = Double(scStr) { ctx.scaleLengthInches = sc }
    if let cs = flags["controls"] { ctx.controlStyle = cs }
    if let ps = flags["pickup-selector"] { ctx.pickupSelector = ps }
    if let kl = flags["knob-layout"] { ctx.knobLayout = kl }
    if let fcStr = flags["frets"], let fc = Int(fcStr) { ctx.fretCount = fc }
    let res = validateStepWav(stepId: stepId, wavPath: wavPath, context: &ctx)
    saveSessionContext(ctx, to: ctxPath)
    printJSON(res)

case "capture-and-validate":
    guard let stepId = flags["step"], let outPath = flags["out"] else {
        print("{\"ok\":false,\"error\":\"Usage: guitar_bench capture-and-validate --device <id> --channel <ch> --step <stepId> --out <wavPath> [--context <jsonPath>]\"}")
        exit(1)
    }
    guard let baseSpec = resolveStepSpec(stepId) else {
        print("{\"ok\":false,\"error\":\"Unknown stepId '\(stepId)'\"}")
        exit(1)
    }
    guard let dev = resolveAudioDevice(flags["device"]) else {
        print("{\"ok\":false,\"error\":\"Requested CoreAudio input device not found.\"}")
        exit(1)
    }
    let ch = Int(flags["channel"] ?? "") ?? dev.suggestedChannel
    let durOverride = flags["duration"] != nil ? Double(flags["duration"]!) : nil
    let maxWait = Double(flags["max-wait"] ?? "") ?? 42.0
    let ctxPath = flags["context"]
    var ctx = loadSessionContext(ctxPath)
    if let scStr = flags["scale"], let sc = Double(scStr) { ctx.scaleLengthInches = sc }
    if let cs = flags["controls"] { ctx.controlStyle = cs }
    if let ps = flags["pickup-selector"] { ctx.pickupSelector = ps }
    if let kl = flags["knob-layout"] { ctx.knobLayout = kl }
    if let fcStr = flags["frets"], let fc = Int(fcStr) { ctx.fretCount = fc }
    let adaptedSpecs = buildAdaptedSteps(for: ctx)
    let spec = adaptedSpecs.first(where: { $0.id == baseSpec.id }) ?? baseSpec

    do {
        try captureStepAudio(device: dev, channel: ch, spec: spec, outPath: outPath, context: ctx, durationOverride: durOverride, maxWaitSec: maxWait, emitTelemetry: flags["quiet"] != "true")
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
    let frets = flags["frets"] != nil ? Int(flags["frets"]!) : nil
    let card = scoreBenchSession(
        sessionDir: dirArg,
        attemptDirsArg: attemptList,
        outDir: outDir,
        guitarName: flags["name"],
        controlStyle: flags["controls"],
        pickupSelector: flags["pickup-selector"],
        knobLayout: flags["knob-layout"],
        fretCount: frets,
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
    let frets = flags["frets"] != nil ? Int(flags["frets"]!) : nil
    let voice = (flags["voice"] ?? "on").lowercased() != "off"
    exit(runInteractiveCli(sessionDir: sDir, deviceQuery: flags["device"], channelArg: Int(flags["channel"] ?? ""), scaleInches: scale, guitarName: gName, controlStyle: cStyle, pickupSelector: flags["pickup-selector"], knobLayout: flags["knob-layout"], fretCount: frets, voiceOn: voice))

default:
    print("""
    AmpTailor Universal 1 MΩ Guitar Bench Engine (v2 — 11-Step Event-Driven Protocol)
    Subcommands:
      list-devices
      list-steps
      capture-and-validate --device <id> --channel <ch> --step <stepId> --out <wavPath> [--context <jsonPath>]
      validate-file --step <stepId> --wav <wavPath> [--context <jsonPath>] [--scale <inches>]
      score-session --dir <sessionDir> [--attempts <dir1,dir2>] [--out <outDir>] [--name <guitarName>] [--scale <inches>]
      run-cli --dir <sessionDir> [--device <id>] [--channel <ch>] [--voice <on|off>]
    """)
}
