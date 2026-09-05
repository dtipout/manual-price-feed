# Deployment checklist

Run through this before pointing a consumer at the feed.

1. Compile with the pinned solc: `solc --bin --abi ManualPriceFeed.sol`.
2. Confirm `defaultDeviationBps` matches the volatility of the listed assets.
3. Confirm `defaultMaxAge` is shorter than the consumer's own tolerance.
4. Deploy with the multisig as `admin`, never an EOA used for pushing.
5. Add feeders with `setFeeder`, then verify `feederCount` matches the roster.
6. Push the first price for every asset; the first push skips the deviation guard.
7. Set per-asset overrides with `setDeviationBps` and `setMaxAge` where the
defaults are too loose or too tight.
8. Read `latestSafe` from the consumer and confirm the staleness revert fires
when no push has landed inside the window.
9. Hand the admin role to the multisig with `transferAdmin` if it was deployed
from a hot key.

## After deployment

- Watch `PriceForced` events; each one is a manual override worth a review.
- Watch `DeviationTooLarge` reverts on the feeder bot to catch stale reference
prices early.
- Keep the feeder bot's clock in sync, since `updatedAt` uses block timestamps.
