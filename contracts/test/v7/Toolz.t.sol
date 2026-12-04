// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Toolz, ToolzFactory, ToolzCircle, ToolzVault, ToolzImageChunk} from "../../Toolz.sol";

// ───────────────────────────── Mocks ─────────────────────────────

contract MockFactory {
    mapping(address => bool) public registered;

    function register(address c) external {
        registered[c] = true;
    }

    function isCircle(address c) external view returns (bool) {
        return registered[c];
    }
}

contract MockCircle {
    mapping(address => bool) public member;

    function setMember(address w, bool v) external {
        member[w] = v;
    }

    function memberStatus(address who) external view returns (ToolzCircle.MemberStatus memory s) {
        s.isMember = member[who];
        if (s.isMember) {
            s.slot = 3;
            s.bond = 1e6;
            s.nextRound = 2;
        }
    }
}

contract MockVault {
    error PlanNotFound(uint256 planId);

    mapping(uint256 => address) public planOwner;

    function setPlan(uint256 id, address o) external {
        planOwner[id] = o;
    }

    /// Plan has NO purchase: lastStackedAt == 0.
    function getPlan(uint256 id) external view returns (ToolzVault.Plan memory p) {
        address o = planOwner[id];
        if (o == address(0)) revert PlanNotFound(id);
        p.owner = o;
        p.minIntervalSeconds = 3600;
        p.maxSlippageBps = 100;
        p.lastStackedAt = 0;
        p.token = address(0xBEEF);
        p.remaining = 100e6;
        p.perBuyAmount = 10e6;
    }
}

// ───────────────────────────── Base ─────────────────────────────

abstract contract ToolzBase is Test {
    MockFactory internal factory;
    MockCircle internal circle;
    MockVault internal vault;
    Toolz internal toolz;
    bytes internal img;

    string internal constant MIME = "image/png";
    string internal constant JSON_PREFIX = "data:application/json;base64,";

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    function setUp() public virtual {
        factory = new MockFactory();
        circle = new MockCircle();
        vault = new MockVault();
        factory.register(address(circle));
        img = _img(300);
        toolz = _deploy(0, 0, MIME, img);
    }

    // ── helpers ──

    function _img(uint256 n) internal pure returns (bytes memory b) {
        b = new bytes(n);
        for (uint256 i; i < n; ++i) {
            b[i] = bytes1(uint8(i * 7 + i / 251 + 1));
        }
    }

    function _deploy(uint64 s, uint64 e, string memory mime, bytes memory image_) internal returns (Toolz) {
        return new Toolz(address(factory), address(vault), s, e, mime, image_);
    }

    function _wallet(uint256 i) internal pure returns (address) {
        return address(uint160(0x100000 + i));
    }

    function _mintCircleOn(Toolz t, address w) internal {
        circle.setMember(w, true);
        vm.prank(w);
        t.mintWithCircle(address(circle));
    }

    function _mintPlanOn(Toolz t, address w, uint256 planId) internal {
        vault.setPlan(planId, w);
        vm.prank(w);
        t.mintWithPlan(planId);
    }

    function _mintCircle(address w) internal {
        _mintCircleOn(toolz, w);
    }

    function _mintPlan(address w, uint256 planId) internal {
        _mintPlanOn(toolz, w, planId);
    }

    function _b64val(bytes1 c) internal pure returns (uint8) {
        uint8 x = uint8(c);
        if (x >= 65 && x <= 90) return x - 65;
        if (x >= 97 && x <= 122) return x - 97 + 26;
        if (x >= 48 && x <= 57) return x - 48 + 52;
        if (x == 43) return 62;
        if (x == 47) return 63;
        revert("bad b64 char");
    }

    function _b64decode(bytes memory s) internal pure returns (bytes memory out) {
        require(s.length % 4 == 0, "b64 len");
        uint256 pad;
        if (s.length > 0) {
            if (s[s.length - 1] == bytes1("=")) pad++;
            if (s[s.length - 2] == bytes1("=")) pad++;
        }
        out = new bytes(s.length / 4 * 3 - pad);
        uint256 o;
        for (uint256 i; i < s.length; i += 4) {
            bool p2 = s[i + 2] == bytes1("=");
            bool p3 = s[i + 3] == bytes1("=");
            uint256 n = (uint256(_b64val(s[i])) << 18) | (uint256(_b64val(s[i + 1])) << 12);
            if (!p2) n |= uint256(_b64val(s[i + 2])) << 6;
            if (!p3) n |= uint256(_b64val(s[i + 3]));
            out[o++] = bytes1(uint8(n >> 16));
            if (!p2) out[o++] = bytes1(uint8(n >> 8));
            if (!p3) out[o++] = bytes1(uint8(n));
        }
    }

    /// Asserts `uri` starts with `prefix` and base64-decodes the remainder.
    function _decodeBytes(string memory uri, string memory prefix) internal pure returns (bytes memory) {
        bytes memory u = bytes(uri);
        bytes memory p = bytes(prefix);
        require(u.length > p.length, "uri too short");
        for (uint256 i; i < p.length; ++i) {
            require(u[i] == p[i], "prefix mismatch");
        }
        bytes memory rest = new bytes(u.length - p.length);
        for (uint256 i; i < rest.length; ++i) {
            rest[i] = u[p.length + i];
        }
        return _b64decode(rest);
    }

    function _json(string memory uri) internal pure returns (string memory) {
        return string(_decodeBytes(uri, JSON_PREFIX));
    }

    function _words10(uint256 a) internal pure returns (uint256[10] memory w) {
        w[0] = a; // isMember
    }

    function _goodCircleWords() internal pure returns (uint256[10] memory w) {
        w[0] = 1;
        w[1] = 3;
        w[2] = 1e6;
        w[3] = 2;
    }

    function _goodPlanWords(address o) internal pure returns (uint256[7] memory w) {
        w[0] = uint256(uint160(o));
        w[1] = 3600;
        w[2] = 100;
        w[3] = 0;
        w[4] = uint256(uint160(address(0xBEEF)));
        w[5] = 100e6;
        w[6] = 10e6;
    }
}

// ───────────────────────────── Constructor ─────────────────────────────

