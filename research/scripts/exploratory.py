import pandas as pd
import numpy as np
from load_data import load_raw
from engine import add_atr, session_of

pd.set_option("display.width", 160)

df = load_raw()
df = add_atr(df)
df["hour"] = df["dt"].dt.hour
df["weekday"] = df["dt"].dt.day_name()
df["range"] = df["HIGH"] - df["LOW"]
df["ret"] = df["CLOSE"] - df["OPEN"]

print("=== ATR14 (M15) by server hour ===")
print(df.groupby("hour")["ATR14"].mean().round(3).to_string())

print("\n=== Mean M15 bar range (USD) by server hour ===")
print(df.groupby("hour")["range"].mean().round(3).to_string())

print("\n=== Session average total range (session high - session low, USD) ===")
df["session"] = df["hour"].apply(session_of)
sess_range = df[df["session"] != "off"].groupby([df["dt"].dt.date, "session"]).agg(hi=("HIGH", "max"), lo=("LOW", "min"))
sess_range["rng"] = sess_range["hi"] - sess_range["lo"]
print(sess_range.groupby("session")["rng"].mean().round(2).to_string())

print("\n=== Directional bias (mean bar return, USD) by hour ===")
print(df.groupby("hour")["ret"].mean().round(4).to_string())

print("\n=== Directional bias (mean bar return, USD) by weekday ===")
order = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
print(df.groupby("weekday")["ret"].mean().reindex(order).round(4).to_string())

print("\n=== Volatility (mean M15 range, USD) by weekday ===")
print(df.groupby("weekday")["range"].mean().reindex(order).round(3).to_string())

print("\n=== % up bars by hour (directional-bias control) ===")
print((df["ret"] > 0).groupby(df["hour"]).mean().round(3).to_string())
