import { useEffect, useRef, useState, type CSSProperties, type ReactNode, type RefObject } from 'react'
import { clsx } from 'clsx'

const reducedMotion = () => typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches

/**
 * Reveal-on-scroll: an element rises and fades in the first time it enters the viewport, then stays.
 * Plain native scrolling, one IntersectionObserver per element, and no motion at all when the
 * visitor has asked their device for reduced motion.
 */
export function useReveal<T extends HTMLElement = HTMLDivElement>(threshold = 0.15) {
  const ref = useRef<T | null>(null)
  // With reduced motion (or no observer support) content is simply shown.
  const [visible, setVisible] = useState(() => reducedMotion() || typeof IntersectionObserver === 'undefined')
  useEffect(() => {
    const node = ref.current
    if (!node || visible) return
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (entry?.isIntersecting) {
          setVisible(true)
          observer.disconnect()
        }
      },
      { threshold, rootMargin: '0px 0px -6% 0px' },
    )
    observer.observe(node)
    return () => observer.disconnect()
  }, [threshold, visible])
  return { ref, visible }
}

interface RevealProps {
  children: ReactNode
  className?: string
  /** Stagger in milliseconds, so a row of items arrives one after another. */
  delay?: number
  as?: 'div' | 'section' | 'li' | 'ul' | 'p' | 'h1' | 'h2'
  style?: CSSProperties
}

export function Reveal({ children, className, delay = 0, as = 'div', style }: RevealProps) {
  const { ref, visible } = useReveal<HTMLElement>()
  const Tag = as as 'div'
  return (
    <Tag
      ref={ref as RefObject<HTMLDivElement>}
      className={clsx('transition-[opacity,transform] duration-[650ms] ease-out motion-reduce:transition-none', visible ? 'translate-y-0 opacity-100' : 'translate-y-5 opacity-0', className)}
      style={{ transitionDelay: visible ? `${delay}ms` : '0ms', ...style }}
    >
      {children}
    </Tag>
  )
}

/** True once the page has scrolled a little, used to give sticky headers their blur and border. */
export function useScrolled(offset = 8): boolean {
  const [scrolled, setScrolled] = useState(false)
  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > offset)
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [offset])
  return scrolled
}

/** Counts a number up the first time it scrolls into view. Skips the animation for reduced motion. */
export function useCountUp(target: number, durationMs = 900) {
  const { ref, visible } = useReveal<HTMLElement>(0.4)
  const [value, setValue] = useState(0)
  const reduced = reducedMotion()
  useEffect(() => {
    if (!visible || reduced) return
    const raf = { id: 0 }
    const start = performance.now()
    const tick = (t: number) => {
      const p = Math.min(1, (t - start) / durationMs)
      setValue(Math.round(target * (1 - Math.pow(1 - p, 3))))
      if (p < 1) raf.id = requestAnimationFrame(tick)
    }
    raf.id = requestAnimationFrame(tick)
    return () => cancelAnimationFrame(raf.id)
  }, [visible, reduced, target, durationMs])
  return { ref, value: reduced ? target : value }
}