contract ToolzConstructorTest is ToolzBase {
    function test_Constructor_StoresConfig() public {
        vm.warp(1_000);
        Toolz t = _deploy(0, 5_000, "image/webp", img);
        assertEq(address(t.FACTORY()), address(factory));
        assertEq(address(t.VAULT()), address(vault));
        assertEq(t.START_TIME(), 1_000, "start==now when 0");
        assertEq(t.END_TIME(), 5_000);
        assertEq(t.IMAGE_BYTES_LENGTH(), img.length);
        assertEq(t.IMAGE_HASH(), keccak256(img));
        assertEq(t.imageMime(), "image/webp");
        assertEq(t.totalMinted(), 0);
        assertEq(t.MAX_SUPPLY(), 66);
        assertEq(t.MAX_IMAGE_BYTES(), 32000);
        assertEq(t.name(), "Toolz");
        assertEq(t.symbol(), "TOOLZ");
    }

    function test_Constructor_ExplicitStartAndNoEnd() public {
        Toolz t = _deploy(777, 0, "image/jpeg", img);
        assertEq(t.START_TIME(), 777);
        assertEq(t.END_TIME(), 0);
        assertEq(t.imageMime(), "image/jpeg");
    }

    function test_Constructor_RevertsZeroFactory() public {
        vm.expectRevert(Toolz.ZeroAddress.selector);
        new Toolz(address(0), address(vault), 0, 0, MIME, img);
    }

    function test_Constructor_RevertsZeroVault() public {
        vm.expectRevert(Toolz.ZeroAddress.selector);
        new Toolz(address(factory), address(0), 0, 0, MIME, img);
    }

    function test_Constructor_RevertsFactoryNoCode() public {
        vm.expectRevert(abi.encodeWithSelector(Toolz.DependencyHasNoCode.selector, alice));
        new Toolz(alice, address(vault), 0, 0, MIME, img);
    }

    function test_Constructor_RevertsVaultNoCode() public {
        vm.expectRevert(abi.encodeWithSelector(Toolz.DependencyHasNoCode.selector, bob));
        new Toolz(address(factory), bob, 0, 0, MIME, img);
    }

    function test_Constructor_RevertsEndEqualStart() public {
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidSchedule.selector, uint64(100), uint64(100)));
        _deploy(100, 100, MIME, img);
    }

    function test_Constructor_RevertsEndBeforeStart() public {
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidSchedule.selector, uint64(100), uint64(99)));
        _deploy(100, 99, MIME, img);
    }

    function test_Constructor_RevertsEndNotAfterNowWhenStartZero() public {
        vm.warp(1_000);
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidSchedule.selector, uint64(1_000), uint64(1_000)));
        _deploy(0, 1_000, MIME, img);
    }

    function test_Constructor_EndOneAfterStartOk() public {
        Toolz t = _deploy(100, 101, MIME, img);
        assertEq(t.END_TIME(), 101);
    }

    function test_Constructor_RevertsEmptyImage() public {
        bytes memory empty;
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidImageLength.selector, uint256(0)));
        _deploy(0, 0, MIME, empty);
    }

    function test_Constructor_RevertsOversizeImage() public {
        bytes memory big = _img(32001);
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidImageLength.selector, uint256(32001)));
        _deploy(0, 0, MIME, big);
    }

    function test_Constructor_RevertsBadMime() public {
        string[5] memory bad = ["image/gif", "", "IMAGE/PNG", "image/png ", "image/svg+xml"];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(Toolz.InvalidImageMime.selector);
            _deploy(0, 0, bad[i], img);
        }
    }

    function test_Constructor_AcceptsAllWhitelistedMimes() public {
        string[3] memory ok = ["image/webp", "image/png", "image/jpeg"];
        for (uint256 i; i < ok.length; ++i) {
            assertEq(_deploy(0, 0, ok[i], img).imageMime(), ok[i]);
        }
    }

    function test_Constructor_ValidationPrecedence() public {
        // dependency check before schedule, schedule before image length, image length before mime
        bytes memory empty;
        vm.expectRevert(Toolz.ZeroAddress.selector);
        new Toolz(address(0), address(vault), 100, 50, "bad", empty);
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidSchedule.selector, uint64(100), uint64(50)));
        _deploy(100, 50, "bad", empty);
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidImageLength.selector, uint256(0)));
        _deploy(0, 0, "bad", empty);
    }

    function test_ImageChunk_RevertsInvalidLength() public {
        bytes memory empty;
        vm.expectRevert(abi.encodeWithSelector(ToolzImageChunk.InvalidImageChunkLength.selector, uint256(0)));
        new ToolzImageChunk(empty);
        bytes memory big = _img(24001);
        vm.expectRevert(abi.encodeWithSelector(ToolzImageChunk.InvalidImageChunkLength.selector, uint256(24001)));
        new ToolzImageChunk(big);
    }

    function test_Gas_ConstructorLargeImage() public {
        bytes memory big = _img(30000);
        uint256 g = gasleft();
        Toolz t = _deploy(0, 0, MIME, big);
        g = g - gasleft();
        console2.log("INFO constructor gas (30000-byte image):", g);
        assertEq(t.chunkCount(), 2);
    }
}

// ───────────────────────────── Minting ─────────────────────────────

