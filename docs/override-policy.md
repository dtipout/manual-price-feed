# Override policy

`forcePush` exists for real market gaps: a halt, a relisting, a redenomination.
It is not a shortcut for a feeder whose reference price went stale.

## Rules

1. Only the admin multisig calls `forcePush`, never a single hot key.
2. The push is paired with a note in the ops channel: asset, old price, new
price, reason.
3. Every `PriceForced` event is reviewed at the next weekly sync.
4. If an asset needs overrides more than once a month, fix the feeder instead.

## After an override

The per-asset nonce keeps counting, so consumers can tell a forced push apart
from a normal one by the event name alone. No extra storage is spent.
