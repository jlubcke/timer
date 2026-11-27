# Practice Timer

Interval timer for practice sessions (sets × rounds with rests), built in Elm and served as a PWA from GitHub Pages.

## Develop

Node comes from `mise.toml` (run `mise trust` once).

```bash
npm install
npm run dev     # builds and serves on http://127.0.0.1:8000
```

## Layout

- `src/Main.elm` – the app (settings, timer, views)
- `docs/` – the static site served by GitHub Pages: `index.html`, `style.css`, `main.js` (ports: sound cues via Web Audio, screen wake lock), `sw.js` (offline), manifest, icons, and the compiled `elm.js` (committed)

## Deploy

No build server: the compiled `docs/elm.js` is committed.

1. `npm run build`, then commit and push to `main`.
2. Once, in the repo: Settings → Pages → Source: **Deploy from a branch**, branch `main`, folder `/docs`.
3. On the iPhone: open https://jlubcke.github.io/timer/ in Safari → Share → **Add to Home Screen**.

## iOS notes

- Sound only plays after a tap, so the Start button unlocks audio.
- Web Audio is silenced by the ringer switch.
- The screen is kept awake while running (Screen Wake Lock, iOS 16.4+).
