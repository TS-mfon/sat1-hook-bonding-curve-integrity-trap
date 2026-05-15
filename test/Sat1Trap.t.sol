// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../src/Sat1HookBondingCurveIntegrityTrap.sol";
import "../src/Sat1RiskResponse.sol";
import "../src/Sat1Mocks.sol";

interface Vm {
    function etch(address target, bytes calldata newRuntimeBytecode) external;
    function roll(uint256 blockNumber) external;
    function expectRevert() external;
}

contract Sat1TrapTest {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    Sat1HookBondingCurveIntegrityTrap trap;
    Sat1RegistryMock registry;
    Sat1HookMock hook;
    MockERC20 sat1;
    MockERC20 weth;

    address constant REGISTRY_ADDR = address(0x1000000000000000000000000000000000000001);

    function setUp() public {
        trap = new Sat1HookBondingCurveIntegrityTrap();
        registry = new Sat1RegistryMock();
        vm.etch(REGISTRY_ADDR, address(registry).code);
        registry = Sat1RegistryMock(REGISTRY_ADDR);
        registry.setActive(true);
        sat1 = new MockERC20("Sat1", "SAT1");
        weth = new MockERC20("Wrapped Ether", "WETH");
        hook = new Sat1HookMock(address(sat1), address(weth));
        registry.setMonitoredTarget(address(hook));
    }

    function testHealthyWindowDoesNotTrigger() public {
        bytes[] memory data = _window();
        (bool respond,) = trap.shouldRespond(data);
        _assertFalse(respond, "healthy");
    }

    function testFlashLoanCurveDistortionTriggers() public {
        bytes[] memory data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        hook.exploitBuy(100 ether, 500 ether);
        vm.roll(block.number + 1);
        data[0] = trap.collect();

        (bool respond, bytes memory payload) = trap.shouldRespond(data);
        _assertTrue(respond, "respond");
        Sat1Types.Incident memory incident = trap.decodeAlertOutput(payload);
        _assertTrue((incident.reasonBitmap & Sat1Types.REASON_RESERVE_DEFICIT) != bytes32(0), "reserve deficit");
    }

    function testOversizedWindowAlerts() public {
        bytes[] memory data = new bytes[](4);
        (bool respond,) = trap.shouldRespond(data);
        _assertFalse(respond, "respond");
        (bool alert, bytes memory payload) = trap.shouldAlert(data);
        _assertTrue(alert, "alert");
        Sat1Types.Incident memory incident = trap.decodeAlertOutput(payload);
        _assertTrue((incident.reasonBitmap & Sat1Types.REASON_INVALID_SAMPLE_WINDOW) != bytes32(0), "window");
    }

    function testResponsePausesHookAndBlocksExploit() public {
        Sat1RiskResponse response = new Sat1RiskResponse(address(registry), address(this), address(0));
        registry.setResponseExecutor(address(response));
        hook.setResponseExecutor(address(response));

        bytes[] memory data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        hook.exploitBuy(100 ether, 500 ether);
        vm.roll(block.number + 1);
        data[0] = trap.collect();
        (, bytes memory payload) = trap.shouldRespond(data);

        Sat1Types.Incident memory incident = abi.decode(payload, (Sat1Types.Incident));
        response.handleSat1HookRisk(incident);
        _assertTrue(hook.paused(), "paused");
        vm.expectRevert();
        hook.exploitBuy(100 ether, 500 ether);
    }

    function _window() internal returns (bytes[] memory data) {
        data = new bytes[](3);
        data[2] = trap.collect();
        vm.roll(block.number + 1);
        data[1] = trap.collect();
        vm.roll(block.number + 1);
        data[0] = trap.collect();
    }

    function _assertTrue(bool value, string memory message) internal pure {
        require(value, message);
    }

    function _assertFalse(bool value, string memory message) internal pure {
        require(!value, message);
    }
}
