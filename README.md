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
- `public/` – everything that gets deployed: `index.html`, `style.css`, `main.js` (ports: sound cues via Web Audio, screen wake lock), `sw.js` (offline), manifest and icons
- `.github/workflows/deploy.yml` – builds and deploys `public/` on push to `main`

## Deploy

1. Push to a GitHub repo on `main`.
2. In the repo: Settings → Pages → Source: **GitHub Actions**.
3. On the iPhone: open the Pages URL in Safari → Share → **Add to Home Screen**.

## iOS notes

- Sound only plays after a tap, so the Start button unlocks audio.
- Web Audio is silenced by the ringer switch.
- The screen is kept awake while running (Screen Wake Lock, iOS 16.4+).
