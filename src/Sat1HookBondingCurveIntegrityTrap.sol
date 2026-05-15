// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./ITrap.sol";
import "./Sat1Types.sol";
import "./Sat1TrapDeployConfig.sol";

interface ISat1Registry {
    function active() external view returns (bool);
    function environmentId() external view returns (bytes32);
    function monitoredTarget() external view returns (address);
}

interface ISat1Metrics {
    function sat1HookMetrics() external view returns (Sat1Types.Metrics memory);
}

contract Sat1HookBondingCurveIntegrityTrap is ITrap {
    uint8 public constant SCHEMA_VERSION = 1;
    uint256 public constant REQUIRED_SAMPLES = 3;
    uint256 public constant MAX_BLOCK_GAP = 25;
    uint256 public constant COLLECT_OUTPUT_ENCODED_SIZE = 21 * 32;
    uint256 public constant MIN_MINT_AMOUNT = 1e18;
    uint256 public constant RESERVE_TOLERANCE_BPS = 100;

    bytes32 public constant RESPONSE_REASONS =
        Sat1Types.REASON_SUPPLY_UNBACKED |
        Sat1Types.REASON_RESERVE_DEFICIT |
        Sat1Types.REASON_FLASHLOAN_CURVE_DISTORTION |
        Sat1Types.REASON_PERMIT2_SWAP_PATH;

    function collect() external view returns (bytes memory) {
        address registry = Sat1TrapDeployConfig.REGISTRY;
        Sat1Types.CollectOutput memory out;
        out.schemaVersion = SCHEMA_VERSION;
        out.invariantId = Sat1Types.INVARIANT_ID;
        out.registry = registry;
        out.observedBlockNumber = block.number;

        bool active;
        try ISat1Registry(registry).active() returns (bool value) {
            active = value;
        } catch {
            out.status = Sat1Types.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        if (!active) {
            out.status = Sat1Types.STATUS_REGISTRY_INACTIVE;
            return abi.encode(out);
        }
        try ISat1Registry(registry).environmentId() returns (bytes32 environmentId) {
            out.environmentId = environmentId;
        } catch {
            out.status = Sat1Types.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        try ISat1Registry(registry).monitoredTarget() returns (address target) {
            out.target = target;
        } catch {
            out.status = Sat1Types.STATUS_METRICS_CALL_FAILED;
            return abi.encode(out);
        }
        if (out.target == address(0)) {
            out.status = Sat1Types.STATUS_TARGET_MISSING;
            return abi.encode(out);
        }
        try ISat1Metrics(out.target).sat1HookMetrics() returns (Sat1Types.Metrics memory metrics) {
            out.metrics = metrics;
            out.status = metrics.paused ? Sat1Types.STATUS_ALREADY_PAUSED : Sat1Types.STATUS_OK;
        } catch {
            out.status = Sat1Types.STATUS_METRICS_CALL_FAILED;
        }
        return abi.encode(out);
    }

    function shouldRespond(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) return (false, bytes(""));
        (bool currentOk, Sat1Types.CollectOutput memory current) = _decode(data[0]);
        (bool previousOk, Sat1Types.CollectOutput memory previous) = _decode(data[1]);
        (bool oldestOk, Sat1Types.CollectOutput memory oldest) = _decode(data[REQUIRED_SAMPLES - 1]);
        if (!currentOk || !previousOk || !oldestOk) return (false, bytes(""));
        if (!_validWindow(data)) return (false, bytes(""));
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != Sat1Types.INVARIANT_ID) {
            return (false, bytes(""));
        }
        if (current.status != Sat1Types.STATUS_OK || current.metrics.paused) return (false, bytes(""));
        bytes32 reasons = _criticalReasons(current, previous, oldest);
        if ((reasons & RESPONSE_REASONS) == bytes32(0)) return (false, bytes(""));
        return _incident(Sat1Types.SEVERITY_CRITICAL, reasons, current);
    }

    function shouldAlert(bytes[] calldata data) external pure returns (bool, bytes memory) {
        if (data.length != REQUIRED_SAMPLES) {
            return _syntheticAlert(Sat1Types.REASON_INVALID_SAMPLE_WINDOW, Sat1Types.STATUS_INVALID_METRICS);
        }
        (bool currentOk, Sat1Types.CollectOutput memory current) = _decode(data[0]);
        if (!currentOk) return _syntheticAlert(Sat1Types.REASON_INVALID_METRICS, Sat1Types.STATUS_INVALID_METRICS);

        bytes32 reasons;
        if (!_validWindow(data)) reasons |= Sat1Types.REASON_INVALID_SAMPLE_WINDOW;
        if (current.schemaVersion != SCHEMA_VERSION || current.invariantId != Sat1Types.INVARIANT_ID) reasons |= Sat1Types.REASON_INVALID_METRICS;
        if (current.status == Sat1Types.STATUS_REGISTRY_INACTIVE) reasons |= Sat1Types.REASON_REGISTRY_INACTIVE;
        if (current.status == Sat1Types.STATUS_TARGET_MISSING) reasons |= Sat1Types.REASON_TARGET_MISSING;
        if (current.status == Sat1Types.STATUS_METRICS_CALL_FAILED) reasons |= Sat1Types.REASON_METRICS_FAILED;
        if (current.status == Sat1Types.STATUS_INVALID_METRICS) reasons |= Sat1Types.REASON_INVALID_METRICS;
        if (current.status == Sat1Types.STATUS_ALREADY_PAUSED || current.metrics.paused) reasons |= Sat1Types.REASON_ALREADY_PAUSED;
        if (reasons == bytes32(0)) return (false, bytes(""));
        return _incident(Sat1Types.SEVERITY_WARNING, reasons, current);
    }

    function decodeAlertOutput(bytes calldata data) external pure returns (Sat1Types.Incident memory) {
        return abi.decode(data, (Sat1Types.Incident));
    }

    function _criticalReasons(
        Sat1Types.CollectOutput memory current,
        Sat1Types.CollectOutput memory previous,
        Sat1Types.CollectOutput memory oldest
    ) internal pure returns (bytes32 reasons) {
        Sat1Types.Metrics memory m = current.metrics;
        if (m.sat1TotalSupply > m.curveReserve + m.virtualReserve + m.hookSat1Balance) {
            reasons |= Sat1Types.REASON_SUPPLY_UNBACKED;
        }
        if (m.lastMintAmount >= MIN_MINT_AMOUNT) {
            uint256 reserveInflow = m.lastReserveAfter > m.lastReserveBefore ? m.lastReserveAfter - m.lastReserveBefore : 0;
            uint256 minExpected = (m.lastPaymentAmount * (10_000 - RESERVE_TOLERANCE_BPS)) / 10_000;
            if (reserveInflow < minExpected) reasons |= Sat1Types.REASON_RESERVE_DEFICIT;
        }
        if (m.morphoFlashLoanSeen && m.lastMintAmount > previous.metrics.lastMintAmount && m.lastReserveAfter <= previous.metrics.curveReserve) {
            reasons |= Sat1Types.REASON_FLASHLOAN_CURVE_DISTORTION;
        }
        if (m.permit2PathSeen && m.v3SwapSeen && m.lastMintAmount > oldest.metrics.lastMintAmount) {
            reasons |= Sat1Types.REASON_PERMIT2_SWAP_PATH;
        }
    }

    function _validWindow(bytes[] calldata data) internal pure returns (bool) {
        (bool okPrevious, Sat1Types.CollectOutput memory previous) = _decode(data[0]);
        if (!okPrevious) return false;
        for (uint256 i = 1; i < data.length; i++) {
            (bool okSample, Sat1Types.CollectOutput memory sample) = _decode(data[i]);
            if (!okSample) return false;
            if (sample.schemaVersion != SCHEMA_VERSION) return false;
            if (sample.environmentId != previous.environmentId) return false;
            if (sample.target != previous.target) return false;
            if (previous.observedBlockNumber <= sample.observedBlockNumber) return false;
            if (previous.observedBlockNumber - sample.observedBlockNumber > MAX_BLOCK_GAP) return false;
            previous = sample;
        }
        return true;
    }

    function _decode(bytes calldata raw) internal pure returns (bool, Sat1Types.CollectOutput memory out) {
        if (raw.length != COLLECT_OUTPUT_ENCODED_SIZE) return (false, out);
        out.schemaVersion = uint8(_uintAt(raw, 0));
        out.status = uint8(_uintAt(raw, 1));
        out.invariantId = _wordAt(raw, 2);
        out.environmentId = _wordAt(raw, 3);
        out.registry = _addressAt(raw, 4);
        out.target = _addressAt(raw, 5);
        out.observedBlockNumber = _uintAt(raw, 6);
        out.metrics.sat1TotalSupply = _uintAt(raw, 7);
        out.metrics.hookSat1Balance = _uintAt(raw, 8);
        out.metrics.hookWethBalance = _uintAt(raw, 9);
        out.metrics.hookStableBalance = _uintAt(raw, 10);
        out.metrics.curveReserve = _uintAt(raw, 11);
        out.metrics.virtualReserve = _uintAt(raw, 12);
        out.metrics.lastMintAmount = _uintAt(raw, 13);
        out.metrics.lastPaymentAmount = _uintAt(raw, 14);
        out.metrics.lastReserveBefore = _uintAt(raw, 15);
        out.metrics.lastReserveAfter = _uintAt(raw, 16);
        out.metrics.morphoFlashLoanSeen = _uintAt(raw, 17) != 0;
        out.metrics.permit2PathSeen = _uintAt(raw, 18) != 0;
        out.metrics.v3SwapSeen = _uintAt(raw, 19) != 0;
        out.metrics.paused = _uintAt(raw, 20) != 0;
        return (true, out);
    }

    function _wordAt(bytes calldata raw, uint256 index) internal pure returns (bytes32 word) {
        assembly {
            word := calldataload(add(raw.offset, mul(index, 32)))
        }
    }

    function _uintAt(bytes calldata raw, uint256 index) internal pure returns (uint256) {
        return uint256(_wordAt(raw, index));
    }

    function _addressAt(bytes calldata raw, uint256 index) internal pure returns (address) {
        return address(uint160(uint256(_wordAt(raw, index))));
    }

    function _incident(uint8 severity, bytes32 reasons, Sat1Types.CollectOutput memory current)
        internal
        pure
        returns (bool, bytes memory)
    {
        return (
            true,
            abi.encode(
                Sat1Types.Incident({
                    invariantId: Sat1Types.INVARIANT_ID,
                    environmentId: current.environmentId,
                    target: current.target,
                    blockNumber: current.observedBlockNumber,
                    reasonBitmap: reasons,
                    severity: severity,
                    metrics: current.metrics,
                    extraData: bytes("")
                })
            )
        );
    }

    function _syntheticAlert(bytes32 reasons, uint8 status) internal pure returns (bool, bytes memory) {
        Sat1Types.Metrics memory empty;
        return (
            true,
            abi.encode(
                Sat1Types.Incident({
                    invariantId: Sat1Types.INVARIANT_ID,
                    environmentId: bytes32(0),
                    target: address(0),
                    blockNumber: 0,
                    reasonBitmap: reasons,
                    severity: Sat1Types.SEVERITY_WARNING,
                    metrics: empty,
                    extraData: abi.encode(status)
                })
            )
        );
    }
}
