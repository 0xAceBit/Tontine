// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * THREAT MODEL
 * Eligibility is a farmable low bar: anyone can create a cheap plan or a small
 * circle and join it. Sybil wallets can take all 66 pieces. The enforced limit
 * is one mint per wallet, not per person, with first-come, first-served ordering.
 * Circle proof establishes CURRENT membership only, not historical use. Opening
 * a circle qualifies only by also joining, since the factory records no creator.
 * Plan ownership alone qualifies; no completed purchase is required.
 * The factory and vault are trusted, fixed at deployment. Code presence is
 * checked, not authenticity; their correctness and availability are assumptions.
 * Eligibility calls use STATICCALL. Diagnostic views reject failing, short or
 * noncanonical ABI responses. Sufficient gas is required for all external reads.
 * Mint effects precede _mint, with no receiver callback or receiver capability
 * check. Contract wallets must manage their own NFTs. Minting is caller-only.
 * Standard approvals and transfers remain enabled. Transfers never reset the
 * permanent mint record. Access follows current holding when traded, not the
 * original minter. Later loss of eligibility does not affect the NFT.
 * The shared image is immutable and permanent: constructor-only chunk addresses
 * point to STOP-prefixed runtime code with no executable mutation or destruction
 * path. MIME is whitelisted, but image format validity and content are not checked.
 * There are no owners, admins, mutable settings, pause, upgrade or rescue paths.
 * No payable entry point or receive/fallback exists; forced native currency and
 * unsolicited tokens cannot be recovered. Planned access is not guaranteed.
 */

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @title ToolzFactory
/// @notice Minimal origin attestation from the trusted, fixed circle factory.
interface ToolzFactory {
    /// @notice Reads whether an address was registered by the factory.
    /// @param circle Address whose origin is queried.
    /// @return registered Whether the address is a factory circle.
    function isCircle(address circle) external view returns (bool registered);
}

