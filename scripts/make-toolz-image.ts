/**
 * Shrinks the Toolz artwork so it fits fully onchain.
 *
 *   bun run toolz:image                       reads assets/toolz-original.png
 *   bun run toolz:image path/to/art.png       reads any png, jpg or webp
 *
 * Writes assets/toolz.webp (512 px, at most 24000 bytes so it fits one onchain chunk) and
 * assets/toolz-preview.html so you can look at the exact bytes that will be stored.
 */
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, writeFileSync } from 'node:fs'
import sharp from 'sharp'

const input = process.argv[2] ?? 'assets/toolz-original.png'
const MAX_BYTES = 24_000
const SIZES = [512, 480, 448, 416, 384]

if (!existsSync(input)) {
  console.error(`Image not found: ${input}\nSave your original artwork there, or pass its path: bun run toolz:image <path>`)
  process.exit(1)
}

mkdirSync('assets', { recursive: true })

let best: { buf: Buffer; size: number; quality: number } | undefined
search: for (const size of SIZES) {
  for (let quality = 85; quality >= 20; quality -= 5) {
    const buf = await sharp(input).resize(size, size, { fit: 'cover' }).webp({ quality, effort: 6, smartSubsample: true }).toBuffer()
    if (buf.length <= MAX_BYTES) {
      best = { buf, size, quality }
      break search
    }
  }
}

if (!best) {
  console.error(`Could not get the image under ${MAX_BYTES} bytes. Try simpler artwork or a smaller size.`)
  process.exit(1)
}

writeFileSync('assets/toolz.webp', best.buf)
writeFileSync(
  'assets/toolz-preview.html',
  `<!doctype html><meta charset="utf-8"><title>Toolz preview</title><body style="margin:0;background:#0a0b0c;display:grid;place-items:center;min-height:100vh"><img src="toolz.webp" width="${best.size}" height="${best.size}" alt="Toolz"></body>`,
)

console.log(`Wrote assets/toolz.webp: ${best.size}x${best.size}, quality ${best.quality}, ${best.buf.length} bytes`)
console.log(`sha256 ${createHash('sha256').update(best.buf).digest('hex')}`)
console.log('Open assets/toolz-preview.html in a browser to check it looks right before you deploy.')
