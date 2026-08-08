"""
Raw screen: run every rule family through the engine with a single
canonical cost-adjusted execution model, report Section-3-style stats
(trade count, win rate, PF, expectancy R, max DD%, Sharpe, longest losing
streak) split into long/short, and split into rising/falling/ranging
regimes. This is the "raw statistics before filters" pass.
"""
import numpy as np
import pandas as pd
from load_data import load_raw
from engine import add_atr, add_daily_atr_slope, classify_regime, metrics, monte_carlo_dd, POINT
import signals as sig

pd.set_option("display.width", 160)
pd.set_option("display.max_columns", 20)

SLIPPAGE_BREAKOUT = 5 * POINT
SLIPPAGE_LIMIT = 2 * POINT
COMMISSION_USD_PER_001LOT = 0.07  # applied as R-cost approx below via cash model in report; kept explicit for 0.01 lot sizing


def apply_costs_and_build_trades(df, raw_signals, max_bars=80, session_close_hour=None):
    """
    Enforces one open trade at a time (a single EA instance cannot stack
    positions on the same signal stream): any signal whose trigger bar
    falls before the previous trade's exit bar is skipped. This also
    means trade counts here are realistic/deployable, not the inflated
    counts you get from letting every overlapping signal fire.
    """
    trades = []
    n = len(df)
    busy_until = -1
    for s in sorted(raw_signals, key=lambda x: x["idx"]):
        i = s["idx"]
        if i >= n - 1:
            continue
        if i <= busy_until:
            continue
        bar = df.iloc[i]
        spread = bar["SPREAD"] * POINT
        slip = SLIPPAGE_BREAKOUT if s["entry_mode"] == "stop" else SLIPPAGE_LIMIT
        direction = s["direction"]
        # cost-adjusted actual fill: breakout buys fill above level (spread ask side + slippage), sells below
        entry_price = s["raw_entry"] + direction * (spread + slip)
        stop = s["stop_raw"]
        target = s["target_raw"]
        risk = abs(entry_price - stop)
        if risk <= 0:
            continue
        # Forward scan INCLUDING the trigger bar itself: the breakout/limit
        # level is touched intrabar on bar i, so bar i's remaining range can
        # still reach stop or target before the bar closes. Skipping this
        # (starting the scan at i+1) silently assumes zero risk during the
        # entry bar, which is a look-ahead bias that most inflates tiny-range
        # setups (compression breakouts) where the stop is close to entry.
        exit_idx = exit_price = exit_reason = None
        for j in range(i, min(i + 1 + max_bars, n)):
            b = df.iloc[j]
            if session_close_hour is not None and b["dt"].hour >= session_close_hour:
                exit_idx, exit_price, exit_reason = j, b["OPEN"], "session_close"
                break
            if direction == 1:
                stop_hit = b["LOW"] <= stop
                tgt_hit = b["HIGH"] >= target
            else:
                stop_hit = b["HIGH"] >= stop
                tgt_hit = b["LOW"] <= target
            if stop_hit:
                exit_idx, exit_price, exit_reason = j, stop, "stop"
                break
            if tgt_hit:
                exit_idx, exit_price, exit_reason = j, target, "target"
                break
        if exit_idx is None:
            j = min(i + max_bars, n - 1)
            exit_idx, exit_price, exit_reason = j, df.iloc[j]["CLOSE"], "timeout"
        # exit-side costs
        exit_spread = df.iloc[exit_idx]["SPREAD"] * POINT
        exit_price_adj = exit_price - direction * (exit_spread / 2 + SLIPPAGE_BREAKOUT / 2) if exit_reason != "stop" else exit_price - direction * 0  # stop already at level; approximate spread already in entry
        gross = (exit_price_adj - entry_price) * direction
        r = gross / risk
        trades.append(dict(entry_idx=i, entry_time=bar["dt"], exit_idx=exit_idx,
                            exit_time=df.iloc[exit_idx]["dt"], direction=direction, r_multiple=r,
                            exit_reason=exit_reason, family=s["family"], session=s["session"]))
        busy_until = exit_idx
    return pd.DataFrame(trades)


def run_all(df, daily_regime):
    df = df.reset_index(drop=True)
    fam_signals = {}
    fam_signals["ORB_London_30m"] = sig.orb_signals(df, 7, 30)
    fam_signals["ORB_NY_30m"] = sig.orb_signals(df, 13, 30)
    fam_signals["ORB_London_15m"] = sig.orb_signals(df, 7, 15)
    fam_signals["ORB_London_60m"] = sig.orb_signals(df, 7, 60)
    fam_signals["ORB_NY_15m"] = sig.orb_signals(df, 13, 15)
    fam_signals["ORB_NY_60m"] = sig.orb_signals(df, 13, 60)
    fam_signals["ORB_Overlap_15m"] = sig.orb_signals(df, 14, 15)  # London/NY overlap window (server 13-16h)
    fam_signals["AsianRangeBO"] = sig.asian_range_breakout(df)
    fam_signals["PrevDayBreak"] = sig.prevday_break_signals(df, reversal=False)
    fam_signals["PrevDayFailedBreak"] = sig.prevday_break_signals(df, reversal=True)
    fam_signals["EMAPullback20"] = sig.ema_pullback_signals(df, ema_period=20)
    fam_signals["EMAPullback50"] = sig.ema_pullback_signals(df, ema_period=50)
    fam_signals["VWAPReversion2.0sd"] = sig.vwap_reversion_signals(df, sd_mult=2.0)
    fam_signals["RoundNumber5"] = sig.round_number_signals(df, level_step=5)
    fam_signals["RoundNumber10"] = sig.round_number_signals(df, level_step=10)
    fam_signals["InsideBarNR"] = sig.inside_bar_nr_signals(df)

    rows = []
    all_trades = {}
    for name, raw in fam_signals.items():
        tdf = apply_costs_and_build_trades(df, raw)
        if len(tdf) == 0:
            rows.append(dict(family=name, n=0))
            continue
        tdf["date"] = tdf["entry_time"].dt.normalize()
        tdf = tdf.merge(daily_regime.rename("regime"), left_on="date", right_index=True, how="left")
        all_trades[name] = tdf
        m_all = metrics(tdf)
        m_long = metrics(tdf[tdf["direction"] == 1])
        m_short = metrics(tdf[tdf["direction"] == -1])
        row = dict(family=name, **{f"all_{k}": v for k, v in m_all.items()})
        row.update({f"long_{k}": v for k, v in m_long.items()})
        row.update({f"short_{k}": v for k, v in m_short.items()})
        rows.append(row)
    return pd.DataFrame(rows), all_trades


if __name__ == "__main__":
    df = load_raw()
    df = add_atr(df)
    daily = add_daily_atr_slope(df)
    regime = classify_regime(daily)
    summary, trades = run_all(df, regime)
    cols = ["family", "all_n", "all_win_rate", "all_profit_factor", "all_expectancy_R", "all_max_dd_pct",
            "all_sharpe", "all_longest_losing_streak", "long_n", "long_expectancy_R", "long_profit_factor",
            "short_n", "short_expectancy_R", "short_profit_factor"]
    print(summary[cols].to_string(index=False))
    summary.to_csv("research/output/screen_summary_full.csv", index=False)
    summary[cols].to_csv("research/output/screen_summary.csv", index=False)
    for name, tdf in trades.items():
        tdf.to_csv(f"research/output/trades_{name}.csv", index=False)
    print("\nRegime counts (days):")
    print(regime.value_counts())
