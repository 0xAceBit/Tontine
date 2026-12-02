import { erc20Abi, parseAbi } from 'viem'

export { erc20Abi }

export const agentIdAbi = parseAbi([
  'function balanceOf(address account) view returns (uint256)',
  'function ownerOf(uint256 tokenId) view returns (address)',
  'function handleOf(address account) view returns (string)',
])

export const factoryAbi = parseAbi([
  'function createCircle(address token, uint256 contribution, uint8 memberCount, uint32 roundDuration, uint32 graceDuration) returns (address circle)',
  'function createPrivateCircle(address token, uint256 contribution, uint8 memberCount, uint32 roundDuration, uint32 graceDuration, bytes32 inviteHash) returns (address circle)',
  'function isCircle(address circle) view returns (bool)',
  'function allowedToken(address token) view returns (bool)',
  'event CircleCreated(address indexed circle, address indexed creator, address indexed token, uint256 contribution, uint8 memberCount, uint32 roundDuration, uint32 graceDuration, bool inviteOnly)',
])

export const registryAbi = parseAbi([
  'struct Stats { uint32 completedCircles; uint32 onTimeContributions; uint32 defaults; bool activeDefault; uint128 largestCleanContribution; uint16 tierBps; }',
  'function stats(address member) view returns (Stats)',
  'function score(address member) view returns (uint256)',
  'function tierOf(address member) view returns (uint16)',
  'function bondFactorBps(address member, uint256 contribution) view returns (uint16)',
  'function hasActiveDefault(address member) view returns (bool)',
  'function tierBpsAt(uint256 index) view returns (uint16)',
  'event DefaultRecorded(address indexed member, uint32 defaults)',
  'event ShortfallOpened(address indexed member, uint16 activeDefaults)',
  'event ShortfallResolved(address indexed member, uint16 activeDefaults)',
  'event CompletionRecorded(address indexed member, uint32 completedCircles, uint128 largestCleanContribution)',
])

export const circleAbi = parseAbi([
  'struct State { bool started; bool finalized; uint8 joined; uint8 memberCount; uint40 startTime; uint8 currentRound; uint128 contribution; uint32 roundDuration; uint32 graceDuration; address token; bool inviteOnly; }',
  'struct MemberStatus { bool isMember; uint8 slot; uint128 bond; uint8 nextRound; bool defaulted; bool bondWithdrawn; bool payoutClaimed; uint128 owed; bool shortfallOpen; uint8 pendingNotices; }',
  'struct RoundInfo { uint128 pot; uint16 paidBitmap; bool claimed; uint40 opensAt; uint40 deadline; uint128 shortfall; uint128 topUpFunded; uint128 topUpPaid; }',
  'function state() view returns (State)',
  'function getMembers() view returns (address[])',
  'function memberStatus(address member) view returns (MemberStatus)',
  'function roundInfo(uint256 r) view returns (RoundInfo)',
  'function nextDue(address member) view returns (bool due, uint8 round, uint40 opensAt, uint40 deadline, uint8 status)',
  'function requiredBond(address member) view returns (uint256)',
  'function topUpDue(address member) view returns (uint256)',
  'function join()',
  'function joinWithCode(bytes32 code)',
  'function leave()',
  'function contribute()',
  'function coverDefault(address member)',
  'function claimPayout()',
  'function claimTopUp()',
  'function repayShortfall()',
  'function finalize()',
  'function withdrawBond()',
  'event Joined(address indexed member, uint8 slot, uint128 bond)',
  'event Left(address indexed member, uint128 bond)',
  'event Started(uint40 startTime)',
  'event Contributed(address indexed member, uint8 indexed round, uint128 amount)',
  'event DefaultCovered(address indexed member, uint8 indexed round, uint128 covered)',
  'event Claimed(address indexed member, uint8 indexed round, uint128 amount)',
  'event Finalized()',
  'event BondWithdrawn(address indexed member, uint128 amount)',
  'event ShortfallRepaid(address indexed member, uint128 amount)',
  'event TopUpClaimed(address indexed member, uint8 indexed round, uint128 amount)',
])

