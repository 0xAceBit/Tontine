import { useState } from 'react'
import { Pause, Play } from 'lucide-react'
import { clsx } from 'clsx'
import { useBoltbook, type TickerItem, type TickerTag } from './boltbook'
import { Btn } from './ui'

const TAG: Record<TickerTag, { label: string; className: string }> = {
  live: { label: 'LIVE', className: 'bg-emerald-400/15 text-emerald-300' },
  soon: { label: 'SOON', className: 'bg-[#F2A93B]/15 text-[#F5C98A]' },
  new: { label: 'NEW', className: 'bg-white/10 text-[#F3F1EC]' },
}

function Item({ item, decorative = false }: { item: TickerItem; decorative?: boolean }) {
  const tag = TAG[item.tag]
  return (
    <a
      href={item.href}
      target="_blank"
      rel="noopener noreferrer"
      tabIndex={decorative ? -1 : undefined}
      className="mr-8 inline-flex shrink-0 items-center gap-2 text-sm text-[#F3F1EC] hover:underline focus-visible:underline"
    >
      <span className={clsx('rounded-full px-2 py-0.5 text-[10px] font-semibold tracking-wide', tag.className)}>{tag.label}</span>
      <span>{item.text}</span>
      {item.note ? <span className="text-xs text-[#9B9BA1]">({item.note})</span> : null}
    </a>
  )
}

/**
 * A moving strip of recent mints and new NFT projects from Boltbook, a third-party site. It is news only:
 * nothing here builds a transaction, and the links open Boltbook's own pages.
 */
export function BoltbookTicker() {
  const feed = useBoltbook()
  const [paused, setPaused] = useState(false)
  const items = feed.data?.items ?? []
  // A longer list scrolls for longer so the speed stays readable.
  const duration = `${Math.max(30, items.length * 9)}s`

  return (
    <section aria-label="Boltbook news" className="overflow-hidden rounded-2xl border border-white/10 bg-white/[0.04]">
      <div className="flex items-center justify-between gap-3 px-4 pt-3 text-xs text-[#9B9BA1]">
        <p>
          <span className="font-semibold text-[#F3F1EC]">From Boltbook</span> &middot; third-party news, not checked or endorsed by Torntine
        </p>
        {items.length > 0 ? (
          <button
            type="button"
            onClick={() => setPaused((p) => !p)}
            className="inline-flex items-center gap-1 rounded-full px-2 py-1 text-[#F3F1EC] hover:bg-white/10"
            aria-pressed={paused}
          >
            {paused ? <Play size={12} aria-hidden /> : <Pause size={12} aria-hidden />}
            <span>{paused ? 'Play' : 'Pause'}</span>
          </button>
        ) : null}
      </div>

      <div className="px-4 pb-3 pt-2">
        {feed.isLoading ? (
          <p className="text-sm text-[#9B9BA1]">Loading the latest from Boltbook...</p>
        ) : feed.isError ? (
          <div className="flex flex-wrap items-center gap-3 text-sm text-[#9B9BA1]">
            <span>Could not reach Boltbook right now.</span>
            <Btn variant="ghost" onClick={() => void feed.refetch()}>
              Try again
            </Btn>
          </div>
        ) : items.length === 0 ? (
          <p className="text-sm text-[#9B9BA1]">No live or upcoming mints, and no new NFT projects, on Boltbook right now.</p>
        ) : (
          <div className="ticker-viewport">
            <div className={clsx('ticker-track', paused && 'ticker-paused')} style={{ animationDuration: duration }}>
              <div className="flex shrink-0 items-center">
                {items.map((item) => (
                  <Item key={item.id} item={item} />
                ))}
              </div>
              <div className="flex shrink-0 items-center" aria-hidden>
                {items.map((item) => (
                  <Item key={`${item.id}-copy`} item={item} decorative />
                ))}
              </div>
            </div>
          </div>
        )}
      </div>
    </section>
  )
}