contract ToolzMintTest is ToolzBase {
    event Minted(address indexed minter, uint256 indexed tokenId, uint8 path);

    function test_MintWithCircle_HappyPath() public {
        circle.setMember(alice, true);
        vm.expectEmit(true, true, false, true, address(toolz));
        emit Minted(alice, 1, 1);
        vm.prank(alice);
        toolz.mintWithCircle(address(circle));
        assertEq(toolz.ownerOf(1), alice);
        assertEq(toolz.balanceOf(alice), 1);
        assertEq(toolz.mintedId(alice), 1);
        assertEq(toolz.earnedBy(1), 1);
        assertEq(toolz.totalMinted(), 1);
        assertTrue(toolz.hasMinted(alice));
        assertFalse(toolz.hasMinted(bob));
    }

    function test_MintWithPlan_NoPurchaseQualifies() public {
        vault.setPlan(7, bob);
        assertEq(vault.getPlan(7).lastStackedAt, 0, "plan has no purchase");
        vm.expectEmit(true, true, false, true, address(toolz));
        emit Minted(bob, 1, 2);
        vm.prank(bob);
        toolz.mintWithPlan(7);
        assertEq(toolz.ownerOf(1), bob);
        assertEq(toolz.earnedBy(1), 2);
        assertEq(toolz.mintedId(bob), 1);
        assertTrue(toolz.hasMinted(bob));
    }

    function test_Mint_EmitsTransferFromZero() public {
        circle.setMember(alice, true);
        vm.expectEmit(true, true, true, false, address(toolz));
        emit IERC721.Transfer(address(0), alice, 1);
        vm.prank(alice);
        toolz.mintWithCircle(address(circle));
    }

    function test_Mint_SequentialIdsAcrossPaths() public {
        _mintCircle(alice);
        _mintPlan(bob, 1);
        _mintCircle(carol);
        assertEq(toolz.mintedId(alice), 1);
        assertEq(toolz.mintedId(bob), 2);
        assertEq(toolz.mintedId(carol), 3);
        assertEq(toolz.earnedBy(1), 1);
        assertEq(toolz.earnedBy(2), 2);
        assertEq(toolz.earnedBy(3), 1);
        assertEq(toolz.totalMinted(), 3);
        assertEq(toolz.earnedBy(4), 0);
    }

    function test_MintWithCircle_RevertsSecondMintSamePath() public {
        _mintCircle(alice);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithCircle(address(circle));
    }

    function test_OnePerWallet_CircleThenPlan() public {
        _mintCircle(alice);
        vault.setPlan(1, alice);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithPlan(1);
    }

    function test_OnePerWallet_PlanThenCircle() public {
        _mintPlan(alice, 1);
        circle.setMember(alice, true);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithCircle(address(circle));
    }

    function test_OnePerWallet_StillEnforcedAfterTransferAway() public {
        _mintCircle(alice);
        vm.prank(alice);
        toolz.transferFrom(alice, bob, 1);
        assertEq(toolz.balanceOf(alice), 0);
        assertEq(toolz.mintedId(alice), 1, "permanent record");
        assertTrue(toolz.hasMinted(alice));

        vault.setPlan(5, alice);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithPlan(5);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithCircle(address(circle));
        assertEq(toolz.totalMinted(), 1);
    }

    function test_TransferRecipientCanStillMintOwn() public {
        _mintCircle(alice);
        vm.prank(alice);
        toolz.transferFrom(alice, bob, 1);
        _mintPlan(bob, 9);
        assertEq(toolz.balanceOf(bob), 2);
        assertEq(toolz.mintedId(bob), 2);
        assertEq(toolz.earnedBy(1), 1, "path stays with token");
        assertEq(toolz.earnedBy(2), 2);
    }

    function test_MintWithCircle_RevertsCircleNotFromFactory() public {
        MockCircle rogue = new MockCircle();
        rogue.setMember(alice, true);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.CircleNotFromFactory.selector, address(rogue)));
        toolz.mintWithCircle(address(rogue));
    }

    function test_MintWithCircle_RevertsEoaCircleNotFromFactory() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.CircleNotFromFactory.selector, bob));
        toolz.mintWithCircle(bob);
    }

    function test_MintWithCircle_RevertsNonMember() public {
        circle.setMember(bob, true);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.NotCircleMember.selector, address(circle)));
        toolz.mintWithCircle(address(circle));
        assertEq(toolz.totalMinted(), 0);
        assertEq(toolz.mintedId(alice), 0);
    }

    function test_MintWithCircle_FactoryCircleWithoutCodeReverts() public {
        factory.register(carol); // registered but an EOA: high-level call reverts
        vm.prank(alice);
        vm.expectRevert();
        toolz.mintWithCircle(carol);
    }

    function test_MintWithCircle_LeavingCircleDoesNotAffectNft() public {
        _mintCircle(alice);
        circle.setMember(alice, false);
        assertEq(toolz.ownerOf(1), alice);
        assertTrue(toolz.hasAccess(alice));
    }

    function test_MintWithPlan_RevertsNonOwner() public {
        vault.setPlan(1, bob);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.NotPlanOwner.selector, uint256(1)));
        toolz.mintWithPlan(1);
        assertEq(toolz.totalMinted(), 0);
    }

    function test_MintWithPlan_RevertsUnknownPlanPropagates() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(MockVault.PlanNotFound.selector, uint256(999)));
        toolz.mintWithPlan(999);
    }

    function test_Mint_ProofFailureDoesNotConsumeSlot() public {
        vm.prank(alice);
        vm.expectRevert();
        toolz.mintWithPlan(1);
        _mintCircle(alice);
        assertEq(toolz.mintedId(alice), 1);
    }

    function test_Mint_HostileDependencyReturnsRevert() public {
        // non-bool word from factory
        vm.mockCall(address(factory), abi.encodeCall(ToolzFactory.isCircle, (address(circle))), abi.encode(uint256(2)));
        circle.setMember(alice, true);
        vm.prank(alice);
        vm.expectRevert();
        toolz.mintWithCircle(address(circle));
        vm.clearMockedCalls();

        // short plan data
        vm.mockCall(address(vault), abi.encodeCall(ToolzVault.getPlan, (uint256(3))), hex"1234");
        vm.prank(alice);
        vm.expectRevert();
        toolz.mintWithPlan(3);
    }

    function test_Mint_ToContractWithoutReceiverSucceeds() public {
        // documented: no receiver callback, contract wallets mint fine
        address c = address(new MockVault());
        _mintCircle(c);
        assertEq(toolz.ownerOf(1), c);
    }

    // ── supply cap ──

    function _fill(uint256 n) internal {
        for (uint256 i = 1; i <= n; ++i) {
            if (i % 2 == 0) _mintPlan(_wallet(i), i);
            else _mintCircle(_wallet(i));
        }
    }

    function test_SupplyCap_Exactly66ThenSoldOut() public {
        _fill(65);
        (bool ok, uint8 r) = toolz.canMintBase(alice);
        assertTrue(ok);
        assertEq(r, 0);
        _mintCircle(alice); // 66th
        assertEq(toolz.totalMinted(), 66);
        assertEq(toolz.mintedId(alice), 66);
        assertEq(toolz.ownerOf(66), alice);

        circle.setMember(bob, true);
        vm.prank(bob);
        vm.expectRevert(Toolz.SoldOut.selector);
        toolz.mintWithCircle(address(circle));
        vault.setPlan(500, carol);
        vm.prank(carol);
        vm.expectRevert(Toolz.SoldOut.selector);
        toolz.mintWithPlan(500);
        assertEq(toolz.totalMinted(), 66);
    }

    function test_SupplyCap_SoldOutPrecedesProofAndAlreadyMinted() public {
        _fill(66);
        vm.prank(bob); // bad circle, not a member
        vm.expectRevert(Toolz.SoldOut.selector);
        toolz.mintWithCircle(address(0xdead));
        vm.prank(_wallet(1)); // already minted
        vm.expectRevert(Toolz.SoldOut.selector);
        toolz.mintWithPlan(1);
        (bool ok, uint8 r) = toolz.canMintBase(_wallet(1));
        assertFalse(ok);
        assertEq(r, 3, "sold out before already-minted");
    }

    // ── schedule ──

    function test_Schedule_NotStartedThenInclusiveStart() public {
        vm.warp(1_000);
        Toolz t = _deploy(2_000, 3_000, MIME, img);
        circle.setMember(alice, true);
        vm.warp(1_999);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.NotStarted.selector, uint64(2_000)));
        t.mintWithCircle(address(circle));
        vm.warp(2_000);
        vm.prank(alice);
        t.mintWithCircle(address(circle));
        assertEq(t.totalMinted(), 1);
    }

    function test_Schedule_InclusiveEndThenMintEnded() public {
        vm.warp(1_000);
        Toolz t = _deploy(0, 3_000, MIME, img);
        vault.setPlan(1, alice);
        vault.setPlan(2, bob);
        vm.warp(3_000);
        vm.prank(alice);
        t.mintWithPlan(1);
        vm.warp(3_001);
        vm.prank(bob);
        vm.expectRevert(Toolz.MintEnded.selector);
        t.mintWithPlan(2);
    }

    function test_Schedule_NoEndMintsFarFuture() public {
        vm.warp(type(uint64).max);
        _mintCircle(alice);
        assertEq(toolz.totalMinted(), 1);
    }

    function test_Schedule_NotStartedPrecedesEverything() public {
        Toolz t = _deploy(uint64(block.timestamp + 100), 0, MIME, img);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Toolz.NotStarted.selector, t.START_TIME()));
        t.mintWithCircle(address(0xdead));
    }

    function test_Mint_AlreadyMintedPrecedesProofChecks() public {
        _mintCircle(alice);
        vm.prank(alice);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithCircle(address(0xdead));
    }

    // ── no payable ──

    function test_NoPayable_ReceiveAndFallbackRevert() public {
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        (bool ok,) = address(toolz).call{value: 1}("");
        assertFalse(ok, "receive");
        (ok,) = address(toolz).call{value: 1}(hex"deadbeef");
        assertFalse(ok, "fallback w/ value");
        (ok,) = address(toolz).call(hex"deadbeef");
        assertFalse(ok, "fallback no value");
        vm.stopPrank();
        assertEq(address(toolz).balance, 0);
    }

    function test_NoPayable_MintFunctionsRejectValue() public {
        circle.setMember(alice, true);
        vault.setPlan(1, alice);
        vm.deal(alice, 10 ether);
        vm.startPrank(alice);
        (bool ok,) = address(toolz).call{value: 1}(abi.encodeCall(Toolz.mintWithCircle, (address(circle))));
        assertFalse(ok);
        (ok,) = address(toolz).call{value: 1}(abi.encodeCall(Toolz.mintWithPlan, (1)));
        assertFalse(ok);
        vm.stopPrank();
        assertEq(toolz.totalMinted(), 0);
        assertEq(address(toolz).balance, 0);
    }

    // ── access ──

    function test_HasAccess_BeforeAndAfterMintAndTransfer() public {
        assertFalse(toolz.hasAccess(alice));
        _mintCircle(alice);
        assertTrue(toolz.hasAccess(alice));
        assertFalse(toolz.hasAccess(bob));
        vm.prank(alice);
        toolz.transferFrom(alice, bob, 1);
        assertFalse(toolz.hasAccess(alice), "access leaves with token");
        assertTrue(toolz.hasAccess(bob), "access follows holder");
    }

    function test_HasAccess_ZeroAddressReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidOwner.selector, address(0)));
        toolz.hasAccess(address(0));
    }

    function test_Description_MatchesConstant() public view {
        assertEq(toolz.description(), toolz.DESCRIPTION());
    }
}

