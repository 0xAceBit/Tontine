import { useEffect, useMemo, useState, type RefObject } from 'react'
import { ArrowUpRight, ChevronDown, Menu, X } from 'lucide-react'
import { clsx } from 'clsx'
import { Reveal, useCountUp, useScrolled } from './motion'
import { Link } from './ui'

const NAV = [
  { href: '#how', label: 'How it works' },
  { href: '#deposit', label: 'Deposit' },
  { href: '#stack', label: 'Stack' },
  { href: '#mints', label: 'Mints' },
  { href: '#security', label: 'Security' },
  { href: '#faq', label: 'FAQ' },
]

const STEPS = [
  ['01', 'Hold an Agent ID', 'Circles are built on people, not wallets. Your Agent ID is your membership, your record and the size of your deposit.'],
  ['02', 'Join with an invite link', 'Circles are private. You reach one through a link or code from a friend. There is no list to browse and no search by name.'],
  ['03', 'Pay each round, yourself', 'Every payment is a transaction you sign, for an exact amount. Nothing is pulled on a schedule and nothing moves while you sleep.'],
  ['04', 'Take your turn', 'One member receives the pot each round, in the order people joined. Deposits come back when the circle finishes.'],
] as const

const TIERS = [
  ['New Agent ID', 10000],
  ['1 circle finished', 7500],
  ['2 circles finished', 5000],
  ['3 circles finished', 3000],
  ['4 or more', 1500],
] as const

const PROMISES = [
  ['No owner, no admin', 'The circle contracts have no owner and no pause switch. Nobody can move a member\u2019s funds.'],
  ['Exact approvals only', 'The contracts reject any approval that is not exactly the amount being used, and it returns to zero afterwards.'],
  ['You pull, nobody pushes', 'Payouts are claimed by the member who is owed them. There are no scheduled debits and no keepers.'],
  ['No keys, no QR logins', 'Tontine never asks for a private key, a seed phrase or a secret. Your wallet signs everything.'],
] as const

const FAQ = [
  ['What is an Agent ID?', 'A non-transferable identity token, one per person. Tontine checks that your wallet holds one before you can create, join or pay into a circle. If you do not have one yet, claim it in Binance Wallet first.'],
  ['What happens if a member misses a payment?', 'After the grace period anyone can cover the missed payment from that member\u2019s deposit, so the person whose turn it is still gets paid. A miss is recorded against their Agent ID and means a full deposit from then on.'],
  ['Who holds the money?', 'The circle contract holds deposits and payments under fixed rules. No person or company can withdraw them. Each member can only take out what the rules say is theirs.'],
  ['Can I get my deposit back?', 'Yes. Leave before the circle starts and you get it straight back. After it finishes, withdraw whatever remains of your deposit.'],
  ['Is there a directory of people or circles?', 'No. There is no search by name or wallet. You only see circles you were invited to or created.'],
] as const

function PaidCount() {
  const { ref, value } = useCountUp(4)
  return <span ref={ref}>{value}</span>
}

function LocalClock() {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(id)
  }, [])
  return <span className="tabular-nums">{now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</span>
}

