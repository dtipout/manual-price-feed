// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IManualPriceFeed
/// @notice Minimal read and push surface consumed by downstream contracts.
interface IManualPriceFeed {
    /// @notice Reads the stored price for an asset.
    /// @param asset Asset identifier, typically keccak256("ETH/USD").
    /// @return value Last accepted price, scaled by the feed owner's convention.
    /// @return updatedAt Block timestamp of the last accepted push.
    function latest(bytes32 asset) external view returns (int256 value, uint64 updatedAt);

    /// @notice Pushes a new price for an asset.
    /// @param asset Asset identifier.
    /// @param price New price value.
    function push(bytes32 asset, int256 price) external;
}

/// @title Bps
/// @notice Basis-point helpers used by the deviation guard.
library Bps {
    /// @notice Denominator used for basis-point math.
    uint256 internal constant DENOMINATOR = 10_000;

    /// @notice Absolute difference between two signed integers.
    /// @param a First value.
    /// @param b Second value.
    /// @return Absolute distance between `a` and `b`.
    function absDiff(int256 a, int256 b) internal pure returns (uint256) {
        int256 diff = a > b ? a - b : b - a;
        return uint256(diff);
    }

    /// @notice Deviation of `next` from `previous` in basis points.
    /// @dev Returns type(uint256).max when the previous price is zero.
    /// @param previous Stored price before the update.
    /// @param next Candidate price.
    /// @return Deviation scaled by 10_000.
    function deviation(int256 previous, int256 next) internal pure returns (uint256) {
        uint256 base = previous < 0 ? uint256(-previous) : uint256(previous);
        if (base == 0) {
            return type(uint256).max;
        }
        return (absDiff(previous, next) * DENOMINATOR) / base;
    }
}

