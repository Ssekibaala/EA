"""
Signal generators for the eight rule families in the brief. Each returns a
list of dicts: idx (bar index of trigger bar, i.e. the bar whose close/next
open is the entry), direction (+1/-1), entry_mode ('stop' breakout or
'limit' mean-reversion), raw_entry (untouched price level), stop_raw,
target_raw (or None -> exit logic decides), family, session.

All times are server=UTC hours (see engine.py header).
"""
import numpy as np
import pandas as pd


def _day_key(dt_series):
    return dt_series.dt.date


def orb_signals(df, session_start_hour, window_min, r_mult=2.0, family="ORB"):
    """Opening range breakout. Range built from session_start_hour for
    window_min minutes; breakout triggers on the first M15 bar to close
    beyond the range after the window, stop at opposite range edge."""
    out = []
    df = df.reset_index(drop=True)
    n_bars_window = window_min // 15
    days = df.groupby(_day_key(df["dt"]))
    for day, g in days:
        g = g.sort_values("dt")
        start_rows = g[g["dt"].dt.hour == session_start_hour]
        if start_rows.empty:
            continue
        start_i = start_rows.index[0]
        window = df.iloc[start_i:start_i + n_bars_window]
        if len(window) < n_bars_window:
            continue
        rng_hi, rng_lo = window["HIGH"].max(), window["LOW"].min()
        rng_size = rng_hi - rng_lo
        if rng_size <= 0:
            continue
        after = df.iloc[start_i + n_bars_window: start_i + n_bars_window + 20]  # look up to 5h ahead
        triggered = False
        for i, bar in after.iterrows():
            if triggered:
                break
            if bar["CLOSE"] > rng_hi:
                out.append(dict(idx=i, direction=1, entry_mode="stop", raw_entry=rng_hi,
                                 stop_raw=rng_lo, target_raw=rng_hi + r_mult * rng_size,
                                 family=family, session=f"h{session_start_hour}_{window_min}m"))
                triggered = True
            elif bar["CLOSE"] < rng_lo:
                out.append(dict(idx=i, direction=-1, entry_mode="stop", raw_entry=rng_lo,
                                 stop_raw=rng_hi, target_raw=rng_lo - r_mult * rng_size,
                                 family=family, session=f"h{session_start_hour}_{window_min}m"))
                triggered = True
    return out


def asian_range_breakout(df, r_mult=2.0):
    out = []
    df = df.reset_index(drop=True)
    days = df.groupby(_day_key(df["dt"]))
    for day, g in days:
        g = g.sort_values("dt")
        asian = g[(g["dt"].dt.hour >= 0) & (g["dt"].dt.hour < 7)]
        if len(asian) < 10:
            continue
        rng_hi, rng_lo = asian["HIGH"].max(), asian["LOW"].min()
        rng_size = rng_hi - rng_lo
        if rng_size <= 0:
            continue
        after = g[(g["dt"].dt.hour >= 7) & (g["dt"].dt.hour < 13)]
        triggered = False
        for i, bar in after.iterrows():
            if triggered:
                break
            if bar["CLOSE"] > rng_hi:
                out.append(dict(idx=i, direction=1, entry_mode="stop", raw_entry=rng_hi,
                                 stop_raw=rng_lo, target_raw=rng_hi + r_mult * rng_size,
                                 family="AsianRangeBO", session="asian_bo"))
                triggered = True
            elif bar["CLOSE"] < rng_lo:
                out.append(dict(idx=i, direction=-1, entry_mode="stop", raw_entry=rng_lo,
                                 stop_raw=rng_hi, target_raw=rng_lo - r_mult * rng_size,
                                 family="AsianRangeBO", session="asian_bo"))
                triggered = True
    return out


