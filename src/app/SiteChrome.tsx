import { useEffect, useState } from 'react'
import { ArrowUpRight, Menu, X } from 'lucide-react'
import { clsx } from 'clsx'
import { useScrolled } from './motion'
import { GITHUB_URL, SUPPORT_EMAIL, X_URL } from './links'
import { Brand, Link } from './ui'

/** The public pages' links. They all point at the landing page, which scrolls to the section. */
export const SITE_LINKS = [
  { to: '/#how', label: 'How it works' },
  { to: '/#deposit', label: 'Deposit' },
  { to: '/#stack', label: 'Stack' },
  { to: '/#mints', label: 'Mints' },
  { to: '/#security', label: 'Security' },
  { to: '/#faq', label: 'FAQ' },
] as const

export const LEGAL_LINKS = [
  { to: '/terms', label: 'Terms of Service' },
  { to: '/privacy', label: 'Privacy Policy' },
] as const

/** The project's social and support links. They open in a new tab; the address opens the visitor's mail app. */
export function CommunityLinks({ className, linkClass }: { className?: string; linkClass?: string }) {
  const cls = clsx('transition-colors hover:text-white focus-visible:text-white', linkClass)
  return (
    <ul className={className}>
      <li>
        <a href={X_URL} target="_blank" rel="noopener noreferrer" className={cls}>
          X (Twitter)
        </a>
      </li>
      <li>
        <a href={GITHUB_URL} target="_blank" rel="noopener noreferrer" className={cls}>
          GitHub
        </a>
      </li>
      {SUPPORT_EMAIL ? (
        <li>
          <a href={`mailto:${SUPPORT_EMAIL}`} className={cls}>
            Support: {SUPPORT_EMAIL}
          </a>
        </li>
      ) : null}
    </ul>
  )
}

function LocalClock() {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(id)
  }, [])
  return <span className="tabular-nums">{now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</span>
}

/** Slim top bar: the mark, the app button and a menu. The full link list lives in the footer. */
export function SiteHeader() {
  const [open, setOpen] = useState(false)
  const scrolled = useScrolled()
  return (
    <header className={clsx('fixed inset-x-0 top-0 z-30 border-b transition-colors duration-300', scrolled || open ? 'border-white/10 bg-[#0A0A0B]/80 backdrop-blur' : 'border-transparent')}>
      <div className="mx-auto flex max-w-6xl items-center justify-between px-5 py-3 md:px-8">
        <Link to="/" className="font-display text-lg font-semibold tracking-tight">
          <Brand size={30} />
        </Link>
        <div className="flex items-center gap-2">
          <Link to="/app" className="inline-flex min-h-[44px] items-center gap-1.5 rounded-full bg-white px-5 text-sm font-semibold text-black transition-transform active:scale-[0.98]">
            Open app <ArrowUpRight className="h-4 w-4" aria-hidden />
          </Link>
          <button
            type="button"
            aria-label={open ? 'Close menu' : 'Open menu'}
            aria-expanded={open}
            onClick={() => setOpen((v) => !v)}
            className="grid h-11 w-11 place-items-center rounded-full bg-white/10 transition-colors hover:bg-white/15"
          >
            {open ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
          </button>
        </div>
      </div>
      {open ? (
        <nav aria-label="Menu" className="mx-auto max-w-6xl px-5 pb-4 md:px-8">
          <div className="ml-auto grid w-full max-w-sm grid-cols-2 gap-1 rounded-2xl border border-white/10 bg-[#111113]/95 p-2">
            {SITE_LINKS.map((l) => (
              <Link key={l.to} to={l.to} onClick={() => setOpen(false)} className="flex min-h-[44px] items-center rounded-xl px-3 text-sm text-white/85 hover:bg-white/5">
                {l.label}
              </Link>
            ))}
            {LEGAL_LINKS.map((l) => (
              <Link key={l.to} to={l.to} onClick={() => setOpen(false)} className="flex min-h-[44px] items-center rounded-xl px-3 text-sm text-white/55 hover:bg-white/5">
                {l.label}
              </Link>
            ))}
          </div>
        </nav>
      ) : null}
    </header>
  )
}

/** Links, chain and clock, the legal pages and the risk note. */
export function SiteFooter() {
  return (
    <footer className="border-t border-white/10">
      <div className="mx-auto max-w-6xl px-5 py-12 md:px-8">
        <div className="grid gap-10 md:grid-cols-[1.2fr_1.6fr_1fr]">
          <div className="space-y-3">
            <Link to="/" className="font-display text-lg font-semibold tracking-tight">
              <Brand size={30} />
            </Link>
            <p className="max-w-xs text-sm text-white/55 text-pretty">Savings circles built on who you are. Your wallet signs every transaction.</p>
            <p className="text-sm text-white/70">
              BNB Chain <span aria-hidden>{'\u00b7'}</span> <LocalClock />
            </p>
          </div>
          <nav aria-label="Footer" className="grid grid-cols-2 gap-x-10 text-[14px] text-white/80">
            {SITE_LINKS.map((l) => (
              <Link key={l.to} to={l.to} className="py-1.5 transition-colors hover:text-white focus-visible:text-white">
                {l.label}
              </Link>
            ))}
            <Link to="/app" className="py-1.5 font-semibold text-[#F2A93B]">
              Open app
            </Link>
          </nav>
          <nav aria-label="Legal" className="text-[14px] text-white/80">
            {LEGAL_LINKS.map((l) => (
              <Link key={l.to} to={l.to} className="block py-1.5 transition-colors hover:text-white focus-visible:text-white">
                {l.label}
              </Link>
            ))}
            <p className="mt-5 text-xs uppercase tracking-[0.16em] text-white/45">Community</p>
            <CommunityLinks className="mt-1" linkClass="block py-1.5" />
          </nav>
        </div>
        <div className="mt-10 space-y-2 border-t border-white/10 pt-6 text-xs text-white/45">
          <p className="text-pretty">
            Risk warning: swapping into BNB carries market risk and you can lose value. Circles depend on every member keeping to the rules, and a deposit may not cover every missed payment. Nothing here is financial advice.
          </p>
          <p>Torntine runs on BNB Smart Chain. We never ask for keys or seed phrases.</p>
        </div>
      </div>
    </footer>
  )
}
