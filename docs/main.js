const app = Elm.Main.init({ node: document.getElementById("app") });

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

function beep(freq, duration, delay = 0, volume = 0.5) {
  const c = audio();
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

const cues = {
  // Start of a set: rising two-tone.
  start: () => {
    beep(880, 0.15);
    beep(1320, 0.3, 0.18);
  },
  // Halfway through a set: one mid tone.
  half: () => beep(660, 0.3),
  // 4, 3, 2, 1 seconds left.
  tick: () => beep(1000, 0.12),
  // 0: end of the set (fifth beep, longer).
  end: () => beep(1000, 0.6),
  // End of the whole session.
  done: () => {
    beep(880, 0.2);
    beep(1100, 0.2, 0.22);
    beep(1320, 0.6, 0.44);
  },
};

if (app.ports.cue) {
  app.ports.cue.subscribe((name) => cues[name]?.());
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
