// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// forge-lint: disable-start(unsafe-typecast, block-timestamp)

import {Test} from "forge-std/Test.sol";
import {ReputationRegistry} from "../../ReputationRegistry.sol";

/// GROUP 2: tier table validation, tier boundaries per completed count, largestClean boundary, and
/// the rule that any lifetime default forces a 100% bond at every tier.
/// The test contract acts as the registry's factory and registers `circ` as a circle, so it can drive records.
contract RegistryTiersTest is Test {
    address internal circ = makeAddr("circ");
    address internal m = makeAddr("member");
    ReputationRegistry internal reg;

    function _t(uint256 n) internal pure returns (uint16[] memory t) {
        t = new uint16[](n);
    }

    function _std() internal pure returns (uint16[] memory t) {
        t = new uint16[](5);
        t[0] = 10000;
        t[1] = 7500;
        t[2] = 5000;
        t[3] = 3000;
        t[4] = 1500;
    }

    function _deploy(uint16[] memory tiers, uint8 minCredit) internal returns (ReputationRegistry r) {
        r = new ReputationRegistry(address(this), tiers, minCredit);
        r.registerCircle(circ);
    }

    function setUp() public {
        reg = _deploy(_std(), 5);
    }

    function _complete(ReputationRegistry r, address who, uint256 times, uint256 contribution) internal {
        vm.startPrank(circ);
        for (uint256 i; i < times; ++i) r.recordCompletion(who, contribution, 12);
        vm.stopPrank();
    }

    // ---------- constructor validation ----------

    function test_Ctor_StoresConfiguration() public view {
        assertEq(reg.factory(), address(this));
        assertEq(reg.minCreditMembers(), 5);
        assertEq(reg.tierCount(), 5);
        assertEq(reg.MIN_FLOOR_BPS(), 1500);
        uint16[5] memory exp = [uint16(10000), 7500, 5000, 3000, 1500];
        for (uint256 i; i < 5; ++i) assertEq(reg.tierBpsAt(i), exp[i]);
    }

    /// Random tables: the constructor accepts a table exactly when it satisfies every documented rule.
    function testFuzz_Ctor_AcceptsExactlyTheValidTables(
        uint16[6] memory raw,
        uint8 lenRaw,
        uint8 minRaw,
        bool sortDesc,
        bool firstFull
    ) public {
        uint256 len = bound(lenRaw, 0, 7);
        uint8 minCredit = uint8(bound(minRaw, 0, 14));
        uint16[] memory t = new uint16[](len);
        for (uint256 i; i < len; ++i) t[i] = uint16(bound(raw[i % 6], 1400, 10100));
        if (sortDesc) {
            for (uint256 i; i < len; ++i) {
                for (uint256 j = i + 1; j < len; ++j) {
                    if (t[j] > t[i]) (t[i], t[j]) = (t[j], t[i]);
                }
            }
        }
        if (firstFull && len > 0) t[0] = 10000;

        bool valid = minCredit >= 3 && minCredit <= 12 && len >= 2 && len <= 6 && t[0] == 10000 && t[len - 1] >= 1500;
        for (uint256 i; valid && i < len; ++i) {
            if (t[i] > 10000 || (i > 0 && t[i] > t[i - 1])) valid = false;
        }
        try new ReputationRegistry(address(this), t, minCredit) returns (ReputationRegistry r) {
            assertTrue(valid, "accepted an invalid table");
            assertEq(r.tierCount(), len);
            assertEq(r.minCreditMembers(), minCredit);
        } catch {
            assertFalse(valid, "rejected a valid table");
        }
    }

    function testFuzz_BondFactor_FullAboveLargestClean_TierAtOrBelow(uint8 completionsRaw, uint128 largestRaw, uint128 askRaw)
        public
    {
        uint256 completions = bound(completionsRaw, 0, 8);
        uint256 largest = bound(largestRaw, 1, 1e30);
        uint256 ask = bound(askRaw, 1, 2e30);
        if (completions > 0) _complete(reg, m, completions, largest);
        uint16[5] memory table = [uint16(10000), 7500, 5000, 3000, 1500];
        uint256 tier = table[completions > 4 ? 4 : completions];
        assertEq(reg.tierOf(m), tier);
        uint256 expected = (completions == 0 || ask > largest) ? 10000 : tier;
        assertEq(reg.bondFactorBps(m, ask), expected);
        // a default pins every ask to 100%, whatever the history
        vm.prank(circ);
        reg.recordDefault(m);
        assertEq(reg.tierOf(m), 10000);
        assertEq(reg.bondFactorBps(m, ask), 10000);
    }

    function test_Ctor_ZeroFactoryReverts() public {
        vm.expectRevert(ReputationRegistry.ZeroAddress.selector);
        new ReputationRegistry(address(0), _std(), 5);
    }

    function test_Ctor_FactoryNeedNotHaveCode() public {
        // The factory is precomputed and does not exist yet at registry construction.
        ReputationRegistry r = new ReputationRegistry(makeAddr("future"), _std(), 5);
        assertEq(r.factory(), makeAddr("future"));
    }

    function test_Ctor_LengthBoundaries() public {
        uint16[] memory t;
        for (uint256 len; len <= 8; ++len) {
            t = _t(len);
            for (uint256 i; i < len; ++i) t[i] = i == 0 ? 10000 : 10000 - uint16(i) * 1000; // 10000, 9000, ...
            if (len >= 2 && len <= 6) {
                ReputationRegistry r = new ReputationRegistry(address(this), t, 5);
                assertEq(r.tierCount(), len);
            } else {
                vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
                new ReputationRegistry(address(this), t, 5);
            }
        }
    }

    function test_Ctor_FirstEntryMustBe10000() public {
        uint16[] memory t = _std();
        t[0] = 9999;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
        t[0] = 10001;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
    }

    function test_Ctor_IncreasingEntriesRevert_EqualAllowed() public {
        uint16[] memory t = _std();
        t[2] = 7501; // 7500 -> 7501
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
        t[2] = 7500; // equal to previous is permitted (non-increasing)
        ReputationRegistry r = new ReputationRegistry(address(this), t, 5);
        assertEq(r.tierBpsAt(2), 7500);
        t = _std();
        t[4] = 3001; // last entry above its predecessor
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
    }

    function test_Ctor_FloorBoundary() public {
        uint16[] memory t = _std();
        t[4] = 1499;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
        t[4] = 1500;
        new ReputationRegistry(address(this), t, 5); // exactly the floor is fine
        t[4] = 0;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
    }

    function test_Ctor_EntriesAbove10000Revert() public {
        uint16[] memory t = _std();
        t[1] = 10001;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
        t[1] = type(uint16).max;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
        t = new uint16[](2);
        t[0] = 10000;
        t[1] = 10001;
        vm.expectRevert(ReputationRegistry.InvalidTiers.selector);
        new ReputationRegistry(address(this), t, 5);
    }

    function test_Ctor_TwoEntryTableAndAllEqual() public {
        uint16[] memory t = new uint16[](2);
        t[0] = 10000;
        t[1] = 10000; // no discount ever: allowed
        ReputationRegistry r = new ReputationRegistry(address(this), t, 3);
        assertEq(r.tierOf(m), 10000);
        t[1] = 1500;
        r = new ReputationRegistry(address(this), t, 3);
        assertEq(r.tierBpsAt(1), 1500);
    }

    function test_Ctor_MinCreditMembersBoundaries() public {
        uint8[6] memory bad = [0, 1, 2, 13, 14, 255];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(ReputationRegistry.InvalidMinCreditMembers.selector);
            new ReputationRegistry(address(this), _std(), bad[i]);
        }
        for (uint8 k = 3; k <= 12; ++k) {
            ReputationRegistry r = new ReputationRegistry(address(this), _std(), k);
            assertEq(r.minCreditMembers(), k);
        }
    }

    function test_Ctor_MinCreditCheckedBeforeTiers() public {
        uint16[] memory t = _t(1); // invalid table AND invalid threshold
        vm.expectRevert(ReputationRegistry.InvalidMinCreditMembers.selector);
        new ReputationRegistry(address(this), t, 2);
    }

    // ---------- tier index boundaries ----------

    function test_TierBpsAt_EveryIndexAndBeyond() public {
        assertEq(reg.tierBpsAt(0), 10000);
        assertEq(reg.tierBpsAt(1), 7500);
        assertEq(reg.tierBpsAt(2), 5000);
        assertEq(reg.tierBpsAt(3), 3000);
        assertEq(reg.tierBpsAt(4), 1500);
        uint256[4] memory beyond = [uint256(5), 6, 100, type(uint256).max];
        for (uint256 i; i < beyond.length; ++i) {
            vm.expectRevert(ReputationRegistry.InvalidTierIndex.selector);
            reg.tierBpsAt(beyond[i]);
        }
    }

    function test_TierOf_AtEachCompletedCount() public {
        uint256[7] memory counts = [uint256(0), 1, 2, 3, 4, 5, 100];
        uint16[7] memory expected = [uint16(10000), 7500, 5000, 3000, 1500, 1500, 1500];
        for (uint256 i; i < counts.length; ++i) {
            address who = makeAddr(string.concat("w", vm.toString(i)));
            _complete(reg, who, counts[i], 1e18);
            assertEq(reg.tierOf(who), expected[i], "tierOf");
            assertEq(reg.stats(who).completedCircles, counts[i]);
            assertEq(reg.stats(who).tierBps, expected[i]);
            assertEq(reg.bondFactorBps(who, 1e18), expected[i], "bondFactor at largest clean");
        }
    }

    function test_TierOf_WalksTheWholeTableStepByStep() public {
        uint16[5] memory exp = [uint16(10000), 7500, 5000, 3000, 1500];
        for (uint256 n; n < 8; ++n) {
            assertEq(reg.tierOf(m), exp[n < 4 ? n : 4]);
            _complete(reg, m, 1, 1e18);
        }
    }

    function test_TierOf_SixEntryAndTwoEntryTables() public {
        uint16[] memory six = new uint16[](6);
        six[0] = 10000;
        six[1] = 9000;
        six[2] = 8000;
        six[3] = 7000;
        six[4] = 6000;
        six[5] = 5000;
        ReputationRegistry r6 = _deploy(six, 3);
        uint16[] memory two = new uint16[](2);
        two[0] = 10000;
        two[1] = 2000;
        ReputationRegistry r2 = _deploy(two, 3);
        for (uint256 n; n < 9; ++n) {
            assertEq(r6.tierOf(m), six[n < 5 ? n : 5], "six");
            assertEq(r2.tierOf(m), two[n < 1 ? n : 1], "two");
            _complete(r6, m, 1, 1e18);
            _complete(r2, m, 1, 1e18);
        }
    }

    // ---------- largest clean contribution ----------

    function test_BondFactor_LargestCleanBoundary() public {
        _complete(reg, m, 1, 500e18); // tier index 1 -> 7500, largest = 500e18
        assertEq(reg.bondFactorBps(m, 500e18 - 1), 7500);
        assertEq(reg.bondFactorBps(m, 500e18), 7500, "== largest keeps the discount");
        assertEq(reg.bondFactorBps(m, 500e18 + 1), 10000, "== largest + 1 is full bond");
        assertEq(reg.bondFactorBps(m, type(uint256).max), 10000);
        assertEq(reg.bondFactorBps(m, 0), 7500);
    }

    function test_BondFactor_NoCompletionsMeansAnyPositiveContributionIsFull() public view {
        assertEq(reg.bondFactorBps(m, 0), 10000); // tier 0 is 10000 anyway
        assertEq(reg.bondFactorBps(m, 1), 10000);
    }

    function test_LargestClean_OnlyGrowsAndTracksMax() public {
        _complete(reg, m, 1, 300e18);
        _complete(reg, m, 1, 100e18); // smaller later circle must not lower it
        assertEq(reg.stats(m).largestCleanContribution, 300e18);
        _complete(reg, m, 1, 301e18);
        assertEq(reg.stats(m).largestCleanContribution, 301e18);
        assertEq(reg.bondFactorBps(m, 301e18), 3000); // 3 completions -> table index 3
        assertEq(reg.bondFactorBps(m, 301e18 + 1), 10000);
    }

    function test_LargestClean_UncreditedCompletionsDoNotRaiseIt() public {
        vm.startPrank(circ);
        reg.recordCompletion(m, 900e18, 4); // below minCreditMembers (5)
        vm.stopPrank();
        assertEq(reg.stats(m).largestCleanContribution, 0);
        assertEq(reg.stats(m).completedCircles, 0);
        assertEq(reg.bondFactorBps(m, 1), 10000);
    }

    // ---------- defaults force 10000 at every tier ----------

    function test_Default_ForcesFullBondAtEveryTier() public {
        for (uint256 n; n < 7; ++n) {
            address who = makeAddr(string.concat("d", vm.toString(n)));
            _complete(reg, who, n, 1e18);
            vm.prank(circ);
            reg.recordDefault(who);
            assertEq(reg.tierOf(who), 10000, "tierOf");
            assertEq(reg.stats(who).tierBps, 10000);
            assertEq(reg.bondFactorBps(who, 1), 10000, "below largest clean");
            assertEq(reg.bondFactorBps(who, 1e18), 10000, "at largest clean");
            assertEq(reg.bondFactorBps(who, 2e18), 10000, "above largest clean");
        }
    }

    function test_Default_IsPermanentEvenAfterResolutionAndMoreCompletions() public {
        _complete(reg, m, 3, 1e18);
        vm.startPrank(circ);
        reg.recordDefault(m);
        reg.recordShortfallOpened(m);
        reg.recordShortfallResolved(m);
        vm.stopPrank();
        assertFalse(reg.hasActiveDefault(m));
        assertEq(reg.tierOf(m), 10000);
        _complete(reg, m, 10, 1e18);
        assertEq(reg.tierOf(m), 10000);
        assertEq(reg.bondFactorBps(m, 1e18), 10000);
        assertEq(reg.stats(m).completedCircles, 13); // the count keeps growing; only the tier is pinned
    }

    function testFuzz_TierOfMatchesTableForAnyCompletedCount(uint8 completed, bool defaulted) public {
        _complete(reg, m, completed, 1e18);
        if (defaulted) {
            vm.prank(circ);
            reg.recordDefault(m);
        }
        uint16[5] memory exp = [uint16(10000), 7500, 5000, 3000, 1500];
        uint16 want = defaulted ? 10000 : exp[completed < 4 ? completed : 4];
        assertEq(reg.tierOf(m), want);
        assertEq(reg.bondFactorBps(m, 1e18), want);
        assertEq(reg.bondFactorBps(m, 1e18 + 1), 10000);
    }
}
// forge-lint: disable-end(unsafe-typecast, block-timestamp)