// ───────────────────────────── Diagnostics / hostile returndata ─────────────────────────────

contract ToolzProofTest is ToolzBase {
    function _circleCall(address who) internal pure returns (bytes memory) {
        return abi.encodeCall(ToolzCircle.memberStatus, (who));
    }

    function _mockFactory(address c, bytes memory ret) internal {
        vm.mockCall(address(factory), abi.encodeCall(ToolzFactory.isCircle, (c)), ret);
    }

    function _mockCircle(address who, bytes memory ret) internal {
        vm.mockCall(address(circle), _circleCall(who), ret);
    }

    function _mockPlan(uint256 id, bytes memory ret) internal {
        vm.mockCall(address(vault), abi.encodeCall(ToolzVault.getPlan, (id)), ret);
    }

    function _circleLimits() internal pure returns (uint256[10] memory l) {
        l[0] = 1;
        l[1] = type(uint8).max;
        l[2] = type(uint128).max;
        l[3] = type(uint8).max;
        l[4] = 1;
        l[5] = 1;
        l[6] = 1;
        l[7] = type(uint128).max;
        l[8] = 1;
        l[9] = type(uint8).max;
    }

    function _planLimits() internal pure returns (uint256[7] memory l) {
        l[0] = type(uint160).max;
        l[1] = type(uint32).max;
        l[2] = type(uint16).max;
        l[3] = type(uint40).max;
        l[4] = type(uint160).max;
        l[5] = type(uint128).max;
        l[6] = type(uint128).max;
    }

    // ── checkCircleProof ──

    function test_CheckCircleProof_OkMember() public {
        circle.setMember(alice, true);
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertTrue(ok);
        assertEq(r, 0);
    }

    function test_CheckCircleProof_NotFromFactory() public {
        MockCircle rogue = new MockCircle();
        rogue.setMember(alice, true);
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(rogue));
        assertFalse(ok);
        assertEq(r, 6);
    }

    function test_CheckCircleProof_NotMember() public view {
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertFalse(ok);
        assertEq(r, 7);
    }

    function test_CheckCircleProof_IgnoresCommonChecks() public {
        _mintCircle(alice); // already minted
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertTrue(ok);
        assertEq(r, 0);
    }

    function test_CheckCircleProof_FactoryRevertsOrShortOrNoncanonical() public {
        address c = address(circle);
        circle.setMember(alice, true);
        bytes memory call_ = abi.encodeCall(ToolzFactory.isCircle, (c));

        vm.mockCallRevert(address(factory), call_, "boom");
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, c);
        assertFalse(ok);
        assertEq(r, 10, "factory revert");
        vm.clearMockedCalls();

        _mockFactory(c, "");
        (ok, r) = toolz.checkCircleProof(alice, c);
        assertEq(r, 10, "empty");
        _mockFactory(c, new bytes(31));
        (ok, r) = toolz.checkCircleProof(alice, c);
        assertEq(r, 10, "31 bytes");
        _mockFactory(c, abi.encode(uint256(2)));
        (ok, r) = toolz.checkCircleProof(alice, c);
        assertEq(r, 10, "value 2");
        _mockFactory(c, abi.encode(type(uint256).max));
        (ok, r) = toolz.checkCircleProof(alice, c);
        assertEq(r, 10, "max");
        _mockFactory(c, abi.encode(uint256(0)));
        (ok, r) = toolz.checkCircleProof(alice, c);
        assertEq(r, 6, "false is a clean not-from-factory");
    }

    function test_CheckCircleProof_FactoryRegisteredEoaFailsLookup() public {
        factory.register(bob);
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, bob);
        assertFalse(ok);
        assertEq(r, 10, "no code => empty returndata");
    }

    function test_CheckCircleProof_CircleRevertsOrShort() public {
        circle.setMember(alice, true);
        vm.mockCallRevert(address(circle), _circleCall(alice), "boom");
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertFalse(ok);
        assertEq(r, 10, "circle revert");
        vm.clearMockedCalls();

        _mockCircle(alice, "");
        (ok, r) = toolz.checkCircleProof(alice, address(circle));
        assertEq(r, 10, "empty");
        _mockCircle(alice, new bytes(9 * 32));
        (ok, r) = toolz.checkCircleProof(alice, address(circle));
        assertEq(r, 10, "9 words");
        _mockCircle(alice, new bytes(10 * 32 - 1));
        (ok, r) = toolz.checkCircleProof(alice, address(circle));
        assertEq(r, 10, "319 bytes");
    }

    function test_CheckCircleProof_EachNoncanonicalFieldRejected() public {
        uint256[10] memory lim = _circleLimits();
        for (uint256 i; i < 10; ++i) {
            uint256[10] memory w = _goodCircleWords();
            w[i] = lim[i] + 1;
            _mockCircle(alice, abi.encode(w));
            (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
            assertFalse(ok, "bad field accepted");
            assertEq(r, 10, "bad field reason");
            // exactly the limit is still canonical
            w[i] = lim[i];
            _mockCircle(alice, abi.encode(w));
            (ok, r) = toolz.checkCircleProof(alice, address(circle));
            assertEq(r == 10, false, "limit value must be canonical");
        }
    }

    function test_CheckCircleProof_NonMemberWordZeroIsSeven() public {
        _mockCircle(alice, abi.encode(_words10(0)));
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertFalse(ok);
        assertEq(r, 7);
    }

    function test_CheckCircleProof_ExtraTrailingDataTolerated() public {
        _mockCircle(alice, abi.encodePacked(abi.encode(_goodCircleWords()), uint256(5)));
        (bool ok, uint8 r) = toolz.checkCircleProof(alice, address(circle));
        assertTrue(ok);
        assertEq(r, 0);
    }

    // ── checkPlanProof ──

    function test_CheckPlanProof_OkWithoutPurchase() public {
        vault.setPlan(1, alice);
        (bool ok, uint8 r) = toolz.checkPlanProof(alice, 1);
        assertTrue(ok);
        assertEq(r, 0);
    }

    function test_CheckPlanProof_NotOwner() public {
        vault.setPlan(1, bob);
        (bool ok, uint8 r) = toolz.checkPlanProof(alice, 1);
        assertFalse(ok);
        assertEq(r, 8);
    }

    function test_CheckPlanProof_UnknownPlanIsLookupFailed() public view {
        (bool ok, uint8 r) = toolz.checkPlanProof(alice, 12345);
        assertFalse(ok);
        assertEq(r, 10);
    }

    function test_CheckPlanProof_RevertShortAndFieldsRejected() public {
        vault.setPlan(1, alice);
        bytes memory call_ = abi.encodeCall(ToolzVault.getPlan, (uint256(1)));
        vm.mockCallRevert(address(vault), call_, "boom");
        (bool ok, uint8 r) = toolz.checkPlanProof(alice, 1);
        assertFalse(ok);
        assertEq(r, 10);
        vm.clearMockedCalls();

        _mockPlan(1, "");
        (ok, r) = toolz.checkPlanProof(alice, 1);
        assertEq(r, 10, "empty");
        _mockPlan(1, new bytes(6 * 32));
        (ok, r) = toolz.checkPlanProof(alice, 1);
        assertEq(r, 10, "6 words");
        _mockPlan(1, new bytes(7 * 32 - 1));
        (ok, r) = toolz.checkPlanProof(alice, 1);
        assertEq(r, 10, "223 bytes");

        uint256[7] memory lim = _planLimits();
        for (uint256 i; i < 7; ++i) {
            uint256[7] memory w = _goodPlanWords(alice);
            w[i] = lim[i] + 1;
            _mockPlan(1, abi.encode(w));
            (ok, r) = toolz.checkPlanProof(alice, 1);
            assertFalse(ok);
            assertEq(r, 10, "noncanonical plan field");
        }
    }

    function test_CheckPlanProof_ExtraTrailingDataTolerated() public {
        _mockPlan(1, abi.encodePacked(abi.encode(_goodPlanWords(alice)), uint256(1)));
        (bool ok, uint8 r) = toolz.checkPlanProof(alice, 1);
        assertTrue(ok);
        assertEq(r, 0);
    }

    // ── canMintBase ──

    function test_CanMintBase_Ok() public view {
        (bool ok, uint8 r) = toolz.canMintBase(alice);
        assertTrue(ok);
        assertEq(r, 0);
    }

    function test_CanMintBase_NotStarted() public {
        Toolz t = _deploy(uint64(block.timestamp + 50), 0, MIME, img);
        (bool ok, uint8 r) = t.canMintBase(alice);
        assertFalse(ok);
        assertEq(r, 1);
        skip(50);
        (ok, r) = t.canMintBase(alice);
        assertTrue(ok);
        assertEq(r, 0);
    }

    function test_CanMintBase_Ended() public {
        Toolz t = _deploy(0, uint64(block.timestamp + 50), MIME, img);
        skip(50);
        (bool ok, uint8 r) = t.canMintBase(alice);
        assertTrue(ok, "inclusive end");
        skip(1);
        (ok, r) = t.canMintBase(alice);
        assertFalse(ok);
        assertEq(r, 2);
    }

    function test_CanMintBase_AlreadyMinted() public {
        _mintCircle(alice);
        (bool ok, uint8 r) = toolz.canMintBase(alice);
        assertFalse(ok);
        assertEq(r, 4);
        vm.prank(alice);
        toolz.transferFrom(alice, bob, 1);
        (ok, r) = toolz.canMintBase(alice);
        assertEq(r, 4, "still minted after transfer");
        (ok, r) = toolz.canMintBase(bob);
        assertTrue(ok);
    }

    function test_CanMintBase_PrecedenceEndedBeforeSoldOutBeforeMinted() public {
        Toolz t = _deploy(0, uint64(block.timestamp + 1000), MIME, img);
        for (uint256 i = 1; i <= 66; ++i) _mintCircleOn(t, _wallet(i));
        (bool ok, uint8 r) = t.canMintBase(_wallet(1));
        assertEq(r, 3);
        skip(1001);
        (ok, r) = t.canMintBase(_wallet(1));
        assertFalse(ok);
        assertEq(r, 2);
    }

    // ── fuzz the canonical-width logic ──

    function testFuzz_CheckPlanProofWords(uint256[7] memory words, address who, uint8 mask) public {
        uint256[7] memory lim = _planLimits();
        bool canonical = true;
        for (uint256 i; i < 7; ++i) {
            if ((mask >> i) & 1 == 1 && i != 0) words[i] = bound(words[i], 0, lim[i]);
            if (words[i] > lim[i]) canonical = false;
        }
        if ((mask >> 7) & 1 == 1) words[0] = uint256(uint160(who));
        canonical = true;
        for (uint256 i; i < 7; ++i) {
            if (words[i] > lim[i]) canonical = false;
        }
        _mockPlan(42, abi.encode(words));
        (bool ok, uint8 r) = toolz.checkPlanProof(who, 42);
        if (!canonical) {
            assertFalse(ok);
            assertEq(r, 10);
        } else if (address(uint160(words[0])) == who) {
            assertTrue(ok);
            assertEq(r, 0);
        } else {
            assertFalse(ok);
            assertEq(r, 8);
        }
    }

    function testFuzz_CheckCircleProofWords(uint256[10] memory words, address who, uint16 mask) public {
        uint256[10] memory lim = _circleLimits();
        for (uint256 i; i < 10; ++i) {
            if ((mask >> i) & 1 == 1) words[i] = bound(words[i], 0, lim[i]);
        }
        bool canonical = true;
        for (uint256 i; i < 10; ++i) {
            if (words[i] > lim[i]) canonical = false;
        }
        _mockCircle(who, abi.encode(words));
        (bool ok, uint8 r) = toolz.checkCircleProof(who, address(circle));
        if (!canonical) {
            assertFalse(ok);
            assertEq(r, 10);
        } else if (words[0] == 0) {
            assertFalse(ok);
            assertEq(r, 7);
        } else {
            assertTrue(ok);
            assertEq(r, 0);
        }
    }
}

