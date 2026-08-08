"""
Parameter sensitivity (+/-20%) and cost-doubling stress test for the two
leading candidates: ORB_Overlap_15m (r_mult=2.0) and RoundNumber (level_step
5, r_mult=1.5, tolerance=0.15). Reuses run_screen's trade builder directly
with modified signal parameters / cost multiplier.
"""
import pandas as pd
from load_data import load_raw
from engine import add_atr, add_daily_atr_slope, classify_regime, metrics
import signals as sig
import run_screen as rs

pd.set_option("display.width", 160)


def run_one(df, raw_signals, cost_mult=1.0):
    orig_slip_bo, orig_slip_lim = rs.SLIPPAGE_BREAKOUT, rs.SLIPPAGE_LIMIT
    df2 = df.copy()
    if cost_mult != 1.0:
        df2["SPREAD"] = df2["SPREAD"] * cost_mult
        rs.SLIPPAGE_BREAKOUT = orig_slip_bo * cost_mult
        rs.SLIPPAGE_LIMIT = orig_slip_lim * cost_mult
    tdf = rs.apply_costs_and_build_trades(df2, raw_signals)
    rs.SLIPPAGE_BREAKOUT, rs.SLIPPAGE_LIMIT = orig_slip_bo, orig_slip_lim
    return metrics(tdf), len(tdf)


if __name__ == "__main__":
    df = load_raw()
    df = add_atr(df)

    print("### ORB Overlap (server 14:00, 15min window) r_mult sensitivity ###")
    for r in [1.6, 2.0, 2.4]:
        raw = sig.orb_signals(df, 14, 15, r_mult=r)
        m, n = run_one(df, raw)
        print(f"r_mult={r}: n={n}, {m}")

    print("\n### ORB Overlap cost x2 stress ###")
    raw = sig.orb_signals(df, 14, 15, r_mult=2.0)
    m, n = run_one(df, raw, cost_mult=2.0)
    print(f"cost x2: n={n}, {m}")

    print("\n### RoundNumber level_step sensitivity (tolerance=0.15, r_mult=1.5) ###")
    for step in [4, 5, 6, 8, 10, 12]:
        raw = sig.round_number_signals(df, level_step=step)
        m, n = run_one(df, raw)
        print(f"step={step}: n={n}, {m}")

    print("\n### RoundNumber tolerance sensitivity (step=5) ###")
    for tol in [0.12, 0.15, 0.18]:
        raw = sig.round_number_signals(df, level_step=5, tolerance=tol)
        m, n = run_one(df, raw)
        print(f"tolerance={tol}: n={n}, {m}")

    print("\n### RoundNumber5 cost x2 stress ###")
    raw = sig.round_number_signals(df, level_step=5)
    m, n = run_one(df, raw, cost_mult=2.0)
    print(f"cost x2: n={n}, {m}")

    print("\n### InsideBarNR cost x2 stress (for completeness) ###")
    raw = sig.inside_bar_nr_signals(df)
    m, n = run_one(df, raw, cost_mult=2.0)
    print(f"cost x2: n={n}, {m}")