export const vaultAbi = parseAbi([
  'struct Plan { address owner; uint32 minIntervalSeconds; uint16 maxSlippageBps; uint40 lastStackedAt; address token; uint128 remaining; uint128 perBuyAmount; }',
  'function createPlan(address token, uint256 totalBudget, uint256 perBuyAmount, uint32 minIntervalSeconds, uint16 maxSlippageBps) returns (uint256 planId)',
  'function stack(uint256 planId, uint16 slippageBps, uint256 minAmountOut, uint256 deadline)',
  'function withdrawRemaining(uint256 planId)',
  'function refundBnb()',
  'function refundToken(address token)',
  'function getPlan(uint256 planId) view returns (Plan)',
  'function nextStackAt(uint256 planId) view returns (uint256)',
  'function previewStack(uint256 planId, uint16 slippageBps) view returns (uint256 amountIn, uint256 quotedOut, uint256 floorOut)',
  'function planCount() view returns (uint256)',
  'function bnbCredit(address account) view returns (uint256)',
  'function tokenCredit(address account, address token) view returns (uint256)',
  'event PlanCreated(uint256 indexed planId, address indexed owner, address indexed token, uint256 totalBudget, uint256 perBuyAmount, uint32 minIntervalSeconds, uint16 maxSlippageBps)',
  'event Stacked(uint256 indexed planId, address indexed owner, uint256 amountIn, uint256 bnbOut, uint256 remainingAfter)',
  'event Withdrawn(uint256 indexed planId, address indexed owner, uint256 amount)',
  'event BnbRefunded(address indexed account, uint256 amount)',
  'event TokenRefunded(address indexed account, address indexed token, uint256 amount)',
])

export const routerAbi = parseAbi([
  'function getAmountsOut(uint256 amountIn, address[] path) view returns (uint256[] amounts)',
])

export const genesisAbi = parseAbi([
  'function mint()',
  'function totalMinted() view returns (uint256)',
  'function MAX_SUPPLY() view returns (uint256)',
  'function START_TIME() view returns (uint64)',
  'function END_TIME() view returns (uint64)',
  'function mintedId(address) view returns (uint256)',
  'function canMint(address who) view returns (bool ok, uint8 reason)',
  'function previewURI(uint256 id) view returns (string)',
  'function tokenURI(uint256 id) view returns (string)',
  'event Minted(address indexed minter, uint256 indexed tokenId)',
  'error NotStarted(uint64 startsAt)',
  'error MintEnded()',
  'error SoldOut()',
  'error AlreadyMinted()',
  'error NoAgentId()',
  'error InvalidToken()',
])

export const genesis2Abi = parseAbi([
  'function mintWithCircle(address circle)',
  'function mintWithPlan(uint256 planId)',
  'function totalMinted() view returns (uint256)',
  'function MAX_SUPPLY() view returns (uint256)',
  'function START_TIME() view returns (uint64)',
  'function END_TIME() view returns (uint64)',
  'function mintedId(address) view returns (uint256)',
  'function earnedBy(uint256) view returns (uint8)',
  'function description() view returns (string)',
  'function canMintBase(address who) view returns (bool ok, uint8 reason)',
  'function checkCircleProof(address who, address circle) view returns (bool ok, uint8 reason)',
  'function checkPlanProof(address who, uint256 planId) view returns (bool ok, uint8 reason)',
  'function previewURI(uint256 id) view returns (string)',
  'function tokenURI(uint256 id) view returns (string)',
  'event Minted(address indexed minter, uint256 indexed tokenId, uint8 path)',
  'error NotStarted(uint64 startsAt)',
  'error MintEnded()',
  'error SoldOut()',
  'error AlreadyMinted()',
  'error NoAgentId()',
  'error CircleNotFromFactory(address circle)',
  'error NotCircleMember(address circle)',
  'error NotPlanOwner(uint256 planId)',
  'error NoPurchaseYet(uint256 planId)',
  'error InvalidToken()',
])
