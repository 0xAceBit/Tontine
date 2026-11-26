import { useEffect, useState } from 'react'

export function navigate(path: string): void {
  window.history.pushState({}, '', path)
  window.dispatchEvent(new PopStateEvent('popstate'))
  window.scrollTo(0, 0)
}

export interface Loc {
  path: string
  hash: string
}

const read = (): Loc => ({ path: window.location.pathname, hash: window.location.hash.replace(/^#/, '') })

export function useLocation(): Loc {
  const [loc, setLoc] = useState<Loc>(read)
  useEffect(() => {
    const update = () => setLoc(read())
    window.addEventListener('popstate', update)
    window.addEventListener('hashchange', update)
    return () => {
      window.removeEventListener('popstate', update)
      window.removeEventListener('hashchange', update)
    }
  }, [])
  return loc
}
