// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * THREAT MODEL
 * The external Agent ID deployment is trusted to report balances correctly and
 * remain available. Its soulbound, one-per-person policy is an external
 * assumption, not enforced here. Several Agent ID wallets can bypass the
 * intended one-per-person limit; the enforced limit is one mint per wallet.
 * The factory and vault are trusted, fixed at deployment. Their code and the
 * Agent ID code must exist at deployment; their authenticity is not probed.
 * Anyone can mint only for themselves. Nobody can change settings after
 * deployment. Ordering is first come, first served, without reservations.
 * Eligibility calls use STATICCALL. Minting records effects before _mint and
 * does not invoke an ERC721 receiver callback. Contract wallets must be able
 * to manage NFTs themselves; a receiver capability check is deliberately absent.
 * Standard approvals and transfers remain enabled; transferring does not reset
 * mint eligibility. Eligibility is checked only at mint time; leaving a circle
 * or losing an Agent ID afterwards does not affect the NFT.
 * A current member of any factory circle qualifies, even while it is still
 * open. A person can cheaply create a small circle, join, mint and leave.
 * This is an accepted, documented limitation, not evidence of sustained use.
 * Opening a circle without joining it cannot be proven on chain because the
 * factory does not record creators; creators qualify by also joining.
 * There are no privileged accounts or mutable settings. The contract accepts
 * no funds: no payable entry point or receive/fallback exists. Forced native
 * currency is unrecoverable by anyone. Art depends only on the token ID;
 * minted metadata additionally records the immutable eligibility path.
 * Diagnostic views reject failing, short or noncanonical ABI responses rather
 * than decoding them as typed structs. As with any EVM call, sufficient gas is
 * required; dependency availability and correctness remain trust assumptions.
 */

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title ITontineGenesisIIAgentId
/// @notice Minimal read-only interface to the independent Agent ID ERC-721.
interface ITontineGenesisIIAgentId {
    /// @notice Reads the number of Agent IDs held by a wallet.
    /// @param who Wallet whose balance is queried.
    /// @return balance Number of Agent IDs held.
    function balanceOf(address who) external view returns (uint256 balance);
}

/// @title ITontineGenesisIIFactory
/// @notice Minimal origin attestation from the trusted, fixed circle factory.
interface ITontineGenesisIIFactory {
    /// @notice Reads whether an address was registered by the factory.
    /// @param circle Address whose origin is queried.
    /// @return registered Whether the address is a factory circle.
    function isCircle(address circle) external view returns (bool registered);
}

/// @title ITontineGenesisIICircle
/// @notice Read-only circle interface matching Circle's ten-word snapshot ABI.
interface ITontineGenesisIICircle {
    /// @notice Static seat snapshot; an absent seat has isMember equal to false.
    struct MemberStatus {
        /// @notice Whether the wallet currently occupies a seat.
        bool isMember;
        /// @notice Zero-based seat position.
        uint8 slot;
        /// @notice Remaining bond in token base units.
        uint128 bond;
        /// @notice Next contribution round.
        uint8 nextRound;
        /// @notice Whether the seat has defaulted.
        bool defaulted;
        /// @notice Whether its remaining bond has been withdrawn.
        bool bondWithdrawn;
        /// @notice Whether its assigned pot has been claimed.
        bool payoutClaimed;
        /// @notice Outstanding shortfall in token base units.
        uint128 owed;
        /// @notice Whether a shortfall episode remains open.
        bool shortfallOpen;
        /// @notice Pending reputation notification bitmap.
        uint8 pendingNotices;
    }

    /// @notice Reads a wallet's current seat snapshot.
    /// @param who Wallet whose membership is queried.
    /// @return result Static ten-word snapshot in Circle's field order.
    function memberStatus(address who) external view returns (MemberStatus memory result);
}

