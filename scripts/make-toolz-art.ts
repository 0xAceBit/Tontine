/**
 * Draws the default Toolz artwork as vector art: a golden spiral of small chairs rising from a glowing
 * cauldron to a gold coin. Writes assets/toolz-art.svg. Turn it into the onchain image with:
 *
 *   bun run toolz:art && bun run toolz:image assets/toolz-art.svg
 */
import { mkdirSync, writeFileSync } from 'node:fs'

const W = 1024
const CX = 512

/** Small deterministic random numbers, so the same artwork is drawn every time. */
function rng(seed: number) {
  let a = seed
  return () => {
    a = (a + 0x6d2b79f5) | 0
    let t = Math.imul(a ^ (a >>> 15), 1 | a)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
const rand = rng(66)
const f = (n: number) => n.toFixed(1)

// ---- spiral geometry ----
const TURNS = 4
const Y_BASE = 812
const Y_TOP = 250
const R_BASE = 178
const THETA_MAX = TURNS * 2 * Math.PI + Math.PI * 0.5

function point(theta: number) {
  const u = theta / THETA_MAX
  const taper = u > 0.82 ? Math.max(0.02, (1 - u) / 0.18) : 1
  const r = R_BASE * (1 - 0.2 * u) * taper
  const x = CX + r * Math.cos(theta)
  const y = Y_BASE - (Y_BASE - Y_TOP) * u + r * 0.17 * Math.sin(theta)
  return { x, y, r }
}

type Pt = { x: number; y: number }
function runs() {
  const front: Pt[][] = []
  const back: Pt[][] = []
  const steps = TURNS * 2 * 48 + 24
  let cur: Pt[] = []
  let curFront = Math.sin(0.001) > 0
  for (let i = 0; i <= steps; i++) {
    const theta = (i / steps) * THETA_MAX
    const p = point(theta)
    const isFront = Math.sin(theta) >= 0
    if (isFront !== curFront && cur.length) {
      cur.push(p)
      ;(curFront ? front : back).push(cur)
      cur = []
      curFront = isFront
    }
    cur.push(p)
  }
  if (cur.length) (curFront ? front : back).push(cur)
  return { front, back }
}
const toPath = (pts: Pt[]) => pts.map((p, i) => `${i ? 'L' : 'M'}${f(p.x)} ${f(p.y)}`).join('')

// ---- pieces ----
function chair(x: number, y: number, dir: 1 | -1, scale: number) {
  return `<g transform="translate(${f(x)} ${f(y - 6)}) scale(${dir * scale} ${scale})">
<g fill="url(#chairGold)" stroke="#6b410a" stroke-width="1.1" stroke-linejoin="round">
<rect x="-15" y="-46" width="5" height="46" rx="1.5"/>
<rect x="-15" y="-46" width="19" height="5" rx="2"/>
<rect x="-15" y="-36" width="17" height="4" rx="2"/>
<rect x="-15" y="-24" width="31" height="6" rx="2"/>
<rect x="11" y="-18" width="5" height="18" rx="1.5"/>
</g>
<rect x="-14" y="-45" width="2" height="40" fill="#fff6c8" opacity=".55"/>
</g>`
}

function star(x: number, y: number, s: number, o = 1) {
  const k = s * 0.18
  return `<path d="M${f(x)} ${f(y - s)}Q${f(x + k)} ${f(y - k)} ${f(x + s)} ${f(y)}Q${f(x + k)} ${f(y + k)} ${f(x)} ${f(y + s)}Q${f(x - k)} ${f(y + k)} ${f(x - s)} ${f(y)}Q${f(x - k)} ${f(y - k)} ${f(x)} ${f(y - s)}Z" fill="#fff4c4" opacity="${o}" filter="url(#soft)"/>`
}

function particles() {
  let out = ''
  for (let i = 0; i < 170; i++) {
    const gold = rand() < 0.62
    const spread = gold ? 270 : 420
    const x = CX + (rand() - 0.5) * 2 * spread
    const y = gold ? 120 + rand() * 760 : 300 + rand() * 700
    const r = 0.8 + rand() * (gold ? 2.6 : 3.4)
    const c = gold ? '#ffd56b' : '#38e8d8'
    const o = 0.18 + rand() * 0.6
    out += `<circle cx="${f(x)}" cy="${f(y)}" r="${f(r)}" fill="${c}" opacity="${f(o)}"${r > 2.4 ? ' filter="url(#soft)"' : ''}/>`
  }
  return out
}

function ribs() {
  let out = ''
  for (const dx of [-150, -92, -34, 34, 92, 150]) {
    const bow = Math.abs(dx) * 0.07
    out += `<path d="M${CX + dx * 0.92} 862 Q${CX + dx * 1.2 + (dx > 0 ? bow : -bow)} 930 ${CX + dx * 0.95} 996" fill="none" stroke="#9aa7ab" stroke-opacity=".22" stroke-width="3"/>`
  }
  return out
}

const { front, back } = runs()
const frontD = front.map(toPath).join('')
const backD = back.map(toPath).join('')

let chairs = ''
for (let k = 1; k <= 7; k++) {
  const theta = k * Math.PI
  const p = point(theta)
  const rightSide = Math.cos(theta) > 0
  chairs += chair(p.x + (rightSide ? -4 : 4), p.y, rightSide ? -1 : 1, 1.4 - k * 0.03)
}

const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${W}" width="${W}" height="${W}">
<defs>
<radialGradient id="bg" cx="50%" cy="46%" r="72%"><stop offset="0" stop-color="#0b1417"/><stop offset=".55" stop-color="#050a0c"/><stop offset="1" stop-color="#010203"/></radialGradient>
<radialGradient id="halo" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="#ffd978" stop-opacity=".62"/><stop offset=".45" stop-color="#f2a93b" stop-opacity=".2"/><stop offset="1" stop-color="#f2a93b" stop-opacity="0"/></radialGradient>
<radialGradient id="fog" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="#19d6c6" stop-opacity=".5"/><stop offset="1" stop-color="#19d6c6" stop-opacity="0"/></radialGradient>
<radialGradient id="coin" cx="40%" cy="34%" r="75%"><stop offset="0" stop-color="#fff6c2"/><stop offset=".4" stop-color="#f7c443"/><stop offset=".8" stop-color="#c98a1a"/><stop offset="1" stop-color="#8f5c0c"/></radialGradient>
<linearGradient id="ring" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff0a8"/><stop offset=".5" stop-color="#d9981f"/><stop offset="1" stop-color="#fbd45e"/></linearGradient>
<linearGradient id="ribbon" gradientUnits="userSpaceOnUse" x1="320" y1="0" x2="704" y2="0"><stop offset="0" stop-color="#9a6410"/><stop offset=".3" stop-color="#f4bd45"/><stop offset=".5" stop-color="#ffe89a"/><stop offset=".7" stop-color="#f4bd45"/><stop offset="1" stop-color="#9a6410"/></linearGradient>
<linearGradient id="chairGold" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#ffe9a0"/><stop offset="1" stop-color="#c9871a"/></linearGradient>
<linearGradient id="pot" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#050607"/><stop offset=".3" stop-color="#2b3134"/><stop offset=".5" stop-color="#14181a"/><stop offset="1" stop-color="#030404"/></linearGradient>
<radialGradient id="brew" cx="50%" cy="45%" r="60%"><stop offset="0" stop-color="#b8fff6"/><stop offset=".45" stop-color="#27d9c9"/><stop offset="1" stop-color="#075a57"/></radialGradient>
<filter id="soft" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><feGaussianBlur stdDeviation=".6"/></filter>
<filter id="glow" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><feGaussianBlur stdDeviation="11"/></filter>
<filter id="bigglow" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><feGaussianBlur stdDeviation="26"/></filter>
</defs>

<rect width="${W}" height="${W}" fill="url(#bg)"/>
<ellipse cx="190" cy="700" rx="260" ry="190" fill="url(#fog)" opacity=".28"/>
<ellipse cx="840" cy="610" rx="250" ry="170" fill="url(#fog)" opacity=".22"/>
<ellipse cx="${CX}" cy="960" rx="470" ry="120" fill="url(#fog)" opacity=".75"/>
<ellipse cx="${CX}" cy="150" rx="330" ry="330" fill="url(#halo)"/>
${particles()}

<g filter="url(#glow)" opacity=".5"><path d="${backD}" fill="none" stroke="#ffc94a" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/><path d="${frontD}" fill="none" stroke="#ffc94a" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/></g>
<path d="${backD}" fill="none" stroke="#b9801e" stroke-width="12" stroke-linecap="round" stroke-linejoin="round" opacity=".85"/>
<path d="${frontD}" fill="none" stroke="url(#ribbon)" stroke-width="16" stroke-linecap="round" stroke-linejoin="round"/>
<path d="${frontD}" fill="none" stroke="#fff6cf" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round" opacity=".7" transform="translate(0 -3)"/>
${chairs}

<ellipse cx="${CX}" cy="${Y_BASE + 18}" rx="170" ry="34" fill="#4ff5e6" opacity=".55" filter="url(#bigglow)"/>

<path d="M312 836C258 872 252 952 338 990Q${CX} 1018 686 990C772 952 766 872 712 836Z" fill="url(#pot)" stroke="#3a4145" stroke-width="3"/>
${ribs()}
<path d="M300 902Q${CX} 930 724 902" fill="none" stroke="#7d898d" stroke-opacity=".35" stroke-width="4"/>
<ellipse cx="${CX}" cy="836" rx="204" ry="38" fill="#171b1d" stroke="#59646a" stroke-width="5"/>
<ellipse cx="${CX}" cy="836" rx="188" ry="29" fill="url(#brew)"/>
<ellipse cx="${CX}" cy="${Y_BASE + 18}" rx="120" ry="14" fill="#e6fffb" opacity=".6" filter="url(#soft)"/>
<path d="M330 826Q${CX} 800 694 826" fill="none" stroke="#c9d6da" stroke-opacity=".5" stroke-width="3"/>
<ellipse cx="${CX}" cy="1004" rx="250" ry="26" fill="#19d6c6" opacity=".35" filter="url(#glow)"/>

<circle cx="${CX}" cy="150" r="124" fill="#ffcf5a" opacity=".42" filter="url(#glow)"/>
<circle cx="${CX}" cy="150" r="104" fill="url(#coin)" stroke="url(#ring)" stroke-width="8"/>
<circle cx="${CX}" cy="150" r="88" fill="none" stroke="#8f5c0c" stroke-opacity=".6" stroke-width="3"/>
<circle cx="${CX}" cy="150" r="82" fill="none" stroke="#fff3b8" stroke-opacity=".55" stroke-width="1.5"/>
<g fill="none" stroke="#7a4d0c" stroke-width="6" stroke-linejoin="round" stroke-linecap="round" opacity=".88">
<path d="M${CX} 98L${CX + 52} 150L${CX} 202L${CX - 52} 150Z"/>
<path d="M${CX} 124L${CX + 26} 150L${CX} 176L${CX - 26} 150Z" fill="#7a4d0c" fill-opacity=".55"/>
</g>
<path d="M${CX - 70} 112Q${CX - 30} 70 ${CX + 30} 66" fill="none" stroke="#fff9dc" stroke-opacity=".6" stroke-width="7" stroke-linecap="round"/>

${star(CX + 128, 62, 30)}${star(CX - 142, 118, 18, 0.85)}${star(CX + 190, 168, 14, 0.8)}${star(CX - 70, 36, 12, 0.7)}${star(CX + 70, 262, 12, 0.6)}${star(CX - 205, 420, 10, 0.55)}${star(CX + 215, 520, 10, 0.55)}
</svg>
`

mkdirSync('assets', { recursive: true })
writeFileSync('assets/toolz-art.svg', svg)
console.log(`Wrote assets/toolz-art.svg (${svg.length} bytes)`)
