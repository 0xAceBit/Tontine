/**
 * Makes the picture-format site icons from public/favicon.svg, for browsers and apps that do not read SVG icons
 * (Safari, some link-preview bots, and anything that asks for /favicon.ico).
 *
 *   bun run favicons
 *
 * Writes public/favicon.ico, public/favicon-32.png and public/favicon-192.png.
 */
import { writeFileSync } from 'node:fs'
import sharp from 'sharp'

const png = (size: number) => sharp('public/favicon.svg').resize(size, size).png({ compressionLevel: 9 }).toBuffer()

const sizes = [16, 32, 48]
const images = await Promise.all(sizes.map(png))

// An .ico file is a small header, one directory entry per picture, then the pictures (PNG is allowed inside).
const header = Buffer.alloc(6)
header.writeUInt16LE(1, 2)
header.writeUInt16LE(images.length, 4)
let offset = 6 + 16 * images.length
const entries = images.map((img, i) => {
  const e = Buffer.alloc(16)
  e.writeUInt8(sizes[i], 0)
  e.writeUInt8(sizes[i], 1)
  e.writeUInt16LE(1, 4)
  e.writeUInt16LE(32, 6)
  e.writeUInt32LE(img.length, 8)
  e.writeUInt32LE(offset, 12)
  offset += img.length
  return e
})
writeFileSync('public/favicon.ico', Buffer.concat([header, ...entries, ...images]))
writeFileSync('public/favicon-32.png', await png(32))
writeFileSync('public/favicon-192.png', await png(192))
console.log('Wrote public/favicon.ico, public/favicon-32.png and public/favicon-192.png')
