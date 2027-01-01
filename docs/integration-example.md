# Consumer integration

Downstream contracts only need the interface, which is declared in the same
file as the feed. Copy the two function signatures and you are done.

```solidity
interface IManualPriceFeed {
    function latest(bytes32 asset) external view returns (int256 value, uint64 updatedAt);
    function push(bytes32 asset, int256 price) external;
}
```

## Strict read

```solidity
function quote(address feed, bytes32 asset) external view returns (int256) {
    (int256 price, ) = IManualPriceFeed(feed).latestSafe(asset);
    return price;
}
```

`latestSafe` reverts with `StalePrice(asset, updatedAt, maxAge)` when the window
has elapsed. Let the revert bubble up: a stale price should stop the caller
rather than silently price a trade.

## Tolerant read

Use `latest` when the caller already bounds the timestamp itself, for example
in a keeper that refreshes the feed before touching the consumer.

## Scale

The feed stores whatever integer the feeder submits. Pick a decimals convention
per asset and keep it in the consumer, not in the feed.
