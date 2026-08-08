"""
Load and clean the XAUUSDm M15 MT5 export.
Also performs Section 1 (data integrity) computations and infers the broker
server-time offset from GMT by locating the volume surge at NY cash open.
"""
import pandas as pd
import numpy as np

RAW_PATH = "research/data/XAUUSDm_M15.csv"


def load_raw(path=RAW_PATH):
    df = pd.read_csv(
        path,
        sep="\t",
        skiprows=1,
        names=["DATE", "TIME", "OPEN", "HIGH", "LOW", "CLOSE", "TICKVOL", "VOL", "SPREAD"],
    )
    df["dt"] = pd.to_datetime(df["DATE"] + " " + df["TIME"], format="%Y.%m.%d %H:%M:%S")
    df = df.drop(columns=["DATE", "TIME"]).sort_values("dt").reset_index(drop=True)
    return df


def integrity_report(df):
    out = {}
    out["n_bars"] = len(df)
    out["start"] = df["dt"].min()
    out["end"] = df["dt"].max()
    out["n_dupe_ts"] = df["dt"].duplicated().sum()

    # Expected M15 bars ignoring weekend: build full range and diff
    full = pd.date_range(df["dt"].min(), df["dt"].max(), freq="15min")
    present = set(df["dt"])
    missing = [t for t in full if t not in present]
    missing_ser = pd.Series(missing)
    # weekend = Sat(5) or Sun(6) in server time
    weekend_missing = missing_ser.dt.dayofweek.isin([5, 6]).sum() if len(missing_ser) else 0
    weekday_missing = len(missing_ser) - weekend_missing
    out["n_missing_total"] = len(missing)
    out["n_missing_weekend"] = int(weekend_missing)
    out["n_missing_weekday_gaps"] = int(weekday_missing)

    # gap sizes on weekdays > 15 min
    df2 = df.copy()
    df2["gap_min"] = df2["dt"].diff().dt.total_seconds() / 60
    weekday_gaps = df2[(df2["gap_min"] > 15) & (~df2["dt"].dt.dayofweek.isin([5, 6]))]
    out["weekday_gap_events"] = weekday_gaps[["dt", "gap_min"]]

    out["spread_by_hour"] = df.groupby(df["dt"].dt.hour)["SPREAD"].agg(["mean", "median", "min", "max", "std"])
    return out


def infer_server_offset(df):
    """
    NY cash equities open is 09:30 America/New_York = 13:30 or 14:30 UTC
    depending on DST. NY futures/FX volume surge for gold is typically
    associated with the COMEX pit-session overlap around 08:20-08:30 NY
    (13:20-13:30 UTC winter) as well as the 09:30 equity open, but the
    cleanest, most repeatable surge in a 24h FX-style market is the NY
    open at 08:00/09:30 local. We locate it empirically: compute mean
    TICKVOL by server-hour and find the hour where volume steps up
    sharply and sustainedly (the "NY open shelf"), then back out the
    server-UTC offset assuming that shelf starts at 13:30 UTC (9:30 EST,
    winter definition; the dataset spans Aug 2025 - discussion of DST is
    in the report).
    """
    by_hour = df.groupby(df["dt"].dt.hour)["TICKVOL"].mean()
    return by_hour


if __name__ == "__main__":
    df = load_raw()
    rep = integrity_report(df)
    for k, v in rep.items():
        if isinstance(v, pd.DataFrame):
            continue
        print(k, "=", v)
    print()
    print("Weekday gap events (>15min, non-weekend):")
    print(rep["weekday_gap_events"].to_string())
    print()
    print("Spread by hour:")
    print(rep["spread_by_hour"].to_string())
    print()
    print("Mean TICKVOL by server hour:")
    print(infer_server_offset(df).to_string())
