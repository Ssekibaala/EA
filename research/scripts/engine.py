"""
Core backtest engine: ATR, session tags, regime classification, generic
event-driven trade simulator, and performance metrics.

Server time is treated as UTC (offset = 0h), inferred in load_data.py from
the tick-volume shelf at server hours 13-14, which lines up with the NY
cash equity open at 13:30 UTC (summer) / 14:30 UTC (winter). See report
Section 1 for the full argument.
"""
import numpy as np
import pandas as pd

POINT = 0.001  # 1 point = 0.001 USD for XAUUSDm 3-decimal pricing
COMMISSION_PER_LOT_ROUNDTURN = 0.07  # USD per 0.01 lot round turn (per side pair)


def add_atr(df, period=14, col="ATR14"):
    high, low, close = df["HIGH"].values, df["LOW"].values, df["CLOSE"].values
    prev_close = np.roll(close, 1)
    prev_close[0] = close[0]
    tr = np.maximum(high - low, np.maximum(np.abs(high - prev_close), np.abs(low - prev_close)))
    atr = pd.Series(tr).ewm(alpha=1 / period, adjust=False).mean().values
    df[col] = atr
    return df


def add_daily_atr_slope(df, period=200):
    """Daily-bar 200-period ATR and slope, for regime classification."""
    daily = df.groupby(df["dt"].dt.date).agg(
        open=("OPEN", "first"), high=("HIGH", "max"), low=("LOW", "min"), close=("CLOSE", "last")
    )
    daily.index = pd.to_datetime(daily.index)
    prev_close = daily["close"].shift(1).fillna(daily["open"].iloc[0])
    tr = np.maximum(daily["high"] - daily["low"],
                     np.maximum((daily["high"] - prev_close).abs(), (daily["low"] - prev_close).abs()))
    daily["atr200"] = tr.ewm(alpha=1 / period, adjust=False).mean()
    daily["sma_fast"] = daily["close"].rolling(20, min_periods=5).mean()
    daily["sma_slow"] = daily["close"].rolling(100, min_periods=20).mean()
    daily["slope"] = (daily["sma_fast"] - daily["sma_slow"]) / daily["atr200"]
    return daily


def classify_regime(daily, up_thresh=0.5, down_thresh=-0.5):
    def f(x):
        if pd.isna(x):
            return "unknown"
        if x > up_thresh:
            return "rising"
        if x < down_thresh:
            return "falling"
        return "ranging"
    return daily["slope"].apply(f)


# Session windows in server(UTC) hours, [start, end)
SESSIONS = {
    "asian": (0, 7),       # Tokyo/Sydney, server-UTC 00:00-07:00
    "london": (7, 13),     # London open 07:00, pre-NY
    "ny": (13, 21),        # NY open 13:00 (13:30 cash)-21:00
    "overlap": (13, 16),   # London/NY overlap
}


def session_of(hour):
    if 0 <= hour < 7:
        return "asian"
    if 7 <= hour < 13:
        return "london"
    if 13 <= hour < 21:
        return "ny"
    return "off"


class Trade:
    __slots__ = ["entry_idx", "entry_time", "direction", "entry_price", "stop", "target",
                 "exit_idx", "exit_time", "exit_price", "exit_reason", "r_multiple", "session", "family"]

    def to_dict(self):
        return {s: getattr(self, s) for s in self.__slots__}