function Calculator() {
  const [amount, setAmount] = useState('50')
  const [members, setMembers] = useState(5)
  const value = Number(amount)
  const valid = Number.isFinite(value) && value > 0
  const rows = useMemo(
    () => TIERS.map(([label, bps]) => ({ label, pct: bps / 100, bond: valid ? (value * (members - 1) * bps) / 10000 : undefined })),
    [value, members, valid],
  )
  return (
    <div className="grid gap-8 md:grid-cols-[1fr_1.2fr]">
      <div className="space-y-5">
        <label className="block">
          <span className="text-xs uppercase tracking-[0.14em] text-white/50">Each member pays per round</span>
          <input
            inputMode="decimal"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            className="mt-2 h-12 w-full rounded-xl border border-white/15 bg-white/5 px-4 text-lg tabular-nums text-white outline-none focus-visible:ring-2 focus-visible:ring-[#F2A93B]"
            aria-label="Contribution per round"
          />
        </label>
        <label className="block">
          <span className="text-xs uppercase tracking-[0.14em] text-white/50">Members: {members}</span>
          <input type="range" min={3} max={12} value={members} onChange={(e) => setMembers(Number(e.target.value))} className="mt-3 h-11 w-full accent-[#F2A93B]" aria-label="Number of members" />
        </label>
        <p className="text-sm text-white/55 text-pretty">
          Each round the pot is {valid ? (value * members).toLocaleString() : '\u2014'} in stablecoin. Your deposit is held until the circle ends. An illustration only: your real deposit is shown before you sign.
        </p>
      </div>
      <ul className="divide-y divide-white/10 rounded-2xl border border-white/10">
        {rows.map((r) => (
          <li key={r.label} className="flex min-h-[52px] items-center justify-between gap-3 px-4 text-sm">
            <span className="text-white/65">
              {r.label} <span className="text-white/35">({r.pct}%)</span>
            </span>
            <span className="font-medium tabular-nums">{r.bond === undefined ? '\u2014' : r.bond.toLocaleString(undefined, { maximumFractionDigits: 2 })}</span>
          </li>
        ))}
      </ul>
    </div>
  )
}

