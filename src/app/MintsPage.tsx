import { useEffect, useMemo, useState } from 'react'
import { useBytecode, useReadContracts } from 'wagmi'
import { isAddress, parseAbi, type Address } from 'viem'
import { toast } from 'sonner'
import { Bell, CalendarPlus, Trash2 } from 'lucide-react'
import { NETWORKS, addressUrl } from './chains'
import { fmtCountdown, fmtDate, shortAddr } from './format'
import { buildIcs, feedUrl, loadMints, nextEvent, phaseOf, safeUrl, saveMints, useMintFeed, type Mint, type MintPhase } from './mints'
import { Reveal } from './motion'
import { useNow } from './useCircle'
import { Btn, Card, Empty, ErrorBox, ExternalA, Field, Label, Loading, Notice, inputClass } from './ui'
import { GenesisCard } from './Genesis'
import { GenesisIICard } from './GenesisII'
import { ToolzCard } from './Toolz'
import { BoltbookTicker } from './BoltbookTicker'

const nftAbi = parseAbi(['function name() view returns (string)', 'function symbol() view returns (string)', 'function totalSupply() view returns (uint256)'])
const MAINNET = NETWORKS[56]

const utc = (ts: number) => `${new Date(ts * 1000).toUTCString().slice(5, 22)} UTC`

const PHASE_LABEL: Record<MintPhase, string> = {
  upcoming: 'Upcoming',
  whitelist: 'Whitelist open',
  between: 'Whitelist closed',
  live: 'Mint started',
  ended: 'Ended',
  unscheduled: 'No dates yet',
}

/** Read-only facts about a contract the visitor typed in: does it exist, and what does it call itself. */
function ContractFacts({ address }: { address: Address }) {
  const code = useBytecode({ address, chainId: MAINNET.chainId })
  const reads = useReadContracts({
    allowFailure: true,
    contracts: (['name', 'symbol', 'totalSupply'] as const).map((functionName) => ({ abi: nftAbi, address, functionName, chainId: MAINNET.chainId })),
    query: { enabled: code.data !== undefined && code.data !== '0x' },
  })
  if (code.isLoading) return <p className="text-xs text-[#9B9BA1]">Checking the contract on BNB Chain</p>
  if (code.data === undefined || code.data === '0x') return <p className="text-xs text-red-300">No contract exists at this address on BNB Chain. Check it before you trust it.</p>
  const name = reads.data?.[0]?.status === 'success' ? String(reads.data[0].result) : undefined
  const symbol = reads.data?.[1]?.status === 'success' ? String(reads.data[1].result) : undefined
  const supply = reads.data?.[2]?.status === 'success' ? String(reads.data[2].result) : undefined
  return (
    <p className="text-xs text-[#9B9BA1]">
      Contract found{name ? `: ${name.slice(0, 40)}` : ''}
      {symbol ? ` (${symbol.slice(0, 12)})` : ''}
      {supply ? `, ${supply} minted so far` : ''}. This only shows what the contract reports about itself. It does not mean it is safe.
    </p>
  )
}

function MintCard({ mint, now, onRemove }: { mint: Mint; now: number; onRemove?: () => void }) {
  const phase = phaseOf(mint, now)
  const next = nextEvent(mint, now)
  const rows: Array<[string, number | undefined]> = [
    ['Whitelist opens', mint.whitelistOpens],
    ['Whitelist closes', mint.whitelistCloses],
    ['Mint starts', mint.mintStarts],
  ]
  function download() {
    const blob = new Blob([buildIcs(mint)], { type: 'text/calendar' })
    const url = URL.createObjectURL(blob)
    const a = document.createElement('a')
    a.href = url
    a.download = `${mint.name.replace(/\W+/g, '-').toLowerCase() || 'mint'}.ics`
    a.click()
    URL.revokeObjectURL(url)
  }
  return (
    <Card className="space-y-3">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h3 className="truncate font-display text-lg font-semibold tracking-tight">{mint.name}</h3>
          <p className="text-xs text-[#9B9BA1]">{mint.source === 'feed' ? 'From your configured feed (unverified)' : 'Added by you'}</p>
        </div>
        <span className="shrink-0 rounded-full bg-white/10 px-2.5 py-1 text-[11px] font-semibold">{PHASE_LABEL[phase]}</span>
      </div>
      {next ? (
        <p className="rounded-2xl bg-[#F2A93B]/[0.12] p-3 text-sm text-[#F5C98A]">
          {next.label} in <strong className="tabular-nums">{fmtCountdown(next.at - now)}</strong>
        </p>
      ) : null}
      <dl className="divide-y divide-white/10 text-sm">
        {rows.map(([label, at]) =>
          at === undefined ? null : (
            <div key={label} className="flex items-start justify-between gap-3 py-2">
              <dt className="text-[#9B9BA1]">{label}</dt>
              <dd className="text-right tabular-nums">
                {fmtDate(at)}
                <span className="block text-xs text-[#9B9BA1]">{utc(at)}</span>
              </dd>
            </div>
          ),
        )}
      </dl>
      {mint.note ? <p className="text-sm text-[#9B9BA1] text-pretty">{mint.note}</p> : null}
      <div className="flex flex-wrap gap-x-4 gap-y-1 text-sm">
        {mint.website ? <ExternalA href={mint.website}>{new URL(mint.website).hostname}</ExternalA> : null}
        {mint.contract ? <ExternalA href={addressUrl(MAINNET, mint.contract)}>{shortAddr(mint.contract)}</ExternalA> : null}
      </div>
      {mint.contract ? <ContractFacts address={mint.contract} /> : null}
      <div className="flex gap-2">
        {mint.whitelistOpens !== undefined || mint.mintStarts !== undefined ? (
          <Btn variant="ghost" onClick={download} className="!min-h-[44px]">
            <CalendarPlus className="h-4 w-4" aria-hidden /> Add to calendar
          </Btn>
        ) : null}
        {onRemove ? (
          <Btn variant="ghost" onClick={onRemove} className="!min-h-[44px] !w-auto" aria-label={`Remove ${mint.name}`}>
            <Trash2 className="h-4 w-4" aria-hidden />
          </Btn>
        ) : null}
      </div>
    </Card>
  )
}

