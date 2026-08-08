import pandas as pd
from load_data import load_raw
from engine import add_atr, metrics, POINT
import signals as sig
import run_screen as rs

pd.set_option("display.width", 160)


def build_with_exit(df, raw_signals, stop_mode, atr_mult, target_mode, r_mult_target):
    """stop_mode: 'structural' (range edge, as given) or 'atr' (entry -/+ atr_mult*ATR14).
    target_mode: 'fixedR' using r_mult_target * risk, or 'structural2R' (same as before)."""
    n = len(df)
    busy_until = -1
    trades = []
    for s in sorted(raw_signals, key=lambda x: x["idx"]):
        i = s["idx"]
        if i >= n - 1 or i <= busy_until:
            continue
        bar = df.iloc[i]
        spread = bar["SPREAD"] * POINT
        slip = rs.SLIPPAGE_BREAKOUT if s["entry_mode"] == "stop" else rs.SLIPPAGE_LIMIT
        direction = s["direction"]
        entry_price = s["raw_entry"] + direction * (spread + slip)
        if stop_mode == "structural":
            stop = s["stop_raw"]
        else:
            atr = bar["ATR14"]
            stop = entry_price - direction * atr_mult * atr
        risk = abs(entry_price - stop)
        if risk <= 0:
            continue
        target = entry_price + direction * r_mult_target * risk
        exit_idx = exit_price = exit_reason = None
        for j in range(i, min(i + 81, n)):
            b = df.iloc[j]
            if direction == 1:
                stop_hit, tgt_hit = b["LOW"] <= stop, b["HIGH"] >= target
            else:
                stop_hit, tgt_hit = b["HIGH"] >= stop, b["LOW"] <= target
            if stop_hit:
                exit_idx, exit_price, exit_reason = j, stop, "stop"
                break
            if tgt_hit:
                exit_idx, exit_price, exit_reason = j, target, "target"
                break
        if exit_idx is None:
            j = min(i + 80, n - 1)
            exit_idx, exit_price, exit_reason = j, df.iloc[j]["CLOSE"], "timeout"
        r = (exit_price - entry_price) * direction / risk
        trades.append(dict(r_multiple=r, exit_reason=exit_reason))
        busy_until = exit_idx
    return pd.DataFrame(trades)


if __name__ == "__main__":
    df = load_raw()
    df = add_atr(df)
    raw_overlap = sig.orb_signals(df, 14, 15, r_mult=2.0)
    raw_round = sig.round_number_signals(df, level_step=5)

    print("### ORB_Overlap_15m exit grid ###")
    for stop_mode, atr_mult in [("structural", None), ("atr", 1.0), ("atr", 1.5), ("atr", 2.0)]:
        for r_mult_t in [1.0, 1.5, 2.0, 3.0]:
            tdf = build_with_exit(df, raw_overlap, stop_mode, atr_mult, "fixedR", r_mult_t)
            m = metrics(tdf)
            print(f"stop={stop_mode}{atr_mult or ''} target={r_mult_t}R -> n={m['n']} PF={m.get('profit_factor'):.2f} "
                  f"exp={m.get('expectancy_R'):.3f} dd={m.get('max_dd_pct'):.3f} wr={m.get('win_rate'):.2f}")

    print("\n### RoundNumber5 exit grid ###")
    for stop_mode, atr_mult in [("structural", None), ("atr", 1.0), ("atr", 1.5), ("atr", 2.0)]:
        for r_mult_t in [1.0, 1.5, 2.0, 3.0]:
            tdf = build_with_exit(df, raw_round, stop_mode, atr_mult, "fixedR", r_mult_t)
            m = metrics(tdf)
            print(f"stop={stop_mode}{atr_mult or ''} target={r_mult_t}R -> n={m['n']} PF={m.get('profit_factor'):.2f} "
                  f"exp={m.get('expectancy_R'):.3f} dd={m.get('max_dd_pct'):.3f} wr={m.get('win_rate'):.2f}")
