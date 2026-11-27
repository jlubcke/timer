// ---- Saved settings ----
// A Home Screen app keeps its own storage, which iOS doesn't clear the way it
// can for websites in Safari.

const SETTINGS_KEY = "practice-timer.settings";

function loadSettings() {
  try {
    return JSON.parse(localStorage.getItem(SETTINGS_KEY));
  } catch {
    return null;
  }
}

const app = Elm.Main.init({ node: document.getElementById("app"), flags: loadSettings() });

app.ports.saveSettings?.subscribe((settings) => {
  try {
    localStorage.setItem(SETTINGS_KEY, JSON.stringify(settings));
  } catch (e) {
    console.warn("Could not save settings", e);
  }
});

// ---- Sound cues (Web Audio, no files needed) ----

let ctx;

function audio() {
  if (!ctx) ctx = new (window.AudioContext || window.webkitAudioContext)();
  // iOS can leave the context "suspended" or "interrupted" (e.g. after a call).
  if (ctx.state !== "running") ctx.resume();
  return ctx;
}

// iOS only allows audio to start inside a user gesture; unlock on every tap.
["touchend", "click"].forEach((type) => document.addEventListener(type, audio, { passive: true }));

// Plain sine beep (the final five-beep countdown).
function beep(c, freq, duration, delay = 0, volume = 0.5) {
  const t = c.currentTime + delay;
  const osc = c.createOscillator();
  const gain = c.createGain();
  osc.type = "sine";
  osc.frequency.value = freq;
  gain.gain.setValueAtTime(0.0001, t);
  gain.gain.exponentialRampToValueAtTime(volume, t + 0.01);
  gain.gain.exponentialRampToValueAtTime(0.0001, t + duration);
  osc.connect(gain).connect(c.destination);
  osc.start(t);
  osc.stop(t + duration + 0.05);
}

// Compressor + make-up gain shared by the punchy cues: louder without harsh clipping.
function punchBus(c) {
  if (!c._punchBus) {
    const comp = c.createDynamicsCompressor();
    comp.threshold.value = -24;
    comp.knee.value = 6;
    comp.ratio.value = 8;
    comp.attack.value = 0.002;
    comp.release.value = 0.1;
    const makeup = c.createGain();
    makeup.gain.value = 1.7;
    comp.connect(makeup).connect(c.destination);
    c._punchBus = comp;
  }
  return c._punchBus;
}

// Fuller tone: bright low-passed sawtooth plus a sine an octave below,
// hard attack and a sustained body before the release.
function punch(c, freq, duration, delay = 0) {
  const t = c.currentTime + delay;
  const env = c.createGain();
  env.gain.setValueAtTime(0.0001, t);
  env.gain.exponentialRampToValueAtTime(1, t + 0.005);
  env.gain.setValueAtTime(1, t + duration * 0.6);
  env.gain.exponentialRampToValueAtTime(0.0001, t + duration);
  env.connect(punchBus(c));

  const filter = c.createBiquadFilter();
  filter.type = "lowpass";
  filter.frequency.value = freq * 4;

  const layers = [
    { type: "sawtooth", freq, level: 0.6, through: filter },
    { type: "sine", freq: freq / 2, level: 0.7 },
  ];
  filter.connect(env);
  for (const l of layers) {
    const osc = c.createOscillator();
    const gain = c.createGain();
    osc.type = l.type;
    osc.frequency.value = l.freq;
    gain.gain.value = l.level;
    osc.connect(gain).connect(l.through ?? env);
    osc.start(t);
    osc.stop(t + duration + 0.05);
  }
}

const cues = {
  // Start of a set: rising two-tone.
  start: (c) => {
    punch(c, 660, 0.2);
    punch(c, 990, 0.45, 0.22);
  },
  // Halfway through a set: one mid tone.
  half: (c) => punch(c, 784, 0.4),
  // 10 s before a rest ends: double knock, "get ready".
  warn: (c) => {
    punch(c, 587, 0.15);
    punch(c, 587, 0.35, 0.2);
  },
  // 4, 3, 2, 1 seconds left.
  tick: (c) => beep(c, 1000, 0.12),
  // 0: end of the set (fifth beep, longer).
  end: (c) => beep(c, 1000, 0.6),
  // End of the whole session.
  done: (c) => {
    punch(c, 660, 0.2);
    punch(c, 880, 0.2, 0.22);
    punch(c, 1320, 0.7, 0.44);
  },
};

function play(name, c = audio()) {
  cues[name]?.(c);
}

if (app.ports.cue) {
  app.ports.cue.subscribe((name) => play(name));
}

// ---- Keep the screen awake while running ----

let wakeLock = null;
let wantAwake = false;

async function acquireWakeLock() {
  if (!("wakeLock" in navigator) || !wantAwake) return;
  try {
    wakeLock = await navigator.wakeLock.request("screen");
  } catch (e) {
    console.warn("Wake lock failed", e);
  }
}

if (app.ports.keepAwake) {
  app.ports.keepAwake.subscribe(async (on) => {
    wantAwake = on;
    if (on) acquireWakeLock();
    else if (wakeLock) {
      await wakeLock.release();
      wakeLock = null;
    }
  });
}

// The lock is dropped when the app goes to the background; re-take it on return.
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") acquireWakeLock();
});

// ---- Offline support ----

if ("serviceWorker" in navigator) {
  window.addEventListener("load", () => navigator.serviceWorker.register("sw.js"));
}
