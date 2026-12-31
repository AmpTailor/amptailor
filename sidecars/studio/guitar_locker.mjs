/**
 * AmpTailor Studio — Guitar-Centric Bench Locker, Always-Latest-Run Context,
 * and Physics-Calibrated Run-to-Run Variance vs. Guitar-Change Drift Engine.
 *
 * All personal guitar profiles, WAV recordings, scorecards, drift reports, and
 * active tone context live strictly inside gitignored `memory/guitars/`.
 */

import { randomBytes } from 'node:crypto';
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  unlinkSync,
  writeFileSync,
} from 'node:fs';
import { dirname, join, resolve as resolvePath, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolvePath(__dirname, '..', '..');
export const DEFAULT_GUITARS_ROOT = resolvePath(REPO_ROOT, 'memory', 'guitars');

export const VALID_GUITAR_ID_RE = /^gtr_[a-z0-9_]{3,72}$/;
export const VALID_GUITAR_RUN_ID_RE = /^run_[a-z0-9_]{3,84}$/;

function writePrivateFile(filePath, content) {
  mkdirSync(dirname(filePath), { recursive: true });
  writeFileSync(filePath, content, { mode: 0o600 });
}

function writePrivateJson(filePath, obj) {
  writePrivateFile(filePath, JSON.stringify(obj, null, 2) + '\n');
}

function readJsonOrNull(filePath) {
  if (!filePath || !existsSync(filePath)) return null;
  try {
    return JSON.parse(readFileSync(filePath, 'utf-8'));
  } catch {
    return null;
  }
}

export function getSafeGuitarDir(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT, { createRoot = false } = {}) {
  const clean = String(guitarId || '').trim();
  if (!VALID_GUITAR_ID_RE.test(clean) || clean.includes('..')) return null;
  const root = resolvePath(guitarsRoot);
  if (createRoot) mkdirSync(root, { recursive: true });
  const target = resolvePath(root, clean);
  if (!target.startsWith(root + sep)) return null;
  return target;
}

export function getSafeGuitarRunDir(guitarId, runId, guitarsRoot = DEFAULT_GUITARS_ROOT, { createDirs = false } = {}) {
  const gDir = getSafeGuitarDir(guitarId, guitarsRoot, { createRoot: createDirs });
  if (!gDir) return null;
  const cleanRun = String(runId || '').trim();
  if (!VALID_GUITAR_RUN_ID_RE.test(cleanRun) || cleanRun.includes('..')) return null;
  const runsRoot = resolvePath(gDir, 'runs');
  if (createDirs) mkdirSync(runsRoot, { recursive: true });
  const target = resolvePath(runsRoot, cleanRun);
  if (!target.startsWith(runsRoot + sep)) return null;
  return target;
}

// ---------------------------------------------------------------------------
// Built-In Multi-Guitar Hardware Spec Lookup (60+ Models & Families)
// ---------------------------------------------------------------------------

export const PICKUP_SELECTOR_VALUES = ['3way_lp', '3way_std', '5way_strat', 'single_pickup'];
export const KNOB_LAYOUT_VALUES = [
  '2v2t',
  '1v1t',
  '1v2t_strat_vintage',
  '1v2t_strat_modern',
  '1v0t',
];

export function formatHardwareTraitsSummary(specs = {}) {
  const sc = Number(specs.scaleLengthInches || 25.5);
  const scStr = Math.abs(sc - 24.594) < 0.005 ? '24.594"' : `${Number(sc.toFixed(2))}"`;
  const selMap = {
    '3way_lp': 'Rhythm/Treble 3-Way',
    '3way_std': 'Bridge/Neck 3-Way',
    '5way_strat': '5-Way Blade',
    single_pickup: 'Single Pickup',
  };
  const knobMap = {
    '2v2t': '2 Vol, 2 Tone',
    '1v1t': '1 Vol, 1 Tone',
    '1v2t_strat_vintage': '1 Vol, 2 Tone (Neck/Mid)',
    '1v2t_strat_modern': '1 Vol, 2 Tone (Bridge Wired)',
    '1v0t': '1 Volume Only',
  };
  const frets = Number(specs.fretCount || 22);
  return `${scStr} scale • ${selMap[specs.pickupSelector] || 'Bridge/Neck 3-Way'} • ${knobMap[specs.knobLayout] || '1 Vol, 1 Tone'} • ${frets} frets`;
}

export function normalizeHardwareTraits(input = {}) {
  const fallbackLP = input.controlStyle === 'les_paul';
  const rawSel = String(input.pickupSelector || '').trim().toLowerCase();
  const pickupSelector = PICKUP_SELECTOR_VALUES.includes(rawSel)
    ? rawSel
    : fallbackLP
      ? '3way_lp'
      : '3way_std';

  const rawKnobs = String(input.knobLayout || '').trim().toLowerCase();
  const knobLayout = KNOB_LAYOUT_VALUES.includes(rawKnobs)
    ? rawKnobs
    : pickupSelector === '3way_lp'
      ? '2v2t'
      : '1v1t';

  const rawScale = Number(input.scaleLengthInches);
  const scaleLengthInches =
    Number.isFinite(rawScale) && rawScale >= 18 && rawScale <= 32
      ? rawScale
      : pickupSelector === '3way_lp'
        ? 24.75
        : 25.5;

  const rawFrets = parseInt(String(input.fretCount || '22'), 10);
  const fretCount = [20, 21, 22, 24].includes(rawFrets)
    ? rawFrets
    : Number.isFinite(rawFrets) && rawFrets >= 19 && rawFrets <= 27
      ? rawFrets
      : 22;

  const controlStyle = pickupSelector === '3way_lp' ? 'les_paul' : 'standard';

  return {
    scaleLengthInches,
    pickupSelector,
    knobLayout,
    fretCount,
    controlStyle,
  };
}

export function lookupGuitarSpecsByModelName(rawName = '') {
  const q = String(rawName || '')
    .toLowerCase()
    .replace(/['’`]/g, "'")
    .replace(/\s+/g, ' ')
    .trim();

  const finish = (matched, matchedLabel, scaleLengthInches, pickupSelector, knobLayout, fretCount) => {
    const traits = normalizeHardwareTraits({
      scaleLengthInches,
      pickupSelector,
      knobLayout,
      fretCount,
    });
    return {
      ok: true,
      matched,
      matchedLabel,
      ...traits,
      summaryLine: formatHardwareTraitsSummary(traits),
    };
  };

  if (!q) {
    return finish(false, 'Default Electric Guitar', 25.5, '3way_std', '1v1t', 22);
  }

  // 1. Single-Pickup / 1-Knob Guitars (check before generic LP / Tele / Strat)
  if (
    /\b(frankenstrat|frankenstein|baretta|kramer 1984|tom delonge|delonge)\b/.test(q) ||
    (/\bevh\b/.test(q) && /\b(striped|5150|franken)\b/.test(q))
  ) {
    return finish(true, 'Single-Humbucker 1-Volume', 25.5, 'single_pickup', '1v0t', 22);
  }
  if (/\b(esquire)\b/.test(q)) {
    return finish(true, 'Fender Esquire', 25.5, 'single_pickup', '1v1t', 21);
  }
  if (
    /\b(les paul junior|les paul jr|lp junior|lp jr|melody maker)\b/.test(q) &&
    !/\b(double|2 pickup|special)\b/.test(q)
  ) {
    return finish(true, 'Les Paul Junior', 24.75, 'single_pickup', '1v1t', 22);
  }

  // 2. PRS Family
  if (/\b(silver sky)\b/.test(q)) {
    return finish(true, 'PRS Silver Sky', 25.5, '5way_strat', '1v2t_strat_modern', 22);
  }
  if (/\b(594|mccarty 594|singlecut 594|sc 594)\b/.test(q)) {
    return finish(true, 'PRS McCarty 594', 24.594, '3way_lp', '2v2t', 22);
  }
  if (/\b(prs)\b/.test(q) && /\b(santana)\b/.test(q)) {
    return finish(true, 'PRS Santana', 24.5, '3way_std', '1v1t', 24);
  }
  if (/\b(custom 24|ce 24|se 24|standard 24|holcomb)\b/.test(q) || (/\bprs\b/.test(q) && /\b24\b/.test(q))) {
    return finish(true, 'PRS 24-Fret', 25.0, '5way_strat', '1v1t', 24);
  }
  if (/\b(custom 22|ce 22|mccarty|dgt|vela|mira|pauls guitar|paul's guitar|prs)\b/.test(q)) {
    return finish(true, 'PRS 25" Set/Bolt', 25.0, '3way_std', '1v1t', 22);
  }

  // 3. Gibson / Epiphone / ESP Eclipse 24.75" Dual-Humbucker / P90 Family
  if (/\b(eclipse|ec-1000|ec1000|ec-256|ec256)\b/.test(q)) {
    const frets = /\b24\b/.test(q) ? 24 : 22;
    return finish(true, 'ESP / LTD Eclipse', 24.75, '3way_lp', '2v2t', frets);
  }
  if (
    /\b(les paul|slash|lp standard|lp custom|lp studio|lp classic|lp tribute|h-150|h-535|\bsg\b|es-335|es335|es-339|es339|es-345|es-355|sheraton|casino|riviera)\b/.test(
      q
    )
  ) {
    return finish(true, '24.75" 4-Knob Set-Neck', 24.75, '3way_lp', '2v2t', 22);
  }
  if (/\b(flying v|explorer|firebird)\b/.test(q)) {
    return finish(true, '24.75" Set-Neck', 24.75, '3way_std', '1v1t', 22);
  }

  // 4. Fender / Squier / G&L Stratocaster Family
  if (/\b(stratocaster|strat|g&l legacy|s-500)\b/.test(q)) {
    const isModernWired =
      /\b(american pro|am pro|pro ii|american ultra|ultra|player|deluxe|elite|plus|modern|performer|contemporary|hss|g&l|s-500)\b/.test(
        q
      );
    if (isModernWired) {
      return finish(true, 'Modern-Wired Stratocaster', 25.5, '5way_strat', '1v2t_strat_modern', 22);
    }
    const frets = /\b22\b/.test(q) ? 22 : 21;
    return finish(true, 'Classic Stratocaster (Neck/Mid Tone)', 25.5, '5way_strat', '1v2t_strat_vintage', frets);
  }

  // 5. Fender / Squier / G&L Telecaster Family
  if (/\b(telecaster|tele|broadcaster|nocaster|asat)\b/.test(q)) {
    if (/\b(deluxe|custom|72|'72|troublemaker)\b/.test(q)) {
      return finish(true, 'Telecaster Deluxe / Custom', 25.5, '3way_lp', '2v2t', 21);
    }
    if (/\b(nashville)\b/.test(q)) {
      return finish(true, 'Nashville Telecaster', 25.5, '5way_strat', '1v1t', 22);
    }
    const frets = /\b(american pro|am pro|ultra|player|modern|22)\b/.test(q) ? 22 : 21;
    return finish(true, 'Telecaster', 25.5, '3way_std', '1v1t', frets);
  }

  // 6. Fender Short-Scale & Offset Family
  if (/\b(jaguar|mustang|duo-sonic|duo sonic|jag-stang)\b/.test(q)) {
    return finish(true, '24" Short-Scale Offset', 24.0, '3way_std', '1v1t', 22);
  }
  if (/\b(jazzmaster)\b/.test(q)) {
    const frets = /\b(ultra|pro|player|modern|22)\b/.test(q) ? 22 : 21;
    return finish(true, 'Fender Jazzmaster', 25.5, '3way_std', '1v1t', frets);
  }

  // 7. Gretsch & Rickenbacker
  if (/\b(gretsch|white falcon|duo jet|6120|electromatic|streamliner|penguin)\b/.test(q)) {
    return finish(true, 'Gretsch 24.6"', 24.6, '3way_std', '1v1t', 22);
  }
  if (/\b(rickenbacker|330|360|620)\b/.test(q)) {
    return finish(true, 'Rickenbacker', 24.75, '3way_std', '2v2t', 24);
  }

  // 8. Modern / Superstrat / Shred Family
  if (/\b(wolfgang|axis)\b/.test(q)) {
    return finish(true, '25.5" Dual-Humbucker', 25.5, '3way_std', '1v1t', 22);
  }
  if (/\b(pacifica|ibanez az|suhr classic|cutlass|anderson classic)\b/.test(q)) {
    return finish(true, '22-Fret Modern S-Style', 25.5, '5way_strat', '1v1t', 22);
  }
  if (
    /\b(ibanez|\brg\b|jem|pia|\bjs\b|jackson|soloist|dinky|rhoads|charvel|dk24|so-cal|san dimas|esp|ltd|horizon|schecter|hellraiser|suhr|music man|majesty|jp6|jp15|evh|strandberg|boden)\b/i.test(
      q
    )
  ) {
    const frets = /\b22\b/.test(q) || /\b(evh|so-cal|san dimas)\b/.test(q) ? 22 : 24;
    return finish(true, 'Modern 25.5" Performance', 25.5, '5way_strat', '1v1t', frets);
  }

  return finish(false, 'Custom Guitar', 25.5, '3way_std', '1v1t', 22);
}

function slugifyName(name) {
  return (
    String(name || '')
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '_')
      .replace(/^_+|_+$/g, '')
      .slice(0, 28) || 'guitar'
  );
}

function numOk(...vals) {
  return vals.every((v) => typeof v === 'number' && Number.isFinite(v));
}

function absDiff(a, b) {
  return numOk(a, b) ? Math.abs(b - a) : 0;
}

function relDiff(a, b) {
  if (!numOk(a, b)) return 0;
  const mean = (Math.abs(a) + Math.abs(b)) / 2;
  return mean > 1e-9 ? Math.abs(b - a) / mean : 0;
}

function crossesThreshold(a, b, thresh) {
  if (!numOk(a, b)) return false;
  return (a < thresh && b >= thresh) || (a >= thresh && b < thresh);
}

function ratioChange(a, b) {
  if (!numOk(a, b)) return 1;
  const lo = Math.max(1e-6, Math.min(Math.abs(a), Math.abs(b)));
  const hi = Math.max(Math.abs(a), Math.abs(b));
  return hi / lo;
}

function fmtSigned(val, digits = 1, unit = '') {
  if (!numOk(val)) return '—';
  const clean = Math.abs(val) < Math.pow(10, -(digits + 1)) ? 0 : val;
  const sign = clean >= 0 ? '+' : '';
  return `${sign}${clean.toFixed(digits)}${unit ? ' ' + unit : ''}`;
}

function fmtVal(val, digits = 2, unit = '') {
  if (!numOk(val)) return '—';
  return `${val.toFixed(digits)}${unit ? ' ' + unit : ''}`;
}

function formatWiringLabel(code) {
  if (code === '50s') return "1950s Vintage Wiring";
  if (code === 'treble_bleed') return 'Treble-Bleed Circuit';
  if (code === 'modern') return 'Modern Standard Wiring';
  return code || 'Unknown';
}

// ---------------------------------------------------------------------------
// Scalar Normalization & Fallback Extraction
// ---------------------------------------------------------------------------

export function extractScalars(scorecard) {
  if (!scorecard || typeof scorecard !== 'object') return {};
  const sc = scorecard.scalars && typeof scorecard.scalars === 'object' ? { ...scorecard.scalars } : {};
  if (!sc.detectedTuning && scorecard.detectedTuning) sc.detectedTuning = scorecard.detectedTuning;
  if (!sc.detectedStringSet && scorecard.detectedStringSet) {
    sc.detectedStringSet = scorecard.detectedStringSet;
  }
  return sc;
}

// ---------------------------------------------------------------------------
// Physics-Calibrated Run-to-Run Drift & Multi-Run Variance Engine
// ---------------------------------------------------------------------------

const VARIANCE_ROW_SPECS = [
  { key: 'neckSustainT60Sec', metricNumber: 1, label: 'Mid-Neck Sustain', unit: 's', digits: 2 },
  {
    key: 'weakestNoteT60Sec',
    metricNumber: 2,
    label: 'Lowest Fret Sustain',
    unit: 's',
    digits: 2,
  },
  {
    key: 'upperLeadT60Sec',
    metricNumber: 3,
    label: 'Upper-Fret Lead Sustain',
    unit: 's',
    digits: 2,
  },
  {
    key: 'switchBounceMs',
    metricNumber: 5,
    label: 'Pickup Selector Bounce',
    unit: 'ms',
    digits: 2,
  },
  {
    key: 'potWiperCrackleDbFS',
    metricNumber: 6,
    label: 'Volume Knob Noise',
    unit: 'dBFS',
    digits: 1,
  },
  {
    key: 'tone0RollbackTiltDb',
    metricNumber: 7,
    label: 'Volume Roll-Back Treble Shift',
    unit: 'dB',
    digits: 1,
    signed: true,
  },
  { key: 'hum60DbFS', metricNumber: 8, label: '60 Hz Hum Floor', unit: 'dBFS', digits: 1 },
  {
    key: 'touchBuzzDeltaDb',
    metricNumber: 9,
    label: 'Bridge Ground-Wire Drop',
    unit: 'dB',
    digits: 1,
    signed: true,
  },
  {
    key: 'pickupCutoffHz',
    metricNumber: 10,
    label: 'Pickup Treble Peak (Tone 10)',
    unit: 'Hz',
    digits: 0,
  },
  {
    key: 'womanToneTrebleHz',
    fallbackKey: 'womanToneRhythmHz',
    metricNumber: 11,
    label: 'Tone-Zero Peak ("Woman Tone")',
    unit: 'Hz',
    digits: 0,
  },
  {
    key: 'coverSquealRatioDb',
    metricNumber: 12,
    label: 'Pickup Microphonic Squeal',
    unit: 'dB',
    digits: 1,
  },
  {
    key: 'plainGMils',
    metricNumber: 13,
    label: 'Estimated 3rd-String Gauge',
    unit: 'mil',
    digits: 2,
  },
  {
    key: 'woundCrispnessDb',
    metricNumber: 14,
    label: 'Wound-String Brightness',
    unit: 'dB',
    digits: 1,
  },
  {
    key: 'nutMaxAbsCents',
    metricNumber: 15,
    label: 'Nut Post-Bend Return',
    unit: 'cents',
    digits: 1,
  },
  {
    key: 'neckMagBeatHz',
    metricNumber: 16,
    label: 'Neck-Pickup Magnetic Pull',
    unit: 'Hz',
    digits: 2,
  },
  {
    key: 'fret12MeanIntonationCents',
    metricNumber: 17,
    label: '12th-Fret Mean Intonation',
    unit: 'cents',
    digits: 2,
    signed: true,
  },
];

const STEP_ORDER_MAP = {
  s1_shielding_safety: 1,
  s2_pickup_scrape_t10_t0: 2,
  s3_treble_wiring_and_pot: 3,
  s4_rhythm_pot_and_bleed: 4,
  s5_toggle_switch: 5,
  s6_cover_microphonics: 6,
  s7_open_strings: 7,
  s8_nut_postbend: 8,
  s9_fret12_intonation: 9,
  s10_mid_neck_sustain: 10,
  s11_upper_lead_and_stratitis: 11,
};

function sortUniqueStepIds(stepIds) {
  return Array.from(new Set(stepIds.filter(Boolean))).sort(
    (a, b) => (STEP_ORDER_MAP[a] || 99) - (STEP_ORDER_MAP[b] || 99)
  );
}

export function computeGuitarDriftAndVariance(
  guitar,
  prevScorecard,
  newScorecard,
  sameEpochRunRecords = []
) {
  const sPrev = prevScorecard ? extractScalars(prevScorecard) : null;
  const sNew = newScorecard ? extractScalars(newScorecard) : {};

  const driftItems = [];
  const shiftedScalarKeys = new Set();

  if (sPrev && newScorecard) {
    // 1. wiring_changed (presetImpact: "high")
    const wiringTypeChanged =
      Boolean(sPrev.wiringType && sNew.wiringType) && sPrev.wiringType !== sNew.wiringType;
    const tone0Shift = absDiff(sPrev.tone0RollbackTiltDb, sNew.tone0RollbackTiltDb);
    const tone10Shift = absDiff(sPrev.tone10RollbackTiltDb, sNew.tone10RollbackTiltDb);
    if (wiringTypeChanged || tone0Shift > 4.5 || tone10Shift > 4.5) {
      const flagged = [];
      if (wiringTypeChanged || tone0Shift > 4.5) flagged.push('s3_treble_wiring_and_pot');
      if (wiringTypeChanged || tone10Shift > 4.5) flagged.push('s4_rhythm_pot_and_bleed');
      if (tone0Shift > 4.5) shiftedScalarKeys.add('tone0RollbackTiltDb');
      if (tone10Shift > 4.5) shiftedScalarKeys.add('tone10RollbackTiltDb');

      const prevDesc = `${formatWiringLabel(sPrev.wiringType)}${numOk(sPrev.tone0RollbackTiltDb) ? ` (Tone-0 ${fmtSigned(sPrev.tone0RollbackTiltDb, 1, 'dB')})` : ''}`;
      const newDesc = `${formatWiringLabel(sNew.wiringType)}${numOk(sNew.tone0RollbackTiltDb) ? ` (Tone-0 ${fmtSigned(sNew.tone0RollbackTiltDb, 1, 'dB')})` : ''}`;

      driftItems.push({
        id: 'wiring_changed',
        title: 'Volume Roll-Back Wiring Behavior Shifted',
        metricNumbers: [6],
        presetImpact: 'high',
        presetImpactLabel: 'High — Re-Tailor Rolled-Back Cleanups',
        stepIds: ['s3_treble_wiring_and_pot', 's4_rhythm_pot_and_bleed'],
        flaggedStepIds: sortUniqueStepIds(
          flagged.length ? flagged : ['s3_treble_wiring_and_pot', 's4_rhythm_pot_and_bleed']
        ),
        prevDisplay: prevDesc,
        newDisplay: newDesc,
        deltaDisplay: wiringTypeChanged
          ? `${formatWiringLabel(sPrev.wiringType)} → ${formatWiringLabel(sNew.wiringType)}`
          : `ΔTilt ${Math.max(tone0Shift, tone10Shift).toFixed(1)} dB`,
        likelyChange:
          "Control harness modified ('50s ↔ Modern wiring or treble-bleed cap) or volume/tone pot swapped.",
        possibleSlip:
          'Treble Tone knob was not fully at 0 at the start of Step 3, or a Tone knob was left rolled down in Step 4.',
        presetAdvice:
          'Alters rolled-back (Volume 5–8) cleanup brightness and gain taper; full Volume = 10 tones stay electrically identical.',
      });
    }

    // 2. pickup_resonance_or_cap_shift (presetImpact: "high")
    const f0Rel = relDiff(sPrev.pickupCutoffHz, sNew.pickupCutoffHz);
    const prevWoman = sPrev.womanToneTrebleHz ?? sPrev.womanToneRhythmHz;
    const newWoman = sNew.womanToneTrebleHz ?? sNew.womanToneRhythmHz;
    const womanDelta = absDiff(prevWoman, newWoman);
    if (f0Rel > 0.14 || womanDelta > 48) {
      if (f0Rel > 0.14) shiftedScalarKeys.add('pickupCutoffHz');
      if (womanDelta > 48) shiftedScalarKeys.add('womanToneTrebleHz');

      const prevParts = [];
      const newParts = [];
      if (numOk(sPrev.pickupCutoffHz, sNew.pickupCutoffHz)) {
        prevParts.push(`f0 ${(sPrev.pickupCutoffHz / 1000).toFixed(2)} kHz`);
        newParts.push(`f0 ${(sNew.pickupCutoffHz / 1000).toFixed(2)} kHz`);
      }
      if (numOk(prevWoman, newWoman)) {
        prevParts.push(`Woman-Tone ${Math.round(prevWoman)} Hz`);
        newParts.push(`Woman-Tone ${Math.round(newWoman)} Hz`);
      }

      driftItems.push({
        id: 'pickup_resonance_or_cap_shift',
        title: 'Loaded Pickup Resonance / Tone-Cap Peak Shifted',
        metricNumbers: [8],
        presetImpact: 'high',
        presetImpactLabel: 'High — Re-Check Input EQ & RLC Voicing',
        stepIds: ['s2_pickup_scrape_t10_t0'],
        flaggedStepIds: ['s2_pickup_scrape_t10_t0'],
        prevDisplay: prevParts.join(' • ') || 'Previous baseline',
        newDisplay: newParts.join(' • ') || 'New reading',
        deltaDisplay:
          f0Rel > 0.14
            ? `${(f0Rel * 100).toFixed(1)}% f0 shift`
            : `ΔWoman-Tone ${Math.round(womanDelta)} Hz`,
        likelyChange:
          'Pickup, pot value, or tone capacitor swapped—or using a different guitar cable capacitance (C_cable).',
        possibleSlip:
          'Buffered pedal active in front of the 1 MΩ DI input, or uneven muted pick scrapes in Step 2.',
        presetAdvice:
          'Directly shifts the loaded pre-amp RLC resonant peak and high-mid Input EQ voicing.',
      });
    }

    // 3. output_or_pickup_height_shift (presetImpact: "high")
    const rmsDelta = absDiff(sPrev.openMedianRmsDb, sNew.openMedianRmsDb);
    const magDelta = absDiff(sPrev.neckMagBeatHz, sNew.neckMagBeatHz);
    if (rmsDelta > 3.2 || magDelta > 1.6) {
      const flagged = [];
      if (rmsDelta > 3.2) {
        flagged.push('s7_open_strings');
        shiftedScalarKeys.add('openMedianRmsDb');
      }
      if (magDelta > 1.6) {
        flagged.push('s11_upper_lead_and_stratitis');
        shiftedScalarKeys.add('neckMagBeatHz');
      }

      driftItems.push({
        id: 'output_or_pickup_height_shift',
        title: 'DI Output Level / Pickup-to-String Clearance Shifted',
        metricNumbers: [10, 12],
        presetImpact: 'high',
        presetImpactLabel: 'High — Affects Amp Input Drive & Compression',
        stepIds: ['s7_open_strings', 's11_upper_lead_and_stratitis'],
        flaggedStepIds: sortUniqueStepIds(flagged),
        prevDisplay: `${fmtVal(sPrev.openMedianRmsDb, 1, 'dBFS')} DI • ${fmtVal(sPrev.neckMagBeatHz, 2, 'Hz')} split`,
        newDisplay: `${fmtVal(sNew.openMedianRmsDb, 1, 'dBFS')} DI • ${fmtVal(sNew.neckMagBeatHz, 2, 'Hz')} split`,
        deltaDisplay:
          rmsDelta > 3.2
            ? `ΔLevel ${fmtSigned(sNew.openMedianRmsDb - sPrev.openMedianRmsDb, 1, 'dB')}`
            : `ΔBeat ${fmtSigned(sNew.neckMagBeatHz - sPrev.neckMagBeatHz, 2, 'Hz')}`,
        likelyChange:
          'Pickup height screws raised/lowered or audio interface Hi-Z input gain/pad changed.',
        possibleSlip:
          'Significantly harder/softer pick attack on open strings or different DI input channel.',
        presetAdvice:
          'Directly shifts pre-V1a tube/modeler saturation, clean headroom, and dynamic pick-ducking.',
      });
    }

    // 4. strings_or_tuning_changed (presetImpact: "medium")
    const prevG = sPrev.plainGMils ?? (numOk(sPrev.plainDiaSumMils) ? sPrev.plainDiaSumMils * (16 / 36) : undefined);
    const newG = sNew.plainGMils ?? (numOk(sNew.plainDiaSumMils) ? sNew.plainDiaSumMils * (16 / 36) : undefined);
    const gaugeChanged =
      Boolean(sPrev.detectedStringSet && sNew.detectedStringSet) &&
      sPrev.detectedStringSet !== sNew.detectedStringSet &&
      absDiff(prevG, newG) > 0.85;
    const tuningChanged =
      Boolean(sPrev.detectedTuning && sNew.detectedTuning) &&
      sPrev.detectedTuning !== sNew.detectedTuning;
    const crispDelta = absDiff(sPrev.woundCrispnessDb, sNew.woundCrispnessDb);
    if (gaugeChanged || tuningChanged || crispDelta > 4.5) {
      if (gaugeChanged) shiftedScalarKeys.add('plainGMils');
      if (crispDelta > 4.5) shiftedScalarKeys.add('woundCrispnessDb');

      driftItems.push({
        id: 'strings_or_tuning_changed',
        title: 'String Gauge, Tuning, or Wound Freshness Changed',
        metricNumbers: [13, 14],
        presetImpact: 'medium',
        presetImpactLabel: 'Medium — Check Presence & Tightness',
        stepIds: ['s7_open_strings'],
        flaggedStepIds: ['s7_open_strings'],
        prevDisplay: `${sPrev.detectedTuning || 'Standard'} • ${sPrev.detectedStringSet || 'Set'} (${fmtVal(prevG, 1, 'mil G')}, ${fmtVal(sPrev.woundCrispnessDb, 1, 'dB')})`,
        newDisplay: `${sNew.detectedTuning || 'Standard'} • ${sNew.detectedStringSet || 'Set'} (${fmtVal(newG, 1, 'mil G')}, ${fmtVal(sNew.woundCrispnessDb, 1, 'dB')})`,
        deltaDisplay: tuningChanged
          ? `${sPrev.detectedTuning} → ${sNew.detectedTuning}`
          : gaugeChanged
            ? `${sPrev.detectedStringSet} → ${sNew.detectedStringSet}`
            : `ΔCrispness ${fmtSigned(sNew.woundCrispnessDb - sPrev.woundCrispnessDb, 1, 'dB')}`,
        likelyChange: 'Guitar restrung (fresh wound strings or new gauge set) or retuned.',
        possibleSlip: 'Extreme pick strike right next to the bridge saddle or over the fretboard.',
        presetAdvice:
          'Fresh or heavier strings add +3–6 dB upper-harmonic bite and low-end tension drive into amp gain stages.',
      });
    }

    // 5. intonation_or_nut_shift (presetImpact: "setup_only")
    const intonDelta = absDiff(sPrev.fret12MeanIntonationCents, sNew.fret12MeanIntonationCents);
    const nutDelta = absDiff(sPrev.nutMaxAbsCents, sNew.nutMaxAbsCents);
    const nutMax = numOk(sPrev.nutMaxAbsCents, sNew.nutMaxAbsCents)
      ? Math.max(sPrev.nutMaxAbsCents, sNew.nutMaxAbsCents)
      : 0;
    if (intonDelta > 4.5 || (nutDelta > 2.5 && nutMax > 2.5)) {
      const flagged = [];
      if (nutDelta > 2.5 && nutMax > 2.5) {
        flagged.push('s8_nut_postbend');
        shiftedScalarKeys.add('nutMaxAbsCents');
      }
      if (intonDelta > 4.5) {
        flagged.push('s9_fret12_intonation');
        shiftedScalarKeys.add('fret12MeanIntonationCents');
      }

      driftItems.push({
        id: 'intonation_or_nut_shift',
        title: '12th-Fret Intonation or Nut Return Shifted',
        metricNumbers: [11, 13],
        presetImpact: 'setup_only',
        presetImpactLabel: 'Setup Only — No Amp Preset Rework Needed',
        stepIds: ['s8_nut_postbend', 's9_fret12_intonation'],
        flaggedStepIds: sortUniqueStepIds(flagged),
        prevDisplay: `Intonation ${fmtSigned(sPrev.fret12MeanIntonationCents, 1, 'c')} • Nut ${fmtVal(sPrev.nutMaxAbsCents, 1, 'c')}`,
        newDisplay: `Intonation ${fmtSigned(sNew.fret12MeanIntonationCents, 1, 'c')} • Nut ${fmtVal(sNew.nutMaxAbsCents, 1, 'c')}`,
        deltaDisplay:
          intonDelta > 4.5
            ? `ΔIntonation ${fmtSigned(sNew.fret12MeanIntonationCents - sPrev.fret12MeanIntonationCents, 1, 'c')}`
            : `ΔNut ${fmtSigned(sNew.nutMaxAbsCents - sPrev.nutMaxAbsCents, 1, 'c')}`,
        likelyChange:
          'Bridge saddle intonation / action adjusted, or nut slots lubricated or binding.',
        possibleSlip:
          'Firmer fretting-hand squeeze at Fret 12 (Step 9) or incomplete Fret-3 bend before open pluck (Step 8).',
        presetAdvice:
          'Affects chord in-tuneness up the neck and bend tuning stability; amp EQ and gain presets do not need reworking.',
      });
    }

    // 6. sustain_or_fret_clearance_shift (presetImpact: "setup_only")
    const neckT60Rel = relDiff(sPrev.neckSustainT60Sec, sNew.neckSustainT60Sec);
    const fret19Rel = relDiff(sPrev.fret19T60Sec, sNew.fret19T60Sec);
    const buzzShifted =
      numOk(sPrev.upperBuzzRatio, sNew.upperBuzzRatio) &&
      ratioChange(sPrev.upperBuzzRatio, sNew.upperBuzzRatio) > 2.5 &&
      crossesThreshold(sPrev.upperBuzzRatio, sNew.upperBuzzRatio, 2.2);
    if (neckT60Rel > 0.18 || fret19Rel > 0.22 || buzzShifted) {
      const flagged = [];
      if (neckT60Rel > 0.18) {
        flagged.push('s10_mid_neck_sustain');
        shiftedScalarKeys.add('neckSustainT60Sec');
        shiftedScalarKeys.add('neckSustainT20Sec');
        shiftedScalarKeys.add('neckSustainGaugeNormT60Sec');
      }
      if (fret19Rel > 0.22 || buzzShifted) {
        flagged.push('s11_upper_lead_and_stratitis');
        shiftedScalarKeys.add('fret19T60Sec');
        shiftedScalarKeys.add('upperLeadT60Sec');
      }

      driftItems.push({
        id: 'sustain_or_fret_clearance_shift',
        title: 'Acoustic Sustain or Upper-Fret Clearance Shifted',
        metricNumbers: [1, 3],
        presetImpact: 'setup_only',
        presetImpactLabel: 'Setup Only — Mechanical Action / Relief Shift',
        stepIds: ['s10_mid_neck_sustain', 's11_upper_lead_and_stratitis'],
        flaggedStepIds: sortUniqueStepIds(flagged),
        prevDisplay: `Mid ${fmtVal(sPrev.neckSustainT60Sec, 2, 's')} T60 • Fret 19 ${fmtVal(sPrev.fret19T60Sec, 2, 's')}`,
        newDisplay: `Mid ${fmtVal(sNew.neckSustainT60Sec, 2, 's')} T60 • Fret 19 ${fmtVal(sNew.fret19T60Sec, 2, 's')}`,
        deltaDisplay:
          neckT60Rel > 0.18
            ? `${(neckT60Rel * 100).toFixed(1)}% mid-neck T60 shift`
            : fret19Rel > 0.22
              ? `${(fret19Rel * 100).toFixed(1)}% Fret-19 T60 shift`
              : `Heel buzz ratio ${fmtVal(sPrev.upperBuzzRatio, 2)}× → ${fmtVal(sNew.upperBuzzRatio, 2)}×`,
        likelyChange:
          'Truss rod relief, bridge action height, or upper-fret leveling changed.',
        possibleSlip:
          'Different playing posture/damping (guitar resting against body) or cutting notes short before 1.7s.',
        presetAdvice:
          'Mechanical sustain/clearance change; only revisit lead compressor sustain if upper-register hang changed dramatically.',
      });
    }

    // 7. contact_or_ground_health_shift (presetImpact: "setup_only")
    const groundChanged =
      typeof sPrev.groundSafe === 'boolean' &&
      typeof sNew.groundSafe === 'boolean' &&
      sPrev.groundSafe !== sNew.groundSafe;
    const dropoutChanged =
      numOk(sPrev.switchDropouts, sNew.switchDropouts) &&
      (sPrev.switchDropouts === 0) !== (sNew.switchDropouts === 0);
    const bounceDelta = absDiff(sPrev.switchBounceMs, sNew.switchBounceMs);
    const potCrackleChanged =
      absDiff(sPrev.potWiperCrackleDbFS, sNew.potWiperCrackleDbFS) > 12.0 &&
      crossesThreshold(sPrev.potWiperCrackleDbFS, sNew.potWiperCrackleDbFS, -78.0);

    if (groundChanged || dropoutChanged || bounceDelta > 2.5 || potCrackleChanged) {
      const flagged = [];
      if (groundChanged) {
        flagged.push('s1_shielding_safety');
        shiftedScalarKeys.add('hum60DbFS');
      }
      if (dropoutChanged || bounceDelta > 2.5) {
        flagged.push('s5_toggle_switch');
        shiftedScalarKeys.add('switchBounceMs');
      }
      if (potCrackleChanged) {
        flagged.push('s3_treble_wiring_and_pot', 's4_rhythm_pot_and_bleed');
        shiftedScalarKeys.add('potWiperCrackleDbFS');
      }

      driftItems.push({
        id: 'contact_or_ground_health_shift',
        title: 'Switch, Potentiometer, or Ground-Wire Health Shifted',
        metricNumbers: [4, 5, 7],
        presetImpact: 'setup_only',
        presetImpactLabel: 'Hardware Maintenance — No EQ Change Needed',
        stepIds: [
          's1_shielding_safety',
          's3_treble_wiring_and_pot',
          's4_rhythm_pot_and_bleed',
          's5_toggle_switch',
        ],
        flaggedStepIds: sortUniqueStepIds(flagged),
        prevDisplay: `Ground ${sPrev.groundSafe === false ? 'Alert' : 'Safe'} • Switch ${fmtVal(sPrev.switchBounceMs, 2, 'ms')} (${sPrev.switchDropouts ?? 0} drop) • Wiper ${fmtVal(sPrev.potWiperCrackleDbFS, 1, 'dBFS')}`,
        newDisplay: `Ground ${sNew.groundSafe === false ? 'Alert' : 'Safe'} • Switch ${fmtVal(sNew.switchBounceMs, 2, 'ms')} (${sNew.switchDropouts ?? 0} drop) • Wiper ${fmtVal(sNew.potWiperCrackleDbFS, 1, 'dBFS')}`,
        deltaDisplay: groundChanged
          ? `Ground ${sPrev.groundSafe ? 'Safe → Alert' : 'Alert → Safe'}`
          : dropoutChanged
            ? `Switch dropouts ${sPrev.switchDropouts} → ${sNew.switchDropouts}`
            : bounceDelta > 2.5
              ? `ΔBounce ${fmtSigned(sNew.switchBounceMs - sPrev.switchBounceMs, 2, 'ms')}`
              : `ΔWiper ${fmtSigned(sNew.potWiperCrackleDbFS - sPrev.potWiperCrackleDbFS, 1, 'dB')}`,
        likelyChange:
          'Switch blade or pot track oxidation, contact-cleaner service, or loose bridge-ground / jack connection.',
        possibleSlip:
          'Cable plug bumped during quiet scan or new room appliance / dimmer EMI spike.',
        presetAdvice:
          'Electrical contact/grounding health check; clean or service hardware rather than masking with noise gates.',
      });
    }
  }

  // Multi-Run Variance Matrix across all active runs in the current baselineEpoch
  const orderedEpochRuns = [...sameEpochRunRecords].sort(
    (a, b) => (a.runNumber || 0) - (b.runNumber || 0)
  );
  const columns = orderedEpochRuns.map((r) => ({
    runId: r.runId,
    runNumber: r.runNumber,
    createdAt: r.createdAt || '',
    epoch: r.epoch || guitar?.baselineEpoch || 1,
  }));

  const varianceRows = [];
  for (const spec of VARIANCE_ROW_SPECS) {
    const entries = orderedEpochRuns.map((r) => {
      const sc = extractScalars(r.scorecard);
      const rawVal =
        typeof sc[spec.key] === 'number' && Number.isFinite(sc[spec.key])
          ? sc[spec.key]
          : spec.fallbackKey &&
              typeof sc[spec.fallbackKey] === 'number' &&
              Number.isFinite(sc[spec.fallbackKey])
            ? sc[spec.fallbackKey]
            : null;
      return {
        runId: r.runId,
        runNumber: r.runNumber,
        value: rawVal,
        formatted:
          rawVal === null
            ? '—'
            : spec.signed
              ? fmtSigned(rawVal, spec.digits, spec.unit)
              : fmtVal(rawVal, spec.digits, spec.unit),
      };
    });

    const validNums = entries.map((e) => e.value).filter((v) => v !== null);
    if (validNums.length === 0) continue;

    let mean = validNums[0];
    let sd = 0;
    let absDeltaLatest = 0;
    let cvPct = 0;

    if (validNums.length >= 2) {
      mean = validNums.reduce((acc, v) => acc + v, 0) / validNums.length;
      const variance =
        validNums.reduce((acc, v) => acc + (v - mean) * (v - mean), 0) / (validNums.length - 1);
      sd = Math.sqrt(Math.max(0, variance));
      absDeltaLatest = Math.abs(validNums[validNums.length - 1] - validNums[validNums.length - 2]);
      cvPct = Math.abs(mean) > 1e-6 ? (100.0 * sd) / Math.abs(mean) : 0;
    }

    const isShifted = shiftedScalarKeys.has(spec.key);
    varianceRows.push({
      key: spec.key,
      metricNumber: spec.metricNumber,
      label: spec.label,
      unit: spec.unit,
      digits: spec.digits,
      values: entries,
      sampleCount: validNums.length,
      mean: Number(mean.toFixed(4)),
      sd: Number(sd.toFixed(4)),
      absDeltaLatest: Number(absDeltaLatest.toFixed(4)),
      cvPct: Number(cvPct.toFixed(2)),
      formattedMean: spec.signed
        ? fmtSigned(mean, spec.digits, spec.unit)
        : fmtVal(mean, spec.digits, spec.unit),
      formattedAbsDelta:
        validNums.length >= 2 ? fmtVal(absDeltaLatest, spec.digits, spec.unit) : '—',
      formattedCv: validNums.length >= 2 ? `${cvPct.toFixed(2)}%` : '—',
      status: isShifted ? 'shifted' : 'stable',
    });
  }

  const allFlaggedSteps = sortUniqueStepIds(driftItems.flatMap((d) => d.flaggedStepIds || d.stepIds));
  const hasMeaningfulDrift = driftItems.length > 0;
  const hasPresetImpactDrift = driftItems.some(
    (d) => d.presetImpact === 'high' || d.presetImpact === 'medium'
  );

  return {
    hasMeaningfulDrift,
    hasPresetImpactDrift,
    flaggedStepIds: allFlaggedSteps,
    driftItems,
    varianceMatrix: {
      baselineEpoch: guitar?.baselineEpoch || 1,
      runCount: columns.length,
      columns,
      rows: varianceRows,
    },
  };
}

// ---------------------------------------------------------------------------
// Guitar Registry & Locker Persistence (`memory/guitars/`)
// ---------------------------------------------------------------------------

function getIndexFilePath(guitarsRoot = DEFAULT_GUITARS_ROOT) {
  return join(resolvePath(guitarsRoot), 'index.json');
}

function getGuitarJsonPath(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const gDir = getSafeGuitarDir(guitarId, guitarsRoot);
  return gDir ? join(gDir, 'guitar.json') : null;
}

export function readGuitarRecord(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const p = getGuitarJsonPath(guitarId, guitarsRoot);
  const rec = readJsonOrNull(p);
  if (!rec || typeof rec !== 'object' || rec.id !== guitarId) return null;
  const traits = normalizeHardwareTraits(rec);
  rec.scaleLengthInches = traits.scaleLengthInches;
  rec.pickupSelector = traits.pickupSelector;
  rec.knobLayout = traits.knobLayout;
  rec.fretCount = traits.fretCount;
  rec.controlStyle = traits.controlStyle;
  if (!Array.isArray(rec.runs)) rec.runs = [];
  if (typeof rec.baselineEpoch !== 'number' || rec.baselineEpoch < 1) rec.baselineEpoch = 1;
  return rec;
}

function summarizeGuitarForIndex(g) {
  const activeRuns = (g.runs || []).filter((r) => r.status === 'active');
  const latestMeta =
    activeRuns.find((r) => r.runId === g.latestRunId) || activeRuns[activeRuns.length - 1] || null;
  const traits = normalizeHardwareTraits(g);
  return {
    id: g.id,
    name: g.name,
    ...traits,
    specsSummary: formatHardwareTraitsSummary(traits),
    knownStringSet: g.knownStringSet || 'auto',
    notes: g.notes || '',
    preferredDeviceUid: g.preferredDeviceUid || '',
    preferredChannel: g.preferredChannel || 1,
    baselineEpoch: g.baselineEpoch || 1,
    latestRunId: latestMeta ? latestMeta.runId : '',
    latestRunNumber: latestMeta ? latestMeta.runNumber : 0,
    latestResolution: latestMeta ? latestMeta.resolution : '',
    pendingDriftReview: Boolean(
      latestMeta && latestMeta.hasMeaningfulDrift && latestMeta.resolution === 'needs_review'
    ),
    activeRunCount: activeRuns.length,
    totalRunCount: (g.runs || []).length,
    updatedAt: g.updatedAt || g.createdAt || new Date().toISOString(),
  };
}

export function loadLockerIndex(guitarsRoot = DEFAULT_GUITARS_ROOT, { persistIfEmpty = false } = {}) {
  const root = resolvePath(guitarsRoot);
  if (!existsSync(root) && !persistIfEmpty) {
    return {
      index: { version: 1, activeGuitarId: '', guitars: [] },
      records: [],
    };
  }
  mkdirSync(root, { recursive: true });
  const idxPath = getIndexFilePath(root);
  const rawIdx = readJsonOrNull(idxPath);

  const discoveredIds = new Set();
  if (Array.isArray(rawIdx?.guitars)) {
    for (const item of rawIdx.guitars) {
      if (item?.id && VALID_GUITAR_ID_RE.test(item.id)) discoveredIds.add(item.id);
    }
  }
  try {
    for (const ent of readdirSync(root, { withFileTypes: true })) {
      if (ent.isDirectory() && VALID_GUITAR_ID_RE.test(ent.name)) {
        discoveredIds.add(ent.name);
      }
    }
  } catch {}

  const records = [];
  for (const id of discoveredIds) {
    const rec = readGuitarRecord(id, root);
    if (rec) records.push(rec);
  }

  let activeGuitarId =
    rawIdx?.activeGuitarId && records.some((r) => r.id === rawIdx.activeGuitarId)
      ? rawIdx.activeGuitarId
      : records[0]?.id || '';

  const summaries = records.map(summarizeGuitarForIndex);
  const indexObj = {
    version: 1,
    activeGuitarId,
    guitars: summaries,
  };
  if (records.length > 0 || persistIfEmpty || existsSync(idxPath)) {
    writePrivateJson(idxPath, indexObj);
  }
  return { index: indexObj, records };
}

function getOrderedActiveRuns(guitar) {
  return (guitar.runs || [])
    .filter((r) => r.status === 'active')
    .sort((a, b) => (a.runNumber || 0) - (b.runNumber || 0));
}

function syncLatestScorecardFile(guitar, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const gDir = getSafeGuitarDir(guitar.id, guitarsRoot);
  if (!gDir) return null;
  const activeRuns = getOrderedActiveRuns(guitar);
  const latest = activeRuns[activeRuns.length - 1] || null;
  guitar.latestRunId = latest ? latest.runId : '';

  const latestScDest = join(gDir, 'latest_scorecard.json');
  if (!latest) {
    if (existsSync(latestScDest)) {
      try {
        unlinkSync(latestScDest);
      } catch {}
    }
    return null;
  }

  const srcPath = join(gDir, 'runs', latest.runId, 'scorecard.json');
  if (existsSync(srcPath)) {
    copyFileSync(srcPath, latestScDest);
    return readJsonOrNull(latestScDest);
  }
  return null;
}

function loadEpochScorecardRecords(guitar, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const gDir = getSafeGuitarDir(guitar.id, guitarsRoot);
  if (!gDir) return [];
  const targetEpoch = guitar.baselineEpoch || 1;
  const activeSameEpoch = getOrderedActiveRuns(guitar).filter(
    (r) => (r.epoch || 1) === targetEpoch
  );
  const out = [];
  for (const r of activeSameEpoch) {
    const sc = readJsonOrNull(join(gDir, 'runs', r.runId, 'scorecard.json'));
    if (sc) {
      out.push({
        runId: r.runId,
        runNumber: r.runNumber,
        epoch: r.epoch || 1,
        createdAt: r.createdAt,
        scorecard: sc,
      });
    }
  }
  return out;
}

export function syncActiveContextMarkdown(guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  if (!existsSync(root)) return '';
  const { index, records } = loadLockerIndex(root);
  const mdPath = join(root, 'active_context.md');
  const activeGuitar = records.find((r) => r.id === index.activeGuitarId) || records[0] || null;

  if (!activeGuitar && !existsSync(mdPath)) {
    return '';
  }

  const lines = [];
  lines.push('# AmpTailor Active Guitar & Latest Bench Context');
  lines.push('');
  lines.push(`- **Updated:** \`${new Date().toISOString()}\``);

  if (!activeGuitar) {
    lines.push('- **Active Guitar:** *(No guitar registered yet)*');
    writePrivateFile(mdPath, lines.join('\n') + '\n');
    return mdPath;
  }

  const gDir = getSafeGuitarDir(activeGuitar.id, root);
  const activeRuns = getOrderedActiveRuns(activeGuitar);
  const latestRun = activeRuns[activeRuns.length - 1] || null;
  const latestSc = gDir ? readJsonOrNull(join(gDir, 'latest_scorecard.json')) : null;
  const latestDrift =
    gDir && latestRun
      ? readJsonOrNull(join(gDir, 'runs', latestRun.runId, 'drift_report.json'))
      : null;

  const hwSummary = formatHardwareTraitsSummary(activeGuitar);

  lines.push(`- **Active Guitar:** **${activeGuitar.name}** (\`${activeGuitar.id}\`)`);
  lines.push(
    `- **Specs:** \`${hwSummary}\` • Known Gauge Setting: \`${activeGuitar.knownStringSet || 'auto'}\``
  );
  if (activeGuitar.notes) {
    lines.push(`- **Guitar Notes:** ${activeGuitar.notes}`);
  }
  lines.push(
    `- **Latest Active Baseline Run:** ${
      latestRun
        ? `**Run #${latestRun.runNumber}** (\`${latestRun.runId}\`, recorded \`${latestRun.createdAt}\`, resolution: \`${latestRun.resolution}\`)`
        : '*(No Bench Check runs recorded yet for this guitar)*'
    }`
  );
  lines.push('');

  if (!latestRun || !latestSc) {
    lines.push(
      '> **Note for AmpTailor:** No 1 MΩ Bench Check run has been completed for this guitar yet. Invite the player to click **Start Bench Check** on the right-hand Guitar Workbench whenever electrical/acoustic measurements are needed.'
    );
  } else {
    if (latestRun.hasMeaningfulDrift && latestRun.resolution === 'needs_review' && latestDrift) {
      lines.push('## ⚠️ PENDING DRIFT REVIEW — ENGAGE PLAYER BEFORE REWORKING PRESETS');
      lines.push('');
      lines.push(
        `Run #${latestRun.runNumber} flagged **${latestDrift.driftItems?.length || 1} meaningful difference(s)** compared to Run #${latestDrift.comparedAgainstRunNumber || latestRun.runNumber - 1} (\`pendingDriftReview: true\`):`
      );
      for (const item of latestDrift.driftItems || []) {
        lines.push(
          `- **${item.title}** (\`${item.deltaDisplay}\` • Preset Impact: **${item.presetImpactLabel}**)`
        );
        lines.push(`  - Previous: \`${item.prevDisplay}\` → Latest: \`${item.newDisplay}\``);
        lines.push(`  - *Likely Guitar Change:* ${item.likelyChange}`);
        lines.push(`  - *Possible Measurement Slip:* ${item.possibleSlip}`);
        lines.push(`  - *Tone/Preset Impact:* ${item.presetAdvice}`);
      }
      lines.push('');
      lines.push(
        '**Required Action:** Ask the player whether this reflects a real change to the guitar (confirm change & re-tailor affected presets if needed) or a test slip (they can click **Re-Test Only Flagged Step(s)** or **Discard Run** in the right-hand Workbench).'
      );
      lines.push('');
    } else if (latestRun.resolution === 'change_confirmed' && latestRun.changeNote) {
      lines.push(
        `> **Confirmed Guitar Update (Epoch #${latestRun.epoch}):** "${latestRun.changeNote}" — Always voice presets to this latest Run #${latestRun.runNumber} baseline.`
      );
      lines.push('');
    }

    const totalMetrics = Array.isArray(latestSc.metrics) ? latestSc.metrics.length : 16;
    const specCnt =
      latestSc.specCount ?? (latestSc.metrics || []).filter((m) => m.status === 'Spec').length;
    const healthTot =
      (latestSc.healthyCount ?? 0) +
      (latestSc.attentionCount ?? 0) +
      (latestSc.inconclusiveCount ?? 0);
    lines.push(
      `## Latest Active Run #${latestRun.runNumber} — ${totalMetrics}-Item Scorecard (\`latest_scorecard.json\`)`
    );
    lines.push('');
    lines.push(
      `- **Detected Tuning:** \`${latestSc.detectedTuning || 'Standard'}\` • **Estimated Strings:** \`${latestSc.detectedStringSet || 'Unknown'}\` • **Summary:** \`${latestSc.healthyCount}/${healthTot} Health Checks Passed\`, \`${specCnt} Specs\`, \`${latestSc.attentionCount} Attention\``
    );
    lines.push('');
    for (const m of latestSc.metrics || []) {
      lines.push(`- **${m.number}. ${m.title}:** \`${m.measuredValue}\` (*${m.status}*)`);
    }
    lines.push('');

    const epochRecords = loadEpochScorecardRecords(activeGuitar, root);
    if (epochRecords.length >= 2) {
      const prevRec = epochRecords[epochRecords.length - 2];
      const curRec = epochRecords[epochRecords.length - 1];
      const { varianceMatrix } = computeGuitarDriftAndVariance(
        activeGuitar,
        prevRec.scorecard,
        curRec.scorecard,
        epochRecords
      );
      lines.push(
        `## Multi-Run Repeatability (Epoch #${activeGuitar.baselineEpoch} • ${epochRecords.length} Active Runs)`
      );
      lines.push('');
      for (const row of varianceMatrix.rows) {
        if (row.sampleCount < 2) continue;
        lines.push(
          `- **${row.label}:** Mean \`${row.formattedMean}\` • Latest |Δ| \`${row.formattedAbsDelta}\` • CV \`${row.formattedCv}\``
        );
      }
      lines.push('');
    }
  }

  const confirmedChanges = (activeGuitar.runs || []).filter(
    (r) => r.status === 'active' && r.changeNote
  );
  if (confirmedChanges.length > 0) {
    lines.push('## Guitar Service & Upgrade Timeline');
    lines.push('');
    for (const r of confirmedChanges) {
      lines.push(
        `- **Run #${r.runNumber}** (Epoch #${r.epoch}, \`${r.createdAt}\`): ${r.changeNote}`
      );
    }
    lines.push('');
  }

  if (index.guitars.length > 1) {
    lines.push('## Other Guitars in Locker');
    lines.push('');
    for (const g of index.guitars) {
      if (g.id === activeGuitar.id) continue;
      lines.push(
        `- **${g.name}** (\`${g.id}\` • ${g.scaleLengthInches.toFixed(2)}" • ${g.activeRunCount} active run(s))`
      );
    }
    lines.push('');
  }

  writePrivateFile(mdPath, lines.join('\n') + '\n');
  return mdPath;
}

// ---------------------------------------------------------------------------
// Public Guitar Locker Operations
// ---------------------------------------------------------------------------

export function createGuitar(input = {}, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const name = String(input.name || '').trim() || 'Electric Guitar';
  const inferred = lookupGuitarSpecsByModelName(name);
  const traits = normalizeHardwareTraits({
    scaleLengthInches: input.scaleLengthInches ?? inferred.scaleLengthInches,
    pickupSelector: input.pickupSelector ?? inferred.pickupSelector,
    knobLayout: input.knobLayout ?? inferred.knobLayout,
    fretCount: input.fretCount ?? inferred.fretCount,
    controlStyle: input.controlStyle,
  });
  const rawGauge = String(input.knownStringSet || 'auto').trim().toLowerCase();
  const knownStringSet = ['008', '009', '010', '011'].includes(rawGauge) ? rawGauge : 'auto';
  const notes = String(input.notes || '').trim().slice(0, 400);
  const preferredDeviceUid = String(input.preferredDeviceUid || '').trim();
  const preferredChannel = Math.max(
    1,
    Math.min(64, parseInt(String(input.preferredChannel || '5'), 10) || 5)
  );

  const slug = slugifyName(name);
  const suffix = randomBytes(3).toString('hex');
  const id = `gtr_${slug}_${suffix}`;
  const gDir = getSafeGuitarDir(id, root, { createRoot: true });
  if (!gDir) throw new Error('Could not create guitar directory');
  mkdirSync(join(gDir, 'runs'), { recursive: true });

  const now = new Date().toISOString();
  const guitar = {
    id,
    name,
    ...traits,
    knownStringSet,
    notes,
    preferredDeviceUid,
    preferredChannel,
    createdAt: now,
    updatedAt: now,
    latestRunId: '',
    baselineEpoch: 1,
    runs: [],
  };
  writePrivateJson(join(gDir, 'guitar.json'), guitar);

  const { index } = loadLockerIndex(root, { persistIfEmpty: true });
  if (input.setActive !== false || !index.activeGuitarId) {
    index.activeGuitarId = id;
    writePrivateJson(getIndexFilePath(root), index);
  }
  syncActiveContextMarkdown(root);
  return getGuitarWorkbenchDetail(id, root);
}

export function updateGuitar(guitarId, patch = {}, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Guitar not found');

  if (typeof patch.name === 'string' && patch.name.trim()) {
    guitar.name = patch.name.trim().slice(0, 90);
  }
  const nextTraits = normalizeHardwareTraits({
    scaleLengthInches: patch.scaleLengthInches ?? guitar.scaleLengthInches,
    pickupSelector: patch.pickupSelector ?? guitar.pickupSelector,
    knobLayout: patch.knobLayout ?? guitar.knobLayout,
    fretCount: patch.fretCount ?? guitar.fretCount,
    controlStyle: patch.controlStyle ?? guitar.controlStyle,
  });
  Object.assign(guitar, nextTraits);

  if (patch.knownStringSet !== undefined) {
    const g = String(patch.knownStringSet || 'auto').trim().toLowerCase();
    guitar.knownStringSet = ['008', '009', '010', '011'].includes(g) ? g : 'auto';
  }
  if (typeof patch.notes === 'string') {
    guitar.notes = patch.notes.trim().slice(0, 400);
  }
  if (typeof patch.preferredDeviceUid === 'string') {
    guitar.preferredDeviceUid = patch.preferredDeviceUid.trim();
  }
  if (patch.preferredChannel !== undefined) {
    const ch = parseInt(String(patch.preferredChannel), 10);
    if (Number.isFinite(ch) && ch >= 1 && ch <= 64) {
      guitar.preferredChannel = ch;
    }
  }

  guitar.updatedAt = new Date().toISOString();
  writePrivateJson(getGuitarJsonPath(guitar.id, root), guitar);
  loadLockerIndex(root, { persistIfEmpty: true });
  syncActiveContextMarkdown(root);
  return getGuitarWorkbenchDetail(guitar.id, root);
}

export function selectActiveGuitar(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Guitar not found');

  const { index } = loadLockerIndex(root);
  index.activeGuitarId = guitar.id;
  writePrivateJson(getIndexFilePath(root), index);
  syncActiveContextMarkdown(root);
  return getGuitarWorkbenchDetail(guitar.id, root);
}

export function deleteGuitar(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const gDir = getSafeGuitarDir(guitarId, root);
  if (!gDir || !existsSync(gDir)) {
    throw new Error('Guitar not found');
  }
  rmSync(gDir, { recursive: true, force: true });
  const { index } = loadLockerIndex(root);
  syncActiveContextMarkdown(root);
  return getGuitarWorkbenchDetail(index.activeGuitarId || '', root);
}

export function deleteGuitarForTest(guitarId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  try {
    deleteGuitar(guitarId, guitarsRoot);
  } catch {
    const root = resolvePath(guitarsRoot);
    loadLockerIndex(root);
    syncActiveContextMarkdown(root);
  }
}

export function createGuitarBenchRun(guitarId, options = {}, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Active guitar not found');

  if (options.preferredDeviceUid || options.preferredChannel) {
    if (typeof options.preferredDeviceUid === 'string' && options.preferredDeviceUid.trim()) {
      guitar.preferredDeviceUid = options.preferredDeviceUid.trim();
    }
    if (options.preferredChannel) {
      const ch = parseInt(String(options.preferredChannel), 10);
      if (Number.isFinite(ch) && ch >= 1 && ch <= 64) guitar.preferredChannel = ch;
    }
    guitar.updatedAt = new Date().toISOString();
    writePrivateJson(getGuitarJsonPath(guitar.id, root), guitar);
  }

  const maxRunNum = (guitar.runs || []).reduce((m, r) => Math.max(m, r.runNumber || 0), 0);
  const nextNum = maxRunNum + 1;
  const ts = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
  const rand = randomBytes(2).toString('hex');
  const runId = `run_${String(nextNum).padStart(3, '0')}_${ts}_${rand}`;
  const runDir = getSafeGuitarRunDir(guitar.id, runId, root, { createDirs: true });
  if (!runDir) throw new Error('Could not initialize guitar run directory');
  mkdirSync(runDir, { recursive: true });

  const context = {
    guitarId: guitar.id,
    guitarName: guitar.name,
    controlStyle: guitar.controlStyle || 'les_paul',
    pickupSelector: guitar.pickupSelector || '3way_lp',
    knobLayout: guitar.knobLayout || '2v2t',
    fretCount: Number(guitar.fretCount || 22),
    scaleLengthInches: Number(guitar.scaleLengthInches || 24.75),
    ...(guitar.knownStringSet && guitar.knownStringSet !== 'auto'
      ? { knownStringSet: guitar.knownStringSet }
      : {}),
  };
  writePrivateJson(join(runDir, 'context.json'), context);

  return {
    ok: true,
    guitarId: guitar.id,
    runId,
    provisionalRunNumber: nextNum,
    runDir,
    context,
  };
}

export function prepareGuitarRunPartialRetest(
  guitarId,
  runId,
  stepIds = [],
  allStepSpecs = [],
  guitarsRoot = DEFAULT_GUITARS_ROOT
) {
  const root = resolvePath(guitarsRoot);
  const runDir = getSafeGuitarRunDir(guitarId, runId, root);
  if (!runDir || !existsSync(runDir)) {
    throw new Error('Target bench run directory not found');
  }
  const cleanSteps = Array.isArray(stepIds)
    ? stepIds.map((s) => String(s || '').trim()).filter((s) => /^[a-z0-9_]{2,48}$/.test(s))
    : [];
  if (cleanSteps.length === 0) {
    throw new Error('At least one stepId is required for partial re-test');
  }

  const stemsToArchive = new Set(cleanSteps);
  for (const spec of allStepSpecs || []) {
    if (cleanSteps.includes(spec.id) && Array.isArray(spec.aliases)) {
      for (const al of spec.aliases) stemsToArchive.add(al);
    }
  }

  const ts = new Date().toISOString().replace(/[-:T.Z]/g, '').slice(0, 15);
  const archiveDir = join(runDir, 'archived_retest', ts);
  const archivedFiles = [];

  for (const fname of readdirSync(runDir)) {
    if (!fname.endsWith('.wav')) continue;
    for (const stem of stemsToArchive) {
      if (fname === `${stem}.wav` || fname.startsWith(`${stem}_try`)) {
        mkdirSync(archiveDir, { recursive: true });
        renameSync(join(runDir, fname), join(archiveDir, fname));
        archivedFiles.push(fname);
        break;
      }
    }
  }

  // If Step 7 (open strings) is being re-tested, clear cached openStrings so it locks fresh;
  // otherwise keep openStrings intact so Fret-12 / Nut / Chromatic steps validate immediately!
  if (stemsToArchive.has('s7_open_strings') || stemsToArchive.has('4a_open_strings')) {
    const ctxPath = join(runDir, 'context.json');
    const ctx = readJsonOrNull(ctxPath);
    if (ctx && typeof ctx === 'object') {
      delete ctx.openStrings;
      delete ctx.tuningLabel;
      writePrivateJson(ctxPath, ctx);
    }
  }

  return {
    ok: true,
    guitarId,
    runId,
    stepIds: cleanSteps,
    archivedFiles,
  };
}

export function recordScoredGuitarRun(
  guitarId,
  runId,
  scorecard,
  guitarsRoot = DEFAULT_GUITARS_ROOT
) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Guitar not found');
  const runDir = getSafeGuitarRunDir(guitar.id, runId, root, { createDirs: true });
  if (!runDir) throw new Error('Invalid run directory');
  mkdirSync(runDir, { recursive: true });

  // Ensure scorecard.json is persisted inside runDir (when invoked directly in tests or CLI)
  const scPath = join(runDir, 'scorecard.json');
  writePrivateJson(scPath, scorecard);

  // Identify previous active run BEFORE this runId
  const priorActiveRuns = getOrderedActiveRuns(guitar).filter((r) => r.runId !== runId);
  const prevRunMeta = priorActiveRuns[priorActiveRuns.length - 1] || null;
  const prevScorecard = prevRunMeta
    ? readJsonOrNull(join(getSafeGuitarDir(guitar.id, root), 'runs', prevRunMeta.runId, 'scorecard.json'))
    : null;

  let existingEntry = guitar.runs.find((r) => r.runId === runId);
  const now = new Date().toISOString();
  if (!existingEntry) {
    const maxRunNum = guitar.runs.reduce((m, r) => Math.max(m, r.runNumber || 0), 0);
    existingEntry = {
      runId,
      runNumber: maxRunNum + 1,
      epoch: guitar.baselineEpoch || 1,
      createdAt: scorecard.generatedAt || now,
      updatedAt: now,
      status: 'active',
      resolution: prevRunMeta ? 'variance_confirmed' : 'baseline',
      changeNote: '',
      detectedTuning: scorecard.detectedTuning || '',
      detectedStringSet: scorecard.detectedStringSet || '',
      healthyCount: scorecard.healthyCount ?? 0,
      specCount: scorecard.specCount ?? 0,
      attentionCount: scorecard.attentionCount ?? 0,
      inconclusiveCount: scorecard.inconclusiveCount ?? 0,
      totalMetrics: Array.isArray(scorecard.metrics) ? scorecard.metrics.length : 16,
      hasMeaningfulDrift: false,
      hasPresetImpactDrift: false,
      flaggedStepIds: [],
    };
    guitar.runs.push(existingEntry);
  } else {
    existingEntry.updatedAt = now;
    existingEntry.status = 'active';
    existingEntry.detectedTuning = scorecard.detectedTuning || existingEntry.detectedTuning || '';
    existingEntry.detectedStringSet =
      scorecard.detectedStringSet || existingEntry.detectedStringSet || '';
    existingEntry.healthyCount = scorecard.healthyCount ?? 0;
    existingEntry.specCount = scorecard.specCount ?? existingEntry.specCount ?? 0;
    existingEntry.attentionCount = scorecard.attentionCount ?? 0;
    existingEntry.inconclusiveCount = scorecard.inconclusiveCount ?? 0;
    existingEntry.totalMetrics = Array.isArray(scorecard.metrics)
      ? scorecard.metrics.length
      : existingEntry.totalMetrics || 16;
  }

  // Temporarily sync epoch records including this updated run to compute full variance matrix
  const epochRecords = [];
  for (const r of getOrderedActiveRuns(guitar)) {
    if ((r.epoch || 1) !== (guitar.baselineEpoch || 1)) continue;
    const sc =
      r.runId === runId
        ? scorecard
        : readJsonOrNull(join(getSafeGuitarDir(guitar.id, root), 'runs', r.runId, 'scorecard.json'));
    if (sc) {
      epochRecords.push({
        runId: r.runId,
        runNumber: r.runNumber,
        epoch: r.epoch || 1,
        createdAt: r.createdAt,
        scorecard: sc,
      });
    }
  }

  const analysis = computeGuitarDriftAndVariance(guitar, prevScorecard, scorecard, epochRecords);

  if (!prevRunMeta) {
    existingEntry.resolution = 'baseline';
    existingEntry.hasMeaningfulDrift = false;
    existingEntry.hasPresetImpactDrift = false;
    existingEntry.flaggedStepIds = [];
  } else if (analysis.hasMeaningfulDrift) {
    existingEntry.resolution = 'needs_review';
    existingEntry.hasMeaningfulDrift = true;
    existingEntry.hasPresetImpactDrift = analysis.hasPresetImpactDrift;
    existingEntry.flaggedStepIds = analysis.flaggedStepIds;
  } else {
    existingEntry.resolution = 'variance_confirmed';
    existingEntry.hasMeaningfulDrift = false;
    existingEntry.hasPresetImpactDrift = false;
    existingEntry.flaggedStepIds = [];
  }

  const driftReport = {
    version: 1,
    guitarId: guitar.id,
    guitarName: guitar.name,
    runId,
    runNumber: existingEntry.runNumber,
    epoch: existingEntry.epoch,
    comparedAgainstRunId: prevRunMeta ? prevRunMeta.runId : null,
    comparedAgainstRunNumber: prevRunMeta ? prevRunMeta.runNumber : null,
    generatedAt: now,
    resolution: existingEntry.resolution,
    changeNote: existingEntry.changeNote || '',
    hasMeaningfulDrift: analysis.hasMeaningfulDrift,
    hasPresetImpactDrift: analysis.hasPresetImpactDrift,
    flaggedStepIds: analysis.flaggedStepIds,
    driftItems: analysis.driftItems,
  };
  writePrivateJson(join(runDir, 'drift_report.json'), driftReport);

  // Always promote latest active (non-discarded) run to latestRunId & latest_scorecard.json
  syncLatestScorecardFile(guitar, root);
  guitar.updatedAt = now;
  writePrivateJson(getGuitarJsonPath(guitar.id, root), guitar);
  loadLockerIndex(root);
  syncActiveContextMarkdown(root);

  return getGuitarWorkbenchDetail(guitar.id, root);
}

