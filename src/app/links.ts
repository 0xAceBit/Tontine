/** Public links shown in the footer and the app. Change them here only. */

const env = import.meta.env as Record<string, string | undefined>

/** The project's page on X. */
export const X_URL = 'https://x.com/tontinedefi'

/** The open source code (MIT licensed). */
export const GITHUB_URL = 'https://github.com/0xAceBit/Tontine'

const EMAIL = /^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/

/**
 * The support address, read from VITE_SUPPORT_EMAIL, or from VITE_CONTACT_EMAIL (the address on the legal pages) when
 * no separate support address is set. Nothing is shown until one of them is set at build time.
 */
export const SUPPORT_EMAIL: string | undefined = (() => {
  const value = (env.VITE_SUPPORT_EMAIL ?? env.VITE_CONTACT_EMAIL)?.trim()
  return value && EMAIL.test(value) ? value : undefined
})()