/// @title ManualPriceFeed
/// @notice Stores manually pushed prices with per-asset deviation and staleness guards.
/// @dev Single file, no imports. Feeder pushes revert when the move exceeds the
/// asset threshold; the admin can force a push when a real market gap happens.
contract ManualPriceFeed is IManualPriceFeed {
    /// @notice Stored record for one asset.
    /// @param value Last accepted price.
    /// @param updatedAt Block timestamp of the last accepted push.
    /// @param nonce Monotonic counter of accepted pushes.
    struct Price {
        int256 value;
        uint64 updatedAt;
        uint64 nonce;
    }

    /// @notice Account allowed to rotate feeders, thresholds and force pushes.
    address public admin;

    /// @notice Default deviation threshold in basis points for unseen assets.
    uint256 public defaultDeviationBps;

    /// @notice Default staleness window in seconds for unseen assets.
    uint64 public defaultMaxAge;

    /// @notice Number of addresses currently allowed to push.
    uint256 public feederCount;

    mapping(address => bool) private _feeders;
    mapping(bytes32 => Price) private _prices;
    mapping(bytes32 => uint256) private _deviationBps;
    mapping(bytes32 => uint64) private _maxAge;
    mapping(bytes32 => bool) private _known;
    bytes32[] private _assets;

    /// @notice Emitted when a feeder is added or removed.
    event FeederUpdated(address indexed feeder, bool allowed);

    /// @notice Emitted when admin control moves to another account.
    event AdminTransferred(address indexed previousAdmin, address indexed nextAdmin);

    /// @notice Emitted on every accepted feeder push.
    event PricePushed(bytes32 indexed asset, int256 value, uint64 nonce, address indexed feeder);

    /// @notice Emitted when the admin bypasses the deviation guard.
    event PriceForced(bytes32 indexed asset, int256 value, uint64 nonce, address indexed admin);

    /// @notice Emitted when an asset deviation threshold changes.
    event DeviationUpdated(bytes32 indexed asset, uint256 previousBps, uint256 nextBps);

    /// @notice Emitted when an asset staleness window changes.
    event MaxAgeUpdated(bytes32 indexed asset, uint64 previousAge, uint64 nextAge);

    /// @notice Emitted when the defaults applied to unseen assets change.
    event DefaultsUpdated(uint256 deviationBps, uint64 maxAge);

    error NotAdmin();
    error NotFeeder();
    error ZeroAddress();
    error InvalidThreshold();
    error InvalidPrice();
    error NoPrice(bytes32 asset);
    error StalePrice(bytes32 asset, uint64 updatedAt, uint64 maxAge);
    error DeviationTooLarge(bytes32 asset, uint256 deviationBps, uint256 limitBps);
    error LengthMismatch(uint256 assets, uint256 prices);

    modifier onlyAdmin() {
        if (msg.sender != admin) revert NotAdmin();
        _;
    }

    modifier onlyFeeder() {
        if (!_feeders[msg.sender]) revert NotFeeder();
        _;
    }

    /// @notice Deploys the feed and seeds the defaults for unseen assets.
    /// @param admin_ Account that receives admin rights.
    /// @param deviationBps_ Default deviation threshold in basis points.
    /// @param maxAge_ Default staleness window in seconds.
    constructor(address admin_, uint256 deviationBps_, uint64 maxAge_) {
        if (admin_ == address(0)) revert ZeroAddress();
        if (deviationBps_ == 0 || deviationBps_ > Bps.DENOMINATOR) revert InvalidThreshold();
        admin = admin_;
        defaultDeviationBps = deviationBps_;
        defaultMaxAge = maxAge_;
        emit AdminTransferred(address(0), admin_);
        emit DefaultsUpdated(deviationBps_, maxAge_);
    }

    /// @notice Adds or removes a feeder.
    /// @param feeder Address to update.
    /// @param allowed Whether the address may push prices.
    function setFeeder(address feeder, bool allowed) external onlyAdmin {
        if (feeder == address(0)) revert ZeroAddress();
        if (_feeders[feeder] == allowed) return;
        _feeders[feeder] = allowed;
        feederCount = allowed ? feederCount + 1 : feederCount - 1;
        emit FeederUpdated(feeder, allowed);
    }

    /// @notice Sets a per-asset deviation threshold.
    /// @param asset Asset identifier.
    /// @param deviationBps_ Threshold in basis points, 1..10_000.
    function setDeviationBps(bytes32 asset, uint256 deviationBps_) external onlyAdmin {
        if (deviationBps_ == 0 || deviationBps_ > Bps.DENOMINATOR) revert InvalidThreshold();
        emit DeviationUpdated(asset, _deviationBps[asset], deviationBps_);
        _deviationBps[asset] = deviationBps_;
    }

    /// @notice Sets a per-asset staleness window.
    /// @param asset Asset identifier.
    /// @param maxAge_ Window in seconds, zero disables the check for that asset.
    function setMaxAge(bytes32 asset, uint64 maxAge_) external onlyAdmin {
        emit MaxAgeUpdated(asset, _maxAge[asset], maxAge_);
        _maxAge[asset] = maxAge_;
    }

    /// @notice Updates the defaults used for assets without an override.
    /// @param deviationBps_ Default deviation threshold in basis points.
    /// @param maxAge_ Default staleness window in seconds.
    function setDefaults(uint256 deviationBps_, uint64 maxAge_) external onlyAdmin {
        if (deviationBps_ == 0 || deviationBps_ > Bps.DENOMINATOR) revert InvalidThreshold();
        defaultDeviationBps = deviationBps_;
        defaultMaxAge = maxAge_;
        emit DefaultsUpdated(deviationBps_, maxAge_);
    }

    /// @notice Hands admin control to another account.
    /// @param nextAdmin Address that receives admin rights.
    function transferAdmin(address nextAdmin) external onlyAdmin {
        if (nextAdmin == address(0)) revert ZeroAddress();
        emit AdminTransferred(admin, nextAdmin);
        admin = nextAdmin;
    }

    /// @inheritdoc IManualPriceFeed
    function push(bytes32 asset, int256 price) external onlyFeeder {
        _store(asset, price, false);
    }

    /// @notice Pushes several prices in one transaction.
    /// @param assets_ Asset identifiers.
    /// @param prices_ Matching price values.
    function pushBatch(bytes32[] calldata assets_, int256[] calldata prices_) external onlyFeeder {
        if (assets_.length != prices_.length) revert LengthMismatch(assets_.length, prices_.length);
        for (uint256 i = 0; i < assets_.length; i++) {
            _store(assets_[i], prices_[i], false);
        }
    }

    /// @notice Admin push that skips the deviation guard.
    /// @param asset Asset identifier.
    /// @param price New price value.
    function forcePush(bytes32 asset, int256 price) external onlyAdmin {
        _store(asset, price, true);
    }

    /// @inheritdoc IManualPriceFeed
    function latest(bytes32 asset) external view returns (int256 value, uint64 updatedAt) {
        Price storage record = _prices[asset];
        if (record.updatedAt == 0) revert NoPrice(asset);
        return (record.value, record.updatedAt);
    }

    /// @notice Reads a price and reverts when the asset window has elapsed.
    /// @param asset Asset identifier.
    /// @return value Last accepted price.
    /// @return updatedAt Block timestamp of the last accepted push.
    function latestSafe(bytes32 asset) external view returns (int256 value, uint64 updatedAt) {
        Price storage record = _prices[asset];
        if (record.updatedAt == 0) revert NoPrice(asset);
        uint64 window = _maxAgeOf(asset);
        if (window != 0 && block.timestamp > uint256(record.updatedAt) + window) {
            revert StalePrice(asset, record.updatedAt, window);
        }
        return (record.value, record.updatedAt);
    }

    /// @notice Preview of the deviation a candidate price would produce.
    /// @param asset Asset identifier.
    /// @param next Candidate price.
    /// @return Deviation in basis points, zero when the asset is unset.
    function deviationOf(bytes32 asset, int256 next) external view returns (uint256) {
        Price storage record = _prices[asset];
        if (record.updatedAt == 0) return 0;
        return Bps.deviation(record.value, next);
    }

    /// @notice Whether an address may currently push.
    function isFeeder(address account) external view returns (bool) {
        return _feeders[account];
    }

    /// @notice Effective deviation threshold for an asset.
    function deviationBpsOf(bytes32 asset) external view returns (uint256) {
        return _deviationBps[asset] == 0 ? defaultDeviationBps : _deviationBps[asset];
    }

    /// @notice Effective staleness window for an asset.
    function maxAgeOf(bytes32 asset) external view returns (uint64) {
        return _maxAge[asset] == 0 ? defaultMaxAge : _maxAge[asset];
    }

    /// @notice Number of assets with at least one stored price.
    function assetCount() external view returns (uint256) {
        return _assets.length;
    }

    /// @notice Paginated view over tracked assets.
    /// @param from Index of the first asset to return.
    /// @param count Maximum number of assets to return.
    /// @return page Asset identifiers in push order.
    function assetsSlice(uint256 from, uint256 count) external view returns (bytes32[] memory page) {
        uint256 total = _assets.length;
        if (from >= total) return new bytes32[](0);
        uint256 end = from + count;
        if (end > total) end = total;
        page = new bytes32[](end - from);
        for (uint256 i = from; i < end; i++) {
            page[i - from] = _assets[i];
        }
    }

    /// @notice Returns the stored record including the push nonce.
    /// @param asset Asset identifier.
    /// @return record Last stored price record.
    function priceRecord(bytes32 asset) external view returns (Price memory record) {
        return _prices[asset];
    }

    function _store(bytes32 asset, int256 price, bool forced) private {
        if (price == 0 || price == type(int256).min) revert InvalidPrice();
        Price storage record = _prices[asset];
        if (!forced && record.updatedAt != 0) {
            uint256 limit = _deviationBps[asset] == 0 ? defaultDeviationBps : _deviationBps[asset];
            uint256 moved = Bps.deviation(record.value, price);
            if (moved > limit) revert DeviationTooLarge(asset, moved, limit);
        }
        if (!_known[asset]) {
            _known[asset] = true;
            _assets.push(asset);
        }
        record.value = price;
        record.updatedAt = uint64(block.timestamp);
        record.nonce += 1;
        if (forced) {
            emit PriceForced(asset, price, record.nonce, msg.sender);
        } else {
            emit PricePushed(asset, price, record.nonce, msg.sender);
        }
    }

    function _maxAgeOf(bytes32 asset) private view returns (uint64) {
        uint64 window = _maxAge[asset];
        return window == 0 ? defaultMaxAge : window;
    }
}