export function resolveGuitarRun(
  guitarId,
  runId,
  { action, changeNote = '' } = {},
  guitarsRoot = DEFAULT_GUITARS_ROOT
) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Guitar not found');
  const runEntry = guitar.runs.find((r) => r.runId === runId);
  if (!runEntry) throw new Error('Bench run not found on this guitar');

  const runDir = getSafeGuitarRunDir(guitar.id, runId, root);
  const driftPath = runDir ? join(runDir, 'drift_report.json') : null;
  const driftReport = readJsonOrNull(driftPath);
  const now = new Date().toISOString();

  if (action === 'confirm_change') {
    guitar.baselineEpoch = (guitar.baselineEpoch || 1) + 1;
    runEntry.epoch = guitar.baselineEpoch;
    runEntry.status = 'active';
    runEntry.resolution = 'change_confirmed';
    runEntry.changeNote =
      String(changeNote || '').trim().slice(0, 280) || 'Confirmed guitar upgrade / setup change';
    runEntry.updatedAt = now;
    if (driftReport && driftPath) {
      driftReport.resolution = 'change_confirmed';
      driftReport.epoch = runEntry.epoch;
      driftReport.changeNote = runEntry.changeNote;
      driftReport.resolvedAt = now;
      writePrivateJson(driftPath, driftReport);
    }
  } else if (action === 'confirm_variance') {
    runEntry.status = 'active';
    runEntry.resolution = 'variance_confirmed';
    if (typeof changeNote === 'string' && changeNote.trim()) {
      runEntry.changeNote = changeNote.trim().slice(0, 280);
    }
    runEntry.updatedAt = now;
    if (driftReport && driftPath) {
      driftReport.resolution = 'variance_confirmed';
      driftReport.changeNote = runEntry.changeNote || '';
      driftReport.resolvedAt = now;
      writePrivateJson(driftPath, driftReport);
    }
  } else if (action === 'discard') {
    runEntry.status = 'discarded';
    runEntry.resolution = 'discarded';
    runEntry.updatedAt = now;
    if (driftReport && driftPath) {
      driftReport.resolution = 'discarded';
      driftReport.resolvedAt = now;
      writePrivateJson(driftPath, driftReport);
    }
  } else if (action === 'restore') {
    const otherActive = getOrderedActiveRuns(guitar).filter((r) => r.runId !== runId);
    runEntry.status = 'active';
    runEntry.resolution = runEntry.hasMeaningfulDrift
      ? 'needs_review'
      : otherActive.length === 0
        ? 'baseline'
        : 'variance_confirmed';
    runEntry.updatedAt = now;
    if (driftReport && driftPath) {
      driftReport.resolution = runEntry.resolution;
      driftReport.resolvedAt = now;
      writePrivateJson(driftPath, driftReport);
    }
  } else {
    throw new Error(`Unsupported run resolution action: ${action}`);
  }

  syncLatestScorecardFile(guitar, root);
  guitar.updatedAt = now;
  writePrivateJson(getGuitarJsonPath(guitar.id, root), guitar);
  loadLockerIndex(root);
  syncActiveContextMarkdown(root);

  return getGuitarWorkbenchDetail(guitar.id, root);
}

