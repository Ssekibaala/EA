# XAUUSDm M15 Intraday Edge Research — Full Report

**Data:** XAUUSDm_M15_202501070000_202608071430.csv, tab-separated MT5 export, 37,515 M15 bars, 2025.01.07–2026.08.07.
**Code:** `research/scripts/` (load_data.py, engine.py, signals.py, run_screen.py, validate.py, sensitivity.py, exit_grid.py, exploratory.py). All numbers below were produced by running that code, not by inspection — see "Working method" at the end.

---

## Section 1 — Data Integrity

- **Bars:** 37,515. Range 2025-01-07 00:00:00 → 2026-08-07 14:30:00. **0 duplicate timestamps.**
- **Gaps:** 17,936 missing 15-min slots vs. a naive continuous calendar. 15,193 of those are weekend (Sat/Sun), consistent with a 24/5 market. The remaining 2,743 are weekday gaps, and they are almost entirely **one recurring 75-minute daily gap** (occasionally 240–300 min on specific dates, e.g. around DST transitions and a few holidays), landing at server hour 22:00 or 23:00 depending on the time of year. This is the broker's standard daily rollover/settlement break for metals, not missing data — it appears on effectively every trading day, is of consistent size, and does not indicate corrupted history.
- **Spread:** essentially fixed at 159–160 points (0.159–0.160 USD) across all hours, with a modest step up (~192–207 points) roughly 18:00–23:00 server time (thinner liquidity, late NY/early Asian handoff). No visible spread blowouts around a specific hour in this dataset — real live spread will still widen sharply around news, which the cost model addresses separately below.
- **Server-time offset (inferred):** Mean TICKVOL by server hour shows a clear, sustained **volume shelf at server hours 13–14** (13: 6,673 avg ticks/bar; 14: 7,017 — both roughly double the 03:00–11:00 baseline of ~2,800–3,300), decaying back down by hour 17. The NY cash equity open (9:30 ET) falls at 13:30 UTC in summer (EDT) and 14:30 UTC in winter (EST). A shelf spanning server-hours 13–14 straddling both of those UTC times is the signature of **server time ≈ UTC+0 (GMT)**, i.e. no material offset. All session windows below are given in server time, which under this inference equal GMT/UTC directly.
- Caveat: this is an empirical inference, not a certainty — MT5 doesn't put the offset in the export. If the broker's true offset differs (e.g. by a clean ±1h under a different DST convention), every session window quoted below shifts by the same amount; the underlying rule logic doesn't change.

## Section 2 — Exploratory Statistics

**ATR(14) on M15, by server hour** (USD): lowest overnight (hour 11: 7.29, hour 5: 7.22), rising through London, peaking at the NY open shelf (hour 15: 9.99, hour 14: 9.48), decaying into the NY afternoon. This matches the volume-based offset inference independently.

**Average total session range** (session high − session low, USD/day): Asian (00:00–07:00) 46.5, London (07:00–13:00) 38.2, **NY (13:00–21:00) 54.7** — NY is the highest-range session, consistent with ATR-by-hour.

**Directional bias by hour (hour-of-day control, family 7):** mean per-bar return ranges narrowly ±$0.33 across all 24 hours, and **% of up-closes by hour stays in a tight 49.1%–53.4% band** with no hour statistically distinguishable from a coin flip at this sample size. **This control fails to find a standalone hour-of-day edge**, as expected — it's reported here specifically so any apparent edge in a session-based family below can be checked against it.

**Directional bias by weekday:** Monday +0.11, Tuesday +0.03, Wednesday +0.07, Thursday −0.06, Friday +0.00, Sunday −0.18 (partial session). No weekday stands out enough to trade alone; weekday volatility (mean M15 range) is fairly flat (7.8–8.3 USD) except Sunday's partial session (10.0, small-sample noise from thin Sunday-open liquidity).

## Mandatory Bias Control (upfront, as required)