/// @title ToolzCircle
/// @notice Read-only interface matching Circle's ten-word snapshot ABI.
interface ToolzCircle {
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

/// @title ToolzVault
/// @notice Read-only interface matching StackVault's seven-word plan ABI.
interface ToolzVault {
    /// @notice Static plan snapshot; only ownership is used for eligibility.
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

/// @title ToolzImageChunk
/// @notice Constructor-only container whose runtime is STOP followed by image bytes.
/// @dev Calling the deployed container stops immediately; data is read with EXTCODECOPY.
contract ToolzImageChunk {
    /// @notice A chunk must contain between one and 24000 image bytes.
    /// @param length Supplied chunk length, excluding the STOP prefix.
    error InvalidImageChunkLength(uint256 length);

    /// @notice Deploys immutable image data, safely below the runtime code size limit.
    /// @param data Image fragment without a STOP prefix.
    constructor(bytes memory data) {
        if (data.length == 0 || data.length > 24000) revert InvalidImageChunkLength(data.length);
        bytes memory runtime = abi.encodePacked(hex"00", data);
        assembly ("memory-safe") {
            return(add(runtime, 0x20), mload(runtime))
        }
    }
}

/// @title Toolz
/// @notice A collection of 66 free-to-mint, tradable NFTs for Torntine users.
/// @dev Mint-time eligibility is current circle membership or plan ownership.
/// Access follows current holding; all configuration and image data are permanent.
/// @custom:upgrade-strategy Non-upgradeable
contract Toolz is ERC721 {
    using Strings for uint256;

    /// @notice Maximum lifetime number of pieces.
    uint256 public constant MAX_SUPPLY = 66;
    /// @notice Maximum constructor image size before encoding.
    uint256 public constant MAX_IMAGE_BYTES = 32000;
    /// @notice Maximum image bytes stored in any single runtime-code container.
    uint256 private constant IMAGE_CHUNK_BYTES = 24000;
    /// @notice Fixed collection and token description.
    string public constant DESCRIPTION = "Toolz is a collection of 66 NFTs for wallets that are using Torntine. To mint, a wallet must currently be a member of a Torntine circle (opening a circle qualifies by also joining it) or currently own a Stack plan. One NFT per wallet, free to mint apart from network gas. Holders are intended to get access to premium features and AI tools as they are added to Torntine. Access is planned and not guaranteed, and no price or outcome is promised.";

    /// @notice Trusted origin attestation contract, fixed at deployment.
    ToolzFactory public immutable FACTORY;
    /// @notice Trusted plan contract, fixed at deployment.
    ToolzVault public immutable VAULT;
    /// @notice Inclusive opening timestamp in seconds.
    uint64 public immutable START_TIME;
    /// @notice Inclusive closing timestamp, or zero for no end.
    uint64 public immutable END_TIME;
    /// @notice Raw image byte length, excluding all STOP prefixes.
    uint256 public immutable IMAGE_BYTES_LENGTH;
    /// @notice Keccak256 hash of the original, unencoded image bytes.
    bytes32 public immutable IMAGE_HASH;
    /// @notice Image MIME type; assigned only in the constructor.
    string public imageMime;
    /// @notice Number of pieces minted; also the last assigned ID.
    uint256 public totalMinted;
    /// @notice Permanent original mint ID per wallet, or zero if never minted.
    mapping(address => uint256) public mintedId;
    /// @notice Immutable path per token: 1 circle member, 2 Stack plan; zero if unminted.
    mapping(uint256 => uint8) public earnedBy;
    /// @dev Ordered immutable-in-practice data addresses, written only at construction.
    address[] private _imageChunks;

    /// @notice A supplied dependency address is zero.
    error ZeroAddress();
    /// @notice A supplied dependency has no deployed code.
    /// @param dependency Address lacking deployed code.
    error DependencyHasNoCode(address dependency);
    /// @notice Nonzero end must be strictly after the effective start.
    /// @param startsAt Effective inclusive opening timestamp.
    /// @param endsAt Supplied nonzero inclusive closing timestamp.
    error InvalidSchedule(uint64 startsAt, uint64 endsAt);
    /// @notice Minting has not opened.
    /// @param startsAt Inclusive opening timestamp.
    error NotStarted(uint64 startsAt);
    /// @notice The inclusive closing time has passed.
    error MintEnded();
    /// @notice All pieces have been minted.
    error SoldOut();
    /// @notice The caller already minted, regardless of current holdings.
    error AlreadyMinted();
    /// @notice The supplied circle is not registered by the fixed factory.
    /// @param circle Proof address.
    error CircleNotFromFactory(address circle);
    /// @notice The caller is not currently a member of the supplied circle.
    /// @param circle Factory circle supplied as proof.
    error NotCircleMember(address circle);
    /// @notice The caller does not own the supplied plan.
    /// @param planId Plan identifier supplied as proof.
    error NotPlanOwner(uint256 planId);
    /// @notice The preview ID is outside the inclusive range 1..66.
    error InvalidToken();
    /// @notice Image bytes must have length 1..MAX_IMAGE_BYTES.
    /// @param length Supplied image length.
    error InvalidImageLength(uint256 length);
    /// @notice MIME must be exactly image/webp, image/png or image/jpeg.
    error InvalidImageMime();

    /// @notice Records the original minter and immutable eligibility path.
    /// @param minter Caller receiving the piece.
    /// @param tokenId Sequential assigned ID.
    /// @param path 1 circle member, 2 Stack plan.
    event Minted(address indexed minter, uint256 indexed tokenId, uint8 path);

    /// @notice Permanently sets dependencies, schedule and the shared on-chain image.
    /// @dev Code presence is not an authenticity check. No setting can change later.
    /// @param factory_ Nonzero deployed trusted circle factory.
    /// @param vault_ Nonzero deployed trusted StackVault.
    /// @param startTime_ Opening timestamp; zero selects deployment time.
    /// @param endTime_ Closing timestamp; zero disables the closing bound.
    /// @param imageMime_ Exactly image/webp, image/png or image/jpeg.
    /// @param image_ Nonempty raw image bytes, at most MAX_IMAGE_BYTES long.
    constructor(
        address factory_,
        address vault_,
        uint64 startTime_,
        uint64 endTime_,
        string memory imageMime_,
        bytes memory image_
    ) ERC721("Toolz", "TOOLZ") {
        _requireDependency(factory_);
        _requireDependency(vault_);
        uint64 startsAt = startTime_ == 0 ? uint64(block.timestamp) : startTime_;
        if (endTime_ != 0 && endTime_ <= startsAt) revert InvalidSchedule(startsAt, endTime_);
        if (image_.length == 0 || image_.length > MAX_IMAGE_BYTES) {
            revert InvalidImageLength(image_.length);
        }
        bytes32 mimeHash = keccak256(bytes(imageMime_));
        if (
            mimeHash != keccak256("image/webp") && mimeHash != keccak256("image/png")
                && mimeHash != keccak256("image/jpeg")
        ) revert InvalidImageMime();
        FACTORY = ToolzFactory(factory_);
        VAULT = ToolzVault(vault_);
        START_TIME = startsAt;
        END_TIME = endTime_;
        IMAGE_BYTES_LENGTH = image_.length;
        IMAGE_HASH = keccak256(image_);
        imageMime = imageMime_;

        for (uint256 offset; offset < image_.length;) {
            uint256 length = image_.length - offset;
            if (length > IMAGE_CHUNK_BYTES) length = IMAGE_CHUNK_BYTES;
            bytes memory chunk = new bytes(length);
            // Word copies stay within the rounded-up allocations. Only `length`
            // bytes are deployed, so any copied padding is never part of the image.
            assembly ("memory-safe") {
                let source := add(add(image_, 0x20), offset)
                let destination := add(chunk, 0x20)
                for { let i := 0 } lt(i, length) { i := add(i, 0x20) } {
                    mstore(add(destination, i), mload(add(source, i)))
                }
            }
            _imageChunks.push(address(new ToolzImageChunk(chunk)));
            offset += length;
        }
    }

    /// @notice Mints the next piece to the caller using current circle membership.
    /// @dev Common checks precede origin and membership. A circle can still be open.
    /// Dependency reverts propagate; effects precede _mint, with no receiver callback.
    /// @param circle Factory circle in which the caller currently holds a seat.
    function mintWithCircle(address circle) external {
        _checkBase();
        if (!FACTORY.isCircle(circle)) revert CircleNotFromFactory(circle);
        if (!ToolzCircle(circle).memberStatus(msg.sender).isMember) revert NotCircleMember(circle);
        _mintNext(1);
    }

    /// @notice Mints the next piece to the caller using ownership of any Stack plan.
    /// @dev No completed purchase is required. Unknown-plan reverts propagate.
    /// Effects precede _mint, which deliberately has no receiver callback.
    /// @param planId Caller-owned plan identifier.
    function mintWithPlan(uint256 planId) external {
        _checkBase();
        ToolzVault.Plan memory plan = VAULT.getPlan(planId);
        if (plan.owner != msg.sender) revert NotPlanOwner(planId);
        _mintNext(2);
    }

    /// @notice Supplies the fixed plain-language collection description.
    /// @return text Description shared by token and collection metadata.
    function description() external pure returns (string memory text) {
        return DESCRIPTION;
    }

    /// @notice Checks the permanent original-mint record of a wallet.
    /// @param who Wallet to inspect.
    /// @return minted Whether the wallet has ever minted here.
    function hasMinted(address who) external view returns (bool minted) {
        return mintedId[who] != 0;
    }

    /// @notice Access follows current holding: selling or transferring the NFT moves access.
    /// @dev This is a holding signal for planned access, not a guarantee of features.
    /// Like ERC721.balanceOf, reverts for the zero address.
    /// @param who Nonzero wallet whose current holdings are checked.
    /// @return access Whether the wallet currently holds at least one Toolz NFT.
    function hasAccess(address who) external view returns (bool access) {
        return balanceOf(who) > 0;
    }

    /// @notice Reports common mint checks in the same precedence as minting.
    /// @dev No proof is checked; a passing snapshot is not a reservation.
    /// @param who Wallet whose permanent mint record is checked.
    /// @return ok Whether all common checks pass.
    /// @return reason 0 ok, 1 not started, 2 ended, 3 sold out, 4 already minted.
    function canMintBase(address who) external view returns (bool ok, uint8 reason) {
        if (block.timestamp < START_TIME) return (false, 1);
        if (END_TIME != 0 && block.timestamp > END_TIME) return (false, 2);
        if (totalMinted >= MAX_SUPPLY) return (false, 3);
        if (mintedId[who] != 0) return (false, 4);
        return (true, 0);
    }

    /// @notice Reports factory origin and current membership without common checks.
    /// @dev Raw static calls check lengths and every field's canonical ABI width
    /// before interpreting the result. Failing or malformed responses return 10.
    /// @param who Wallet whose current seat is queried.
    /// @param circle Address supplied as membership proof.
    /// @return ok Whether origin and current membership checks pass.
    /// @return reason 0 ok, 6 not from factory, 7 not a member, 10 lookup failed.
    function checkCircleProof(address who, address circle) external view returns (bool ok, uint8 reason) {
        (bool success, bytes memory returndata) = address(FACTORY).staticcall(
            abi.encodeCall(ToolzFactory.isCircle, (circle))
        );
        if (!success || returndata.length < 32) return (false, 10);
        uint256 registered = abi.decode(returndata, (uint256));
        if (registered > 1) return (false, 10);
        if (registered == 0) return (false, 6);
        (success, returndata) = circle.staticcall(
            abi.encodeCall(ToolzCircle.memberStatus, (who))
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

    /// @notice Reports plan ownership without common checks or purchase requirements.
    /// @dev Raw staticcall requires seven words and checks every canonical ABI width.
    /// Unknown IDs and failing, short or noncanonical responses return 10.
    /// @param who Wallet that must own the plan.
    /// @param planId Plan identifier supplied as proof.
    /// @return ok Whether the wallet owns the plan.
    /// @return reason 0 ok, 8 not plan owner, 10 lookup failed.
    function checkPlanProof(address who, uint256 planId) external view returns (bool ok, uint8 reason) {
        (bool success, bytes memory returndata) = address(VAULT).staticcall(
            abi.encodeCall(ToolzVault.getPlan, (planId))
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
        return (true, 0);
    }

    /// @notice Reads the number of immutable image containers, either one or two.
    /// @return count Number of deployed image chunks.
    function chunkCount() external view returns (uint256 count) {
        return _imageChunks.length;
    }

    /// @notice Reads a container address in image order.
    /// @dev An out-of-range index reverts with Solidity's array-bounds panic.
    /// @param index Zero-based chunk index.
    /// @return chunk Address whose runtime is STOP followed by image data.
    function chunkAt(uint256 index) external view returns (address chunk) {
        return _imageChunks[index];
    }

    /// @notice Reassembles the original unencoded image, omitting each STOP prefix.
    /// @return data Exact constructor image bytes; keccak256 equals IMAGE_HASH.
    function image() public view returns (bytes memory data) {
        data = new bytes(IMAGE_BYTES_LENGTH);
        uint256 offset;
        for (uint256 i; i < _imageChunks.length; ++i) {
            address chunk = _imageChunks[i];
            uint256 length = chunk.code.length - 1;
            assembly ("memory-safe") {
                extcodecopy(chunk, add(add(data, 0x20), offset), 1, length)
            }
            offset += length;
        }
    }

    /// @notice Reads fully on-chain metadata for an existing token.
    /// @param id Token ID whose ownership must exist.
    /// @return URI Base64 JSON data URI with the shared embedded image.
    function tokenURI(uint256 id) public view override returns (string memory URI) {
        _requireOwned(id);
        return _buildURI(id, earnedBy[id]);
    }

    /// @notice Previews an edition's metadata without its mint-path attribute.
    /// @param id Edition ID in the inclusive range 1..66.
    /// @return URI Base64 JSON data URI independent of mint status.
    function previewURI(uint256 id) external view returns (string memory URI) {
        if (id == 0 || id > MAX_SUPPLY) revert InvalidToken();
        return _buildURI(id, 0);
    }

    /// @notice Reads collection metadata with the same permanent image.
    /// @return URI Base64 JSON data URI containing name, description and image.
    function contractURI() external view returns (string memory URI) {
        return _jsonURI(string.concat(
            '{"name":"Toolz","description":"', DESCRIPTION,
            '","image":"', _imageURI(), '"}'
        ));
    }

    /// @notice Rejects zero dependencies and addresses without deployed code.
    /// @param dependency Address to validate at construction only.
    function _requireDependency(address dependency) internal view {
        if (dependency == address(0)) revert ZeroAddress();
        if (dependency.code.length == 0) revert DependencyHasNoCode(dependency);
    }

    /// @notice Enforces shared mint checks in their required precedence.
    function _checkBase() internal view {
        if (block.timestamp < START_TIME) revert NotStarted(START_TIME);
        if (END_TIME != 0 && block.timestamp > END_TIME) revert MintEnded();
        if (totalMinted >= MAX_SUPPLY) revert SoldOut();
        if (mintedId[msg.sender] != 0) revert AlreadyMinted();
    }

    /// @notice Records eligibility effects before minting exclusively to the caller.
    /// @dev No ERC721Receiver callback; called only after common and proof checks.
    /// @param path Validated eligibility path, either one or two.
    function _mintNext(uint8 path) internal {
        uint256 id = ++totalMinted;
        mintedId[msg.sender] = id;
        earnedBy[id] = path;
        _mint(msg.sender, id);
        emit Minted(msg.sender, id, path);
    }

    /// @notice Encodes the shared image in a MIME-prefixed data URI.
    /// @return URI Base64 image URI using constructor-whitelisted MIME text.
    function _imageURI() internal view returns (string memory URI) {
        return string.concat("data:", imageMime, ";base64,", Base64.encode(image()));
    }

    /// @notice Wraps complete JSON text in a base64 data URI.
    /// @param json Complete JSON document.
    /// @return URI Encoded JSON document with its media-type prefix.
    function _jsonURI(string memory json) internal pure returns (string memory URI) {
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @notice Builds edition metadata with an optional immutable mint-path trait.
    /// @param id Valid edition ID, checked by the calling metadata function.
    /// @param path Zero for preview, one for circle membership, two for plan ownership.
    /// @return URI Encoded JSON document with the permanent shared image.
    function _buildURI(uint256 id, uint8 path) internal view returns (string memory URI) {
        string memory attributes = string.concat(
            '[{"trait_type":"Edition","value":"', id.toString(), ' of 66"}'
        );
        if (path != 0) {
            attributes = string.concat(
                attributes, ',{"trait_type":"Earned by","value":"',
                path == 1 ? "Circle member" : "Stack plan", '"}'
            );
        }
        attributes = string.concat(attributes, "]");
        return _jsonURI(string.concat(
            '{"name":"Toolz #', id.toString(), '","description":"', DESCRIPTION,
            '","image":"', _imageURI(), '","attributes":', attributes, '}'
        ));
    }
}
