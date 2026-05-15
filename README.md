# Sat1Hook Bonding Curve Integrity Trap

This Drosera trap monitors the Sat1Hook bonding-curve exploit class seen in the Ethereum transaction:

`0xc3ec96153353c32e4ab203d086a0618a2c7e666223c008c6ebc0a6f6c39c5420`

The transaction touched Sat1Hook `0x2a0a30dd78af7698e6f40212b8b8324fce2ee888`, SAT1 token `0x8f66337a0c2a02202fd91dd596c411cf977c6060`, Morpho WETH flash loans, Permit2, WETH, USDC, USDT, and Uniswap V3 swap paths. The trap focuses on the affected component: bonding-curve/accounting integrity.

## Invariant

SAT1 supply minted through the hook must be matched by the reserve/payment delta implied by the bonding curve. A flash-loan-assisted buy/sell path must not leave:

- SAT1 supply above hook reserve plus configured virtual reserve
- mint amount without expected reserve inflow
- Morpho flash-loan activity combined with unchanged or deteriorated curve reserve
- Permit2 plus V3 swap routing combined with abnormal mint growth

## Response

`Sat1RiskResponse.handleSat1HookRisk(...)` validates the invariant, environment, target, response executor, Drosera caller, and reason bitmap. It then calls `emergencyPause()` on the hook or adapter. Alert sink failure is isolated and cannot block containment.

## Deployment

1. Deploy a registry exposing `active()`, `environmentId()`, `monitoredTarget()`, and `responseExecutor()`.
2. Deploy a hook metrics adapter exposing `sat1HookMetrics()`.
3. Generate `Sat1TrapDeployConfig.sol` with the deployed registry address.
4. Deploy `Sat1RiskResponse(registry, droseraCaller, alertSink)`.
5. Set registry `responseExecutor` to the response contract.
6. Build with `forge build`.
7. Copy `drosera.toml.example` to `drosera.toml` and fill `response_contract`.
8. Run `drosera dryrun`.
9. Run `drosera apply`.

## Limits

This trap cannot stop a one-transaction exploit that completes before a Drosera response lands. It is designed to detect accounting deterioration and contain follow-on activity if the protected hook exposes a working emergency pause.