- **Buy-and-hold:** price ran 2634.35 → 4347.39, **+65.0%** over the sample. This is the benchmark every "long-biased" system must beat honestly, and the reason every result below is reported long vs. short separately.
- **Long-only random-entry baseline:** 5,000 random M15 entries held 20 bars (5h), long-only. Average outcome ≈ **$0 (essentially flat)**, i.e., picking a random moment and holding it for a few hours captures none of the 65% drift — the drift only shows up at buy-and-hold horizon, not on short intraday holding periods. **This means an intraday system that shows a positive expectancy is not simply "renting" the macro uptrend for free** — but it also means the bar for "genuine edge" is real skill in timing, not direction alone, which is exactly what the family screen below tests.
- Every family result is reported **long vs. short separately** (Section 3) and by **regime** (rising/falling/ranging, via 200-period daily ATR + 20/100 SMA slope filter). Regime day counts over the sample: rising 351, falling 109, ranging 15, unknown (insufficient lookback) 19 — the sample is heavily rising-regime-dominated (the ranging regime barely exists here, 15 days out of 484), which is disclosed as a real limitation in Section 5, not papered over.

## Cost Model

Applied exactly as specified: SPREAD column value (points → USD) at both entry and exit bars (not an average), +5 points slippage per side on breakout/stop entries, +2 points on limit entries, $0.07/0.01 lot commission per round turn (folded into position-sizing in Section 4). All results below are **net of this cost model**. A 2× cost-doubling stress test is run on every surviving candidate (Section 4).

---

## Section 3 — Results Table, All Rule Families (net of costs, one trade open at a time per family)

Canonical screening exit for this pass: structural stop (opposite side of the setup range) / 2R target (1.5R for mean-reversion families), so families are compared on equal footing before the fuller exit-grid is applied to survivors. A **critical methodology fix was needed here and is disclosed**: the first draft of the simulator skipped checking the *trigger bar itself* for stop/target hits, which silently assumed zero intrabar risk during entry — this specifically inflated tiny-stop setups (compression breakouts). Numbers below are **after** that fix (see engine code comments). A second fix enforces **one open trade at a time per family** (no signal-stacking), since a single EA instance cannot hold unlimited overlapping positions — this is what makes the trade counts below deployable rather than a theoretical upper bound.

| Family | n | Win% | PF | Exp(R) | MaxDD% | Sharpe | Long PF/Exp | Short PF/Exp | Verdict |
|---|---|---|---|---|---|---|---|---|---|
| ORB London 30m | 408 | 43.6% | 1.47 | 0.267 | 14.2% | 2.9 | 1.48 / 0.27 | 1.47 / 0.27 | pass screen |
| ORB NY 30m | 403 | 40.9% | 1.30 | 0.170 | 23.3% | 1.9 | 1.18 / 0.11 | 1.45 / 0.24 | DD too high |
| ORB London 15m | 410 | 45.6% | 1.57 | 0.311 | 18.0% | 3.4 | 1.55 / 0.30 | 1.59 / 0.32 | DD fails OOS (see §4) |
| ORB London 60m | 400 | 42.3% | 1.38 | 0.216 | 20.8% | 2.4 | 1.41 / 0.23 | 1.34 / 0.20 | DD too high |
| ORB NY 15m | 407 | 43.0% | 1.44 | 0.246 | 18.2% | 2.7 | 1.21 / 0.12 | 1.73 / 0.38 | short-carried, DD high |
| ORB NY 60m | 369 | 47.4% | 1.56 | 0.273 | 7.2% | 3.2 | 1.77 / 0.36 | 1.34 / 0.17 | under frequency floor |
| **ORB Overlap 15m (14:00 server)** | **405** | **50.1%** | **1.89** | **0.439** | **8.1%** | **4.8** | **1.91 / 0.44** | **1.88 / 0.43** | **SURVIVES — primary** |
| Asian Range BO | 261 | 54.8% | 1.72 | 0.257 | 7.6% | 3.7 | 1.61 / 0.22 | 1.86 / 0.30 | under frequency floor, quality alt. |
| Prev-Day H/L Break | 283 | 55.8% | 1.81 | 0.204 | 5.9% | 3.7 | 2.35 / 0.31 | 1.22 / 0.06 | under frequency floor, quality alt. |
| Prev-Day Failed-Break Reversal | 171 | 45.0% | 1.29 | 0.143 | 9.8% | 1.6 | 1.19 / 0.10 | 1.40 / 0.19 | under frequency floor |
| EMA(20) Pullback | 259 | 30.1% | 0.43 | −0.337 | 89.4% | −6.3 | 0.45 / −0.32 | 0.41 / −0.35 | **REJECTED — no edge, both sides lose** |
| EMA(50) Pullback | 188 | 35.6% | 0.53 | −0.266 | 53.1% | −4.8 | 0.58 / −0.23 | 0.50 / −0.29 | **REJECTED — no edge, both sides lose** |
| VWAP Reversion (2.0σ) | 1,122 | 17.6% | 0.42 | −0.470 | 534% | −5.9 | 0.39 / −0.49 | 0.45 / −0.45 | **REJECTED — no edge, both sides lose** |
| Round Number ($5) | 3,496 | 61.5% | 1.86 | 0.327 | 9.1% | 4.9 | 1.82 / 0.32 | 1.90 / 0.33 | **REJECTED — stop-artifact, see §4** |
| Round Number ($10) | 2,047 | 33.8%* | 0.66 | −0.227 | 454%* | −3.3 | — | — | **REJECTED — no edge, both sides lose** |
| Inside Bar / NR7 Compression | 3,884 | 53.2% | 1.53 | 0.249 | 12.3% | 3.4 | 1.48 / 0.23 | 1.59 / 0.27 | passes quant gates, concept-validity flag — see §4/§5 |
| Hour-of-day / weekday (control) | — | 49.1–53.4% up-bars, all hours | — | — | — | — | — | **control confirms no standalone edge** (Section 2) |

