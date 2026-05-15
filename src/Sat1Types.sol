// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library Sat1Types {
    bytes32 internal constant INVARIANT_ID = keccak256("SAT1_HOOK_BONDING_CURVE_INTEGRITY_V1");

    uint8 internal constant STATUS_OK = 1;
    uint8 internal constant STATUS_REGISTRY_INACTIVE = 2;
    uint8 internal constant STATUS_TARGET_MISSING = 3;
    uint8 internal constant STATUS_METRICS_CALL_FAILED = 4;
    uint8 internal constant STATUS_INVALID_METRICS = 5;
    uint8 internal constant STATUS_ALREADY_PAUSED = 6;

    uint8 internal constant SEVERITY_WARNING = 1;
    uint8 internal constant SEVERITY_CRITICAL = 3;

    bytes32 internal constant REASON_INVALID_SAMPLE_WINDOW = bytes32(uint256(1 << 0));
    bytes32 internal constant REASON_REGISTRY_INACTIVE = bytes32(uint256(1 << 1));
    bytes32 internal constant REASON_TARGET_MISSING = bytes32(uint256(1 << 2));
    bytes32 internal constant REASON_METRICS_FAILED = bytes32(uint256(1 << 3));
    bytes32 internal constant REASON_INVALID_METRICS = bytes32(uint256(1 << 4));
    bytes32 internal constant REASON_ALREADY_PAUSED = bytes32(uint256(1 << 5));
    bytes32 internal constant REASON_SUPPLY_UNBACKED = bytes32(uint256(1 << 6));
    bytes32 internal constant REASON_RESERVE_DEFICIT = bytes32(uint256(1 << 7));
    bytes32 internal constant REASON_FLASHLOAN_CURVE_DISTORTION = bytes32(uint256(1 << 8));
    bytes32 internal constant REASON_PERMIT2_SWAP_PATH = bytes32(uint256(1 << 9));

    struct Metrics {
        uint256 sat1TotalSupply;
        uint256 hookSat1Balance;
        uint256 hookWethBalance;
        uint256 hookStableBalance;
        uint256 curveReserve;
        uint256 virtualReserve;
        uint256 lastMintAmount;
        uint256 lastPaymentAmount;
        uint256 lastReserveBefore;
        uint256 lastReserveAfter;
        bool morphoFlashLoanSeen;
        bool permit2PathSeen;
        bool v3SwapSeen;
        bool paused;
    }

    struct CollectOutput {
        uint8 schemaVersion;
        uint8 status;
        bytes32 invariantId;
        bytes32 environmentId;
        address registry;
        address target;
        uint256 observedBlockNumber;
        Metrics metrics;
    }

    struct Incident {
        bytes32 invariantId;
        bytes32 environmentId;
        address target;
        uint256 blockNumber;
        bytes32 reasonBitmap;
        uint8 severity;
        Metrics metrics;
        bytes extraData;
    }
}