// ───────────────────────────── Image + metadata ─────────────────────────────

contract ToolzImageMetadataTest is ToolzBase {
    function _checkImage(uint256 n, uint256 expectedChunks) internal {
        bytes memory data = _img(n);
        Toolz t = _deploy(0, 0, MIME, data);
        assertEq(t.chunkCount(), expectedChunks, "chunkCount");
        assertEq(t.IMAGE_BYTES_LENGTH(), n);
        assertEq(t.IMAGE_HASH(), keccak256(data));
        bytes memory got = t.image();
        assertEq(got.length, n);
        assertEq(keccak256(got), keccak256(data), "round trip hash");
        assertEq(got, data, "byte-for-byte");
        assertEq(keccak256(got), t.IMAGE_HASH());
    }

    // ── image() / chunks ──

    function test_Image_OneByte() public {
        _checkImage(1, 1);
    }

    function test_Image_SmallSingleChunk() public {
        _checkImage(300, 1);
    }

    function test_Image_Boundary24000SingleChunk() public {
        _checkImage(24000, 1);
    }

    function test_Image_Boundary24001TwoChunks() public {
        _checkImage(24001, 2);
        Toolz t = _deploy(0, 0, MIME, _img(24001));
        assertEq(t.chunkAt(0).code.length, 24001, "STOP + 24000");
        assertEq(t.chunkAt(1).code.length, 2, "STOP + 1");
    }

    function test_Image_30000TwoChunks() public {
        _checkImage(30000, 2);
    }

    function test_Image_Boundary32000TwoChunks() public {
        _checkImage(32000, 2);
    }

    function test_Image_Boundary32001Reverts() public {
        bytes memory big = _img(32001);
        vm.expectRevert(abi.encodeWithSelector(Toolz.InvalidImageLength.selector, uint256(32001)));
        _deploy(0, 0, MIME, big);
    }

    function test_Chunks_StopPrefixedAndCallable() public {
        Toolz t = _deploy(0, 0, MIME, _img(30000));
        for (uint256 i; i < 2; ++i) {
            address c = t.chunkAt(i);
            assertEq(uint8(c.code[0]), 0x00, "STOP prefix");
            (bool ok,) = c.call("");
            assertTrue(ok, "calling chunk halts cleanly");
            (ok,) = c.call{gas: 100000}(hex"deadbeef");
            assertTrue(ok);
        }
    }

    function test_ChunkAt_OutOfRangePanics() public {
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x32)));
        toolz.chunkAt(1);
        vm.expectRevert(abi.encodeWithSignature("Panic(uint256)", uint256(0x32)));
        toolz.chunkAt(type(uint256).max);
    }

    // ── tokenURI ──

    function _assertTokenJson(Toolz t, uint256 id, bytes memory image_, string memory mime, string memory earned)
        internal
        view
    {
        string memory json = _json(t.tokenURI(id));
        assertEq(vm.parseJsonString(json, ".name"), string.concat("Toolz #", vm.toString(id)));
        assertEq(vm.parseJsonString(json, ".description"), t.DESCRIPTION());
        string memory uri = vm.parseJsonString(json, ".image");
        assertEq(uri, string.concat("data:", mime, ";base64,", Base64.encode(image_)));
        assertEq(_decodeBytes(uri, string.concat("data:", mime, ";base64,")), image_, "embedded image bytes");
        assertEq(vm.parseJsonString(json, ".attributes[0].trait_type"), "Edition");
        assertEq(vm.parseJsonString(json, ".attributes[0].value"), string.concat(vm.toString(id), " of 66"));
        assertEq(vm.parseJsonString(json, ".attributes[1].trait_type"), "Earned by");
        assertEq(vm.parseJsonString(json, ".attributes[1].value"), earned);
        assertFalse(vm.keyExistsJson(json, ".attributes[2]"));
    }

    function test_TokenURI_CircleToken() public {
        _mintCircle(alice);
        _assertTokenJson(toolz, 1, img, MIME, "Circle member");
    }

    function test_TokenURI_PlanToken() public {
        _mintCircle(alice);
        _mintPlan(bob, 3);
        _assertTokenJson(toolz, 2, img, MIME, "Stack plan");
    }

    function test_TokenURI_TwoChunkImageDecodes() public {
        bytes memory big = _img(30000);
        Toolz t = _deploy(0, 0, "image/jpeg", big);
        _mintCircleOn(t, alice);
        _assertTokenJson(t, 1, big, "image/jpeg", "Circle member");
        assertEq(t.image(), big);
    }

    function test_TokenURI_WebpMime() public {
        Toolz t = _deploy(0, 0, "image/webp", img);
        _mintPlanOn(t, alice, 1);
        _assertTokenJson(t, 1, img, "image/webp", "Stack plan");
    }

    function test_TokenURI_UnmintedReverts() public {
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, uint256(1)));
        toolz.tokenURI(1);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, uint256(0)));
        toolz.tokenURI(0);
    }

    function test_TokenURI_EarnedAttributeSurvivesTransfer() public {
        _mintCircle(alice);
        vm.prank(alice);
        toolz.transferFrom(alice, bob, 1);
        _assertTokenJson(toolz, 1, img, MIME, "Circle member");
    }

    function test_Gas_TokenURI() public {
        Toolz t = _deploy(0, 0, MIME, _img(30000));
        _mintCircleOn(t, alice);
        uint256 g = gasleft();
        string memory uri = t.tokenURI(1);
        g = g - gasleft();
        console2.log("INFO tokenURI gas (30000-byte image):", g);
        assertGt(bytes(uri).length, 40000);
    }

    // ── previewURI ──

    function test_PreviewURI_Bounds() public {
        vm.expectRevert(Toolz.InvalidToken.selector);
        toolz.previewURI(0);
        vm.expectRevert(Toolz.InvalidToken.selector);
        toolz.previewURI(67);
        vm.expectRevert(Toolz.InvalidToken.selector);
        toolz.previewURI(type(uint256).max);
        assertGt(bytes(toolz.previewURI(1)).length, 0);
        assertGt(bytes(toolz.previewURI(66)).length, 0);
    }

    function test_PreviewURI_NoEarnedByAndIndependentOfMintStatus() public {
        string memory before_ = toolz.previewURI(1);
        string memory json = _json(before_);
        assertEq(vm.parseJsonString(json, ".name"), "Toolz #1");
        assertEq(vm.parseJsonString(json, ".attributes[0].trait_type"), "Edition");
        assertEq(vm.parseJsonString(json, ".attributes[0].value"), "1 of 66");
        assertFalse(vm.keyExistsJson(json, ".attributes[1]"));
        assertEq(vm.parseJsonString(json, ".image"), string.concat("data:", MIME, ";base64,", Base64.encode(img)));
        _mintCircle(alice);
        assertEq(toolz.previewURI(1), before_, "same before and after mint");
        assertEq(vm.parseJsonString(_json(toolz.previewURI(66)), ".attributes[0].value"), "66 of 66");
    }

    // ── contractURI ──

    function test_ContractURI_Json() public view {
        string memory json = _json(toolz.contractURI());
        assertEq(vm.parseJsonString(json, ".name"), "Toolz");
        assertEq(vm.parseJsonString(json, ".description"), toolz.DESCRIPTION());
        string memory uri = vm.parseJsonString(json, ".image");
        assertEq(_decodeBytes(uri, "data:image/png;base64,"), img);
    }

    function test_ContractURI_TwoChunkImage() public {
        bytes memory big = _img(24001);
        Toolz t = _deploy(0, 0, MIME, big);
        string memory json = _json(t.contractURI());
        assertEq(_decodeBytes(vm.parseJsonString(json, ".image"), "data:image/png;base64,"), big);
    }
}