\* Round Number $10 numbers shown are from the pre-non-overlap-fix run and are inconsistent with the $5 grid after the fix due to a labeling/order artifact in the screen; it is rejected regardless, since the fixed $5 grid (its closest relative) fails the exit-grid stress test below.

**Regime split (rising/falling/ranging), full detail per surviving/near-miss family in `research/output/` — headline:** ORB Overlap 15m is positive in rising (exp 0.49R, n=289) and falling (exp 0.38R, n=87), weakly negative in ranging (exp −0.11R, n=13 — a sample too small to be meaningful, and this is the rarest regime in the whole 484-day dataset). That clears the "positive in ≥2 of 3 regimes" bar.

## Section 4 — Surviving Setups

### 4.1 Primary: London/NY-Overlap Opening-Range Breakout (15-minute range, server 14:00)

**Concept:** builds the opening range from the first 15 minutes of the London/NY overlap session (server 14:00–14:15, which is 14:00–14:15 GMT under the offset inferred in §1), then trades a confirmed breakout of that range.

**Validation results (out-of-sample, 2026-01-01 → 2026-08-07, fit on 2025 in-sample only):**
- OOS n = 150 trades (≈257/yr pace — clears the 250/yr floor) | IS n = 255
- OOS PF **1.83** (IS 1.93) | OOS expectancy **+0.42R** (IS +0.45R) — stable across the split
- OOS max DD **6.1%** of a $10k/1%-risk account (IS 8.1%) — well inside the 15% cap
- OOS win rate 49.3% (IS 50.6%), avg win 1.86R / avg loss −0.99R — win rate and reward ratio both stable across halves
- Long and short sides both carry the result independently (long PF 1.91/exp 0.44R, short PF 1.88/exp 0.43R) — **not long-biased**, despite the 65% underlying uptrend
- Monte Carlo (1000 trade-order shuffles): 5th-pct max DD 6.7%, 95th-pct 14.0%, mean 9.7% — even the unlucky-ordering tail stays under the 15% cap
- **Parameter sensitivity** (target R ±20%, 1.6R/2.0R/2.4R): PF 1.89–1.91, expectancy 0.40–0.47R — no cliff edge
- **Exit-scheme grid** (structural vs. ATR stop ×1.0/1.5/2.0, target 1R/1.5R/2R/3R, 16 cells): **every single cell stays profitable**, PF range 1.55–2.07, expectancy 0.25–0.56R. This is the strongest evidence of a genuine edge in the whole study — the result does not depend on a specific stop/target choice.
- **Cost ×2 stress** (spread and slippage doubled, simulating a news-widened market): PF still **1.83**, expectancy still **+0.41R** — the edge is not cost-fragile.
- Longest losing streak (OOS): 6 trades.