function AddMint({ onAdd }: { onAdd: (m: Mint) => void }) {
  const [name, setName] = useState('')
  const [site, setSite] = useState('')
  const [contract, setContract] = useState('')
  const [wlOpen, setWlOpen] = useState('')
  const [wlClose, setWlClose] = useState('')
  const [mintAt, setMintAt] = useState('')
  const [note, setNote] = useState('')
  const toSec = (v: string) => (v ? Math.floor(new Date(v).getTime() / 1000) : undefined)
  const url = site.trim() ? safeUrl(site) : undefined
  const siteBad = site.trim() !== '' && !url
  const contractBad = contract.trim() !== '' && !isAddress(contract.trim())
  const times = [toSec(wlOpen), toSec(wlClose), toSec(mintAt)]
  const timesBad = times.some((t) => t !== undefined && !Number.isFinite(t)) || (times[0] !== undefined && times[1] !== undefined && times[1] <= times[0])
  const valid = name.trim().length > 0 && !siteBad && !contractBad && !timesBad && times.some((t) => t !== undefined)

  function submit() {
    onAdd({
      id: `you-${Date.now().toString(36)}`,
      name: name.trim().slice(0, 80),
      website: url,
      contract: contract.trim() ? (contract.trim() as Address) : undefined,
      whitelistOpens: times[0],
      whitelistCloses: times[1],
      mintStarts: times[2],
      note: note.trim().slice(0, 240) || undefined,
      source: 'you',
    })
    setName('')
    setSite('')
    setContract('')
    setWlOpen('')
    setWlClose('')
    setMintAt('')
    setNote('')
  }

  return (
    <Card className="space-y-4">
      <Label>Track a mint</Label>
      <Field label="Project name">
        <input className={inputClass} value={name} onChange={(e) => setName(e.target.value)} maxLength={80} aria-label="Project name" />
      </Field>
      <Field label="Official link (https)" hint={siteBad ? 'Use a full https link.' : 'Open it from the project’s own announcement, never from a message sent to you.'}>
        <input className={inputClass} value={site} onChange={(e) => setSite(e.target.value)} placeholder="https://" aria-label="Official link" />
      </Field>
      <Field label="Contract address (optional)" hint={contractBad ? 'That is not a valid address.' : 'We read it from BNB Chain so you can check it exists.'}>
        <input className={inputClass} value={contract} onChange={(e) => setContract(e.target.value)} placeholder="0x..." aria-label="Contract address" />
      </Field>
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Whitelist opens">
          <input type="datetime-local" className={inputClass} value={wlOpen} onChange={(e) => setWlOpen(e.target.value)} aria-label="Whitelist opens" />
        </Field>
        <Field label="Whitelist closes" hint={timesBad ? 'Closing must come after opening.' : undefined}>
          <input type="datetime-local" className={inputClass} value={wlClose} onChange={(e) => setWlClose(e.target.value)} aria-label="Whitelist closes" />
        </Field>
      </div>
      <Field label="Mint starts" hint="Times are entered in your local time and shown in UTC too.">
        <input type="datetime-local" className={inputClass} value={mintAt} onChange={(e) => setMintAt(e.target.value)} aria-label="Mint starts" />
      </Field>
      <Field label="Note (optional)">
        <input className={inputClass} value={note} onChange={(e) => setNote(e.target.value)} maxLength={240} aria-label="Note" />
      </Field>
      <Btn disabled={!valid} onClick={submit}>
        Start tracking
      </Btn>
    </Card>
  )
}

