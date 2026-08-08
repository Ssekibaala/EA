import numpy as np
import pandas as pd
from engine import metrics, monte_carlo_dd

pd.set_option("display.width", 160)

IS_END = pd.Timestamp("2025-12-31 23:59:59")

CANDIDATES = ["ORB_Overlap_15m", "ORB_London_15m", "ORB_London_30m", "RoundNumber5", "InsideBarNR",
              "ORB_NY_60m", "PrevDayBreak", "AsianRangeBO"]


def load(name):
    df = pd.read_csv(f"research/output/trades_{name}.csv", parse_dates=["entry_time", "exit_time"])
    return df


def regime_table(name):
    df = load(name)
    rows = []
    for regime, g in df.groupby("regime"):
        m = metrics(g)
        m["regime"] = regime
        m["n_days_regime"] = None
        rows.append(m)
    return pd.DataFrame(rows).set_index("regime")


def is_oos_table(name):
    df = load(name)
    is_df = df[df["entry_time"] <= IS_END]
    oos_df = df[df["entry_time"] > IS_END]
    return metrics(is_df), metrics(oos_df)


def monthly_table(name):
    df = load(name)
    df["month"] = df["entry_time"].dt.to_period("M")
    rows = []
    for month, g in df.groupby("month"):
        rows.append(dict(month=str(month), n=len(g), expectancy_R=g["r_multiple"].mean(),
                          sum_R=g["r_multiple"].sum(), win_rate=(g["r_multiple"] > 0).mean()))
    return pd.DataFrame(rows)


def mc_table(name):
    df = load(name)
    p5, p95, mean = monte_carlo_dd(df)
    return dict(family=name, mc_dd_p5=p5, mc_dd_p95=p95, mc_dd_mean=mean)


if __name__ == "__main__":
    for name in CANDIDATES:
        print("=" * 100)
        print(name)
        print("-- regime --")
        print(regime_table(name).to_string())
        is_m, oos_m = is_oos_table(name)
        print("-- IS (2025-01-07..2025-12-31) --", is_m)
        print("-- OOS (2026-01-01..2026-08-07) --", oos_m)
        print("-- monthly --")
        print(monthly_table(name).to_string(index=False))
        print("-- monte carlo DD (5th/95th pct/mean of max DD, 1000 shuffles) --")
        print(mc_table(name))