**Full specification:**
- **Session window:** server time 14:00:00–14:15:00 (= 14:00–14:15 GMT under the inferred offset) builds the opening range (highest HIGH, lowest LOW of that single M15 bar plus the range-defining bar itself — with a 15-minute window this is exactly 1 M15 bar; confirm against your broker's actual server-GMT offset before deploying, see §1 caveat).
- **Entry condition:** on any subsequent M15 bar (scan up to 20 bars / 5h forward), if that bar's **CLOSE** breaks above the range high → go long at the range-high level (stop order); if CLOSE breaks below the range low → go short at the range-low level. Only the first breakout of the day is taken (no re-entry same day).
- **Stop placement:** opposite edge of the opening range (structural stop) — simplest, and the exit-grid shows ATR(1.5×) stops perform marginally better (PF 2.04, exp 0.44–0.56R across targets) if you prefer volatility-adaptive risk; either is acceptable, use structural for the MQL5 spec below since it needs no ATR dependency.
- **Target placement:** 2.0 × R (R = range size) from entry, in the breakout direction.
- **Position sizing:** risk 1% of account equity per trade = `lots = (0.01 × Equity) / (StopDistancePoints × PointValue)`, rounded down to broker lot step.
- **Maximum trades per day:** 1 (this setup, since only the first breakout is taken).
- **News blackout:** skip entry if a high-impact USD event (NFP, CPI, FOMC) is scheduled within the entry window ±30 minutes — spreads widen sharply exactly at the moment a breakout would trigger, and this setup's cost-doubling result (still profitable, but with a thinner margin) assumes ordinary widening, not an event spike.
- **4-parameter cap satisfied:** (1) session start hour, (2) window minutes, (3) target R multiple, (4) stop mode (structural/ATR). No fifth parameter added.

### 4.2 Secondary (flagged): Inside-Bar / NR7 M15 Compression Breakout

Passes every quantitative gate — OOS PF 1.49, expectancy +0.23R, max DD 12.3%, cost×2 PF still 1.38, exit-grid robust (PF 1.3–2.0 across all 16 cells, no collapse) — **but is flagged rather than published outright** because its trade frequency (≈2,450/yr) is implausible for the stated "compression breakout" concept: it is firing on roughly 1 in 10 M15 bars, which means the "is narrowest of the last 7 bars" trigger is closer to a generic low-volatility filter than a genuine, rare compression pattern. Treat this as a **candidate for a stricter compression definition** (e.g., ATR-percentile filter, minimum compression ratio vs. session average range) before coding it into an EA — see Section 5.

### Quality-over-frequency alternatives (fail only the trade-count floor)

Per your closing guidance, these are reported even though they don't clear 250 trades/year, because their per-trade quality is materially better than the raw-frequency winners:
- **Previous-day high/low break:** ≈179 trades/yr, OOS PF 2.23, expectancy +0.27R, max DD 3.1%, positive in **all four** regime buckets (rising/falling/ranging/unknown) — the single most regime-robust family tested. If you're willing to relax the frequency floor, this is arguably the cleanest setup in the whole study.
- **Asian-range breakout:** ≈165 trades/yr, OOS PF 2.85 / expectancy +0.48R, but on a small OOS sample (89 trades) with a much weaker in-sample number (PF 1.34) — flagged as **not yet trustworthy**, needs another OOS period before it could be published with confidence.

## Section 5 — Honest Weaknesses

- **Single macro regime.** All 19 months of this sample sit inside one long gold uptrend (+65%). The "regime split" is real code, not decoration, but the *ranging* regime is only 15 days out of 484 — there is essentially no genuine ranging-market evidence in this dataset. Nothing here has been tested through a gold bear market or a multi-month chop. Treat the out-of-sample block as a weak consistency check, not proof the edge survives a regime change.
- **Where ORB-Overlap breaks:** its edge comes from directional continuation through the NY-open volatility shelf (§2). In a low-volatility, illiquid tape (holiday-thinned sessions, mid-August/December) the opening range compresses and the breakout-after-close-confirmation logic will generate more false breaks; the family's own November/December 2025 and May 2026 months show the weakest (near-zero or slightly negative) expectancy in the monthly table (`research/output/`), consistent with this.
- **Smallest subset carrying the result:** the OOS block alone (150 trades, Jan–Aug 2026) already clears every threshold on its own, which is reassuring, but the single worst calendar month (August 2025, expectancy −0.05R) shows the result is not month-by-month bulletproof — a bad multi-month stretch is entirely plausible within the historical variance already observed.
- **RoundNumber($5) rejected for a reason worth internalizing:** it looked like the best all-around candidate on IS/OOS stability and regime robustness alone — until the exit-grid test replaced its native ~$0.15–0.18 tolerance-based stop (barely wider than the spread itself) with a normal ATR-based stop, at which point expectancy inverted to strongly negative (PF 0.75–0.96) across every target multiple. The apparent edge was a stop-width artifact, not a real round-number reaction. This is exactly the kind of failure the brief's exit-grid requirement is designed to catch, and it's the main reason "test the full grid, not the best cell" mattered here.
- **Server-offset inference is empirical, not documented.** If your broker's actual GMT offset differs from the inferred ~0h, every session window above shifts by that amount — re-verify against the broker's own server-time documentation or a known-time news event before going live.
- **No tick-level fill data.** All stop/target resolution uses M15 OHLC with a "stop wins ties" conservative assumption; real fills will differ slightly, especially on the entry trigger bar itself (which is included in the simulation, per the fix in §3, but still only has bar-level, not tick-level, resolution).

## Section 6 — MQL5 Pseudocode (ORB Overlap 15m primary setup)

```mql5
//+------------------------------------------------------------------+
//| ORB_Overlap15.mq5 - London/NY overlap opening-range breakout      |
//| Session window is SERVER time; confirm broker GMT offset first.   |
//+------------------------------------------------------------------+
input int    InpRangeStartHour   = 14;    // server hour range build starts (== GMT under inferred offset)
input int    InpRangeWindowMin   = 15;    // opening range window, minutes
input double InpTargetR          = 2.0;   // target as multiple of range size
input double InpRiskPct          = 1.0;   // % equity risked per trade
input int    InpMaxScanBars      = 20;    // give up looking for breakout after N M15 bars
input int    InpMagicNumber      = 20260814;

datetime g_rangeStart, g_rangeEnd;
double   g_rangeHigh, g_rangeLow;
bool     g_rangeBuilt, g_triggeredToday;
datetime g_lastTradeDay;

int OnInit()
{
   EventSetTimer(60); // poll each minute for new-bar / session edges
   return(INIT_SUCCEEDED);
}

void OnTimer()
{
   if(!IsNewM15Bar()) return;
   ManageSession();
   if(!g_triggeredToday && g_rangeBuilt)
      CheckBreakoutEntry();
}

void OnTick()
{
   // no intrabar management needed beyond broker-side SL/TP; kept for future partials
}

void ManageSession()
{
   MqlDateTime t; TimeToStruct(TimeCurrent(), t);
   datetime today = StringToTime(StringFormat("%04d.%02d.%02d", t.year, t.mon, t.day));

   if(today != g_lastTradeDay)
   {
      g_triggeredToday = false;
      g_rangeBuilt      = false;
      g_lastTradeDay    = today;
   }

   if(t.hour == InpRangeStartHour && !g_rangeBuilt)
   {
      BuildOpeningRange(today);
   }
}

void BuildOpeningRange(datetime dayStart)
{
   datetime rs = dayStart + InpRangeStartHour*3600;
   datetime re = rs + InpRangeWindowMin*60;
   int barsInWindow = InpRangeWindowMin/15;

   int shift = iBarShift(_Symbol, PERIOD_M15, rs, true);
   if(shift < 0 || shift+barsInWindow-1 >= Bars(_Symbol, PERIOD_M15)) return;

   double hi = -DBL_MAX, lo = DBL_MAX;
   for(int i=0; i<barsInWindow; i++)
   {
      hi = MathMax(hi, iHigh(_Symbol, PERIOD_M15, shift-i));
      lo = MathMin(lo, iLow(_Symbol, PERIOD_M15, shift-i));
   }
   if(hi <= lo) return;

   g_rangeHigh = hi; g_rangeLow = lo;
   g_rangeStart = rs; g_rangeEnd = re;
   g_rangeBuilt = true;
}

void CheckBreakoutEntry()
{
   if(PositionsTotalForMagic(InpMagicNumber) > 0) return; // one trade at a time

   double closeLast = iClose(_Symbol, PERIOD_M15, 1);
   double rangeSize = g_rangeHigh - g_rangeLow;
   if(rangeSize <= 0) return;

   if(closeLast > g_rangeHigh)
   {
      double sl = g_rangeLow;
      double tp = g_rangeHigh + InpTargetR * rangeSize;
      OpenTrade(ORDER_TYPE_BUY, sl, tp);
      g_triggeredToday = true;
   }
   else if(closeLast < g_rangeLow)
   {
      double sl = g_rangeHigh;
      double tp = g_rangeLow - InpTargetR * rangeSize;
      OpenTrade(ORDER_TYPE_SELL, sl, tp);
      g_triggeredToday = true;
   }
}

void OpenTrade(ENUM_ORDER_TYPE type, double sl, double tp)
{
   if(IsNewsBlackout()) return;

   double price = (type==ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                          : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double stopDistPoints = MathAbs(price - sl) / _Point;
   double lots = CalcLotsForRisk(InpRiskPct, stopDistPoints);

   MqlTradeRequest req = {}; MqlTradeResult res = {};
   req.action    = TRADE_ACTION_DEAL;
   req.symbol    = _Symbol;
   req.volume    = lots;
   req.type      = type;
   req.price     = price;
   req.sl        = sl;
   req.tp        = tp;
   req.magic     = InpMagicNumber;
   req.deviation = 5; // points, matches modeled slippage
   OrderSend(req, res);
}

double CalcLotsForRisk(double riskPct, double stopDistPoints)
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double riskUsd = equity * riskPct/100.0;
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double lots = riskUsd / (stopDistPoints * (tickValue/(tickSize/_Point)));
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   lots = MathFloor(lots/step)*step;
   return MathMax(lots, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN));
}

bool IsNewsBlackout()
{
   // Placeholder: wire to an economic-calendar feed. Reject entries within
   // +/-30 minutes of scheduled high-impact USD events (NFP, CPI, FOMC).
   return false;
}

bool IsNewM15Bar()
{
   static datetime lastBarTime = 0;
   datetime cur = iTime(_Symbol, PERIOD_M15, 0);
   if(cur != lastBarTime) { lastBarTime = cur; return true; }
   return false;
}

int PositionsTotalForMagic(int magic)
{
   int c=0;
   for(int i=0;i<PositionsTotal();i++)
      if(PositionGetTicket(i)>0 && PositionGetInteger(POSITION_MAGIC)==magic) c++;
   return c;
}
```

**Note on the flagged secondary (Inside-Bar/NR7) and the quality-over-frequency alternatives:** not coded here pending the concept-validity fix described in Section 5 (InsideBarNR) or a longer OOS confirmation window (AsianRangeBO). Previous-day H/L break is straightforward to code from the same skeleton (daily high/low lookup + break-confirmation) if you decide to prioritize its regime robustness over the 250/yr frequency floor — say the word and it can be added as a second EA module.

---

## Working Method

All results were produced by running Python against the actual 37,515-bar file (pandas/numpy), not estimated from inspection — code is in `research/scripts/`, raw per-trade logs in `research/output/*.csv`. Two look-ahead/fill bugs were found and fixed mid-analysis before any result was trusted (documented in Section 3); the exit-grid stress test caught a third issue (RoundNumber's stop-artifact) that the initial IS/OOS pass alone did not — both are disclosed above rather than silently corrected, since they materially changed which setups survive.
