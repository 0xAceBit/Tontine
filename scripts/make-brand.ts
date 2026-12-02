/**
 * Builds the Tontine brand files in public/: logo, favicon, social preview (OG) image and app icons.
 * The artwork is drawn here as vectors, then rendered to PNG. Run: bun run brand
 */
import { writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import sharp from 'sharp'

const OUT = join(dirname(fileURLToPath(import.meta.url)), '..', 'public')
const GOLD = '#F2B84B'
const TEAL = '#3FB5A5'

const polar = (cx: number, cy: number, r: number, deg: number): [number, number] => {
  const a = ((deg - 90) * Math.PI) / 180
  return [cx + r * Math.cos(a), cy + r * Math.sin(a)]
}
const f = (n: number) => n.toFixed(1)

function arc(cx: number, cy: number, r: number, from: number, to: number): string {
  const [x1, y1] = polar(cx, cy, r, from)
  const [x2, y2] = polar(cx, cy, r, to)
  return `M${f(x1)} ${f(y1)} A${r} ${r} 0 0 1 ${f(x2)} ${f(y2)}`
}

/** A stack of coins seen from slightly above. cx, top is the y of the top face centre. */
function stack(cx: number, top: number, rx: number, layers: number, gap: number): string {
  const ry = rx * 0.33
  let out = ''
  for (let k = layers - 1; k >= 0; k--) {
    const y = top + k * gap
    out += `<path d="M${cx - rx} ${y} v${gap} a${rx} ${ry} 0 0 0 ${2 * rx} 0 v${-gap}" fill="url(#side)" stroke="#6FE0D0" stroke-opacity=".35" stroke-width="1"/>`
  }
  out += `<ellipse cx="${cx}" cy="${top}" rx="${rx}" ry="${ry}" fill="url(#face)" stroke="#8FF0E0" stroke-opacity=".5"/>`
  out += `<ellipse cx="${cx}" cy="${top}" rx="${rx * 0.72}" ry="${ry * 0.72}" fill="none" stroke="#fff" stroke-opacity=".22"/>`
  out += `<ellipse cx="${cx}" cy="${top}" rx="${rx * 0.42}" ry="${ry * 0.42}" fill="none" stroke="#fff" stroke-opacity=".18"/>`
  return out
}

const DEFS = `
<defs>
  <radialGradient id="bg" cx="50%" cy="50%" r="60%"><stop offset="0" stop-color="#101315"/><stop offset="1" stop-color="#08090A"/></radialGradient>
  <radialGradient id="well" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="${TEAL}" stop-opacity=".22"/><stop offset=".6" stop-color="${TEAL}" stop-opacity=".06"/><stop offset="1" stop-color="${TEAL}" stop-opacity="0"/></radialGradient>
  <radialGradient id="halo" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="${GOLD}" stop-opacity=".55"/><stop offset="1" stop-color="${GOLD}" stop-opacity="0"/></radialGradient>
  <linearGradient id="face" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#58CDBB"/><stop offset="1" stop-color="#2F9A8C"/></linearGradient>
  <linearGradient id="side" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#1C655D"/><stop offset=".45" stop-color="#2B8479"/><stop offset="1" stop-color="#18544E"/></linearGradient>
  <linearGradient id="coin" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#F7D27A"/><stop offset="1" stop-color="#C98F2A"/></linearGradient>
</defs>`

/** The full illustration in a 1568 x 882 space, centred on (784, 441). */
function artwork(): string {
  const cx = 784
  const cy = 441
  let ticks = ''
  for (let i = 0; i < 72; i++) {
    const major = i % 9 === 0
    const [x1, y1] = polar(cx, cy, 385, i * 5)
    const [x2, y2] = polar(cx, cy, 385 + (major ? 24 : 9), i * 5)
    ticks += `<line x1="${f(x1)}" y1="${f(y1)}" x2="${f(x2)}" y2="${f(y2)}" stroke="#fff" stroke-opacity="${major ? 0.4 : 0.14}" stroke-width="${major ? 2 : 1.4}"/>`
  }
  let grid = ''
  for (const r of [345, 305, 265, 175, 135]) grid += `<circle cx="${cx}" cy="${cy}" r="${r}" fill="none" stroke="#fff" stroke-opacity=".05" stroke-dasharray="1 7"/>`
  for (let i = 0; i < 24; i++) {
    const [x, y] = polar(cx, cy, 385, i * 15)
    grid += `<line x1="${cx}" y1="${cy}" x2="${f(x)}" y2="${f(y)}" stroke="#fff" stroke-opacity=".03"/>`
  }

  const R = 270
  let segments = ''
  let nodes = ''
  for (let k = 0; k < 8; k++) {
    const a = k * 45
    const hot = k === 1
    const gold = k === 0
    const [nx, ny] = polar(cx, cy, R, a)
    const stroke = hot || gold ? GOLD : '#C9C9C9'
    const op = hot || gold ? 1 : 0.7
    if (hot) nodes += `<circle cx="${f(nx)}" cy="${f(ny)}" r="78" fill="url(#halo)"/>`
    nodes += `<circle cx="${f(nx)}" cy="${f(ny)}" r="${hot ? 26 : 22}" fill="#0A0B0C" stroke="${stroke}" stroke-opacity="${op}" stroke-width="${hot ? 2.5 : 1.6}"/>`
    nodes += `<circle cx="${f(nx)}" cy="${f(ny)}" r="${hot ? 17 : 12}" fill="none" stroke="${stroke}" stroke-opacity="${op * 0.6}"/>`
    nodes += `<circle cx="${f(nx)}" cy="${f(ny)}" r="${hot ? 8 : 5}" fill="${hot || gold ? GOLD : '#BBB'}" fill-opacity="${hot ? 1 : 0.8}"/>`
    const seg = arc(cx, cy, R, a + 7, a + 38)
    segments += `<path d="${seg}" fill="none" stroke="${k === 0 ? '#B8832F' : '#fff'}" stroke-opacity="${k === 0 ? 1 : 0.2}" stroke-width="${k === 0 ? 7 : 5}" stroke-linecap="round"/>`
    const [ax, ay] = polar(cx, cy, 212, a + 22.5)
    segments += `<path d="M-6 -4 L0 3 L6 -4" fill="none" stroke="#fff" stroke-opacity=".4" stroke-width="1.6" transform="translate(${f(ax)} ${f(ay)}) rotate(${a + 22.5 + 90})"/>`
  }

  return `
  <rect x="-200" y="-200" width="1968" height="1282" fill="url(#bg)"/>
  ${grid}
  <circle cx="${cx}" cy="${cy}" r="385" fill="none" stroke="#fff" stroke-opacity=".1"/>
  ${ticks}
  <circle cx="${cx}" cy="${cy}" r="215" fill="none" stroke="#fff" stroke-opacity=".09"/>
  <circle cx="${cx}" cy="${cy}" r="125" fill="url(#well)"/>
  <circle cx="${cx}" cy="${cy}" r="122" fill="none" stroke="${GOLD}" stroke-opacity=".16"/>
  <circle cx="${cx}" cy="${cy}" r="78" fill="none" stroke="#fff" stroke-opacity=".1"/>
  ${segments}
  ${nodes}
  <path d="M784 425 C 778 340 812 292 846 281" fill="none" stroke="${GOLD}" stroke-opacity=".7" stroke-dasharray="2 5"/>
  <path d="M884 266 C 910 254 930 251 950 251" fill="none" stroke="${GOLD}" stroke-opacity=".7" stroke-dasharray="2 5"/>
  ${stack(cx, 463, 92, 6, 16)}
  <g transform="translate(857 274) rotate(-14)">
    <ellipse cx="0" cy="6" rx="30" ry="12" fill="#8A5E1A"/>
    <ellipse cx="0" cy="0" rx="30" ry="12" fill="url(#coin)" stroke="#FFE3A0" stroke-opacity=".6"/>
    <ellipse cx="0" cy="0" rx="19" ry="7.5" fill="none" stroke="#fff" stroke-opacity=".35"/>
  </g>
  ${[[878, 208, 3], [1020, 208, 2.4], [819, 244, 2], [922, 322, 2.4], [1000, 293, 1.8], [947, 167, 1.8]].map(([x, y, r]) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${GOLD}" fill-opacity=".8"/>`).join('')}`
}

/** A simplified mark that stays readable at small sizes. 256 x 256, centred on (128, 128). */
function mark(background: boolean): string {
  const c = 128
  let nodes = ''
  for (let k = 0; k < 8; k++) {
    const [x, y] = polar(c, c, 96, k * 45)
    const hot = k === 1
    const gold = k === 0
    if (hot) nodes += `<circle cx="${f(x)}" cy="${f(y)}" r="34" fill="url(#halo)"/>`
    nodes += `<circle cx="${f(x)}" cy="${f(y)}" r="${hot ? 13 : 10}" fill="#0A0B0C" stroke="${hot || gold ? GOLD : '#CFCFCF'}" stroke-width="${hot ? 4 : 3}"/>`
    if (hot || gold) nodes += `<circle cx="${f(x)}" cy="${f(y)}" r="4.5" fill="${GOLD}"/>`
  }
  return `
  ${background ? '<rect width="256" height="256" rx="56" fill="#0A0B0C"/>' : ''}
  <circle cx="${c}" cy="${c}" r="96" fill="none" stroke="#fff" stroke-opacity=".22" stroke-width="5"/>
  <path d="${arc(c, c, 96, 6, 40)}" fill="none" stroke="#B8832F" stroke-width="8" stroke-linecap="round"/>
  <circle cx="${c}" cy="${c}" r="58" fill="url(#well)"/>
  ${nodes}
  ${stack(c, c + 4, 38, 5, 9)}
  <g transform="translate(150 78) rotate(-14)">
    <ellipse cx="0" cy="3" rx="13" ry="5.5" fill="#8A5E1A"/>
    <ellipse cx="0" cy="0" rx="13" ry="5.5" fill="url(#coin)" stroke="#FFE3A0" stroke-opacity=".6"/>
  </g>`
}

const svg = (w: number, h: number, body: string, viewBox = `0 0 ${w} ${h}`) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="${viewBox}">${DEFS}${body}</svg>\n`

// Social preview: the full illustration, scaled so the outer ring fills the 630px height.
const S = 630 / 882
const og = svg(1200, 630, `<g transform="translate(600 315) scale(${S}) translate(-784 -441)">${artwork()}</g>`)

writeFileSync(join(OUT, 'logo.svg'), svg(256, 256, mark(false)))
writeFileSync(join(OUT, 'favicon.svg'), svg(256, 256, mark(true)))
writeFileSync(join(OUT, 'og.svg'), og)

await sharp(Buffer.from(og)).png().toFile(join(OUT, 'og.png'))
await sharp(Buffer.from(svg(256, 256, mark(true)))).resize(180, 180).png().toFile(join(OUT, 'apple-touch-icon.png'))
await sharp(Buffer.from(svg(256, 256, mark(true)))).resize(512, 512).png().toFile(join(OUT, 'icon-512.png'))
console.log('Brand files written to public/')
