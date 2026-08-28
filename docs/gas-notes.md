# Gas notes

Measured with solc 0.8.24, optimizer off, on a local EVM. Numbers move with
the optimizer and with how many assets the feed already tracks.

## Storage layout

| Slot | Variable | Notes |
| --- | --- | --- |
| 0 | `admin` | address, one slot |
| 1 | `defaultDeviationBps` | uint256 |
| 2 | `defaultMaxAge`, `feederCount` | packed into one slot |
| 3 | `_feeders` | mapping, one slot per feeder |
| 4 | `_prices` | mapping, three fields per asset |
| 5 | `_deviationBps` | mapping, one slot per override |
| 6 | `_maxAge` | mapping, one slot per override |
| 7 | `_known` | mapping, one slot per asset |
| 8 | `_assets` | array, one slot per asset plus length |

## Push costs

- First push for an asset: about 92k gas, three cold slots plus array growth.
- Repeat push inside the threshold: about 48k gas.
- `forcePush` skips the deviation read but still writes value, timestamp and nonce.
- `pushBatch` amortises the 21k transaction base across every asset in the call.

## Reading

`latest` is a single pair of storage reads. `latestSafe` adds one timestamp
comparison and one read for the per-asset window. `assetsSlice` is O(count).

## Ideas that did not pay off

- Packing `value` and `updatedAt` into one slot saved writes but complicated the
deviation math for negative prices.
- Emitting the whole price struct in the event cost more than three indexed
fields plus the value.
