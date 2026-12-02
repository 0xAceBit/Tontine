import { CirclePage } from './app/CirclePage'
import { CreatePage } from './app/CreatePage'
import { Gate, SoftGate } from './app/Gate'
import { HomePage } from './app/HomePage'
import { JoinEntry, JoinPage } from './app/JoinPage'
import { LandingPage } from './app/LandingPage'
import { PrivacyPage, TermsPage } from './app/legal'
import { MintsPage } from './app/MintsPage'
import { ProfilePage } from './app/ProfilePage'
import { Shell } from './app/Shell'
import { StackPage } from './app/StackPage'
import { useLocation } from './app/router'
import { Empty, Link } from './app/ui'

function NotFound() {
  return (
    <Empty
      title="Page not found"
      action={
        <Link to="/" className="inline-flex rounded-full bg-[#14213D] px-4 py-2 text-sm font-semibold text-white">
          Back to home
        </Link>
      }
    >
      That address does not lead anywhere in Torntine.
    </Empty>
  )
}

function AppRoutes({ path, hash }: { path: string; hash: string }) {
  // Personal pages need a wallet to show anything. The rest can be browsed first.
  if (path === '/app') {
    return (
      <Gate>
        <HomePage />
      </Gate>
    )
  }
  if (path === '/profile') {
    return (
      <Gate>
        <ProfilePage />
      </Gate>
    )
  }
  if (path === '/create') {
    return (
      <SoftGate>
        <CreatePage />
      </SoftGate>
    )
  }
  if (path === '/stack') {
    return (
      <SoftGate>
        <StackPage />
      </SoftGate>
    )
  }
  if (path === '/mints') return <MintsPage />
  if (path === '/join') return <JoinEntry />
  const join = /^\/join\/(0x[0-9a-fA-F]{40})\/?$/.exec(path)
  if (join) {
    return (
      <SoftGate>
        <JoinPage circle={join[1]} hash={hash} />
      </SoftGate>
    )
  }
  const circle = /^\/circle\/(0x[0-9a-fA-F]{40})\/?$/.exec(path)
  if (circle) {
    return (
      <SoftGate>
        <CirclePage circle={circle[1]} />
      </SoftGate>
    )
  }
  return <NotFound />
}

export default function App() {
  const { path, hash } = useLocation()
  if (path === '/') return <LandingPage />
  if (path === '/terms') return <TermsPage />
  if (path === '/privacy') return <PrivacyPage />
  return (
    <Shell path={path}>
      <AppRoutes path={path} hash={hash} />
    </Shell>
  )
}