export function LandingPage() {
  const [open, setOpen] = useState(false)
  const scrolled = useScrolled()
  return (
    <div className="min-h-dvh bg-[#0A0A0B] font-body text-white selection:bg-[#F2A93B] selection:text-black">
      <header className={clsx('fixed inset-x-0 top-0 z-30 border-b transition-colors duration-300', scrolled ? 'border-white/10 bg-[#0A0A0B]/80 backdrop-blur' : 'border-transparent')}>
        <div className="mx-auto flex max-w-6xl items-start justify-between px-5 py-4 md:px-8">
          <Link to="/" className="font-display text-lg font-semibold tracking-tight">
            Tontine
          </Link>
          <nav aria-label="Main" className="hidden gap-x-10 text-[13px] text-white/80 md:grid md:grid-cols-2">
            {NAV.map((n) => (
              <a key={n.href} href={n.href} className="py-0.5 transition-colors hover:text-white focus-visible:text-white">
                {n.label}
              </a>
            ))}
            <Link to="/app" className="py-0.5 font-semibold text-[#F2A93B]">
              Open app
            </Link>
          </nav>
          <div className="hidden text-right text-[13px] text-white/70 md:block">
            BNB Chain <span aria-hidden>{'\u00b7'}</span> <LocalClock />
          </div>
          <button type="button" aria-label={open ? 'Close menu' : 'Open menu'} onClick={() => setOpen((v) => !v)} className="grid h-11 w-11 place-items-center rounded-full bg-white/10 md:hidden">
            {open ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
          </button>
        </div>
        {open ? (
          <nav aria-label="Mobile" className="mx-5 mt-2 rounded-2xl border border-white/10 bg-[#111113]/95 p-2 backdrop-blur md:hidden">
            {NAV.map((n) => (
              <a key={n.href} href={n.href} onClick={() => setOpen(false)} className="flex min-h-[48px] items-center px-4 text-sm">
                {n.label}
              </a>
            ))}
            <Link to="/app" className="flex min-h-[48px] items-center px-4 text-sm font-semibold text-[#F2A93B]">
              Open app
            </Link>
          </nav>
        ) : null}
      </header>

      <main>
        <section className="relative isolate overflow-hidden">
          <div aria-hidden className="absolute inset-0 -z-10 bg-[radial-gradient(120%_80%_at_70%_0%,#E59A2F_0%,#8A4A07_38%,#0A0A0B_78%)]" />
          <div aria-hidden className="absolute inset-x-0 bottom-0 -z-10 h-48 bg-gradient-to-t from-[#0A0A0B] to-transparent" />
          <div className="mx-auto flex min-h-[88dvh] max-w-6xl flex-col justify-end px-5 pb-16 pt-32 md:px-8 md:pb-24">
            <div className="grid items-end gap-10 md:grid-cols-[1.4fr_1fr]">
              <div>
                <h1 className="font-display text-[clamp(3rem,10vw,7.5rem)] font-semibold leading-[0.95] tracking-[-0.045em] text-balance">Save together.</h1>
                <p className="mt-6 max-w-xl text-base text-white/80 text-pretty md:text-lg">
                  Rotating savings circles where trust belongs to a person, not a wallet. Join with a link, pay each round with your own signature, and take your turn.
                </p>
                <div className="mt-8 flex flex-wrap gap-3">
                  <Link to="/app" className="inline-flex min-h-[48px] items-center gap-2 rounded-full bg-white px-6 text-sm font-semibold text-black transition-transform active:scale-[0.98]">
                    Open the app <ArrowUpRight className="h-4 w-4" aria-hidden />
                  </Link>
                  <a href="#how" className="inline-flex min-h-[48px] items-center rounded-full border border-white/25 px-6 text-sm font-semibold text-white">
                    How it works
                  </a>
                </div>
              </div>
              <aside aria-label="Example circle" className="ml-auto w-full max-w-[280px] rounded-3xl border border-white/15 bg-black/35 p-5 backdrop-blur">
                <p className="text-[11px] uppercase tracking-[0.16em] text-white/55">Example circle</p>
                <p className="mt-2 font-display text-2xl font-semibold tracking-tight">Round 3 of 5</p>
                <div className="mt-4 h-1.5 overflow-hidden rounded-full bg-white/15">
                  <div className="h-full w-3/5 rounded-full bg-[#F2A93B]" />
                </div>
                <dl className="mt-4 space-y-2 text-sm">
                  <div className="flex justify-between">
                    <dt className="text-white/55">Paid this round</dt>
                    <dd className="tabular-nums"><PaidCount /> of 5</dd>
                  </div>
                  <div className="flex justify-between">
                    <dt className="text-white/55">Next payout</dt>
                    <dd>Member 3</dd>
                  </div>
                </dl>
              </aside>
            </div>
          </div>
        </section>

        <section id="how" className="mx-auto max-w-6xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal><p className="text-xs uppercase tracking-[0.16em] text-white/45">How it works</p>
          <h2 className="mt-3 max-w-2xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">A circle of people who keep their word.</h2></Reveal>
          <ul className="mt-12 divide-y divide-white/10 border-y border-white/10">
            {STEPS.map(([n, title, body], i) => (
              <Reveal as="li" key={n} delay={i * 90} className="grid gap-2 py-6 md:grid-cols-[80px_1fr_1.4fr] md:gap-8">
                <span className="text-sm text-white/40 tabular-nums">{n}</span>
                <h3 className="font-display text-xl font-semibold tracking-tight">{title}</h3>
                <p className="text-sm text-white/65 text-pretty">{body}</p>
              </Reveal>
            ))}
          </ul>
        </section>

        <section id="deposit" className="mx-auto max-w-6xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal><p className="text-xs uppercase tracking-[0.16em] text-white/45">Deposit</p>
          <h2 className="mt-3 max-w-2xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Your record sets your deposit.</h2></Reveal>
          <p className="mt-4 max-w-2xl text-white/65 text-pretty">
            Everyone posts a deposit that covers the payments they could miss. Finish circles cleanly and it gets smaller. Miss a payment and it returns to full.
          </p>
          <Reveal className="mt-10">
            <Calculator />
          </Reveal>
        </section>

        <section id="stack" className="mx-auto max-w-6xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal><p className="text-xs uppercase tracking-[0.16em] text-white/45">Stack</p>
          <h2 className="mt-3 max-w-2xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Buy BNB in steps you choose.</h2></Reveal>
          <p className="mt-4 max-w-2xl text-white/65 text-pretty">
            An optional, separate tool. Set aside a budget, then press &ldquo;Buy BNB now&rdquo; whenever you decide. Each purchase is your own signed transaction through PancakeSwap, with a minimum amount you set. It never touches a circle&apos;s funds.
          </p>
          <Reveal className="mt-8"><div role="note" className="rounded-2xl border border-[#F2A93B]/40 bg-[#F2A93B]/10 p-5 text-sm text-[#FFE2B0] text-pretty">
            <strong className="font-semibold">Risk warning.</strong> The price of BNB changes and you can lose part or all of the value you swap. Swaps can execute at a worse price than quoted. Only use money you can afford to lose.
          </div></Reveal>
        </section>

        <section id="mints" className="mx-auto max-w-6xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal>
            <p className="text-xs uppercase tracking-[0.16em] text-white/45">Mint tracker</p>
            <h2 className="mt-3 max-w-2xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Never miss a whitelist window.</h2>
            <p className="mt-4 max-w-2xl text-white/65 text-pretty">
              Keep the dates for upcoming Agent ID mints in one place, with countdowns and calendar reminders. Tracking needs no wallet, and Tontine never builds a mint transaction or asks you to sign for one.
            </p>
            <p className="mt-4 max-w-2xl text-sm text-white/50 text-pretty">Mints are run by third parties. Tontine does not vet or endorse them, and NFTs can lose all of their value.</p>
            <Link to="/mints" className="mt-8 inline-flex min-h-[48px] items-center gap-2 rounded-full border border-white/25 px-6 text-sm font-semibold">
              Open the mint tracker <ArrowUpRight className="h-4 w-4" aria-hidden />
            </Link>
          </Reveal>
        </section>

        <section id="security" className="mx-auto max-w-6xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal><p className="text-xs uppercase tracking-[0.16em] text-white/45">Security</p>
          <h2 className="mt-3 max-w-2xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Built so nobody has to be trusted with your funds.</h2></Reveal>
          <ul className="mt-12 grid gap-px overflow-hidden rounded-3xl border border-white/10 bg-white/10 md:grid-cols-2">
            {PROMISES.map(([title, body], i) => (
              <Reveal as="li" key={title} delay={i * 80} className="bg-[#0A0A0B] p-6">
                <h3 className="font-display text-lg font-semibold tracking-tight">{title}</h3>
                <p className="mt-2 text-sm text-white/60 text-pretty">{body}</p>
              </Reveal>
            ))}
          </ul>
        </section>

        <section id="faq" className="mx-auto max-w-3xl scroll-mt-8 px-5 py-20 md:px-8">
          <Reveal><p className="text-xs uppercase tracking-[0.16em] text-white/45">FAQ</p>
          <h2 className="mt-3 font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Questions people ask.</h2></Reveal>
          <Reveal className="mt-10 divide-y divide-white/10 border-y border-white/10">
            {FAQ.map(([q, a]) => (
              <details key={q} className="group py-1">
                <summary className="flex min-h-[56px] cursor-pointer list-none items-center justify-between gap-4 text-left font-medium">
                  {q}
                  <ChevronDown className="h-4 w-4 shrink-0 text-white/50 transition-transform group-open:rotate-180" aria-hidden />
                </summary>
                <p className="pb-5 text-sm text-white/65 text-pretty">{a}</p>
              </details>
            ))}
          </Reveal>
        </section>

        <section className="mx-auto max-w-6xl px-5 pb-24 md:px-8">
          <Reveal className="rounded-3xl bg-[radial-gradient(120%_140%_at_80%_0%,#E59A2F_0%,#7A3F05_50%,#141414_100%)] p-8 md:p-14">
            <h2 className="max-w-xl font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">Ready when you are.</h2>
            <p className="mt-3 max-w-md text-white/80 text-pretty">Explore every page first. You connect a wallet only when you want to act.</p>
            <Link to="/app" className="mt-8 inline-flex min-h-[48px] items-center gap-2 rounded-full bg-white px-6 text-sm font-semibold text-black">
              Open the app <ArrowUpRight className="h-4 w-4" aria-hidden />
            </Link>
          </Reveal>
        </section>
      </main>

      <footer className="border-t border-white/10">
        <div className="mx-auto max-w-6xl space-y-3 px-5 py-8 text-xs text-white/45 md:px-8">
          <p className="text-pretty">
            Risk warning: swapping into BNB carries market risk and you can lose value. Circles depend on every member keeping to the rules, and a deposit may not cover every missed payment. Nothing here is financial advice.
          </p>
          <p>Tontine runs on BNB Smart Chain. Your wallet signs every transaction. We never ask for keys or seed phrases.</p>
        </div>
      </footer>
    </div>
  )
}
