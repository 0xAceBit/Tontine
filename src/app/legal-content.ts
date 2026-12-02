/** A block is a paragraph, or a list of bullet points. */
export type LegalBlock = string | string[]

export interface LegalSection {
  id: string
  title: string
  body: LegalBlock[]
}

export interface LegalDoc {
  title: string
  updated: string
  intro: string
  sections: LegalSection[]
}

export { TERMS } from './legal-terms'
export { PRIVACY } from './legal-privacy'