// ───────────────────────────── Fuzz ─────────────────────────────

contract ToolzFuzzTest is ToolzBase {
    function testFuzz_SequentialIdsAndOwners(uint256 seed, uint8 nRaw) public {
        uint256 n = bound(nRaw, 1, 66);
        for (uint256 i = 1; i <= n; ++i) {
            address w = address(uint160(uint256(keccak256(abi.encode(seed, i)))));
            vm.assume(w != address(0) && w.code.length == 0 && toolz.mintedId(w) == 0);
            if (uint256(keccak256(abi.encode(seed, i, "p"))) % 2 == 0) _mintCircle(w);
            else _mintPlan(w, i);
            assertEq(toolz.mintedId(w), i);
            assertEq(toolz.ownerOf(i), w);
            assertEq(toolz.totalMinted(), i);
        }
    }

    function testFuzz_OnePerWalletAcrossPaths(address w, uint256 planId, bool circleFirst, bool transferAway) public {
        vm.assume(w != address(0) && w.code.length == 0 && w != address(this));
        if (circleFirst) _mintCircle(w);
        else _mintPlan(w, planId);
        if (transferAway) {
            vm.prank(w);
            toolz.transferFrom(w, address(0xBEEF1), 1);
            assertFalse(toolz.hasAccess(w));
        }
        vault.setPlan(planId, w);
        vm.startPrank(w);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithPlan(planId);
        vm.expectRevert(Toolz.AlreadyMinted.selector);
        toolz.mintWithCircle(address(circle));
        vm.stopPrank();
        assertEq(toolz.totalMinted(), 1);
        assertEq(toolz.mintedId(w), 1);
    }

    function testFuzz_PlanOwnershipEnforced(address planOwner, address caller, uint256 planId) public {
        vm.assume(planOwner != address(0) && caller != address(0) && planOwner != caller);
        vault.setPlan(planId, planOwner);
        vm.prank(caller);
        vm.expectRevert(abi.encodeWithSelector(Toolz.NotPlanOwner.selector, planId));
        toolz.mintWithPlan(planId);
        (bool ok, uint8 r) = toolz.checkPlanProof(caller, planId);
        assertFalse(ok);
        assertEq(r, 8);
        _mintPlan(planOwner, planId);
        assertEq(toolz.ownerOf(1), planOwner);
    }

    function testFuzz_Schedule(uint64 start, uint64 end, uint64 ts) public {
        start = uint64(bound(start, 1, type(uint64).max - 2));
        end = uint64(bound(end, start + 1, type(uint64).max));
        Toolz t = _deploy(start, end, MIME, img);
        vm.warp(ts);
        circle.setMember(alice, true);
        vm.prank(alice);
        if (ts < start) {
            vm.expectRevert(abi.encodeWithSelector(Toolz.NotStarted.selector, start));
            t.mintWithCircle(address(circle));
        } else if (ts > end) {
            vm.expectRevert(Toolz.MintEnded.selector);
            t.mintWithCircle(address(circle));
        } else {
            t.mintWithCircle(address(circle));
            assertEq(t.totalMinted(), 1);
        }
        (bool ok, uint8 r) = t.canMintBase(bob);
        assertEq(ok, ts >= start && ts <= end);
        assertEq(r, ts < start ? 1 : (ts > end ? 2 : 0));
    }

    /// forge-config: default.fuzz.runs = 40
    function testFuzz_ImageRoundTrip(uint16 nRaw) public {
        uint256 n = bound(nRaw, 1, 32000);
        bytes memory data = _img(n);
        Toolz t = _deploy(0, 0, MIME, data);
        assertEq(t.chunkCount(), n > 24000 ? 2 : 1);
        assertEq(keccak256(t.image()), t.IMAGE_HASH());
        assertEq(t.image().length, n);
    }

    function testFuzz_PreviewBounds(uint256 id) public {
        if (id == 0 || id > 66) {
            vm.expectRevert(Toolz.InvalidToken.selector);
            toolz.previewURI(id);
        } else {
            string memory json = _json(toolz.previewURI(id));
            assertEq(vm.parseJsonString(json, ".name"), string.concat("Toolz #", vm.toString(id)));
        }
    }
}

