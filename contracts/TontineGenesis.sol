// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * THREAT MODEL
 * The external Agent ID deployment is trusted to report balances correctly and
 * remain available. Its soulbound, one-per-person policy is an external
 * assumption, not enforced here. Several Agent ID wallets can bypass the
 * intended one-per-person limit; the enforced limit is one mint per wallet.
 * Ordering is first come, first served, with no reservation or fairness oracle.
 * Eligibility calls use STATICCALL. Minting records effects before _mint and
 * does not invoke an ERC721 receiver callback. Contract wallets must be able
 * to manage NFTs themselves; a receiver capability check is deliberately absent.
 * Standard approvals and transfers remain enabled; transferring does not reset
 * mint eligibility. There are no privileged accounts or mutable settings.
 * No payable entry point or receive/fallback exists. Forced native currency
 * cannot be recovered by anyone. Art and metadata depend only on the token ID.
 */

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title ITontineGenesisAgentId
/// @notice Minimal read-only interface to the independent Agent ID ERC-721.
interface ITontineGenesisAgentId {
    /// @notice Reads the number of Agent IDs held by a wallet.
    /// @param who Wallet whose balance is queried.
    /// @return balance Number of Agent IDs held.
    function balanceOf(address who) external view returns (uint256 balance);
}

/// @title Tontine Genesis
/// @notice A fixed collection of 50 freely minted, tradable ERC-721 pieces.
/// @dev Anyone may mint only for themselves, subject to Agent ID eligibility.
/// Minting costs gas only. All settings are fixed at deployment. No funds are
/// accepted through any entry point, and forced native currency is unrecoverable.
/// Agent IDs are assumed to be soulbound and one per person: the wallet limit
/// approximates a person limit unless someone holds several Agent ID wallets.
/// Tokens are tradable; Tontine does not set or control any price.
/// @custom:upgrade-strategy Non-upgradeable
contract TontineGenesis is ERC721 {
    using Strings for uint256;

    /// @notice Maximum number of pieces that may ever be minted.
    uint256 public constant MAX_SUPPLY = 50;

    /// @notice Number of pieces carrying the Founding tier.
    uint256 public constant FOUNDING_SUPPLY = 25;

    /// @notice Independent Agent ID contract used only for balance queries.
    ITontineGenesisAgentId public immutable AGENT_ID;

    /// @notice Inclusive mint opening timestamp in seconds.
    uint64 public immutable START_TIME;

    /// @notice Inclusive mint closing timestamp, or zero for no closing time.
    uint64 public immutable END_TIME;

    /// @notice Number of pieces minted, also the most recently assigned ID.
    uint256 public totalMinted;

    /// @notice Original mint ID per wallet; zero means the wallet has not minted.
    /// @dev Transfers never modify this permanent record.
    mapping(address => uint256) public mintedId;

    /// @notice Deterministic visual characteristics for one edition.
    struct Traits {
        /// @notice Orbit node count, from six to twelve.
        uint8 nodes;
        /// @notice Zero-based index of the highlighted orbit node.
        uint8 highlight;
        /// @notice Zero-based palette index, from zero to four.
        uint8 palette;
        /// @notice Zero-based tick density index: zero, one, two mean 24, 36, 48.
        uint8 density;
        /// @notice Whether the edition belongs to the first twenty-five pieces.
        bool founding;
    }

    /// @notice The supplied Agent ID address is zero.
    error ZeroAddress();

    /// @notice The supplied Agent ID address has no deployed code.
    /// @param agentId Supplied Agent ID address.
    error AgentIdHasNoCode(address agentId);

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

    /// @notice A preview or traits query used an ID outside one through fifty.
    error InvalidToken();

    /// @notice Records a wallet's original mint in addition to the ERC-721 event.
    /// @param minter Wallet that called mint and received the piece.
    /// @param tokenId Sequential ID assigned to that wallet.
    event Minted(address indexed minter, uint256 indexed tokenId);

    /// @notice Fixes the independent eligibility contract and mint schedule.
    /// @dev Reverts with ZeroAddress for a zero Agent ID, AgentIdHasNoCode for an
    /// Agent ID without deployed code, or InvalidSchedule when a nonzero closing
    /// timestamp is not after the effective opening timestamp.
    /// @param agentId_ Nonzero deployed Agent ID ERC-721 contract.
    /// @param startTime_ Opening timestamp; zero selects the deployment timestamp.
    /// @param endTime_ Closing timestamp; zero disables the closing bound.
    constructor(address agentId_, uint64 startTime_, uint64 endTime_)
        ERC721("Tontine Genesis", "TGEN")
    {
        if (agentId_ == address(0)) revert ZeroAddress();
        if (agentId_.code.length == 0) revert AgentIdHasNoCode(agentId_);
        uint64 startsAt = startTime_ == 0 ? uint64(block.timestamp) : startTime_;
        if (endTime_ != 0 && endTime_ <= startsAt) revert InvalidSchedule(startsAt, endTime_);
        AGENT_ID = ITontineGenesisAgentId(agentId_);
        START_TIME = startsAt;
        END_TIME = endTime_;
    }

    /// @notice Mints the next piece exclusively to the caller, without payment.
    /// @dev Checks run in schedule, supply, wallet, eligibility order. The external
    /// balance query is static; effects precede _mint, which has no receiver callback.
    /// A contract wallet need not implement ERC721Receiver to mint.
    function mint() external {
        if (block.timestamp < START_TIME) revert NotStarted(START_TIME);
        if (END_TIME != 0 && block.timestamp > END_TIME) revert MintEnded();
        if (totalMinted >= MAX_SUPPLY) revert SoldOut();
        if (mintedId[msg.sender] != 0) revert AlreadyMinted();
        if (AGENT_ID.balanceOf(msg.sender) == 0) revert NoAgentId();

        uint256 id = ++totalMinted;
        mintedId[msg.sender] = id;
        _mint(msg.sender, id);
        emit Minted(msg.sender, id);
    }

    /// @notice Checks the permanent original-mint record of a wallet.
    /// @param who Wallet to inspect.
    /// @return Whether the wallet has ever minted here.
    function hasMinted(address who) external view returns (bool) {
        return mintedId[who] != 0;
    }

    /// @notice Reports current mint eligibility in the same precedence as mint.
    /// @dev A zero wallet, failing Agent ID query, or balance response shorter than
    /// 32 bytes is treated as ineligible. A decoded zero balance is also ineligible.
    /// The result is a snapshot, not a reservation of a piece.
    /// @param who Wallet to inspect.
    /// @return ok Whether the wallet is currently eligible.
    /// @return reason Zero if eligible; 1 not started, 2 ended, 3 sold out,
    /// 4 already minted, 5 no Agent ID (including an unavailable balance query).
    function canMint(address who) external view returns (bool ok, uint8 reason) {
        if (block.timestamp < START_TIME) return (false, 1);
        if (END_TIME != 0 && block.timestamp > END_TIME) return (false, 2);
        if (totalMinted >= MAX_SUPPLY) return (false, 3);
        if (mintedId[who] != 0) return (false, 4);
        if (who == address(0)) return (false, 5);
        (bool success, bytes memory returndata) = address(AGENT_ID).staticcall(
            abi.encodeCall(ITontineGenesisAgentId.balanceOf, (who))
        );
        if (!success || returndata.length < 32) return (false, 5);
        if (abi.decode(returndata, (uint256)) == 0) return (false, 5);
        return (true, 0);
    }

    /// @notice Reads traits for any valid edition, minted or not.
    /// @param id Edition ID in the inclusive range one through fifty.
    /// @return result Deterministic traits of that edition.
    function traits(uint256 id) external view returns (Traits memory result) {
        return _traits(id);
    }

    /// @notice Reads fully on-chain metadata for an existing token.
    /// @param id Token ID whose ownership must exist.
    /// @return URI Base64 JSON data URI with an embedded base64 SVG image.
    function tokenURI(uint256 id) public view override returns (string memory URI) {
        _requireOwned(id);
        return _buildURI(id);
    }

    /// @notice Previews exactly the metadata an edition has when minted.
    /// @param id Edition ID in the inclusive range one through fifty.
    /// @return URI Base64 JSON data URI independent of mint status.
    function previewURI(uint256 id) external view returns (string memory URI) {
        return _buildURI(id);
    }

    /// @notice Reads fixed collection metadata for marketplace display.
    /// @return URI Base64 JSON data URI containing the name and description.
    function contractURI() external view returns (string memory URI) {
        return _jsonURI(string.concat(
            '{"name":"Tontine Genesis","description":"', _description(), '"}'
        ));
    }

    /// @notice Derives the unique mixed-radix traits of an edition.
    /// @dev IDs 1..50 map to idx 0..49: d0=idx%7, d1=(idx/7)%5, d2=idx/35 (0..1).
    /// The inverse idx=d0+7*d1+35*d2 proves uniqueness of all 50 triples.
    /// These distinct node, palette and tick-density triples make the art distinct.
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
            density: uint8(idx / 35),
            founding: id <= FOUNDING_SUPPLY
        });
    }

    /// @notice Supplies the fixed plain-language collection description.
    /// @return text Description shared by edition and collection metadata.
    function _description() internal pure returns (string memory text) {
        return "A Tontine Genesis piece, minted free by an Agent ID holder. It is a collectible with no promised use, price or outcome.";
    }

    /// @notice Wraps JSON text in a base64 data URI.
    /// @param json Complete JSON document.
    /// @return URI Encoded document with its media-type prefix.
    function _jsonURI(string memory json) internal pure returns (string memory URI) {
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @notice Builds the shared exact metadata for minted tokens and previews.
    /// @param id Valid edition ID, checked by the trait decoder.
    /// @return URI Encoded JSON document embedding deterministic SVG art.
    function _buildURI(uint256 id) internal pure returns (string memory URI) {
        Traits memory t = _traits(id);
        (string memory paletteName,,) = _palette(t.palette);
        string memory attributes = string.concat(
            '[{"trait_type":"Tier","value":"', t.founding ? "Founding" : "Early",
            '"},{"trait_type":"Nodes","value":', uint256(t.nodes).toString(),
            '},{"trait_type":"Palette","value":"', paletteName,
            '"},{"trait_type":"Density","value":', (24 + uint256(t.density) * 12).toString(),
            '},{"trait_type":"Edition","value":"', id.toString(), ' of 50"}]'
        );
        return _jsonURI(string.concat(
            '{"name":"Tontine Genesis #', id.toString(), '","description":"', _description(),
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
    /// @param primary Main palette colour for the stacked ellipses.
    /// @param accent Palette rim colour for the stacked ellipses.
    /// @return svg Compact SVG fragment containing the coin motif.
    function _coins(string memory primary, string memory accent) internal pure returns (string memory svg) {
        svg = string.concat("<g fill='", primary, "' stroke='", accent, "' stroke-width='2'>");
        for (uint256 k; k < 4; ++k) {
            svg = string.concat(
                svg, "<ellipse cx='200' cy='", (236 - k * 15).toString(), "' rx='49' ry='17'/>"
            );
        }
        return string.concat(
            svg, "</g><ellipse cx='200' cy='191' rx='32' ry='9' fill='none' stroke='", accent,
            "' stroke-opacity='.5'/>",
            "<path d='M157 165Q178 112 237 142' fill='none' stroke='#E8BE68' stroke-opacity='.55'/>",
            "<ellipse cx='217' cy='135' rx='11' ry='7' transform='rotate(24 217 135)' fill='#E8BE68' stroke='#FFF0C2'/>"
        );
    }

    /// @notice Assembles a self-contained, font-free 400 by 400 SVG.
    /// @dev All references are local to the SVG; no scripts or external resources.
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
        if (t.founding) {
            svg = string.concat(svg,
                "<circle cx='200' cy='200' r='185' fill='none' stroke='#E8BE68' stroke-opacity='.7'/>"
            );
        }
        return string.concat(
            svg, "<circle cx='200' cy='200' r='140' fill='none' stroke='", accent,
            "' stroke-opacity='.3'/>", _nodes(t, accent), _coins(primary, accent), "</svg>"
        );
    }
}
