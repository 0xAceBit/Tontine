import type { LegalDoc } from './legal-content'

export const PRIVACY: LegalDoc = {
  title: 'Privacy Policy',
  updated: '26 November 2026',
  intro:
    'Torntine is built to know as little about you as possible. There are no accounts, no tracking cookies, no ads and no analytics. This page explains what still gets seen, and by whom.',
  sections: [
    {
      id: 'summary',
      title: 'The short version',
      body: [
        [
          'We do not ask for your name, email, phone number, identity documents, private keys or seed phrases.',
          'We run no user database. Most of what the app remembers stays on your own device or on the public blockchain.',
          'We do not sell personal data or show ads.',
        ],
      ],
    },
    {
      id: 'chain',
      title: 'What is public on the blockchain',
      body: [
        'When you use a circle, the stacking tool or your Agent ID, your wallet address, your transactions and your circle activity are recorded on a public blockchain. So is your reputation record: completed circles, on-time payments and defaults.',
        'This information is public and permanent. We cannot edit or erase it. Where a verified Agent ID name is shown, it is read from the Agent ID contract, which is public.',
      ],
    },
    {
      id: 'device',
      title: 'What stays on your device',
      body: [
        'The app stores a few things in your browser: invite codes for circles you created, circles you opened, mints you are tracking, and short-lived reminder markers. They do not leave your device. Clear your browser\u2019s site data to remove them.',
        'Your wallet connection is handled by your wallet. The app reads your address only to show your own information and to prepare transactions you choose to sign.',
      ],
    },
    {
      id: 'third-parties',
      title: 'What other services can see',
      body: [
        'Using the app involves services we do not control. Each can see technical details such as your IP address and the time of the request, and their own policies apply:',
        [
          'The network node that answers blockchain requests (by default a public node) sees the addresses and contracts the app looks up for you.',
          'Fonts are loaded from Google Fonts, which sees your IP address.',
          'The Mints page asks Boltbook (boltbook.fun), a third-party site, for its public list of recent mints and new NFT projects. Your browser sends that request directly, so Boltbook sees your IP address and standard browser details. We do not send it your wallet address.',
          'Our hosting provider keeps standard server logs, such as IP address, browser type, page and time, to run and secure the site.',
          'Your wallet and its provider see what you do in the wallet.',
          'If a mint feed has been set up, the feed\u2019s host sees your request for it. Sites and explorers you open from links see your visit.',
        ],
        'We do not receive a copy of this data.',
      ],
    },
    {
      id: 'agent-tools',
      title: 'Agent tools',
      body: [
        'The agent tools run on your own computer, started by your own agent. They send nothing to us. The network node you configure sees the addresses they look up. Your AI provider sees whatever the tools return to your agent, which is your choice.',
      ],
    },
    {
      id: 'use',
      title: 'How information is used',
      body: [
        'We use technical information only to deliver the pages, keep the service running and protect it from abuse. We do not build profiles and do not use your information for advertising.',
      ],
    },
    {
      id: 'retention',
      title: 'How long it is kept',
      body: [
        'We keep no copy of personal data. Hosting logs are kept by our hosting provider under its own schedule. Data on your device stays until you clear it. Blockchain data cannot be removed.',
      ],
    },
    {
      id: 'rights',
      title: 'Your rights',
      body: [
        'Depending on where you live, you may have rights to access, correct or delete personal data held about you. Because we hold almost none, there is little to give you, but you can ask. We cannot change or delete anything recorded on a blockchain.',
      ],
    },
    {
      id: 'children',
      title: 'Children',
      body: ['Torntine is for people aged 18 and over. We do not knowingly collect data from anyone younger.'],
    },
    {
      id: 'security',
      title: 'Security',
      body: [
        'The app is a static website with no stored secrets, and it never handles your keys. Your security still depends on your wallet: keep your seed phrase private, check every address and approval, and be careful of look-alike sites.',
      ],
    },
    {
      id: 'transfers',
      title: 'Where data is handled',
      body: ['The services in section 4 may process data in other countries. Their own terms and policies cover that.'],
    },
    {
      id: 'changes',
      title: 'Changes',
      body: ['We may update this policy. The date at the top shows the latest version.'],
    },
  ],
}
