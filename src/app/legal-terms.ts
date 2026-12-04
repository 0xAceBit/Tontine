import type { LegalDoc } from './legal-content'

export const TERMS: LegalDoc = {
  title: 'Terms of Service',
  updated: '30 November 2026',
  intro:
    'These terms explain how you may use Torntine. Please read them, and the risks in section 10, before you create, join or pay into a circle. If you do not agree, do not use Torntine.',
  sections: [
    {
      id: 'about',
      title: 'What Torntine is',
      body: [
        'Torntine is a web app for rotating savings circles on BNB Smart Chain. It also offers optional tools: a stacking tool that buys BNB in steps you choose, a tracker for mint dates, and a set of tools for your own AI agent.',
        'Torntine is an interface to smart contracts. Circle deposits and payments are held by those contracts under fixed rules, not by us. In these terms, "we" means the operators of Torntine.',
      ],
    },
    {
      id: 'using',
      title: 'Using Torntine',
      body: [
        'You must be at least 18, able to enter a binding agreement, and allowed to use services like this where you live. You are responsible for following your local laws, including tax rules.',
        'Circles require a wallet that holds an Agent ID. An Agent ID belongs to one person. Do not use someone else\u2019s wallet or identity, and do not try to get around the Agent ID check.',
        'You may browse the public pages and most of the app without connecting a wallet. You connect only when you want to act.',
      ],
    },
    {
      id: 'signing',
      title: 'Your wallet, your signature',
      body: [
        'Every transaction is signed by you, in your own wallet. We never hold your keys, never ask for a private key or seed phrase, and never sign or send anything for you.',
        'Before each transaction the app shows what leaves your wallet and where it goes. Read it, and read your wallet\u2019s own prompt too. Approvals are for the exact amount being used.',
        'Blockchain transactions are final. We cannot cancel, reverse or refund them.',
      ],
    },
    {
      id: 'circles',
      title: 'How circles work',
      body: [
        'A circle has a fixed number of members. Each member posts a deposit, then pays the same amount each round. One member receives the pot each round, in the order people joined. A member claims their own payout.',
        'If a member misses a payment, anyone can cover it from that member\u2019s deposit after the grace period. The miss is recorded against that wallet\u2019s Agent ID record, publicly. A member whose deposit runs out can leave the person owed short, and may repay the shortfall later. Deposits that remain are returned when the circle ends.',
        'The smart contract rules decide what happens. This text is a summary. If it differs from what the contracts do, the contracts control.',
      ],
    },
    {
      id: 'stack',
      title: 'The stacking tool',
      body: [
        'The stacking tool lets you set aside a stablecoin budget and buy BNB in steps. Each purchase is a transaction you sign. It uses a third-party exchange router, and a minimum amount you set protects against some, not all, price movement.',
        'It carries market risk, described in section 10. Tokens or BNB sent to the vault by plain transfer cannot be recovered by anyone. Amounts recorded through the vault\u2019s deposit and refund functions can be refunded only to the address that sent them.',
      ],
    },
    {
      id: 'third-party',
      title: 'Mint tracker and third-party content',
      body: [
        'The mint tracker only stores dates you add, or that come from a feed you chose. We do not run, list, vet or endorse any mint, project, website or contract shown there. NFTs can lose all of their value.',
        'The Mints page also shows a moving strip of news pulled live from Boltbook, a third-party site. We do not write, check or endorse it. It can be wrong, late or misleading, and a project shown in it is never a recommendation. Links in the strip open Boltbook\u2019s own pages.',
        'Links to other sites and to blockchain explorers are provided for convenience. We do not control them.',
      ],
    },
    {
      id: 'agents',
      title: 'Agent tools',
      body: [
        'The agent tools are read-only. They let your own AI agent look at your circles and prepare unsigned transactions. They cannot sign or send. Nothing happens until you review each transaction and confirm it in your own wallet.',
        'You are responsible for what you confirm, including anything an agent proposes. Check the details yourself.',
      ],
    },
    {
      id: 'genesis',
      title: 'Tontine Genesis NFT',
      body: [
        'Tontine Genesis is a collection of 50 NFTs that Torntine offers on the Mints page. It is free to mint: you pay only the network fee. Each wallet that holds an Agent ID can mint one piece while pieces last, first come first served. Torntine sets no price and sells nothing.',
        'The artwork and details are generated by the contract itself. The contract has no owner, so nobody, including us, can change a piece, recall it, or move it for you. A piece is a normal NFT that you can transfer, and other markets may list it. We do not run, control or endorse any such market and we set no price.',
        'A piece carries no promised use, price or outcome. It may be worth nothing. Minting can fail or be beaten by other people, and a mint cannot be undone. Only use the address shown on this site, check it on BscScan, and never sign anything you do not understand. You are responsible for any tax that applies to you.',
      ],
    },
    {
      id: 'genesis2',
      title: 'Tontine Genesis II NFT',
      body: [
        'Tontine Genesis II is a second collection of 200 NFTs on the Mints page. It is free to mint: you pay only the network fee. A wallet can mint one piece if it holds an Agent ID and shows one of two proofs: it has completed at least one Stack purchase from a plan it owns, or it is currently a member of a Torntine circle. Opening a circle counts only if the same wallet also joins it. Each wallet can mint once while pieces last, first come first served. Torntine sets no price and sells nothing.',
        'The contract checks the proof once, when you mint. Leaving a circle afterwards does not affect a piece you already minted. Because a circle can be small and can be left, meeting the bar can be cheap, and we do not promise that holders of a piece have made any particular use of Torntine. The contract has no owner, so nobody, including us, can change the rules, change a piece, recall it, or move it for you.',
        'The same terms as the first collection apply: a piece is a normal NFT that you can transfer, other markets may list it, we do not run or endorse them, and we set no price. A piece carries no promised use, price or outcome and may be worth nothing. A mint cannot be undone, so check the contract address on this site against BscScan before you mint.',
      ],
    },
    {
      id: 'toolz',
      title: 'Toolz NFT',
      body: [
        'Toolz is a third collection of 66 NFTs on the Mints page. It is free to mint: you pay only the network fee. A wallet can mint one piece if it shows one of two proofs: it currently owns a Stack plan, or it is currently a member of a Torntine circle. Opening a circle counts only if the same wallet also joins it. No Agent ID is needed. Each wallet can mint once while pieces last, first come first served. Torntine sets no price and sells nothing.',
        'The contract checks the proof once, when you mint. Because a plan or a small circle can be created cheaply, meeting the bar is easy, and we do not promise that holders of a piece have made any particular use of Torntine. The picture is stored inside the contract. The contract has no owner, so nobody, including us, can change the rules, change a piece, recall it, or move it for you.',
        'Torntine intends to give Toolz holders access to premium features and AI tools as they are added. That access is planned, not guaranteed: nothing is promised about what, when or whether, and features may be changed or withdrawn. Access follows whoever holds the piece at the time, so if you transfer or sell it, access goes with it. Holding a piece promises no price or outcome and it may be worth nothing. A mint cannot be undone, so check the contract address on this site against BscScan before you mint.',
      ],
    },
    {
      id: 'risks',
      title: 'Risks you accept',
      body: [
        'Using Torntine involves real risk. You may lose some or all of the money you put in. In particular:',
        [
          'Smart contract risk. The contracts may contain mistakes. They are designed without an owner or admin, so nobody can pause, fix, reverse or recover funds if something goes wrong.',
          'Member risk. A member can stop paying. A smaller deposit, earned through a clean record, can leave a recipient short.',
          'Token risk. A stablecoin can lose its peg, be frozen by its issuer, or stop working.',
          'Market risk. The price of BNB can fall as well as rise. Swaps can execute at a worse price than quoted. Network fees apply.',
          'Network risk. Congestion, outages, failed transactions and other users\u2019 activity can affect you.',
          'Wallet and scam risk. Phishing, fake sites and malicious approvals are common. Check addresses and links yourself.',
          'Legal risk. Rules about savings groups and digital assets differ by place and can change.',
        ],
        'Nothing on Torntine is financial, legal or tax advice, and nothing is a promise of any particular outcome. Only use amounts you can afford to lose.',
      ],
    },
    {
      id: 'control',
      title: 'No control over your funds',
      body: [
        'Nobody, including us, can move, freeze, return or recover funds held by the circle contracts or the stacking vault, or undo a transaction. Mistaken transfers cannot be recovered.',
        'Deployed contracts cannot be changed. If a new version is released, it is a separate set of contracts and you choose whether to use it.',
      ],
    },
    {
      id: 'conduct',
      title: 'Acceptable use',
      body: [
        'Do not use Torntine for anything unlawful, to evade sanctions, to launder money, or to defraud others. Do not attack, overload or probe the service, scrape it to build lists of people, or try to identify people by name or wallet.',
      ],
    },
    {
      id: 'ip',
      title: 'Ownership',
      body: [
        'The Torntine name, logo and design belong to the operators. The smart contracts are published as open source under the licence stated in their source files. Nothing here gives you rights to our name or brand.',
      ],
    },
    {
      id: 'warranty',
      title: 'No warranty',
      body: [
        'Torntine is provided "as is" and "as available". We do not promise it will be uninterrupted, error-free or secure, or that information shown, including quotes, deadlines and balances, is complete or current. Always check onchain.',
      ],
    },
    {
      id: 'liability',
      title: 'Limit of liability',
      body: [
        'To the fullest extent the law allows, we are not liable for losses that come from blockchain behaviour, smart contract faults, other members, third-party services, your own actions or wallet, or from your reliance on the app. Our total liability for any claim is limited to the fees you paid us, if any, in the 12 months before the claim. Nothing here limits liability that cannot be limited by law, or your rights as a consumer where those cannot be waived.',
      ],
    },
    {
      id: 'changes',
      title: 'Changes',
      body: [
        'We may change the app or these terms. The date at the top shows the latest version. If you keep using Torntine after a change, you accept the new terms.',
      ],
    },
    {
      id: 'law',
      title: 'Governing law',
      body: [
        'These terms are governed by the law of the place where the operators of Torntine are established, without its conflict-of-law rules. Local consumer protection rules that apply to you still apply.',
      ],
    },
  ],
}