// ───────────────────────────── Invariants ─────────────────────────────

contract ToolzHandler is Test {
    Toolz public toolz;
    MockCircle public circle;
    MockVault public vault;
    MockCircle public rogue;

    uint256 public constant N = 90;
    address[] public actors;
    uint256 public ghostMinted;
    uint256 public violations;
    mapping(address => bool) public everMinted;

    constructor(Toolz t, MockCircle c, MockVault v) {
        toolz = t;
        circle = c;
        vault = v;
        rogue = new MockCircle();
        for (uint256 i; i < N; ++i) {
            actors.push(address(uint160(0x7000 + i)));
        }
    }

    function _record(address a, bool success, bool shouldSucceed) internal {
        if (success != shouldSucceed) violations++;
        if (success) {
            ghostMinted++;
            everMinted[a] = true;
            if (toolz.mintedId(a) != ghostMinted) violations++;
            if (toolz.ownerOf(ghostMinted) != a) violations++;
        }
    }

    function mintCircle(uint256 seed) external {
        address a = actors[seed % N];
        bool should = !everMinted[a] && ghostMinted < 66;
        circle.setMember(a, true);
        vm.prank(a);
        try toolz.mintWithCircle(address(circle)) {
            _record(a, true, should);
        } catch {
            _record(a, false, should);
        }
    }

    function mintPlan(uint256 seed) external {
        address a = actors[seed % N];
        bool should = !everMinted[a] && ghostMinted < 66;
        uint256 planId = uint256(uint160(a));
        vault.setPlan(planId, a);
        vm.prank(a);
        try toolz.mintWithPlan(planId) {
            _record(a, true, should);
        } catch {
            _record(a, false, should);
        }
    }

    function mintBadCircle(uint256 seed) external {
        address a = actors[seed % N];
        rogue.setMember(a, true);
        vm.prank(a);
        try toolz.mintWithCircle(address(rogue)) {
            violations++;
        } catch {}
    }

    function mintNotOwnerPlan(uint256 seed) external {
        address a = actors[seed % N];
        address other = actors[(seed % N + 1) % N];
        uint256 planId = uint256(uint160(other)) + 1_000_000;
        vault.setPlan(planId, other);
        vm.prank(a);
        try toolz.mintWithPlan(planId) {
            violations++;
        } catch {}
    }

    function transfer(uint256 idSeed, uint256 toSeed) external {
        uint256 minted = toolz.totalMinted();
        if (minted == 0) return;
        uint256 id = (idSeed % minted) + 1;
        address from = toolz.ownerOf(id);
        address to = actors[toSeed % N];
        vm.prank(from);
        toolz.transferFrom(from, to, id);
    }
}

