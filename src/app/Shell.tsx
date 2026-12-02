import type { ReactNode } from 'react'
import { CirclePlus, Home, Layers, Ticket, UserRound } from 'lucide-react'
import { clsx } from 'clsx'
import { useApp } from './useApp'
import { ViewerChip, WalletChip } from './Gate'
import { ConnectWallet } from './wallet'
import { useScrolled } from './motion'
import { CommunityLinks } from './SiteChrome'
import { Brand, Link } from './ui'

const TABS = [
  { to: '/app', label: 'Home', icon: Home },
  { to: '/create', label: 'Create', icon: CirclePlus },
  { to: '/mints', label: 'Mints', icon: Ticket },
  { to: '/profile', label: 'Profile', icon: UserRound },
  { to: '/stack', label: 'Stack', icon: Layers },
]

export function Shell({ path, children }: { path: string; children: ReactNode }) {
  const { address, net, mode } = useApp()
  const scrolled = useScrolled()
  // The Mints page shows two collections side by side on wide screens.
  const wide = path.startsWith('/mints')
  return (
    <div className="relative min-h-dvh bg-[#0A0A0B] pb-28 font-body text-[#F3F1EC]">
      <div aria-hidden className="pointer-events-none absolute inset-x-0 top-0 -z-0 h-72 bg-[radial-gradient(90%_100%_at_75%_0%,rgba(229,154,47,0.28)_0%,rgba(138,74,7,0.12)_45%,transparent_75%)]" />
      <header className={clsx('sticky top-0 z-30 border-b transition-colors duration-300', scrolled ? 'border-white/10 bg-[#0A0A0B]/80 backdrop-blur' : 'border-transparent')}>
        <div className={clsx('mx-auto flex h-14 items-center justify-between px-4', wide ? 'max-w-4xl' : 'max-w-md')}>
          <Link to="/" className="font-display text-xl font-semibold tracking-tight">
            <Brand size={28} />
          </Link>
          <div className="flex items-center gap-2">
            {net ? (
              <span className={clsx('rounded-full px-2.5 py-1 text-[11px] font-semibold', net.testnet ? 'bg-[#F2A93B]/[0.14] text-[#F5C98A]' : 'bg-white/[0.08]')}>
                {net.testnet ? 'Testnet' : 'BNB Chain'}
              </span>
            ) : null}
            {address ? mode === 'viewer' ? <ViewerChip address={address} /> : <WalletChip address={address} /> : <ConnectWallet compact />}
          </div>
        </div>
      </header>
      <main className={clsx('relative mx-auto space-y-4 px-4 pt-4', wide ? 'max-w-4xl' : 'max-w-md')}>
        {children}
        <p className="pt-6 text-center text-xs text-[#9B9BA1]">
          <Link to="/terms" className="underline">Terms</Link>
          {' \u00b7 '}
          <Link to="/privacy" className="underline">Privacy</Link>
        </p>
        <CommunityLinks className="flex flex-wrap justify-center gap-x-4 gap-y-1 pb-4 text-xs text-[#9B9BA1]" linkClass="underline" />
      </main>
      <nav aria-label="Main" className="fixed inset-x-0 bottom-0 z-30 border-t border-white/[0.08] bg-[#0A0A0B]/85 pb-[env(safe-area-inset-bottom)] backdrop-blur">
        <ul className="mx-auto grid max-w-md grid-cols-5">
          {TABS.map(({ to, label, icon: Icon }) => {
            const active = to === '/app' ? path === '/app' || path.startsWith('/circle') || path.startsWith('/join') : path.startsWith(to)
            return (
              <li key={to}>
                <Link to={to} className={clsx('flex min-h-[56px] flex-col items-center justify-center gap-0.5 text-[11px] font-semibold', active ? 'text-[#F3F1EC]' : 'text-[#9B9BA1]')} aria-current={active ? 'page' : undefined}>
                  <Icon className="h-5 w-5" aria-hidden />
                  {label}
                </Link>
              </li>
            )
          })}
        </ul>
      </nav>
    </div>
  )
}