export function MintsPage() {
  const now = useNow()
  const feed = useMintFeed()
  const [mine, setMine] = useState<Mint[]>(loadMints)
  const [notif, setNotif] = useState(typeof Notification === 'undefined' ? 'unsupported' : Notification.permission)

  useEffect(() => saveMints(mine), [mine])

  const all = useMemo(() => [...mine, ...feed.items], [mine, feed.items])
  const { upcoming, past } = useMemo(() => {
    const live = all.filter((m) => phaseOf(m, now) !== 'ended')
    const done = all.filter((m) => phaseOf(m, now) === 'ended')
    const key = (m: Mint) => nextEvent(m, now)?.at ?? Number.MAX_SAFE_INTEGER
    return { upcoming: live.sort((a, b) => key(a) - key(b)), past: done }
  }, [all, now])

  // Reminders fire while this page is open: a notice in the app, and a system notification if you allowed it.
  useEffect(() => {
    for (const m of all) {
      const next = nextEvent(m, now)
      if (!next || next.at - now > 15 * 60) continue
      const key = `tontine:reminded:${m.id}:${next.at}`
      if (sessionStorage.getItem(key)) continue
      sessionStorage.setItem(key, '1')
      toast(`${m.name}: ${next.label.toLowerCase()} in ${fmtCountdown(next.at - now)}`)
      if (typeof Notification !== 'undefined' && Notification.permission === 'granted') new Notification(`${m.name}: ${next.label}`, { body: 'Check the official announcement before you do anything.' })
    }
  }, [all, now])

  async function enableNotifications() {
    if (typeof Notification === 'undefined') return
    setNotif(await Notification.requestPermission())
  }

  return (
    <div className="space-y-6">
      <Reveal>
        <Label>Mint tracker</Label>
        <h1 className="font-display text-3xl font-semibold tracking-[-0.03em] text-balance">Upcoming whitelist mints</h1>
        <p className="mt-1 text-sm text-[#9B9BA1] text-pretty">Keep dates for Agent ID mints in one place, with countdowns and calendar reminders. No wallet is needed to track.</p>
      </Reveal>

      <div className="grid gap-4 md:grid-cols-2">
        <GenesisCard />
        <GenesisIICard />
        <ToolzCard />
      </div>

      <BoltbookTicker />

      <Notice tone="warn" title="Third-party projects. Read before you act.">
        Torntine does not run, list, vet or endorse any of these mints. It only tracks the dates you add{feedUrl() ? ' and a feed you configured' : ''}, and for these third-party mints it never builds a transaction or asks you to
        sign anything. The only mints you can make here are Tontine Genesis, Tontine Genesis II and Toolz, above, Torntine’s own free collections. Verify the project and contract yourself. NFTs can lose all of their value. Never sign a message or approval you do not understand, and never share a key or seed phrase.
      </Notice>

      <Reveal>
        <AddMint onAdd={(m) => setMine((list) => [m, ...list])} />
      </Reveal>

      {feed.url ? (
        <div className="text-xs text-[#9B9BA1]">
          {feed.loading ? <Loading label="Loading your feed" /> : feed.error ? <ErrorBox message={feed.error} /> : `Feed loaded: ${feed.items.length} entries from ${new URL(feed.url).hostname}. Entries are shown as unverified.`}
        </div>
      ) : (
        <p className="text-xs text-[#9B9BA1]">No feed is configured, so only mints you add by hand appear here.</p>
      )}

      {notif !== 'unsupported' && notif !== 'granted' ? (
        <Btn variant="ghost" onClick={enableNotifications}>
          <Bell className="h-4 w-4" aria-hidden /> Allow reminders while this page is open
        </Btn>
      ) : null}

      <section aria-label="Upcoming mints" className="space-y-4">
        {upcoming.length === 0 ? (
          <Empty title="Nothing tracked yet">Add a project above with its whitelist and mint times, and it will show up here with a countdown.</Empty>
        ) : (
          upcoming.map((m, i) => (
            <Reveal key={m.id} delay={Math.min(i, 4) * 60}>
              <MintCard mint={m} now={now} onRemove={m.source === 'you' ? () => setMine((list) => list.filter((x) => x.id !== m.id)) : undefined} />
            </Reveal>
          ))
        )}
      </section>

      {past.length > 0 ? (
        <details className="rounded-2xl border border-white/10 p-3">
          <summary className="min-h-[44px] cursor-pointer text-sm font-semibold">Ended ({past.length})</summary>
          <div className="mt-3 space-y-4">
            {past.map((m) => (
              <MintCard key={m.id} mint={m} now={now} onRemove={m.source === 'you' ? () => setMine((list) => list.filter((x) => x.id !== m.id)) : undefined} />
            ))}
          </div>
        </details>
      ) : null}
    </div>
  )
}