contract ToolzInvariantTest is ToolzBase {
    ToolzHandler internal handler;

    function setUp() public override {
        super.setUp();
        handler = new ToolzHandler(toolz, circle, vault);
        targetContract(address(handler));
        bytes4[] memory sels = new bytes4[](5);
        sels[0] = ToolzHandler.mintCircle.selector;
        sels[1] = ToolzHandler.mintPlan.selector;
        sels[2] = ToolzHandler.mintBadCircle.selector;
        sels[3] = ToolzHandler.mintNotOwnerPlan.selector;
        sels[4] = ToolzHandler.transfer.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: sels}));
    }

    /// forge-config: default.invariant.runs = 24
    /// forge-config: default.invariant.depth = 150
    function invariant_TotalMintedWithinCap() public view {
        assertLe(toolz.totalMinted(), 66);
    }

    /// forge-config: default.invariant.runs = 24
    /// forge-config: default.invariant.depth = 150
    function invariant_TotalMintedEqualsMinterCount() public view {
        uint256 count;
        uint256 held;
        for (uint256 i; i < handler.N(); ++i) {
            address a = handler.actors(i);
            if (toolz.mintedId(a) != 0) count++;
            held += toolz.balanceOf(a);
        }
        assertEq(toolz.totalMinted(), count, "totalMinted == number of minters");
        assertEq(toolz.totalMinted(), handler.ghostMinted(), "ghost agrees");
        assertEq(held, toolz.totalMinted(), "every token held by some actor");
    }

    /// forge-config: default.invariant.runs = 24
    /// forge-config: default.invariant.depth = 150
    function invariant_NoUnexpectedOutcomes() public view {
        assertEq(handler.violations(), 0);
    }

    /// forge-config: default.invariant.runs = 24
    /// forge-config: default.invariant.depth = 150
    function invariant_IdsAreContiguousAndUnique() public view {
        uint256 n = toolz.totalMinted();
        for (uint256 id = 1; id <= n; ++id) {
            assertTrue(toolz.ownerOf(id) != address(0));
            uint8 p = toolz.earnedBy(id);
            assertTrue(p == 1 || p == 2);
        }
        assertEq(toolz.earnedBy(n + 1), 0);
    }
}