/// @title ITontineGenesisIIVault
/// @notice Read-only plan interface matching StackVault's seven-word plan ABI.
interface ITontineGenesisIIVault {
    /// @notice Static plan snapshot with immutable owner and purchase history.
    struct Plan {
        /// @notice Wallet that owns the plan.
        address owner;
        /// @notice Minimum seconds between purchases.
        uint32 minIntervalSeconds;
        /// @notice Maximum slippage tolerance in basis points.
        uint16 maxSlippageBps;
        /// @notice Last completed purchase timestamp, or zero before any purchase.
        uint40 lastStackedAt;
        /// @notice Plan's input token.
        address token;
        /// @notice Unspent budget in token base units.
        uint128 remaining;
        /// @notice Configured purchase size in token base units.
        uint128 perBuyAmount;
    }

    /// @notice Reads a plan, propagating the vault's revert for unknown IDs.
    /// @param planId Plan identifier to inspect.
    /// @return result Static seven-word snapshot in StackVault's field order.
    function getPlan(uint256 planId) external view returns (Plan memory result);
}

/// @title Tontine Genesis II
/// @notice Tontine Genesis II is a collection of 200 NFTs for Agent ID wallets that have used Tontine. A wallet qualifies when it has completed at least one Stack BNB purchase from a plan it owns, or is currently a member of at least one Tontine circle (opening a circle qualifies by also joining it). One NFT per wallet. Free to mint apart from network gas. It is a collectible with no promised use, price or outcome.
/// @dev A tradable ERC-721 with immutable dependencies and mint-time eligibility.
/// Factory and vault are trusted and fixed at deployment. Only the caller can
/// receive a mint; transfers never clear the original wallet's mint record.
/// Art is deterministic from ID alone; the recorded path is metadata only.
/// @custom:upgrade-strategy Non-upgradeable
contract TontineGenesisII is ERC721 {
    using Strings for uint256;

    /// @notice Maximum number of pieces that may ever be minted.
    uint256 public constant MAX_SUPPLY = 200;

    /// @notice Fixed eligibility text shared by all collection and token descriptions.
    string public constant ELIGIBILITY = "Tontine Genesis II is a collection of 200 NFTs for Agent ID wallets that have used Tontine. A wallet qualifies when it has completed at least one Stack BNB purchase from a plan it owns, or is currently a member of at least one Tontine circle (opening a circle qualifies by also joining it). One NFT per wallet. Free to mint apart from network gas. It is a collectible with no promised use, price or outcome.";

    /// @notice Independent Agent ID contract used only for balance queries.
    ITontineGenesisIIAgentId public immutable AGENT_ID;
    /// @notice Trusted origin attestation contract, permanently fixed at deployment.
    ITontineGenesisIIFactory public immutable FACTORY;
    /// @notice Trusted purchase history contract, permanently fixed at deployment.
    ITontineGenesisIIVault public immutable VAULT;
    /// @notice Inclusive mint opening timestamp in seconds.
    uint64 public immutable START_TIME;
    /// @notice Inclusive mint closing timestamp, or zero for no closing time.
    uint64 public immutable END_TIME;
    /// @notice Number of pieces minted, also the most recently assigned ID.
    uint256 public totalMinted;
    /// @notice Original mint ID per wallet; zero means the wallet has not minted.
    /// @dev Transfers never modify this permanent record.
    mapping(address => uint256) public mintedId;
    /// @notice Immutable mint path per token: 1 circle, 2 purchase; zero if unminted.
    mapping(uint256 => uint8) public earnedBy;

    /// @notice Deterministic visual characteristics for one edition.
    struct Traits {
        /// @notice Orbit node count, from six to twelve.
        uint8 nodes;
        /// @notice Zero-based index of the highlighted orbit node.
        uint8 highlight;
        /// @notice Zero-based palette index, from zero to four.
        uint8 palette;
        /// @notice Zero-based tick density: zero, one, two mean 24, 36, 48.
        uint8 density;
        /// @notice Coin-and-arc pose: zero is right, one is left.
        uint8 pose;
    }

    /// @notice A supplied dependency address is zero.
    error ZeroAddress();
    /// @notice A supplied dependency has no deployed code.
    /// @param dependency Address lacking deployed code.
    error DependencyHasNoCode(address dependency);
    /// @notice The nonzero closing time is not after the effective opening time.
    /// @param startsAt Effective inclusive opening timestamp.
    /// @param endsAt Supplied nonzero inclusive closing timestamp.
    error InvalidSchedule(uint64 startsAt, uint64 endsAt);
    /// @notice Minting has not opened.
    /// @param startsAt Inclusive opening timestamp.
    error NotStarted(uint64 startsAt);
    /// @notice The configured mint closing time has passed.
    error MintEnded();
    /// @notice All pieces have been minted.
    error SoldOut();
    /// @notice The caller has already minted, regardless of current NFT holdings.
    error AlreadyMinted();
    /// @notice The caller does not hold an Agent ID.
    error NoAgentId();
    /// @notice The proof address is not registered by the fixed factory.
    /// @param circle Address supplied as the circle proof.
    error CircleNotFromFactory(address circle);
    /// @notice The caller is not currently a member of the supplied circle.
    /// @param circle Factory circle supplied as proof.
    error NotCircleMember(address circle);
    /// @notice The caller does not own the supplied plan.
    /// @param planId Plan identifier supplied as proof.
    error NotPlanOwner(uint256 planId);
    /// @notice The supplied plan has no completed purchase.
    /// @param planId Plan identifier supplied as proof.
    error NoPurchaseYet(uint256 planId);
    /// @notice A preview or traits query used an ID outside one through two hundred.
    error InvalidToken();

    /// @notice Records a wallet's original mint and the eligibility path it used.
    /// @param minter Wallet that called mint and received the piece.
    /// @param tokenId Sequential ID assigned to that wallet.
    /// @param path Eligibility path: 1 circle membership, 2 completed purchase.
    event Minted(address indexed minter, uint256 indexed tokenId, uint8 path);

    /// @notice Fixes the three independent eligibility dependencies and schedule.
    /// @dev Zero addresses revert ZeroAddress; missing code reverts
    /// DependencyHasNoCode; a nonzero end not after start reverts InvalidSchedule.
    /// Code presence is not an authenticity check. No setting can be changed later.
    /// @param agentId_ Nonzero deployed Agent ID ERC-721 contract.
    /// @param factory_ Nonzero deployed trusted circle factory.
    /// @param vault_ Nonzero deployed trusted purchase vault.
    /// @param startTime_ Opening timestamp; zero selects the deployment timestamp.
    /// @param endTime_ Closing timestamp; zero disables the closing bound.
    constructor(address agentId_, address factory_, address vault_, uint64 startTime_, uint64 endTime_)
        ERC721("Tontine Genesis II", "TGEN2")
    {
        _requireDependency(agentId_);
        _requireDependency(factory_);
        _requireDependency(vault_);
        uint64 startsAt = startTime_ == 0 ? uint64(block.timestamp) : startTime_;
        if (endTime_ != 0 && endTime_ <= startsAt) revert InvalidSchedule(startsAt, endTime_);
        AGENT_ID = ITontineGenesisIIAgentId(agentId_);
        FACTORY = ITontineGenesisIIFactory(factory_);
        VAULT = ITontineGenesisIIVault(vault_);
        START_TIME = startsAt;
        END_TIME = endTime_;
    }

    /// @notice Mints the next piece to the caller using current circle membership.
    /// @dev Common checks precede factory origin and current membership checks.
    /// A circle need not have started. Leaving later does not affect the token.
    /// Effects precede _mint, which deliberately has no receiver callback.
    /// @param circle Factory circle in which the caller currently holds a seat.
    function mintWithCircle(address circle) external {
        _checkBase();
        if (!FACTORY.isCircle(circle)) revert CircleNotFromFactory(circle);
        if (!ITontineGenesisIICircle(circle).memberStatus(msg.sender).isMember) {
            revert NotCircleMember(circle);
        }
        _mintNext(1);
    }

    /// @notice Mints the next piece to the caller using their completed purchase.
    /// @dev Common checks precede plan ownership and last-purchase checks.
    /// Unknown-plan reverts from the trusted vault propagate unchanged.
    /// Effects precede _mint, which deliberately has no receiver callback.
    /// @param planId Caller-owned plan with a nonzero lastStackedAt timestamp.
    function mintWithPlan(uint256 planId) external {
        _checkBase();
        ITontineGenesisIIVault.Plan memory plan = VAULT.getPlan(planId);
        if (plan.owner != msg.sender) revert NotPlanOwner(planId);
        if (plan.lastStackedAt == 0) revert NoPurchaseYet(planId);
        _mintNext(2);
    }

    /// @notice Supplies the fixed plain-language collection description.
    /// @return text Description shared by edition and collection metadata.
    function description() external view returns (string memory text) {
        return ELIGIBILITY;
    }

    /// @notice Checks the permanent original-mint record of a wallet.
    /// @param who Wallet to inspect.
    /// @return minted Whether the wallet has ever minted here.
    function hasMinted(address who) external view returns (bool minted) {
        return mintedId[who] != 0;
    }

    /// @notice Reports common eligibility checks in the same precedence as minting.
    /// @dev A zero wallet, failing balance query or response shorter than 32 bytes
    /// is ineligible. Results are snapshots, not reservations or complete proofs.
    /// @param who Wallet to inspect.
    /// @return ok Whether all common checks pass.
    /// @return reason 0 ok, 1 not started, 2 ended, 3 sold out, 4 already minted,
    /// 5 no Agent ID, including malformed or failing balance responses.
    function canMintBase(address who) external view returns (bool ok, uint8 reason) {
        if (block.timestamp < START_TIME) return (false, 1);
        if (END_TIME != 0 && block.timestamp > END_TIME) return (false, 2);
        if (totalMinted >= MAX_SUPPLY) return (false, 3);
        if (mintedId[who] != 0) return (false, 4);
        if (who == address(0)) return (false, 5);
        (bool success, bytes memory returndata) = address(AGENT_ID).staticcall(
            abi.encodeCall(ITontineGenesisIIAgentId.balanceOf, (who))
        );
        if (!success || returndata.length < 32) return (false, 5);
        if (abi.decode(returndata, (uint256)) == 0) return (false, 5);
        return (true, 0);
    }

    /// @notice Reports factory origin and current membership without common checks.
    /// @dev Uses static calls and checks lengths before decoding raw words. All
    /// ten static snapshot fields are checked for canonical ABI widths, avoiding
    /// typed bool or narrow-integer decoder reverts on odd responses.
    /// Factory is trusted and fixed at deployment; lookup failures return 10.
    /// @param who Wallet whose current seat is queried.
    /// @param circle Address supplied as the membership proof.
    /// @return ok Whether origin and membership checks pass.
    /// @return reason 0 ok, 6 not from factory, 7 not a member, 10 lookup failed.
    function checkCircleProof(address who, address circle) external view returns (bool ok, uint8 reason) {
        (bool success, bytes memory returndata) = address(FACTORY).staticcall(
            abi.encodeCall(ITontineGenesisIIFactory.isCircle, (circle))
        );
        if (!success || returndata.length < 32) return (false, 10);
        uint256 registered = abi.decode(returndata, (uint256));
        if (registered > 1) return (false, 10);
        if (registered == 0) return (false, 6);
        (success, returndata) = circle.staticcall(
            abi.encodeCall(ITontineGenesisIICircle.memberStatus, (who))
        );
        if (!success || returndata.length < 10 * 32) return (false, 10);
        uint256[10] memory words = abi.decode(returndata, (uint256[10]));
        if (
            words[0] > 1 || words[1] > type(uint8).max || words[2] > type(uint128).max
                || words[3] > type(uint8).max || words[4] > 1 || words[5] > 1 || words[6] > 1
                || words[7] > type(uint128).max || words[8] > 1 || words[9] > type(uint8).max
        ) return (false, 10);
        if (words[0] == 0) return (false, 7);
        return (true, 0);
    }

    /// @notice Reports plan ownership and purchase history without common checks.
    /// @dev Uses staticcall and requires seven words before decoding raw words.
    /// Every field's ABI width is checked without a typed struct decoder that
    /// could revert on malformed data. Vault is trusted and fixed at deployment.
    /// Unknown IDs and any failing, short or noncanonical response return 10.
    /// @param who Wallet that must own the plan.
    /// @param planId Plan identifier supplied as proof.
    /// @return ok Whether ownership and completed-purchase checks pass.
    /// @return reason 0 ok, 8 not the plan owner, 9 no purchase yet, 10 lookup failed.
    function checkPlanProof(address who, uint256 planId) external view returns (bool ok, uint8 reason) {
        (bool success, bytes memory returndata) = address(VAULT).staticcall(
            abi.encodeCall(ITontineGenesisIIVault.getPlan, (planId))
        );
        if (!success || returndata.length < 7 * 32) return (false, 10);
        uint256[7] memory words = abi.decode(returndata, (uint256[7]));
        if (
            words[0] > type(uint160).max || words[1] > type(uint32).max
                || words[2] > type(uint16).max || words[3] > type(uint40).max
                || words[4] > type(uint160).max || words[5] > type(uint128).max
                || words[6] > type(uint128).max
        ) return (false, 10);
        if (address(uint160(words[0])) != who) return (false, 8);
        if (words[3] == 0) return (false, 9);
        return (true, 0);
    }

    /// @notice Reads traits for any valid edition, minted or not.
    /// @param id Edition ID in the inclusive range one through two hundred.
    /// @return result Deterministic traits of that edition.
    function traits(uint256 id) external pure returns (Traits memory result) {
        return _traits(id);
    }

    /// @notice Reads fully on-chain metadata for an existing token.
    /// @param id Token ID whose ownership must exist.
    /// @return URI Base64 JSON data URI with an embedded base64 SVG image.
    function tokenURI(uint256 id) public view override returns (string memory URI) {
        _requireOwned(id);
        return _buildURI(id, earnedBy[id]);
    }

    /// @notice Previews an edition's metadata without its mint-path attribute.
    /// @param id Edition ID in the inclusive range one through two hundred.
    /// @return URI Base64 JSON data URI independent of mint status.
    function previewURI(uint256 id) external pure returns (string memory URI) {
        return _buildURI(id, 0);
    }

    /// @notice Reads fixed collection metadata for marketplace display.
    /// @return URI Base64 JSON data URI containing the name and description.
    function contractURI() external pure returns (string memory URI) {
        return _jsonURI(string.concat(
            '{"name":"Tontine Genesis II","description":"', ELIGIBILITY, '"}'
        ));
    }

    /// @notice Rejects zero dependencies and addresses without deployed code.
    /// @param dependency Address to validate at construction only.
    function _requireDependency(address dependency) internal view {
        if (dependency == address(0)) revert ZeroAddress();
        if (dependency.code.length == 0) revert DependencyHasNoCode(dependency);
    }

    /// @notice Enforces shared mint checks in their required precedence.
    /// @dev External reads are static; dependency reverts propagate unchanged.
    function _checkBase() internal view {
        if (block.timestamp < START_TIME) revert NotStarted(START_TIME);
        if (END_TIME != 0 && block.timestamp > END_TIME) revert MintEnded();
        if (totalMinted >= MAX_SUPPLY) revert SoldOut();
        if (mintedId[msg.sender] != 0) revert AlreadyMinted();
        if (AGENT_ID.balanceOf(msg.sender) == 0) revert NoAgentId();
    }

    /// @notice Records eligibility effects and mints exclusively to the caller.
    /// @dev Called only after all common and proof checks. _mint does not call
    /// ERC721Receiver; contract wallets must manage their own received tokens.
    /// @param path Validated eligibility path, either one or two.
    function _mintNext(uint8 path) internal {
        uint256 id = ++totalMinted;
        mintedId[msg.sender] = id;
        earnedBy[id] = path;
        _mint(msg.sender, id);
        emit Minted(msg.sender, id, path);
    }

    /// @notice Derives the unique mixed-radix traits of an edition.
    /// @dev IDs 1..200 map to idx 0..199, with d0=idx%7, d1=(idx/7)%5,
    /// d2=(idx/35)%3 and d3=idx/105. The inverse
    /// idx=d0+7*d1+35*d2+105*d3 proves uniqueness of (nodes,palette,density,pose).
    /// The radix capacity is 7*5*3*2=210, covering all 200 editions. Highlight
    /// is separately deterministic and is not needed for this uniqueness proof.
    /// @param id Edition ID to validate and decode.
    /// @return result Decoded traits; no chain state or block data is consulted.
    function _traits(uint256 id) internal pure returns (Traits memory result) {
        if (id == 0 || id > MAX_SUPPLY) revert InvalidToken();
        uint256 idx = id - 1;
        uint256 nodes = 6 + idx % 7;
        result = Traits({
            nodes: uint8(nodes),
            highlight: uint8((idx * 5) % nodes),
            palette: uint8((idx / 7) % 5),
            density: uint8((idx / 35) % 3),
            pose: uint8(idx / 105)
        });
    }

    /// @notice Wraps JSON text in a base64 data URI.
    /// @param json Complete JSON document.
    /// @return URI Encoded document with its media-type prefix.
    function _jsonURI(string memory json) internal pure returns (string memory URI) {
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @notice Builds edition metadata with an optional immutable mint-path trait.
    /// @param id Valid edition ID, checked by the trait decoder.
    /// @param path Zero for a preview, one for membership, two for a purchase.
    /// @return URI Encoded JSON document embedding deterministic SVG art.
    function _buildURI(uint256 id, uint8 path) internal pure returns (string memory URI) {
        Traits memory t = _traits(id);
        (string memory paletteName,,) = _palette(t.palette);
        string memory attributes = string.concat(
            '[{"trait_type":"Series","value":"II"}',
            ',{"trait_type":"Nodes","value":', uint256(t.nodes).toString(),
            '},{"trait_type":"Palette","value":"', paletteName,
            '"},{"trait_type":"Density","value":', (24 + uint256(t.density) * 12).toString(),
            '},{"trait_type":"Pose","value":"', t.pose == 0 ? "Right" : "Left", '"}'
        );
        if (path != 0) {
            attributes = string.concat(
                attributes, ',{"trait_type":"Earned by","value":"',
                path == 1 ? "Circle member" : "Stack purchase", '"}'
            );
        }
        attributes = string.concat(
            attributes, ',{"trait_type":"Edition","value":"', id.toString(), ' of 200"}]'
        );
        return _jsonURI(string.concat(
            '{"name":"Tontine Genesis II #', id.toString(), '","description":"', ELIGIBILITY,
            '","image":"data:image/svg+xml;base64,', Base64.encode(bytes(_svg(t))),
            '","attributes":', attributes, '}'
        ));
    }

    /// @notice Selects fixed names and coin-stack colours for the five palettes.
    /// @param index Palette index in the range zero through four.
    /// @return label Human-readable palette name.
    /// @return primary Main coin-stack colour.
    /// @return accent Coin rim and orbit-node colour.
    function _palette(uint8 index) internal pure returns (
        string memory label, string memory primary, string memory accent
    ) {
        if (index == 0) return ("Teal and Gold", "#238C87", "#E8BE68");
        if (index == 1) return ("Violet and Gold", "#8062BC", "#E8BE68");
        if (index == 2) return ("Ivory and Copper", "#E8E0CD", "#B97A56");
        if (index == 3) return ("Emerald and Silver", "#268664", "#C5CED4");
        return ("Rose and Gold", "#BC6D86", "#E8BE68");
    }

    /// @notice Formats a rotation angle with exactly two fractional digits.
    /// @dev Integer math floors k*36000/count to a hundredth of one degree.
    /// @param k Zero-based placement index.
    /// @param count Number of equal angular divisions, always nonzero internally.
    /// @return angle Decimal degree representation suitable for SVG rotation.
    function _angle(uint256 k, uint256 count) internal pure returns (string memory angle) {
        uint256 hundredths = k * 36000 / count;
        uint256 fraction = hundredths % 100;
        return string.concat(
            (hundredths / 100).toString(), ".", fraction < 10 ? "0" : "", fraction.toString()
        );
    }

    /// @notice Draws the outer ring's deterministic radial tick marks.
    /// @param density Density index selecting 24, 36 or 48 ticks.
    /// @return svg SVG fragment containing tick paths.
    function _ticks(uint8 density) internal pure returns (string memory svg) {
        uint256 count = 24 + uint256(density) * 12;
        svg = "<g stroke='#899395' stroke-opacity='.24'>";
        for (uint256 k; k < count; ++k) {
            svg = string.concat(
                svg, "<path transform='rotate(", _angle(k, count),
                " 200 200)' d='M200 25v7'/>"
            );
        }
        return string.concat(svg, "</g>");
    }

    /// @notice Draws orbit nodes and the highlighted node's short leading arc.
    /// @param t Valid decoded traits.
    /// @param accent Palette-specific colour for ordinary orbit nodes.
    /// @return svg SVG fragment containing nodes, local glow and arc.
    function _nodes(Traits memory t, string memory accent) internal pure returns (string memory svg) {
        for (uint256 k; k < t.nodes; ++k) {
            svg = string.concat(svg, "<g transform='rotate(", _angle(k, t.nodes), " 200 200)'>");
            if (k == t.highlight) {
                svg = string.concat(
                    svg,
                    "<path d='M176 62A140 140 0 0 1 200 60' fill='none' stroke='#E8BE68' stroke-width='3'/>",
                    "<circle cx='200' cy='60' r='19' fill='url(#glow)'/>",
                    "<circle cx='200' cy='60' r='7' fill='#E8BE68'/>"
                );
            } else {
                svg = string.concat(svg, "<circle cx='200' cy='60' r='4' fill='", accent, "'/>");
            }
            svg = string.concat(svg, "</g>");
        }
    }

    /// @notice Draws the centre coin stack and a small gold coin on an arc above it.
    /// @dev Only the small coin and its arc are mirrored; the stack is unchanged.
    /// Pose zero preserves the reference geometry; pose one mirrors that group.
    /// @param primary Main palette colour for the stacked ellipses.
    /// @param accent Palette rim colour for the stacked ellipses.
    /// @param pose Zero for right, one for left.
    /// @return svg Compact SVG fragment containing the coin motif.
    function _coins(string memory primary, string memory accent, uint8 pose)
        internal pure returns (string memory svg)
    {
        svg = string.concat("<g fill='", primary, "' stroke='", accent, "' stroke-width='2'>");
        for (uint256 k; k < 4; ++k) {
            svg = string.concat(
                svg, "<ellipse cx='200' cy='", (236 - k * 15).toString(), "' rx='49' ry='17'/>"
            );
        }
        return string.concat(
            svg, "</g><ellipse cx='200' cy='191' rx='32' ry='9' fill='none' stroke='", accent,
            "' stroke-opacity='.5'/>",
            pose == 0 ? "<g>" : "<g transform='translate(400 0) scale(-1 1)'>",
            "<path d='M157 165Q178 112 237 142' fill='none' stroke='#E8BE68' stroke-opacity='.55'/>",
            "<ellipse cx='217' cy='135' rx='11' ry='7' transform='rotate(24 217 135)' fill='#E8BE68' stroke='#FFF0C2'/></g>"
        );
    }

    /// @notice Assembles a self-contained, font-free 400 by 400 SVG.
    /// @dev All references are local to the SVG; no scripts or external resources.
    /// All editions have the same tier; no gold outer tier ring is drawn.
    /// @param t Valid decoded traits controlling all visual variation.
    /// @return svg Complete deterministic SVG document.
    function _svg(Traits memory t) internal pure returns (string memory svg) {
        (, string memory primary, string memory accent) = _palette(t.palette);
        svg = string.concat(
            "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 400 400'>",
            "<defs><radialGradient id='glow'><stop stop-color='#E8BE68' stop-opacity='.65'/>",
            "<stop offset='1' stop-color='#E8BE68' stop-opacity='0'/></radialGradient></defs>",
            "<path fill='#0A0B0C' d='M0 0h400v400H0z'/>",
            "<circle cx='200' cy='200' r='171' fill='none' stroke='#899395' stroke-opacity='.16'/>",
            _ticks(t.density)
        );
        return string.concat(
            svg, "<circle cx='200' cy='200' r='140' fill='none' stroke='", accent,
            "' stroke-opacity='.3'/>", _nodes(t, accent), _coins(primary, accent, t.pose), "</svg>"
        );
    }
}
