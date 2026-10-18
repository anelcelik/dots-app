# Icons

Generated 2026-08-26 from `source.svg` via `sharp` (Node) — this
environment initially had no image tooling (no ImageMagick/PIL, no
`sharp` runtime compatible with the installed Node version), so these
were missing for a while; see git history if you need the story. Fixed
by installing `sharp@0.33.5` (works on Node 18, unlike newer sharp
majors which require Node 20+).

- `icon-192.png` (192×192)
- `icon-512.png` (512×512)
- `icon-512-maskable.png` (512×512) — same source as `icon-512.png`;
  the artwork's content already sits well inside the maskable safe
  zone (the box+dots occupy ~31% of the canvas, centered), so no extra
  padding was needed.
- `apple-touch-icon.png` (180×180)
- `favicon-32.png` (32×32)

To regenerate after changing `source.svg`:

```bash
node -e "
const sharp = require('sharp');
const src = './source.svg';
const jobs = [[192,'icon-192.png'],[512,'icon-512.png'],[512,'icon-512-maskable.png'],[180,'apple-touch-icon.png'],[32,'favicon-32.png']];
Promise.all(jobs.map(([s,o]) => sharp(src).resize(s,s).png().toFile(o))).then(()=>console.log('done'));
"
```
