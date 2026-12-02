import type { ReactNode } from 'react'
import { Reveal } from './motion'
import { PRIVACY, TERMS, type LegalDoc } from './legal-content'
import { SiteFooter, SiteHeader } from './SiteChrome'

const email = (import.meta.env as Record<string, string | undefined>).VITE_CONTACT_EMAIL?.trim()
const validEmail = email && /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(email) ? email : undefined

function Section({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <Reveal as="section" className="scroll-mt-24 border-t border-white/10 py-8">
      <h2 id={id} className="font-display text-xl font-semibold tracking-tight">
        {title}
      </h2>
      <div className="mt-3 space-y-3 text-[15px] leading-relaxed text-white/70 text-pretty">{children}</div>
    </Reveal>
  )
}

function Doc({ doc }: { doc: LegalDoc }) {
  return (
    <div className="min-h-dvh bg-[#0A0A0B] font-body text-white selection:bg-[#F2A93B] selection:text-black">
      <SiteHeader />
      <main className="mx-auto max-w-3xl px-5 pb-16 pt-28 md:px-8">
        <p className="text-xs uppercase tracking-[0.16em] text-white/45">Last updated {doc.updated}</p>
        <h1 className="mt-3 font-display text-4xl font-semibold tracking-[-0.03em] text-balance md:text-5xl">{doc.title}</h1>
        <p className="mt-4 text-white/65 text-pretty">{doc.intro}</p>
        <nav aria-label="Contents" className="mt-8 rounded-2xl border border-white/10 p-4">
          <p className="text-xs uppercase tracking-[0.14em] text-white/45">On this page</p>
          <ol className="mt-3 grid gap-x-8 gap-y-1 text-sm text-white/70 sm:grid-cols-2">
            {doc.sections.map((s, i) => (
              <li key={s.id}>
                <a href={`#${s.id}`} className="flex min-h-[36px] items-center hover:text-white">
                  {i + 1}. {s.title}
                </a>
              </li>
            ))}
            <li>
              <a href="#contact" className="flex min-h-[36px] items-center hover:text-white">
                {doc.sections.length + 1}. Contact
              </a>
            </li>
          </ol>
        </nav>
        <div className="mt-8">
          {doc.sections.map((s, i) => (
            <Section key={s.id} id={s.id} title={`${i + 1}. ${s.title}`}>
              {s.body.map((block, j) =>
                Array.isArray(block) ? (
                  <ul key={j} className="list-disc space-y-1.5 pl-5">
                    {block.map((item) => (
                      <li key={item}>{item}</li>
                    ))}
                  </ul>
                ) : (
                  <p key={j}>{block}</p>
                ),
              )}
            </Section>
          ))}
          <Section id="contact" title={`${doc.sections.length + 1}. Contact`}>
            {validEmail ? (
              <p>
                Questions about this document: <a className="underline" href={`mailto:${validEmail}`}>{validEmail}</a>.
              </p>
            ) : (
              <p>Contact details for the operators of Torntine are not published yet. They will appear here.</p>
            )}
          </Section>
        </div>
      </main>
      <SiteFooter />
    </div>
  )
}

export const TermsPage = () => <Doc doc={TERMS} />
export const PrivacyPage = () => <Doc doc={PRIVACY} />
