import type { AnchorHTMLAttributes, ButtonHTMLAttributes, ReactNode } from 'react'
import { AlertTriangle, ExternalLink, Info, Loader2 } from 'lucide-react'
import { clsx } from 'clsx'
import { navigate } from './router'
import { useReveal } from './motion'

export function Card({ children, className }: { children: ReactNode; className?: string }) {
  const { ref, visible } = useReveal<HTMLElement>(0.08)
  return (
    <section
      ref={ref}
      className={clsx(
        'rounded-3xl border border-white/10 bg-white/[0.04] p-5 transition-[opacity,transform] duration-[650ms] ease-out motion-reduce:transition-none',
        visible ? 'translate-y-0 opacity-100' : 'translate-y-4 opacity-0',
        className,
      )}
    >
      {children}
    </section>
  )
}

export function Label({ children }: { children: ReactNode }) {
  return <p className="text-[11px] font-semibold uppercase tracking-[0.08em] text-[#9B9BA1]">{children}</p>
}

export function Stat({ label, value, sub }: { label: string; value: ReactNode; sub?: ReactNode }) {
  return (
    <div className="min-w-0">
      <Label>{label}</Label>
      <p className="mt-1 truncate font-display text-xl font-semibold tabular-nums text-[#F3F1EC]">{value}</p>
      {sub ? <p className="text-xs text-[#9B9BA1]">{sub}</p> : null}
    </div>
  )
}

interface BtnProps extends Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'onClick'> {
  variant?: 'primary' | 'ghost'
  busy?: boolean
  onClick?: () => void | Promise<void>
}

export function Btn({ variant = 'primary', busy, className, children, disabled, onClick, ...rest }: BtnProps) {
  return (
    <button
      type="button"
      {...rest}
      onClick={() => {
        void onClick?.()
      }}
      disabled={disabled || busy}
      className={clsx(
        'inline-flex min-h-[48px] w-full items-center justify-center gap-2 rounded-2xl px-5 text-[15px] font-semibold transition active:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-50',
        variant === 'primary' ? 'bg-[#F3F1EC] text-[#0A0A0B] hover:bg-white' : 'border border-white/15 bg-transparent text-[#F3F1EC] hover:bg-white/5',
        className,
      )}
    >
      {busy ? <Loader2 className="h-4 w-4 animate-spin" aria-hidden /> : null}
      {children}
    </button>
  )
}

/** In-app link: relative navigation, never a full page load. */
export function Link({ to, children, className, ...rest }: { to: string } & Omit<AnchorHTMLAttributes<HTMLAnchorElement>, 'href'>) {
  return (
    <a
      {...rest}
      href={to}
      className={className}
      onClick={(event) => {
        if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return
        event.preventDefault()
        navigate(to)
      }}
    >
      {children}
    </a>
  )
}

export function ExternalA({ href, children }: { href: string; children: ReactNode }) {
  return (
    <a className="inline-flex items-center gap-1 underline" href={href} target="_blank" rel="noopener noreferrer">
      {children} <ExternalLink className="h-3 w-3" aria-hidden />
    </a>
  )
}

export function Notice({ tone = 'info', title, children }: { tone?: 'info' | 'warn' | 'error'; title?: string; children: ReactNode }) {
  const Icon = tone === 'info' ? Info : AlertTriangle
  return (
    <div
      role={tone === 'info' ? 'note' : 'alert'}
      className={clsx(
        'flex gap-3 rounded-2xl p-4 text-sm leading-relaxed text-pretty',
        tone === 'warn' && 'bg-[#F2A93B]/[0.14] text-[#F5C98A]',
        tone === 'error' && 'bg-[#E5484D]/[0.14] text-[#FFB4B6]',
        tone === 'info' && 'bg-white/5 text-[#F3F1EC]',
      )}
    >
      <Icon className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
      <div className="min-w-0">
        {title ? <p className="font-semibold">{title}</p> : null}
        <div>{children}</div>
      </div>
    </div>
  )
}

export function Field({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) {
  return (
    <label className="block">
      <Label>{label}</Label>
      <div className="mt-1.5">{children}</div>
      {hint ? <p className="mt-1 text-xs text-[#9B9BA1]">{hint}</p> : null}
    </label>
  )
}

export const inputClass =
  'min-h-[48px] w-full rounded-2xl border border-white/10 bg-white/[0.05] px-4 text-base tabular-nums text-[#F3F1EC] outline-none focus:border-white/40'

export function Skeleton({ className }: { className?: string }) {
  return <div className={clsx('animate-pulse rounded-2xl bg-white/[0.08]', className)} aria-hidden />
}

export function Loading({ label = 'Loading' }: { label?: string }) {
  return (
    <div role="status" className="flex items-center gap-2 py-6 text-sm text-[#9B9BA1]">
      <Loader2 className="h-4 w-4 animate-spin" aria-hidden /> {label}
    </div>
  )
}

export function Empty({ title, children, action }: { title: string; children?: ReactNode; action?: ReactNode }) {
  return (
    <div className="rounded-2xl border border-dashed border-white/15 p-6 text-center">
      <p className="font-display text-base font-semibold text-[#F3F1EC]">{title}</p>
      {children ? <div className="mt-1 text-sm text-[#9B9BA1] text-pretty">{children}</div> : null}
      {action ? <div className="mt-4">{action}</div> : null}
    </div>
  )
}

export function ErrorBox({ message, onRetry }: { message: string; onRetry?: () => void }) {
  return (
    <Notice tone="error" title="Something went wrong">
      <p>{message}</p>
      {onRetry ? (
        <button type="button" className="mt-2 min-h-[44px] font-semibold underline" onClick={onRetry}>
          Try again
        </button>
      ) : null}
    </Notice>
  )
}

/** Shown on Stack and on every screen that touches BNB or a swap. No returns language. */
export function RiskBanner() {
  return (
    <div role="note" className="rounded-2xl bg-[#F2A93B]/[0.14] p-3 text-xs leading-relaxed text-[#F5C98A]">
      <p className="font-semibold">Risk warning</p>
      <p>
        Swapping stablecoins for BNB carries market risk. BNB&apos;s price can fall as well as rise, and you may receive less value than you put in.
        Swaps also carry slippage and network fees. Only use amounts you can afford to lose. This is not financial advice.
      </p>
    </div>
  )
}

/** The Torntine mark next to the name. The mark is decorative: the name beside it is the label. */
export function Brand({ size = 28, className }: { size?: number; className?: string }) {
  return (
    <span className={clsx('inline-flex items-center gap-2.5', className)}>
      <img src="/logo.svg" width={size} height={size} alt="" className="shrink-0" />
      <span>Torntine</span>
    </span>
  )
}
