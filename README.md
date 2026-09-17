# manual-price-feed

Manual price feed for assets no oracle covers yet. A whitelisted feeder pushes a price, the contract rejects moves beyond the per-asset deviation threshold, and consumers read `latest()` or the staleness-checked `latestSafe()`.

```sh
git clone https://github.com/dtipout/manual-price-feed
cd manual-price-feed
solc --bin --abi ManualPriceFeed.sol -o build
python3 scripts/export_abi.py --source ManualPriceFeed.sol --out abi
```

```text
abi/ManualPriceFeed.json 14 entries
abi/IManualPriceFeed.json 2 entries
```

## How it works

- `push(asset, price)` from a whitelisted feeder.
- A move above the asset threshold in basis points reverts with `DeviationTooLarge`.
- `forcePush` is admin only and emits `PriceForced` instead of `PricePushed`.
- The first push for an asset skips the deviation check; every push bumps a per-asset nonce.
- `latestSafe` also reverts with `StalePrice` once the window has elapsed.

## API

| Function | Who | Notes |
| --- | --- | --- |
| `push(bytes32,int256)` | feeder | Reverts on deviation, zero price, int256 min |
| `pushBatch(bytes32[],int256[])` | feeder | Atomic, lengths must match |
| `forcePush(bytes32,int256)` | admin | Bypasses the deviation guard |
| `latest(bytes32)` | anyone | Reverts with `NoPrice` when unset |
| `latestSafe(bytes32)` | anyone | Adds the staleness check |
| `deviationOf(bytes32,int256)` | anyone | Preview the next push |
| `setFeeder(address,bool)` | admin | Keeps `feederCount` in sync |
| `setDeviationBps(bytes32,uint256)` | admin | Per-asset override |
| `setMaxAge(bytes32,uint64)` | admin | Per-asset staleness window |
| `assetsSlice(uint256,uint256)` | anyone | Paginated asset list |

## Examples

```text
feed.push(keccak256("ETH/USD"), 3120_00000000)
feed.latest(keccak256("ETH/USD"))  ->  (312000000000, 1717171717)
feed.push(keccak256("ETH/USD"), 2900_00000000)
revert: DeviationTooLarge(asset, 705, 500)
feed.forcePush(keccak256("ETH/USD"), 2900_00000000)
event: PriceForced(asset, 290000000000, 2, admin)
```

## Project layout

```text
ManualPriceFeed.sol            feed, guards, batch and view helpers
scripts/export_abi.py          solc combined-json to per-contract ABI files
docs/gas-notes.md              storage layout and push costs
docs/deployment-checklist.md   pre-launch steps
```

## Development and tests

```sh
solc --bin --abi ManualPriceFeed.sol -o build
python3 -m py_compile scripts/export_abi.py
```

There is no test framework in the tree on purpose: the contract is one file and
compiles standalone, so the build command above is the check.

## Limits

One writer set per asset, no aggregation, no TWAP. Prices are whatever the
feeder submits, so the deviation guard and the admin override review are the
only sanity checks. MIT licensed.