export function loadSpecificGuitarRun(guitarId, runId, guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const guitar = readGuitarRecord(guitarId, root);
  if (!guitar) throw new Error('Guitar not found');
  const runMeta = guitar.runs.find((r) => r.runId === runId);
  if (!runMeta) throw new Error('Run not found');
  const runDir = getSafeGuitarRunDir(guitar.id, runId, root);
  const scorecard = runDir ? readJsonOrNull(join(runDir, 'scorecard.json')) : null;
  const driftReport = runDir ? readJsonOrNull(join(runDir, 'drift_report.json')) : null;
  if (!scorecard) throw new Error('Scorecard not found for this run');
  return {
    ok: true,
    guitarId: guitar.id,
    runId,
    runMeta,
    scorecard,
    driftReport,
  };
}

export function getGuitarWorkbenchDetail(guitarId = '', guitarsRoot = DEFAULT_GUITARS_ROOT) {
  const root = resolvePath(guitarsRoot);
  const { index, records } = loadLockerIndex(root);
  const targetId =
    guitarId && records.some((r) => r.id === guitarId) ? guitarId : index.activeGuitarId;
  const guitar = records.find((r) => r.id === targetId) || null;

  if (!guitar) {
    return {
      ok: true,
      activeGuitarId: '',
      guitars: index.guitars,
      guitar: null,
      latestRun: null,
      latestScorecard: null,
      latestDriftReport: null,
      varianceMatrix: { baselineEpoch: 1, runCount: 0, columns: [], rows: [] },
    };
  }

  const gDir = getSafeGuitarDir(guitar.id, root);
  const activeRuns = getOrderedActiveRuns(guitar);
  const latestRun = activeRuns[activeRuns.length - 1] || null;
  if (guitar.latestRunId !== (latestRun ? latestRun.runId : '')) {
    syncLatestScorecardFile(guitar, root);
    writePrivateJson(getGuitarJsonPath(guitar.id, root), guitar);
  }

  const latestScorecard =
    gDir && latestRun ? readJsonOrNull(join(gDir, 'latest_scorecard.json')) : null;
  const latestDriftReport =
    gDir && latestRun
      ? readJsonOrNull(join(gDir, 'runs', latestRun.runId, 'drift_report.json'))
      : null;

  const epochRecords = loadEpochScorecardRecords(guitar, root);
  const prevEpochSc =
    epochRecords.length >= 2 ? epochRecords[epochRecords.length - 2].scorecard : null;
  const curEpochSc =
    epochRecords.length >= 1 ? epochRecords[epochRecords.length - 1].scorecard : null;
  const { varianceMatrix } = computeGuitarDriftAndVariance(
    guitar,
    prevEpochSc,
    curEpochSc,
    epochRecords
  );

  return {
    ok: true,
    activeGuitarId: index.activeGuitarId,
    guitars: loadLockerIndex(root).index.guitars,
    guitar,
    latestRun,
    latestScorecard,
    latestDriftReport,
    varianceMatrix,
  };
}