def simulate_trade(df, entry_idx, direction, entry_price, stop, target, max_bars, spread_pts,
                    slippage_pts, session_close_hour=None, breakeven_at_r=None, trail_atr_mult=None,
                    atr_col="ATR14"):
    """
    Bar-by-bar forward simulation from entry_idx+1. Conservative fill
    assumption: if a bar's range touches both stop and target, the stop is
    assumed to fill first (worst case for the trader).
    entry_price/stop/target are already cost-adjusted (spread+slippage
    baked into entry_price by the caller).
    """
    n = len(df)
    risk = abs(entry_price - stop)
    cur_stop = stop
    partial_done = False
    r_realized = None
    exit_idx = exit_price = exit_reason = None

    for i in range(entry_idx + 1, min(entry_idx + 1 + max_bars, n)):
        bar = df.iloc[i]
        hi, lo = bar["HIGH"], bar["LOW"]

        if session_close_hour is not None and bar["dt"].hour >= session_close_hour:
            exit_idx, exit_price, exit_reason = i, bar["OPEN"], "session_close"
            break

        if direction == 1:
            stop_hit = lo <= cur_stop
            target_hit = hi >= target
        else:
            stop_hit = hi >= cur_stop
            target_hit = lo <= target

        if stop_hit and target_hit:
            exit_idx, exit_price, exit_reason = i, cur_stop, "stop"
            break
        elif stop_hit:
            exit_idx, exit_price, exit_reason = i, cur_stop, "stop"
            break
        elif target_hit:
            if breakeven_at_r is not None and not partial_done:
                pass
            exit_idx, exit_price, exit_reason = i, target, "target"
            break

        if breakeven_at_r is not None and not partial_done:
            move = (bar["CLOSE"] - entry_price) * direction
            if move >= breakeven_at_r * risk:
                cur_stop = entry_price
                partial_done = True
        if trail_atr_mult is not None and partial_done:
            atr = bar[atr_col]
            new_stop = bar["CLOSE"] - direction * trail_atr_mult * atr
            if direction == 1:
                cur_stop = max(cur_stop, new_stop)
            else:
                cur_stop = min(cur_stop, new_stop)

    if exit_idx is None:
        i = min(entry_idx + max_bars, n - 1)
        exit_idx, exit_price, exit_reason = i, df.iloc[i]["CLOSE"], "timeout"

    gross_move = (exit_price - entry_price) * direction
    r = gross_move / risk if risk > 0 else 0.0
    return exit_idx, df.iloc[exit_idx]["dt"], exit_price, exit_reason, r


def metrics(trades_df, account=10000, risk_pct=0.01):
    if len(trades_df) == 0:
        return {"n": 0}
    r = trades_df["r_multiple"]
    wins = r[r > 0]
    losses = r[r <= 0]
    win_rate = len(wins) / len(r)
    pf = wins.sum() / abs(losses.sum()) if len(losses) and losses.sum() != 0 else np.nan
    expectancy = r.mean()
    equity = (r * risk_pct * account).cumsum()
    peak = equity.cummax()
    dd = (peak - equity)
    max_dd = dd.max()
    max_dd_pct = max_dd / account
    sharpe = r.mean() / r.std() * np.sqrt(252) if r.std() > 0 else np.nan
    # longest losing streak
    streak = 0
    longest = 0
    for v in r:
        if v <= 0:
            streak += 1
            longest = max(longest, streak)
        else:
            streak = 0
    return {
        "n": len(r), "win_rate": win_rate, "profit_factor": pf, "expectancy_R": expectancy,
        "max_dd_pct": max_dd_pct, "sharpe": sharpe, "longest_losing_streak": longest,
        "avg_win_R": wins.mean() if len(wins) else np.nan,
        "avg_loss_R": losses.mean() if len(losses) else np.nan,
    }


def monte_carlo_dd(trades_df, n_iter=1000, account=10000, risk_pct=0.01, seed=42):
    if len(trades_df) < 5:
        return np.nan
    rng = np.random.default_rng(seed)
    r = trades_df["r_multiple"].values
    dds = []
    for _ in range(n_iter):
        shuffled = rng.permutation(r)
        equity = np.cumsum(shuffled * risk_pct * account)
        peak = np.maximum.accumulate(equity)
        dd = (peak - equity) / account
        dds.append(dd.max())
    return np.percentile(dds, 5), np.percentile(dds, 95), np.mean(dds)