def prevday_break_signals(df, r_mult=2.0, reversal=False):
    df = df.reset_index(drop=True)
    daily = df.groupby(_day_key(df["dt"])).agg(hi=("HIGH", "max"), lo=("LOW", "min"))
    dates = list(daily.index)
    out = []
    day_groups = {d: g.index for d, g in df.groupby(_day_key(df["dt"]))}
    for i in range(1, len(dates)):
        d, pd_ = dates[i], dates[i - 1]
        prev_hi, prev_lo = daily.loc[pd_, "hi"], daily.loc[pd_, "lo"]
        idxs = day_groups[d]
        g = df.loc[idxs].sort_values("dt")
        broke_hi = broke_lo = False
        for i2, bar in g.iterrows():
            if not broke_hi and bar["CLOSE"] > prev_hi:
                broke_hi = True
                if not reversal:
                    out.append(dict(idx=i2, direction=1, entry_mode="stop", raw_entry=prev_hi,
                                     stop_raw=prev_lo, target_raw=prev_hi + r_mult * (prev_hi - prev_lo),
                                     family="PrevDayBreak", session="pdh"))
                else:
                    fail_window = g[g["dt"] > bar["dt"]].head(4)
                    for i3, b3 in fail_window.iterrows():
                        if b3["CLOSE"] < prev_hi:
                            rng = prev_hi - prev_lo
                            out.append(dict(idx=i3, direction=-1, entry_mode="stop", raw_entry=prev_hi,
                                             stop_raw=prev_hi + 0.5 * rng, target_raw=prev_hi - r_mult * rng,
                                             family="PrevDayFailedBreak", session="pdh_fail"))
                            break
            if not broke_lo and bar["CLOSE"] < prev_lo:
                broke_lo = True
                if not reversal:
                    out.append(dict(idx=i2, direction=-1, entry_mode="stop", raw_entry=prev_lo,
                                     stop_raw=prev_hi, target_raw=prev_lo - r_mult * (prev_hi - prev_lo),
                                     family="PrevDayBreak", session="pdl"))
                else:
                    fail_window = g[g["dt"] > bar["dt"]].head(4)
                    for i3, b3 in fail_window.iterrows():
                        if b3["CLOSE"] > prev_lo:
                            rng = prev_hi - prev_lo
                            out.append(dict(idx=i3, direction=1, entry_mode="stop", raw_entry=prev_lo,
                                             stop_raw=prev_lo - 0.5 * rng, target_raw=prev_lo + r_mult * rng,
                                             family="PrevDayFailedBreak", session="pdl_fail"))
                            break
    return out


def ema_pullback_signals(df, ema_period=20, r_mult=1.5, atr_col="ATR14"):
    df = df.reset_index(drop=True)
    ema = df["CLOSE"].ewm(span=ema_period, adjust=False).mean()
    out = []
    for i in range(50, len(df) - 1):
        hour = df["dt"].iloc[i].hour
        if hour not in (7, 8, 13, 14):  # first 1-2h after London/NY open
            continue
        bar = df.iloc[i]
        e = ema.iloc[i]
        atr = bar[atr_col]
        if atr <= 0:
            continue
        # trend impulse: price closed above/below ema by >1 ATR over last 4 bars, then touches ema
        recent = df.iloc[max(0, i - 4):i]
        if len(recent) < 4:
            continue
        up_impulse = (recent["CLOSE"].iloc[-1] - recent["CLOSE"].iloc[0]) > atr
        down_impulse = (recent["CLOSE"].iloc[-1] - recent["CLOSE"].iloc[0]) < -atr
        touched = bar["LOW"] <= e <= bar["HIGH"]
        if up_impulse and touched and bar["CLOSE"] > e:
            stop = bar["LOW"] - 0.2 * atr
            risk = bar["CLOSE"] - stop
            out.append(dict(idx=i, direction=1, entry_mode="stop", raw_entry=bar["HIGH"],
                             stop_raw=stop, target_raw=bar["CLOSE"] + r_mult * risk,
                             family="EMAPullback", session=f"ema{ema_period}"))
        elif down_impulse and touched and bar["CLOSE"] < e:
            stop = bar["HIGH"] + 0.2 * atr
            risk = stop - bar["CLOSE"]
            out.append(dict(idx=i, direction=-1, entry_mode="stop", raw_entry=bar["LOW"],
                             stop_raw=stop, target_raw=bar["CLOSE"] - r_mult * risk,
                             family="EMAPullback", session=f"ema{ema_period}"))
    return out


