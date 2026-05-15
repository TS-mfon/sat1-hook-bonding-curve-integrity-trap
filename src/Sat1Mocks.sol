// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "./Sat1Types.sol";

contract MockERC20 {
    string public name;
    string public symbol;
    uint8 public immutable decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;

    constructor(string memory name_, string memory symbol_) {
        name = name_;
        symbol = symbol_;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

contract Sat1RegistryMock {
    bool public active;
    bytes32 public environmentId = keccak256("MOCK_SAT1_MAINNET");
    address public monitoredTarget;
    address public responseExecutor;

    function setActive(bool value) external {
        active = value;
    }

    function setMonitoredTarget(address value) external {
        monitoredTarget = value;
    }

    function setResponseExecutor(address value) external {
        responseExecutor = value;
    }
}

contract Sat1HookMock {
    MockERC20 public immutable sat1;
    MockERC20 public immutable weth;
    address public responseExecutor;
    bool public paused;
    uint256 public curveReserve;
    uint256 public virtualReserve = 1_000 ether;
    Sat1Types.Metrics internal metrics;

    error Paused();
    error OnlyResponse();

    constructor(address sat1_, address weth_) {
        sat1 = MockERC20(sat1_);
        weth = MockERC20(weth_);
    }

    function setResponseExecutor(address executor) external {
        responseExecutor = executor;
    }

    function healthyBuy(uint256 payment, uint256 mintAmount) external {
        if (paused) revert Paused();
        uint256 beforeReserve = curveReserve;
        curveReserve += payment;
        sat1.mint(msg.sender, mintAmount);
        _record(mintAmount, payment, beforeReserve, curveReserve, false, false, false);
    }

    function exploitBuy(uint256 payment, uint256 mintAmount) external {
        if (paused) revert Paused();
        uint256 beforeReserve = curveReserve;
        sat1.mint(msg.sender, mintAmount);
        _record(mintAmount, payment, beforeReserve, curveReserve, true, true, true);
    }

    function emergencyPause() external {
        if (msg.sender != responseExecutor) revert OnlyResponse();
        paused = true;
    }

    function sat1HookMetrics() external view returns (Sat1Types.Metrics memory out) {
        out = metrics;
        out.sat1TotalSupply = sat1.totalSupply();
        out.hookSat1Balance = sat1.balanceOf(address(this));
        out.hookWethBalance = weth.balanceOf(address(this));
        out.curveReserve = curveReserve;
        out.virtualReserve = virtualReserve;
        out.paused = paused;
    }

    function _record(
        uint256 mintAmount,
        uint256 payment,
        uint256 reserveBefore,
        uint256 reserveAfter,
        bool flashLoan,
        bool permit2,
        bool v3Swap
    ) internal {
        metrics.lastMintAmount = mintAmount;
        metrics.lastPaymentAmount = payment;
        metrics.lastReserveBefore = reserveBefore;
        metrics.lastReserveAfter = reserveAfter;
        metrics.morphoFlashLoanSeen = flashLoan;
        metrics.permit2PathSeen = permit2;
        metrics.v3SwapSeen = v3Swap;
    }
}
