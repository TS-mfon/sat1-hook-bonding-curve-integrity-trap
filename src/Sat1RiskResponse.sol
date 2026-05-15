// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Sat1Types.sol";

interface ISat1Emergency {
    function emergencyPause() external;
    function paused() external view returns (bool);
}

interface ISat1AlertSink {
    function notifySat1Incident(Sat1Types.Incident calldata incident) external;
}

interface ISat1ResponseRegistry {
    function environmentId() external view returns (bytes32);
    function monitoredTarget() external view returns (address);
    function responseExecutor() external view returns (address);
    function active() external view returns (bool);
}

contract Sat1RiskResponse {
    error NotDrosera();
    error WrongInvariant();
    error WrongEnvironment();
    error WrongTarget();
    error WrongResponseExecutor();
    error RegistryInactive();
    error NonActionableIncident();
    error TargetHasNoCode();
    error DuplicateIncident();
    error PauseFailed(bytes returnData);
    error PauseDidNotTakeEffect();

    ISat1ResponseRegistry public immutable REGISTRY;
    address public immutable DROSERA_CALLER;
    ISat1AlertSink public immutable ALERT_SINK;
    mapping(bytes32 => bool) public handledIncident;

    event PauseAttempted(address indexed target, bool success, bytes returnData);
    event IncidentHandled(bytes32 indexed incidentHash, address indexed target, bytes32 reasons);
    event AlertSinkFailed(bytes32 indexed incidentHash);

    constructor(address registry_, address droseraCaller_, address alertSink_) {
        require(registry_ != address(0), "zero registry");
        require(droseraCaller_ != address(0), "zero drosera");
        REGISTRY = ISat1ResponseRegistry(registry_);
        DROSERA_CALLER = droseraCaller_;
        ALERT_SINK = ISat1AlertSink(alertSink_);
    }

    modifier onlyDrosera() {
        if (msg.sender != DROSERA_CALLER) revert NotDrosera();
        _;
    }

    function handleSat1HookRisk(Sat1Types.Incident calldata incident) external onlyDrosera {
        bytes32 incidentHash = keccak256(abi.encode(incident));
        if (handledIncident[incidentHash]) revert DuplicateIncident();
        handledIncident[incidentHash] = true;

        if (incident.invariantId != Sat1Types.INVARIANT_ID) revert WrongInvariant();
        if (!REGISTRY.active()) revert RegistryInactive();
        if (incident.environmentId != REGISTRY.environmentId()) revert WrongEnvironment();
        if (incident.target != REGISTRY.monitoredTarget()) revert WrongTarget();
        if (REGISTRY.responseExecutor() != address(this)) revert WrongResponseExecutor();
        if ((incident.reasonBitmap & _responseReasons()) == bytes32(0)) revert NonActionableIncident();
        if (incident.target.code.length == 0) revert TargetHasNoCode();

        (bool success, bytes memory returnData) = incident.target.call(abi.encodeCall(ISat1Emergency.emergencyPause, ()));
        emit PauseAttempted(incident.target, success, returnData);
        if (!success) revert PauseFailed(returnData);
        if (!ISat1Emergency(incident.target).paused()) revert PauseDidNotTakeEffect();

        if (address(ALERT_SINK) != address(0)) {
            try ALERT_SINK.notifySat1Incident(incident) {}
            catch {
                emit AlertSinkFailed(incidentHash);
            }
        }

        emit IncidentHandled(incidentHash, incident.target, incident.reasonBitmap);
    }

    function _responseReasons() internal pure returns (bytes32) {
        return Sat1Types.REASON_SUPPLY_UNBACKED
            | Sat1Types.REASON_RESERVE_DEFICIT
            | Sat1Types.REASON_FLASHLOAN_CURVE_DISTORTION
            | Sat1Types.REASON_PERMIT2_SWAP_PATH;
    }
}