def vwap_reversion_signals(df, sd_mult=2.0, r_mult=1.0):
    df = df.reset_index(drop=True)
    out = []
    for day, g in df.groupby(_day_key(df["dt"])):
        g = g[(g["dt"].dt.hour >= 13) & (g["dt"].dt.hour < 21)].sort_values("dt")
        if len(g) < 10:
            continue
        typical = (g["HIGH"] + g["LOW"] + g["CLOSE"]) / 3
        vol = g["TICKVOL"]
        cum_pv = (typical * vol).cumsum()
        cum_v = vol.cumsum()
        vwap = cum_pv / cum_v
        var = ((typical - vwap) ** 2 * vol).cumsum() / cum_v
        sd = np.sqrt(var)
        upper = vwap + sd_mult * sd
        lower = vwap - sd_mult * sd
        for i, (idx, bar) in enumerate(g.iterrows()):
            if i < 8:
                continue
            if bar["HIGH"] > upper.iloc[i] and bar["CLOSE"] < upper.iloc[i]:
                risk = upper.iloc[i] - vwap.iloc[i]
                out.append(dict(idx=idx, direction=-1, entry_mode="limit", raw_entry=bar["CLOSE"],
                                 stop_raw=upper.iloc[i] + 0.3 * sd.iloc[i],
                                 target_raw=vwap.iloc[i], family="VWAPReversion", session="ny_vwap"))
            elif bar["LOW"] < lower.iloc[i] and bar["CLOSE"] > lower.iloc[i]:
                risk = vwap.iloc[i] - lower.iloc[i]
                out.append(dict(idx=idx, direction=1, entry_mode="limit", raw_entry=bar["CLOSE"],
                                 stop_raw=lower.iloc[i] - 0.3 * sd.iloc[i],
                                 target_raw=vwap.iloc[i], family="VWAPReversion", session="ny_vwap"))
    return out


def round_number_signals(df, level_step=5, tolerance=0.15, r_mult=1.5):
    df = df.reset_index(drop=True)
    out = []
    for i in range(1, len(df)):
        bar = df.iloc[i]
        nearest = round(bar["HIGH"] / level_step) * level_step
        for lvl in {round(bar["HIGH"] / level_step) * level_step, round(bar["LOW"] / level_step) * level_step}:
            if bar["HIGH"] >= lvl - tolerance and bar["HIGH"] <= lvl + tolerance and bar["CLOSE"] < lvl:
                risk = bar["HIGH"] - bar["CLOSE"] + tolerance
                out.append(dict(idx=i, direction=-1, entry_mode="limit", raw_entry=bar["CLOSE"],
                                 stop_raw=bar["HIGH"] + tolerance,
                                 target_raw=bar["CLOSE"] - r_mult * risk, family="RoundNumber", session=f"step{level_step}"))
            if bar["LOW"] <= lvl + tolerance and bar["LOW"] >= lvl - tolerance and bar["CLOSE"] > lvl:
                risk = bar["CLOSE"] - bar["LOW"] + tolerance
                out.append(dict(idx=i, direction=1, entry_mode="limit", raw_entry=bar["CLOSE"],
                                 stop_raw=bar["LOW"] - tolerance,
                                 target_raw=bar["CLOSE"] + r_mult * risk, family="RoundNumber", session=f"step{level_step}"))
    return out


def inside_bar_nr_signals(df, r_mult=1.5, lookback=7):
    df = df.reset_index(drop=True)
    rng = df["HIGH"] - df["LOW"]
    out = []
    for i in range(lookback, len(df) - 1):
        bar = df.iloc[i]
        prev = df.iloc[i - 1]
        is_inside = bar["HIGH"] <= prev["HIGH"] and bar["LOW"] >= prev["LOW"]
        is_nr = rng.iloc[i] == rng.iloc[i - lookback + 1:i + 1].min()
        if not (is_inside or is_nr):
            continue
        rng_hi, rng_lo = bar["HIGH"], bar["LOW"]
        rng_size = rng_hi - rng_lo
        if rng_size <= 0:
            continue
        nxt = df.iloc[i + 1] if i + 1 < len(df) else None
        if nxt is None:
            continue
        if nxt["CLOSE"] > rng_hi:
            out.append(dict(idx=i + 1, direction=1, entry_mode="stop", raw_entry=rng_hi, stop_raw=rng_lo,
                             target_raw=rng_hi + r_mult * rng_size, family="InsideBarNR", session="m15"))
        elif nxt["CLOSE"] < rng_lo:
            out.append(dict(idx=i + 1, direction=-1, entry_mode="stop", raw_entry=rng_lo, stop_raw=rng_hi,
                             target_raw=rng_lo - r_mult * rng_size, family="InsideBarNR", session="m15"))
    return out
