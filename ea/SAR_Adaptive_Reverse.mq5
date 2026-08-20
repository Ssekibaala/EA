//+------------------------------------------------------------------+
//|                                         SAR_Adaptive_Reverse.mq5 |
//|         Breakout entry, trailing stop and reverse, cost aware      |
//|                            version 3.15                           |
//+------------------------------------------------------------------+
//
//  AUDIT OF THE VERSION 2 ENTRY LOGIC
//  Version 2 fired an entry like this:
//     cold start   direction = sign of the last closed bar body
//     after a stop direction = opposite of the position that just closed
//     no other condition, and flat was never a resting state
//  That is a mechanical rule, not an edge. The bar body sign has no
//  measured predictive value on gold M1, and the reverse instruction
//  carries no information at all, it simply mirrors whatever the market
//  did last. The structure is internally consistent, so it executes what
//  it promises, but its expected value is negative by construction:
//     every reversal hands back the trail distance from the extreme
//     every entry pays the spread
//     every round turn pays commission and slippage
//  So per completed leg the system needs the distance between two
//  consecutive reversal extremes to exceed two trails plus all costs.
//  Nothing in version 2 checked whether that condition was available.
//  It traded in dead conditions at exactly the same rate as in live ones.
//  Verdict: sound as an exit mechanism, not sound as an entry.
//
//  WHAT VERSION 3 CHANGES
//  1. Entries need a directional reason. Default is a Donchian breakout:
//     the channel itself is built from the highest high / lowest low of
//     the last N *closed* bars, but the trigger that fires the entry is
//     the live bid price crossing that channel plus a buffer, not a
//     confirmed candle close. Momentum continuation after a range break is
//     a real, documented mechanism and it pairs correctly with a trailing
//     stop exit; treat "closing beyond" as shorthand for the channel
//     construction, not for how the trigger itself is evaluated.
//  2. Flat is a legal state. A stop out no longer forces an immediate
//     reversal. The opposite side has to earn the entry through the same
//     signal. This kills the whipsaw loop that drained the account.
//  3. The cost arithmetic is a hard gate. The EA computes cost per trade
//     from live spread, commission and slippage, computes the swing it
//     needs, compares it against the swing volatility is actually
//     offering, and refuses to trade when the maths does not clear.
//  4. It measures itself. Rolling expectancy over the last N closed
//     trades, with a t statistic. When the edge is negative with
//     confidence the EA halts itself rather than waiting for you to
//     notice.
//  5. It learns the clock. Per hour expectancy from its own closed
//     trades, and it stops entering during hours that have paid it
//     negatively over a meaningful sample.
//  6. Adaptive trail. ATR scaled, widened when the market is trending
//     efficiently and floored and capped so it can never sit inside
//     noise or inside the broker minimum.
//
//  HONEST LIMIT
//  Adaptivity cannot manufacture an edge. What it does is refuse the
//  conditions where the arithmetic cannot work, and stop early when
//  reality disagrees with the plan. Prove the breakout entry on your own
//  data with sar_sim.py or the tester before you size it up.
//
//  WHAT VERSION 3.15 CHANGES
//  A code audit of the actual 2.9k-line build (not a re-read of this
//  header) found execution-layer defects that could cost real money even
//  though the breakout/trail strategy itself was sound. This build fixes
//  those defects and changes nothing about the entry or exit logic.
//   1. The initial stop loss now travels inside the entry order itself
//      (req.sl on the TRADE_ACTION_DEAL request). Previously the position
//      existed briefly with no server-side stop between the fill and the
//      first ManageStopLoss() call; ManageStopLoss() is now purely the
//      updater, not the emergency creator.
//   2. Risk-percent lot sizing now prices the stop distance with
//      OrderCalcProfit() instead of assuming price-distance x contract
//      size is the account-currency loss, which is not true for every
//      symbol/contract/currency combination.
//   3. Risk-percent lots are floored to the broker's volume step, never
//      rounded, and a floored size below the broker minimum skips the
//      trade instead of being forced up to the minimum lot - rounding can
//      now only reduce the requested risk, never quietly increase it.
//   4. A rejected or requoted entry no longer burns the rest of the bar's
//      signal: the new-bar marker is only recorded after OpenMarket()
//      actually succeeds, so a transient send failure can still be
//      retried on the next tick instead of silently missing the breakout.
//   5. The reverse-on-stop pending order is now sized identically to any
//      other entry. It was doubled, which made the reverse leg carry twice
//      the intended risk if it triggered.
//   6. The percentage daily-loss cap now compares current equity against
//      the day's starting equity, so an open loser that has not been
//      stopped out yet counts toward the day's loss budget instead of
//      being invisible until it closes. The cash-value daily caps still
//      read closed P/L, unchanged.
//   7. Equity peak (for the drawdown lock) and today's starting equity
//      (for the daily loss cap) are now persisted in terminal global
//      variables and recovered on restart, so a terminal restart mid
//      drawdown or mid trading-day can no longer reset either guard.
//   8. The trailing extreme is reconstructed from the symbol's own price
//      history back to the position's open time on adoption, instead of
//      only from entry price vs. the current tick. A restart can no
//      longer forget how far a trade had already run and hand back trail
//      distance it had already earned.
//   9. ENTRY_REVERSE_ALWAYS (the legacy "always in market, no signal
//      required" mode) is removed. It could fire a blind entry on cold
//      start with zero directional reason, contradicting preference #1
//      below, and it was, by oversight, still the shipped default.
//      InpEntryMode now defaults to ENTRY_BREAKOUT.
//  Left alone on purpose: the news-window filter still means "trade only
//  inside the configured window", confirmed as intentional rather than a
//  polarity bug. The swing gate still measures ATR against required cost
//  coverage, not literal room-to-run; that is a volatility-vs-cost check,
//  not a breakout-quality measurement, and is documented as such below.
//
//  PREFERENCES THIS BUILD FOLLOWS, THE ONES I WOULD INSIST ON
//   1. No blind entries. Every entry states its reason in the log.
//   2. Flat is a position. Doing nothing is always available.
//   3. Cost is a first class citizen, priced on every tick, never assumed.
//   4. Distances in price, never in points. Points hide broker digits.
//   5. Measure, do not believe. Live expectancy and per hour stats come
//      from closed deals, not from optimism.
//   6. Fail closed. Any uncertainty, missing data or rejected request
//      means no trade.
//   7. An automatic kill switch. The system must be able to stop itself.
//   8. Server side protection at all times. A stop loss exists from the
//      moment a position exists, in every mode.
//   9. One position, one lot, no grid, no martingale, no averaging down.
//  10. Risk expressed as a share of equity, with a hard lot ceiling.
//  11. Total observability. Preflight report, decoded rejections,
//      blocker counters, and a CSV row for every fill.
//  12. Deterministic state, rebuilt from the book on restart.
//  13. Backtest and live share one code path.
//  14. A dashboard that answers, in one look, what it is doing, whether
//      conditions are tradable, whether the edge is holding and what it
//      has cost or made today and over the week.
//
//  Compile it, read the preflight block, run it in dry run first.
//+------------------------------------------------------------------+
#property copyright "Brian"
#property version   "3.15"
#property description "Video-replica base with an optional news-window filter using the built-in economic calendar (NFP/CPI/FOMC by name+importance), off by default via InpUseNewsFilter. Set InpCommissionPerLot to your real broker rate before running. v3.15: execution-defect fixes only, see header."

#define SAR_TAG   "[SAR3]"
#define PANEL_PFX "sar3_"

//==================================================================
// enums
//==================================================================
enum ENUM_DIST_UNIT
  {
   UNIT_PRICE  = 0,   // Price, 0.30 = thirty cents of gold
   UNIT_POINTS = 1,   // Points
   UNIT_PIPS   = 2    // Pips, ten points on 3 and 5 decimal feeds
  };

enum ENUM_ENTRY_MODE
  {
   ENTRY_BREAKOUT      = 0,   // Donchian breakout only, flat otherwise
   ENTRY_BREAK_REVERSE = 1    // Breakout, and reverse on stop if it also breaks out
   // Legacy version 2 "always in market" mode removed in 3.15: it could
   // fire a blind entry on cold start with no signal at all.
  };

enum ENUM_EXIT_MODE
  {
   EXIT_STOP_LOSS = 0,   // Trailing stop loss
   EXIT_PENDING   = 1    // Trailing stop loss plus an opposite pending stop
  };

enum ENUM_TRAIL_MODE
  {
   TRAIL_FIXED = 0,      // Fixed distance
   TRAIL_ATR   = 1       // ATR multiple, floored and capped
  };

enum ENUM_LOT_MODE
  {
   LOT_FIXED    = 0,     // Fixed lots
   LOT_RISK_PCT = 1      // Percent of equity risked over the trail distance
  };

enum ENUM_BLOCK
  {
   BLK_OK = 0,
   BLK_DISABLED,
   BLK_TERMINAL,
   BLK_EXPERT,
   BLK_SYMBOL,
   BLK_MARKET,
   BLK_STALE,
   BLK_SPREAD,
   BLK_SESSION,
   BLK_ROLLOVER,
   BLK_FRIDAY,
   BLK_FLIPCAP,
   BLK_DAYLOSS,
   BLK_DAYTARGET,
   BLK_EQUITY,
   BLK_DRAWDOWN,
   BLK_CONSEC,
   BLK_INTERVAL,
   BLK_DATA,
   BLK_ATR_LOW,
   BLK_ATR_SPREAD,
   BLK_ER_LOW,
   BLK_SWING_MATH,
   BLK_NO_SIGNAL,
   BLK_HOUR_PROFILE,
   BLK_EDGE_HALT,
   BLK_CHOP,
   BLK_VOLUME,
   BLK_MARGIN,
   BLK_SEND,
   BLK_NEWS_WINDOW,
   BLK_COUNT
  };

//==================================================================
// inputs
//==================================================================
input group "=== Master ==="
input bool             InpEnableTrading   = true;    // Enable trading
input bool             InpDryRun          = false;   // Dry run, log intent, send nothing

input group "=== Entry logic ==="
input ENUM_ENTRY_MODE  InpEntryMode       = ENTRY_BREAKOUT;  // Entry rule
input int              InpBreakoutBars    = 20;      // Donchian lookback in bars
input ENUM_DIST_UNIT   InpUnit            = UNIT_PRICE;  // Unit for every distance
input double           InpBreakBuffer     = 0.05;    // Buffer beyond the range edge
input bool             InpUseER           = false;   // Require an efficient, trending tape
input int              InpErBars          = 30;      // Efficiency ratio lookback
input double           InpMinER           = 0.20;    // Minimum efficiency ratio, 0 to 1
input bool             InpNewBarOnly      = true;    // One entry decision per bar
input int              InpFreshBreakBars  = 0;       // Break must be this new in bars, 0 = off

input group "=== Exit and trail ==="
input ENUM_EXIT_MODE   InpExitMode        = EXIT_PENDING;  // Exit mechanism
input ENUM_TRAIL_MODE  InpTrailMode       = TRAIL_FIXED;  // Trail sizing
input double           InpTrailValue      = 0.30;    // Fixed trail distance
input double           InpAtrTrailMult    = 1.00;    // Trail = this many ATR
input double           InpAtrTrailMin     = 0.25;    // Trail floor
input double           InpAtrTrailMax     = 3.00;    // Trail cap
input bool             InpAdaptTrail      = true;    // Widen the trail when the tape is efficient
input double           InpInitialStop     = 0.0;     // First stop distance, 0 = trail
input double           InpTrailStep       = 0.02;    // Minimum improvement before moving the stop
input double           InpBreakevenAt     = 0.0;     // Lock breakeven after this much profit, 0 = off
input double           InpTakeProfit      = 0.0;     // Take profit, 0 = off
input int              InpTimeStopMin     = 0;       // Close a flat trade after this many minutes, 0 = off

input group "=== Cost model ==="
input double           InpCommissionPerLot= 7.0;     // SET THIS to your real broker commission per 1.00 lot round turn
input double           InpSlippageValue   = 0.02;    // Assumed slippage per fill
input double           InpSwingAtrMult    = 3.0;     // Swing a leg is expected to travel, in ATR
input double           InpCostMargin      = 1.30;    // Required swing safety factor

input group "=== Volatility gates ==="
input ENUM_TIMEFRAMES  InpAtrTimeframe    = PERIOD_M1;  // ATR timeframe
input int              InpAtrPeriod       = 14;      // ATR period
input bool             InpUseMinAtr       = false;   // Require a minimum ATR
input double           InpMinAtrValue     = 0.15;    // Minimum ATR
input bool             InpUseAtrSpread    = false;   // Require ATR to dwarf the spread
input double           InpMinAtrToSpread  = 1.5;     // Minimum ATR divided by spread
input bool             InpUseSwingGate    = false;   // Require the swing maths to clear

input group "=== Self measurement ==="
input bool             InpUseEdgeMonitor  = false;   // Halt when rolling expectancy turns negative
input int              InpEdgeWindow      = 40;      // Trades in the rolling window
input int              InpEdgeMinTrades   = 20;      // Minimum sample before the monitor acts
input double           InpEdgeTStat       = 1.00;    // Halt when the t statistic is below minus this
input bool             InpEdgeHaltDay     = true;    // Halt for the day rather than permanently
input bool             InpUseHourProfile  = false;   // Skip hours that have paid negatively
input int              InpProfileDays     = 10;      // Days of history in the hour profile
input int              InpProfileMinTrades= 8;       // Minimum trades before an hour is judged

input group "=== Chop guard ==="
input bool             InpUseChopGuard    = false;   // Pause after rapid flipping
input int              InpChopWindowMin   = 15;      // Window in minutes
input int              InpMaxFlipsInWindow= 6;       // Flips allowed in the window
input int              InpChopCooldownMin = 30;      // Pause length in minutes

input group "=== Filters ==="
input bool             InpUseSpreadFilter = false;   // Block entries on wide spread
input double           InpMaxSpreadValue  = 0.50;    // Maximum spread for a new entry
input bool             InpUseSessionFilter= false;   // Trade only inside an hour window
input int              InpSessionStartHour= 7;       // Session start hour, server time
input int              InpSessionEndHour  = 20;      // Session end hour, server time
input bool             InpCloseOnSessionEnd= true;   // Flatten when the window closes
input int              InpRolloverBlockMin= 3;       // Block entries either side of midnight
input int              InpFridayFlattenHour= 0;      // Flatten from this Friday hour, 0 = off
input int              InpMinFlipIntervalMs= 500;    // Minimum gap between entries, ms
input int              InpStaleTickSecs   = 120;     // Quotes older than this count as stale

input group "=== News window ==="
input bool             InpUseNewsFilter   = false;   // Trade only inside a window around scheduled news
input string           InpNewsCurrency    = "USD";   // Currency to watch (XAUUSD reacts mainly to USD)
input bool             InpNewsHighOnly    = true;    // Require high-importance events only
input string           InpNewsNameFilter  = "nfp,nonfarm,payroll,cpi,consumer price,interest rate,fomc,fed"; // Comma list, blank = any high-importance event
input int              InpNewsPreMin      = 2;       // Minutes before the event to start allowing entries
input int              InpNewsPostMin     = 15;      // Minutes after the event to stop allowing entries
input bool             InpNewsWidenSpread = true;    // Re-apply a spread cap during news even if the general filter is off
input double           InpNewsMaxSpread   = 2.00;    // Max spread allowed during a news window, price units
input int              InpNewsOffsetMin   = 0;       // Calibration: add/subtract minutes if the calendar clock and server clock differ
input string           InpNewsManualTimes = "";      // Backup list, "YYYY.MM.DD HH:MM,YYYY.MM.DD HH:MM,...", in SERVER time, works even if the calendar has no data

input group "=== Risk ==="
input ENUM_LOT_MODE    InpLotMode         = LOT_FIXED;  // Lot sizing
input double           InpLots            = 0.01;    // Fixed lot size
input double           InpRiskPercent     = 0.25;    // Percent of equity risked per trade
input double           InpMaxLots         = 0.10;    // Hard lot ceiling
input int              InpMaxFlipsPerDay  = 0;       // Daily entry cap, 0 = unlimited
input double           InpMaxDailyLossPct = 0.0;     // Stop for the day after this equity loss, 0 = off
input double           InpMaxDailyLossUSD = 0.0;     // Stop for the day after this cash loss, 0 = off
input double           InpMaxDailyProfitUSD= 0.0;    // Stop for the day after this profit, 0 = off
input int              InpMaxConsecLosses = 0;       // Stop for the day after this run of losses, 0 = off
input double           InpEquityDDLockPct = 10.0;    // Stop below this drawdown from peak equity, 0 = off
input double           InpMinEquityUSD    = 0.0;     // Stop below this equity, 0 = off

input group "=== Execution ==="
input ulong            InpMagic           = 20260818;  // Magic number
input double           InpDeviationValue  = 0.50;    // Maximum price deviation
input int              InpMaxRetries      = 3;       // Retries on a busy or requoted send
input int              InpRetryWaitMs     = 200;     // Wait between retries, ms

input group "=== Diagnostics ==="
input bool             InpExplainGates    = true;    // Print a gate report while it is not trading
input int              InpGateReportMin   = 5;       // Minutes between gate reports

input group "=== Dashboard ==="
input bool             InpPreflight       = true;    // Print the preflight report
input bool             InpShowPanel       = true;    // Dashboard
input int              InpHistoryDays     = 7;       // Days in the history table
input bool             InpShowHourMap     = true;    // Hour expectancy strip
input int              InpPanelX          = 12;      // Panel offset from the left
input int              InpPanelY          = 20;      // Panel offset from the top
input int              InpPanelFontSize   = 9;       // Panel font size
input string           InpPanelFont       = "Consolas";  // Panel font, monospaced
input color            InpPanelBg         = C'16,18,24';  // Panel background
input color            InpPanelEdge       = C'40,46,58';  // Panel border
input color            InpPanelText       = clrGainsboro;  // Text
input color            InpPanelDim        = C'110,120,135';  // Labels
input color            InpPanelUp         = C'0,214,143';  // Positive
input color            InpPanelDown       = C'255,88,88';  // Negative
input color            InpPanelWarn       = C'255,196,0';  // Warning
input color            InpPanelAccent     = C'90,170,255';  // Accent
input bool             InpDrawLevels      = true;    // Draw exit and breakout levels
input bool             InpWriteCsvLog     = true;    // Append every fill to CSV
input bool             InpVerbose         = true;    // Print each action
input int              InpHeartbeatMin    = 15;      // Heartbeat summary, minutes, 0 = off

//==================================================================
// globals
//==================================================================
// symbol facts
double   g_point = 0.0, g_tick = 0.0, g_pip = 0.0;
int      g_digits = 0;
long     g_stopsLevel = 0, g_freezeLevel = 0, g_execMode = 0;
double   g_volMin = 0.0, g_volMax = 0.0, g_volStep = 0.0;
double   g_contract = 0.0, g_tickValue = 0.0;
bool     g_hedging = false;

// resolved distances, all in price
double   g_trailFixed = 0.0, g_initStop = 0.0, g_step = 0.0, g_tp = 0.0;
double   g_maxSpread = 0.0, g_breakBuf = 0.0, g_slip = 0.0, g_beAt = 0.0;
double   g_atrMin = 0.0, g_atrTrailMin = 0.0, g_atrTrailMax = 0.0;
ulong    g_deviation = 0;

// market state
double   g_atr = 0.0, g_er = 0.0, g_donHigh = 0.0, g_donLow = 0.0;
double   g_cost = 0.0, g_needSwing = 0.0, g_haveSwing = 0.0, g_giveback = 1.0;
bool     g_dataReady = false;
datetime g_lastBarTime = 0, g_decidedBar = 0;

// position state
ulong    g_posTicket = 0, g_pendTicket = 0;
int      g_posDir = 0;
double   g_posOpen = 0.0, g_posVol = 0.0, g_extreme = 0.0, g_stopLevel = 0.0;
datetime g_posTime = 0;
int      g_wantDir = 0;
datetime g_exitTime = 0;
string   g_lastReason = "none";

// counters
int      g_flipsToday = 0, g_dayOfYear = -1;
bool     g_dayBlocked = false;
string   g_dayBlockWhy = "";
ulong    g_lastEntryMs = 0;
double   g_dayPL = 0.0;
ulong    g_dayPLStamp = 0, g_panelStamp = 0, g_statStamp = 0, g_edgeStamp = 0;
bool     g_statDirty = true;
datetime g_chopUntil = 0;
datetime g_flipTimes[];
int      g_blockHits[];
string   g_lastBlockTxt = "starting";
uint     g_lastRetcode = 0;
string   g_lastRetTxt = "not sent yet";
datetime g_lastBeat = 0;
datetime g_lastGateReport = 0;
datetime g_newsTimes[];      // scheduled/actual release times qualifying today
string   g_newsNames[];      // matching names, same index as g_newsTimes, for logging
datetime g_newsCacheDay = 0; // day the cache was built for
datetime g_nextNewsTime = 0; // soonest upcoming or current event, for the panel
string   g_logFile = "";
bool     g_panelBuilt = false;
bool     g_foreignPos = false;
double   g_equityPeak = 0.0;
double   g_dayStartEquity = 0.0;

// edge monitor
int      g_edgeN = 0;
double   g_edgeMean = 0.0, g_edgeSd = 0.0, g_edgeT = 0.0;
int      g_consecLosses = 0;      // live, today only, updated on each close
int      g_histLossTail = 0;      // last known historical tail, display only
bool     g_edgeHalt = false;

// hour profile
double   g_hourNet[24];
int      g_hourCount[24];

// indicator
int      g_atrHandle = INVALID_HANDLE;

// filling negotiation
ENUM_ORDER_TYPE_FILLING g_fillDeal = ORDER_FILLING_FOK;
ENUM_ORDER_TYPE_FILLING g_fillPend = ORDER_FILLING_RETURN;
int      g_fillTries = 0;

// day statistics
struct DayStat
  {
   datetime          day;
   int               flips;
   int               wins;
   int               losses;
   double            net;
   double            grossWin;
   double            grossLoss;
   double            best;
   double            worst;
   double            costs;
  };
DayStat  g_days[];
DayStat  g_total;

//==================================================================
// helpers
//==================================================================
double Ask()
  {
   return SymbolInfoDouble(_Symbol, SYMBOL_ASK);
  }
double Bid()
  {
   return SymbolInfoDouble(_Symbol, SYMBOL_BID);
  }
double SpreadPrice()
  {
   double s = Ask() - Bid();
   return (s > 0.0) ? s : 0.0;
  }
double ToPoints(double price)
  {
   return (g_point > 0.0) ? (price / g_point) : 0.0;
  }
double UnitToPrice(double value)
  {
   if(InpUnit == UNIT_PRICE)
      return value;
   if(InpUnit == UNIT_POINTS)
      return value * g_point;
   return value * g_pip;
  }
double NormPrice(double price)
  {
   if(g_tick > 0.0)
      price = MathRound(price / g_tick) * g_tick;
   return NormalizeDouble(price, g_digits);
  }
double NormVolume(double vol)
  {
   if(g_volStep > 0.0)
      vol = MathRound(vol / g_volStep) * g_volStep;
   if(vol < g_volMin)
      vol = g_volMin;
   if(vol > g_volMax)
      vol = g_volMax;
   return NormalizeDouble(vol, 2);
  }
string F(double price)
  {
   return DoubleToString(price, g_digits);
  }
string Money(double v)
  {
   return StringFormat("%s%.2f", (v >= 0.0 ? "+" : ""), v);
  }
void Say(string text)
  {
   if(InpVerbose)
      Print(SAR_TAG + " " + text);
  }
void Warn(string text)
  {
   Print(SAR_TAG + " WARNING: " + text);
  }

// Numeric decode, so later MQL5 constant names cannot break the build.
string RetcodeText(uint code)
  {
   switch((int)code)
     {
      case 0:     return "not sent";
      case 10004: return "requote";
      case 10006: return "rejected by dealer";
      case 10007: return "cancelled by trader";
      case 10008: return "order placed";
      case 10009: return "done";
      case 10010: return "partial fill";
      case 10011: return "request processing error";
      case 10012: return "request timed out";
      case 10013: return "invalid request";
      case 10014: return "invalid volume";
      case 10015: return "invalid price";
      case 10016: return "invalid stops, too close to price";
      case 10017: return "trading disabled";
      case 10018: return "market closed";
      case 10019: return "not enough money";
      case 10020: return "price changed";
      case 10021: return "no quotes to process";
      case 10022: return "invalid expiration";
      case 10023: return "order state changed";
      case 10024: return "too many requests";
      case 10025: return "no changes in request";
      case 10026: return "server disabled algo trading";
      case 10027: return "terminal disabled algo trading";
      case 10028: return "request locked for processing";
      case 10029: return "order or position frozen";
      case 10030: return "unsupported filling mode";
      case 10031: return "no connection to server";
      case 10032: return "real accounts only";
      case 10033: return "pending order limit reached";
      case 10034: return "volume limit reached";
      case 10035: return "invalid or forbidden order type";
      case 10036: return "position already closed";
      case 10038: return "close volume exceeds position";
      case 10039: return "a close order already exists";
      case 10040: return "open position limit reached";
      case 10041: return "request rejected, order cancelled";
      case 10042: return "long positions only on this symbol";
      case 10043: return "short positions only on this symbol";
      case 10044: return "close only on this symbol";
      case 10045: return "FIFO rule, close the oldest position first";
      case 10046: return "hedging prohibited on this account";
      default:    return "code " + IntegerToString((int)code);
     }
  }

string BlockText(ENUM_BLOCK b)
  {
   switch(b)
     {
      case BLK_OK:           return "clear to trade";
      case BLK_DISABLED:     return "trading disabled by input";
      case BLK_TERMINAL:     return "algo trading off in terminal";
      case BLK_EXPERT:       return "algo trading off on account";
      case BLK_SYMBOL:       return "symbol not tradable";
      case BLK_MARKET:       return "market closed";
      case BLK_STALE:        return "quotes stale, no ticks";
      case BLK_SPREAD:       return "spread too wide";
      case BLK_SESSION:      return "outside session window";
      case BLK_ROLLOVER:     return "rollover window";
      case BLK_FRIDAY:       return "friday flatten";
      case BLK_FLIPCAP:      return "daily entry cap";
      case BLK_DAYLOSS:      return "daily loss limit";
      case BLK_DAYTARGET:    return "daily target reached";
      case BLK_EQUITY:       return "equity floor";
      case BLK_DRAWDOWN:     return "drawdown lock";
      case BLK_CONSEC:       return "consecutive loss limit";
      case BLK_INTERVAL:     return "entry interval";
      case BLK_DATA:         return "price or indicator data not ready";
      case BLK_ATR_LOW:      return "ATR below minimum";
      case BLK_ATR_SPREAD:   return "ATR too small against spread";
      case BLK_ER_LOW:       return "tape not efficient, chop";
      case BLK_SWING_MATH:   return "swing cannot cover trail plus cost";
      case BLK_NO_SIGNAL:    return "no breakout signal";
      case BLK_HOUR_PROFILE: return "hour pays negatively";
      case BLK_EDGE_HALT:    return "edge monitor halted trading";
      case BLK_CHOP:         return "chop cooldown";
      case BLK_VOLUME:       return "volume outside symbol limits";
      case BLK_MARGIN:       return "not enough free margin";
      case BLK_SEND:         return "last send failed";
      case BLK_NEWS_WINDOW:  return "outside the news window";
      default:               return "unknown";
     }
  }

void HitBlock(ENUM_BLOCK b)
  {
   if(b > BLK_OK && b < BLK_COUNT)
      g_blockHits[b]++;
   g_lastBlockTxt = BlockText(b);
  }

//==================================================================
// market clock
//==================================================================
datetime LastTickTime()
  {
   MqlTick t;
   if(SymbolInfoTick(_Symbol, t))
      return t.time;
   return 0;
  }

bool QuotesFresh()
  {
   if(InpStaleTickSecs <= 0)
      return true;
   datetime last = LastTickTime();
   if(last == 0)
      return false;
   return ((TimeCurrent() - last) <= InpStaleTickSecs);
  }

bool MarketOpenNow()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   ENUM_DAY_OF_WEEK dow = (ENUM_DAY_OF_WEEK)dt.day_of_week;
   int secs = dt.hour * 3600 + dt.min * 60 + dt.sec;
   bool known = false;
   datetime from = 0, to = 0;
   for(uint i = 0; i < 8; i++)
     {
      if(!SymbolInfoSessionTrade(_Symbol, dow, i, from, to))
         break;
      known = true;
      if(secs >= (int)from && secs <= (int)to)
         return true;
     }
   return (!known);
  }

bool InSessionWindow()
  {
   if(!InpUseSessionFilter)
      return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int h = dt.hour;
   if(InpSessionStartHour <= InpSessionEndHour)
      return (h >= InpSessionStartHour && h <= InpSessionEndHour);
   return (h >= InpSessionStartHour || h <= InpSessionEndHour);
  }

bool InRolloverWindow()
  {
   if(InpRolloverBlockMin <= 0)
      return false;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int m = dt.hour * 60 + dt.min;
   return (m < InpRolloverBlockMin || m >= (1440 - InpRolloverBlockMin));
  }

bool FridayFlattenTime()
  {
   if(InpFridayFlattenHour <= 0)
      return false;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return (dt.day_of_week == FRIDAY && dt.hour >= InpFridayFlattenHour);
  }

datetime DayStartOf(datetime when)
  {
   MqlDateTime dt;
   TimeToStruct(when, dt);
   dt.hour = 0;
   dt.min = 0;
   dt.sec = 0;
   return StructToTime(dt);
  }

int CurrentHour()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   return dt.hour;
  }

//==================================================================
// regime engine
//==================================================================
// Both remaining entry modes (breakout-only and breakout-plus-reverse) read
// the Donchian channel for their decision, so this is unconditionally true;
// kept as a named function since g_dataReady's readiness check and the
// panel's level drawing both call it and read better for it.
bool NeedsBreakoutData()
  {
   return true;
  }

double CostPerTrade()
  {
   double comm = (g_contract > 0.0) ? (InpCommissionPerLot / g_contract) : 0.0;
   return SpreadPrice() + 2.0 * g_slip + comm;
  }

double TrailDistance()
  {
   double d = g_trailFixed;
   if(InpTrailMode == TRAIL_ATR)
     {
      if(!g_dataReady || g_atr <= 0.0)
         return MathMax(g_atrTrailMin, g_tick);
      double mult = InpAtrTrailMult;
      if(InpAdaptTrail)
        {
         // an efficient tape earns room, a noisy one gets the floor
         double scale = 0.70 + 0.80 * MathMin(MathMax(g_er, 0.0), 1.0);
         mult = InpAtrTrailMult * scale;
        }
      d = g_atr * mult;
      if(g_atrTrailMax > 0.0 && d > g_atrTrailMax)
         d = g_atrTrailMax;
      if(g_atrTrailMin > 0.0 && d < g_atrTrailMin)
         d = g_atrTrailMin;
     }
   double floorDist = (double)g_stopsLevel * g_point;
   if(d < floorDist)
      d = floorDist;
   if(d < g_tick)
      d = g_tick;
   return d;
  }

double AtrToSpread()
  {
   double s = SpreadPrice();
   return (s > 0.0) ? (g_atr / s) : 999.0;
  }

void RefreshMarketState()
  {
   g_dataReady = false;
   g_cost = CostPerTrade();

   // ATR
   if(g_atrHandle != INVALID_HANDLE)
     {
      double buf[];
      ArraySetAsSeries(buf, false);
      if(CopyBuffer(g_atrHandle, 0, 0, 2, buf) >= 1)
         g_atr = buf[ArraySize(buf) - 1];
     }

   // Donchian channel from closed bars only
   int bars = MathMax(2, InpBreakoutBars);
   double hi[], lo[];
   ArraySetAsSeries(hi, false);
   ArraySetAsSeries(lo, false);
   bool chanOk = false;
   if(CopyHigh(_Symbol, PERIOD_CURRENT, 1, bars, hi) == bars
      && CopyLow(_Symbol, PERIOD_CURRENT, 1, bars, lo) == bars)
     {
      int hix = ArrayMaximum(hi, 0, bars);
      int lox = ArrayMinimum(lo, 0, bars);
      if(hix >= 0 && lox >= 0)
        {
         g_donHigh = hi[hix];
         g_donLow  = lo[lox];
         chanOk = (g_donHigh > g_donLow);
        }
     }

   // efficiency ratio, direction divided by path length
   bool erOk = !InpUseER;
   if(InpUseER)
     {
      int n = MathMax(3, InpErBars) + 1;
      double cl[];
      ArraySetAsSeries(cl, false);
      if(CopyClose(_Symbol, PERIOD_CURRENT, 1, n, cl) == n)
        {
         double path = 0.0;
         for(int i = 1; i < n; i++)
            path += MathAbs(cl[i] - cl[i - 1]);
         double travel = MathAbs(cl[n - 1] - cl[0]);
         g_er = (path > 0.0) ? (travel / path) : 0.0;
         erOk = true;
        }
     }

   double trail = TrailDistance();
   // Both remaining entry modes put the entry at the range edge, not at an
   // extreme, so only the exit hands back a trail per completed leg
   // (version 3.00's "always in market" mode charged two trails here; it
   // entered at an extreme and is gone as of 3.15, see header).
   g_giveback = 1.0;
   g_needSwing = (g_giveback * trail + g_cost) * MathMax(1.0, InpCostMargin);
   // This is a volatility-vs-required-cost-coverage check, not a measure of
   // how much room a breakout genuinely has to run - ATR can be large in a
   // violently mean-reverting market too. Treat "swing" here as "available
   // volatility", not "available trend".
   g_haveSwing = g_atr * MathMax(0.1, InpSwingAtrMult);

   g_dataReady = (g_atr > 0.0 && erOk && (chanOk || !NeedsBreakoutData()));
   g_lastBarTime = (datetime)SeriesInfoInteger(_Symbol, PERIOD_CURRENT, SERIES_LASTBAR_DATE);
  }

// +1 long, -1 short, 0 nothing
int BreakoutSignal()
  {
   if(!g_dataReady)
      return 0;
   double price = Bid();
   int sig = 0;
   if(price > g_donHigh + g_breakBuf)
      sig = 1;
   else
      if(price < g_donLow - g_breakBuf)
         sig = -1;
   if(sig == 0)
      return 0;

   // a break is only worth taking while it is new, price can sit outside the
   // channel for many bars and entering late buys the end of the move
   if(InpFreshBreakBars > 0)
     {
      double back = iClose(_Symbol, PERIOD_CURRENT, InpFreshBreakBars + 1);
      if(back > 0.0)
        {
         if(sig > 0 && back > g_donHigh)
            return 0;
         if(sig < 0 && back < g_donLow)
            return 0;
        }
     }
   return sig;
  }

//==================================================================
// news calendar
//==================================================================
// Uses MT5's built-in economic calendar rather than a guessed clock window,
// so it tracks the real NFP/CPI/FOMC release time for the actual date
// instead of assuming "first Friday" or a fixed hour. Refreshed once per
// day, not per tick.
//
// Known limitation: Strategy Tester's calendar replay is not fully
// reliable across every broker and build. If InpUseNewsFilter blocks every
// trade in a backtest, check the journal for "no calendar events found" -
// that means the tester has no calendar data for this range, not that the
// EA is broken. Confirm this filter on demo/live before trusting a
// backtest that used it.

bool NameMatchesFilter(const string name)
  {
   if(StringLen(InpNewsNameFilter) == 0)
      return true;
   string lower = name;
   StringToLower(lower);
   string parts[];
   int k = StringSplit(InpNewsNameFilter, ',', parts);
   for(int i = 0; i < k; i++)
     {
      string needle = parts[i];
      StringTrimLeft(needle);
      StringTrimRight(needle);
      StringToLower(needle);
      if(StringLen(needle) == 0)
         continue;
      if(StringFind(lower, needle) >= 0)
         return true;
     }
   return false;
  }

// Manual times are the real backup. They do not depend on any calendar
// feed being available, so they work identically in the tester and live.
// Cross-check dates on your own preferred source (ForexFactory, whatever),
// then type them here in SERVER time - the same clock TimeCurrent() uses,
// not your local time and not the event's home timezone.
void AddManualNewsTimes()
  {
   if(StringLen(InpNewsManualTimes) == 0)
      return;
   string parts[];
   int k = StringSplit(InpNewsManualTimes, ',', parts);
   datetime today = DayStartOf(TimeCurrent());
   for(int i = 0; i < k; i++)
     {
      string p = parts[i];
      StringTrimLeft(p);
      StringTrimRight(p);
      if(StringLen(p) == 0)
         continue;
      datetime t = StringToTime(p);
      if(t <= 0)
        {
         Warn("could not parse manual news time: '" + p + "', expected "
              "YYYY.MM.DD HH:MM");
         continue;
        }
      if(DayStartOf(t) != today)
         continue;               // only today's entries matter for the cache
      int sz = ArraySize(g_newsTimes);
      ArrayResize(g_newsTimes, sz + 1);
      ArrayResize(g_newsNames, sz + 1);
      g_newsTimes[sz] = t;
      g_newsNames[sz] = "manual";
      if(t >= TimeCurrent() && (g_nextNewsTime == 0 || t < g_nextNewsTime))
         g_nextNewsTime = t;
     }
  }

void RefreshNewsCalendar()
  {
   ArrayResize(g_newsTimes, 0);
   ArrayResize(g_newsNames, 0);
   g_nextNewsTime = 0;
   if(!InpUseNewsFilter)
      return;

   // manual entries go in first and survive even if the calendar API below
   // returns nothing at all
   AddManualNewsTimes();

   datetime dayStart = DayStartOf(TimeCurrent());
   datetime from = dayStart - 3600;             // small margin either side of
   datetime to   = dayStart + 90000;             // midnight for edge cases

   MqlCalendarValue values[];
   int got = CalendarValueHistory(values, from, to, NULL, InpNewsCurrency);
   if(got <= 0)
     {
      if(ArraySize(g_newsTimes) == 0)
         Warn("news filter on, no calendar events found for today "
              "(broker/tester may not provide calendar history) and no "
              "manual backup times cover today either");
      else
         Say("calendar returned nothing today, running on manual backup "
             "times only");
      return;
     }

   int kept = 0;
   for(int i = 0; i < got; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(values[i].event_id, ev))
         continue;
      if(InpNewsHighOnly && ev.importance != CALENDAR_IMPORTANCE_HIGH)
         continue;
      if(!NameMatchesFilter(ev.name))
         continue;

      datetime t = values[i].time + (datetime)(InpNewsOffsetMin * 60);
      int sz = ArraySize(g_newsTimes);
      ArrayResize(g_newsTimes, sz + 1);
      ArrayResize(g_newsNames, sz + 1);
      g_newsTimes[sz] = t;
      g_newsNames[sz] = ev.name;
      kept++;

      datetime now = TimeCurrent();
      if(t >= now && (g_nextNewsTime == 0 || t < g_nextNewsTime))
         g_nextNewsTime = t;
     }

   g_newsCacheDay = dayStart;
   int manualKept = ArraySize(g_newsTimes) - kept;
   if(kept == 0 && manualKept == 0)
      Warn("news filter on, calendar returned events but none matched "
           "the importance/name filter for today, and no manual times "
           "cover today either");
   else
      Say(StringFormat("news today: %d from calendar, %d from manual backup",
                       kept, manualKept));
   if(ArraySize(g_newsTimes) > 0)
      Say(StringFormat("clock check: server time now %s, first event today "
                       "%s (after offset). If that does not match the known "
                       "release time in your own timezone, adjust "
                       "InpNewsOffsetMin.",
                       TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES),
                       TimeToString(g_newsTimes[0], TIME_DATE | TIME_MINUTES)));
  }

bool InNewsWindow()
  {
   if(!InpUseNewsFilter)
      return true;
   datetime today = DayStartOf(TimeCurrent());
   if(g_newsCacheDay != today)
      RefreshNewsCalendar();

   datetime now = TimeCurrent();
   int n = ArraySize(g_newsTimes);
   for(int i = 0; i < n; i++)
     {
      datetime lo = g_newsTimes[i] - (datetime)(InpNewsPreMin * 60);
      datetime hi = g_newsTimes[i] + (datetime)(InpNewsPostMin * 60);
      if(now >= lo && now <= hi)
         return true;
     }
   return false;
  }

//==================================================================
// self measurement
//==================================================================
void BuildEdgeStats(bool force = false)
  {
   ulong now = GetTickCount64();
   if(!force && g_edgeStamp != 0 && (now - g_edgeStamp) < 5000)
      return;
   g_edgeStamp = now;

   int window = MathMax(5, InpEdgeWindow);
   int days = MathMax(3, InpProfileDays);
   datetime from = DayStartOf(TimeCurrent()) - (datetime)(days * 86400);

   for(int h = 0; h < 24; h++)
     {
      g_hourNet[h] = 0.0;
      g_hourCount[h] = 0;
     }
   g_edgeN = 0;
   g_edgeMean = 0.0;
   g_edgeSd = 0.0;
   g_edgeT = 0.0;
   if(!HistorySelect(from, TimeCurrent() + 60))
      return;

   double nets[];
   ArrayResize(nets, 0);
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic)
         continue;
      long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT
         && entry != DEAL_ENTRY_OUT_BY)
         continue;

      double net = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                   + HistoryDealGetDouble(ticket, DEAL_COMMISSION)
                   + HistoryDealGetDouble(ticket, DEAL_SWAP);
      datetime when = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      MqlDateTime dt;
      TimeToStruct(when, dt);
      if(dt.hour >= 0 && dt.hour < 24)
        {
         g_hourNet[dt.hour] += net;
         g_hourCount[dt.hour]++;
        }
      int k = ArraySize(nets);
      ArrayResize(nets, k + 1);
      nets[k] = net;
     }

   int n = ArraySize(nets);
   if(n == 0)
      return;

   // historical tail, informational only, used nowhere as a trading gate
   int histTail = 0;
   for(int i = n - 1; i >= 0; i--)
     {
      if(nets[i] < 0.0)
         histTail++;
      else
         break;
     }
   g_histLossTail = histTail;

   int take = MathMin(window, n);
   double sum = 0.0;
   for(int i = n - take; i < n; i++)
      sum += nets[i];
   g_edgeMean = sum / take;

   if(take > 1)
     {
      double sq = 0.0;
      for(int i = n - take; i < n; i++)
         sq += (nets[i] - g_edgeMean) * (nets[i] - g_edgeMean);
      g_edgeSd = MathSqrt(sq / (take - 1));
      if(g_edgeSd > 0.0)
         g_edgeT = g_edgeMean / (g_edgeSd / MathSqrt((double)take));
     }
   g_edgeN = take;

   if(InpUseEdgeMonitor && g_edgeN >= InpEdgeMinTrades
      && g_edgeMean < 0.0 && g_edgeT <= -MathAbs(InpEdgeTStat))
     {
      if(!g_edgeHalt)
         Warn(StringFormat("edge monitor halt: %d trades, mean %.2f, t %.2f",
                           g_edgeN, g_edgeMean, g_edgeT));
      g_edgeHalt = true;
      if(InpEdgeHaltDay)
        {
         g_dayBlocked = true;
         g_dayBlockWhy = "edge monitor";
        }
     }
  }

bool HourIsBad(int hour)
  {
   if(!InpUseHourProfile || hour < 0 || hour > 23)
      return false;
   if(g_hourCount[hour] < InpProfileMinTrades)
      return false;
   return (g_hourNet[hour] < 0.0);
  }

//==================================================================
// filling and trade layer
//==================================================================
// Forward declaration: OpenMarket() below needs the stop maths defined
// later in the file (the "stop maths" section) to price the initial SL
// before it sends the entry request.
double DesiredStopLevel(int dir, double extreme, bool firstStop);
void ResolveFilling()
  {
   long mode = 0;
   if(!SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE, mode))
      mode = 0;
   if((mode & SYMBOL_FILLING_FOK) != 0)
      g_fillDeal = ORDER_FILLING_FOK;
   else
      if((mode & SYMBOL_FILLING_IOC) != 0)
         g_fillDeal = ORDER_FILLING_IOC;
      else
         g_fillDeal = ORDER_FILLING_RETURN;
   g_fillPend = ORDER_FILLING_RETURN;
   g_fillTries = 0;
  }

bool NextFilling(bool pending)
  {
   g_fillTries++;
   if(g_fillTries > 3)
      return false;
   if(pending)
     {
      if(g_fillPend == ORDER_FILLING_RETURN)
         g_fillPend = ORDER_FILLING_IOC;
      else
         if(g_fillPend == ORDER_FILLING_IOC)
            g_fillPend = ORDER_FILLING_FOK;
         else
            return false;
      Warn("switching pending filling mode");
      return true;
     }
   if(g_fillDeal == ORDER_FILLING_FOK)
      g_fillDeal = ORDER_FILLING_IOC;
   else
      if(g_fillDeal == ORDER_FILLING_IOC)
         g_fillDeal = ORDER_FILLING_RETURN;
      else
         return false;
   Warn("switching deal filling mode");
   return true;
  }

bool RetryableCode(uint code)
  {
   return (code == 10004 || code == 10020 || code == 10021 || code == 10012
           || code == 10031 || code == 10024 || code == 10028 || code == 10029);
  }

void RecordSend(uint code, string comment)
  {
   g_lastRetcode = code;
   g_lastRetTxt = RetcodeText(code);
   if(StringLen(comment) > 0)
      g_lastRetTxt = g_lastRetTxt + " (" + comment + ")";
  }

bool Send(MqlTradeRequest &req, MqlTradeResult &res, bool pending)
  {
   if(InpDryRun)
     {
      Say(StringFormat("DRY RUN action=%d type=%d vol=%.2f price=%s sl=%s",
                       req.action, req.type, req.volume, F(req.price), F(req.sl)));
      RecordSend(10009, "dry run");
      return false;
     }

   for(int attempt = 0; attempt <= InpMaxRetries; attempt++)
     {
      ZeroMemory(res);
      if(req.action == TRADE_ACTION_DEAL)
        {
         req.type_filling = g_fillDeal;
         if(req.type == ORDER_TYPE_BUY)
            req.price = NormPrice(Ask());
         else
            if(req.type == ORDER_TYPE_SELL)
               req.price = NormPrice(Bid());
        }
      if(req.action == TRADE_ACTION_PENDING)
         req.type_filling = g_fillPend;

      bool sent = OrderSend(req, res);
      RecordSend(res.retcode, res.comment);

      if(sent && (res.retcode == 10009 || res.retcode == 10008 || res.retcode == 10010))
         return true;

      if(res.retcode == 10030 && NextFilling(pending))
         continue;

      if(res.retcode == 10019)
        {
         g_dayBlocked = true;
         g_dayBlockWhy = "not enough money";
         HitBlock(BLK_MARGIN);
         break;
        }
      if(res.retcode == 10018 || res.retcode == 10017
         || res.retcode == 10026 || res.retcode == 10027)
         break;
      if(!RetryableCode(res.retcode))
         break;
      Sleep(InpRetryWaitMs);
     }

   HitBlock(BLK_SEND);
   Warn(StringFormat("send failed action=%d type=%d price=%s vol=%.2f -> %s",
                     req.action, req.type, F(req.price), req.volume, g_lastRetTxt));
   return false;
  }

// Actual account-currency loss for 1.0 lot of the proposed trade, from the
// broker's own margin/contract/currency conversion via OrderCalcProfit
// rather than assuming price-distance x contract size is the loss - that
// assumption is wrong for some symbol/contract/currency combinations.
bool LossPerLot(int dir, double entry, double stop, double &lossPerLot)
  {
   lossPerLot = 0.0;
   double profit = 0.0;
   ENUM_ORDER_TYPE type = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcProfit(type, _Symbol, 1.0, entry, stop, profit))
      return false;
   lossPerLot = MathAbs(profit);
   return (lossPerLot > 0.0);
  }

// dir is the direction the sizing is for (+1 long, -1 short). Callers with
// no live signal (dashboard/preflight display) pass whichever side they
// have, or the current position side, since the two are near enough
// symmetric for an informational read-out.
double LotForTrade(int dir)
  {
   if(InpLotMode == LOT_FIXED)
      return NormVolume(InpLots);

   double trail = TrailDistance();
   if(trail <= 0.0)
      return NormVolume(InpLots);

   double entry = (dir > 0) ? Ask() : Bid();
   double stop  = (dir > 0) ? (entry - trail) : (entry + trail);
   double lossPerLot = 0.0;
   if(!LossPerLot(dir, entry, stop, lossPerLot) || lossPerLot <= 0.0)
      return NormVolume(InpLots);

   double risk = AccountInfoDouble(ACCOUNT_EQUITY) * MathMax(0.0, InpRiskPercent) / 100.0;
   double lots = risk / lossPerLot;
   if(InpMaxLots > 0.0 && lots > InpMaxLots)
      lots = InpMaxLots;

   // Floor to the broker's volume step so rounding can only reduce risk,
   // never increase it. If that floors below the broker minimum, the
   // requested risk cannot be expressed as a tradable size - skip the
   // trade rather than force the minimum lot and silently take on more
   // risk than InpRiskPercent asked for.
   if(g_volStep > 0.0)
      lots = MathFloor(lots / g_volStep) * g_volStep;
   if(lots < g_volMin)
      return 0.0;
   if(g_volMax > 0.0 && lots > g_volMax)
      lots = g_volMax;
   return NormalizeDouble(lots, 2);
  }

bool OpenMarket(int dir, double vol, string reason)
  {
   if(vol <= 0.0)
     {
      HitBlock(BLK_VOLUME);
      Warn("computed lot size is zero (risk too small for the broker's minimum "
           "volume), skipping entry rather than forcing the minimum lot");
      return false;
     }
   double v = NormVolume(vol);
   if(v <= 0.0 || v < g_volMin || v > g_volMax)
     {
      HitBlock(BLK_VOLUME);
      Warn(StringFormat("volume %.2f outside %.2f to %.2f", v, g_volMin, g_volMax));
      return false;
     }

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action    = TRADE_ACTION_DEAL;
   req.symbol    = _Symbol;
   req.volume    = v;
   req.type      = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   req.price     = NormPrice((dir > 0) ? Ask() : Bid());
   req.sl        = DesiredStopLevel(dir, req.price, true);
   req.deviation = g_deviation;
   req.magic     = InpMagic;
   req.comment   = "sar3";
   req.type_time = ORDER_TIME_GTC;

   double margin = 0.0;
   if(OrderCalcMargin(req.type, _Symbol, req.volume, req.price, margin))
     {
      if(margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
        {
         HitBlock(BLK_MARGIN);
         Warn(StringFormat("need %.2f margin, free %.2f", margin,
                           AccountInfoDouble(ACCOUNT_MARGIN_FREE)));
         return false;
        }
     }

   if(!Send(req, res, false))
      return false;

   g_lastEntryMs = GetTickCount64();
   g_lastReason = reason;
   g_statDirty = true;
   Say(StringFormat("%s %.2f at %s because %s", (dir > 0 ? "BUY" : "SELL"),
                    req.volume, F(res.price), reason));
   return true;
  }

bool ClosePositionTicket(ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return true;
   double vol = PositionGetDouble(POSITION_VOLUME);
   long type = PositionGetInteger(POSITION_TYPE);

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action    = TRADE_ACTION_DEAL;
   req.symbol    = _Symbol;
   req.position  = ticket;
   req.volume    = NormVolume(vol);
   req.type      = (type == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price     = NormPrice((type == POSITION_TYPE_BUY) ? Bid() : Ask());
   req.deviation = g_deviation;
   req.magic     = InpMagic;
   req.comment   = "sar3 close";

   bool ok = Send(req, res, false);
   if(ok)
      g_statDirty = true;
   return ok;
  }

bool PartialClose(ulong ticket, double volume)
  {
   if(!PositionSelectByTicket(ticket))
      return false;
   long type = PositionGetInteger(POSITION_TYPE);
   double vol = NormVolume(volume);
   if(vol <= 0.0)
      return false;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action    = TRADE_ACTION_DEAL;
   req.symbol    = _Symbol;
   req.position  = ticket;
   req.volume    = vol;
   req.type      = (type == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price     = NormPrice((type == POSITION_TYPE_BUY) ? Bid() : Ask());
   req.deviation = g_deviation;
   req.magic     = InpMagic;
   req.comment   = "sar3 trim";
   return Send(req, res, false);
  }

bool SetStops(ulong ticket, double sl, double tp)
  {
   if(!PositionSelectByTicket(ticket))
      return false;
   double curSl = PositionGetDouble(POSITION_SL);
   double curTp = PositionGetDouble(POSITION_TP);
   double wantSl = NormPrice(sl);
   double wantTp = (tp > 0.0) ? NormPrice(tp) : curTp;
   if(MathAbs(curSl - wantSl) < g_tick * 0.5 && MathAbs(curTp - wantTp) < g_tick * 0.5)
      return true;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action   = TRADE_ACTION_SLTP;
   req.symbol   = _Symbol;
   req.position = ticket;
   req.sl       = wantSl;
   req.tp       = wantTp;
   req.magic    = InpMagic;

   if(Send(req, res, false))
      return true;

   if(g_lastRetcode == 10016)
     {
      double extra = (double)(g_stopsLevel > 0 ? g_stopsLevel : 10) * g_point;
      long type = PositionGetInteger(POSITION_TYPE);
      req.sl = NormPrice((type == POSITION_TYPE_BUY) ? (wantSl - extra) : (wantSl + extra));
      Warn("widening stop by " + F(extra));
      ZeroMemory(res);
      return Send(req, res, false);
     }
   return false;
  }

bool PlacePendingStop(int dir, double price, double vol)
  {
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action     = TRADE_ACTION_PENDING;
   req.symbol     = _Symbol;
   req.volume     = NormVolume(vol);
   req.type       = (dir > 0) ? ORDER_TYPE_BUY_STOP : ORDER_TYPE_SELL_STOP;
   req.price      = NormPrice(price);
   req.deviation  = g_deviation;
   req.magic      = InpMagic;
   req.comment    = "sar3 reverse";
   req.type_time  = ORDER_TIME_GTC;
   req.expiration = 0;

   if(!Send(req, res, true))
     {
      if(g_lastRetcode != 10016)
         return false;
      double extra = (double)(g_stopsLevel > 0 ? g_stopsLevel : 10) * g_point;
      req.price = NormPrice((dir > 0) ? (price + extra) : (price - extra));
      ZeroMemory(res);
      if(!Send(req, res, true))
         return false;
     }
   g_pendTicket = res.order;
   return true;
  }

bool ModifyPendingStop(ulong ticket, double price)
  {
   if(!OrderSelect(ticket))
      return false;
   if(MathAbs(OrderGetDouble(ORDER_PRICE_OPEN) - price) < g_tick * 0.5)
      return true;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action     = TRADE_ACTION_MODIFY;
   req.symbol     = _Symbol;
   req.order      = ticket;
   req.price      = NormPrice(price);
   req.type_time  = ORDER_TIME_GTC;
   req.expiration = 0;
   return Send(req, res, true);
  }

bool RemoveOrderTicket(ulong ticket)
  {
   if(!OrderSelect(ticket))
      return true;
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action = TRADE_ACTION_REMOVE;
   req.order  = ticket;
   return Send(req, res, true);
  }

bool CloseByOpposite(ulong ticket, ulong other)
  {
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action      = TRADE_ACTION_CLOSE_BY;
   req.symbol      = _Symbol;
   req.position    = ticket;
   req.position_by = other;
   req.magic       = InpMagic;
   return Send(req, res, false);
  }

//==================================================================
// book
//==================================================================
void FindOurPositions(ulong &tickets[], int &count)
  {
   count = 0;
   ArrayResize(tickets, 0);
   g_foreignPos = false;
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
        {
         g_foreignPos = true;
         continue;
        }
      ArrayResize(tickets, count + 1);
      tickets[count] = ticket;
      count++;
     }
  }

ulong FindOurPendingStop()
  {
   int total = OrdersTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0)
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      long type = OrderGetInteger(ORDER_TYPE);
      if(type == ORDER_TYPE_BUY_STOP || type == ORDER_TYPE_SELL_STOP)
         return ticket;
     }
   return 0;
  }

void NetOutHedge(ulong &tickets[], int count)
  {
   if(count < 2)
      return;
   ulong newest = 0;
   datetime newestTime = 0;
   for(int i = 0; i < count; i++)
     {
      if(!PositionSelectByTicket(tickets[i]))
         continue;
      datetime t = (datetime)PositionGetInteger(POSITION_TIME);
      if(t >= newestTime)
        {
         newestTime = t;
         newest = tickets[i];
        }
     }
   if(newest == 0 || !PositionSelectByTicket(newest))
      return;
   long newestType = PositionGetInteger(POSITION_TYPE);
   for(int i = 0; i < count; i++)
     {
      if(tickets[i] == newest || !PositionSelectByTicket(tickets[i]))
         continue;
      if(PositionGetInteger(POSITION_TYPE) != newestType)
        {
         if(!CloseByOpposite(tickets[i], newest))
            ClosePositionTicket(tickets[i]);
        }
      else
         ClosePositionTicket(tickets[i]);
     }
  }

void NormalizeExposure(double target)
  {
   ulong tickets[];
   int count = 0;
   FindOurPositions(tickets, count);
   if(count != 1 || !PositionSelectByTicket(tickets[0]))
      return;
   double vol = PositionGetDouble(POSITION_VOLUME);
   double tol = (g_volStep > 0.0) ? g_volStep * 0.5 : 0.001;
   if(vol > target + tol)
     {
      Warn(StringFormat("exposure %.2f above %.2f, trimming", vol, target));
      PartialClose(tickets[0], vol - target);
     }
  }

//==================================================================
// stop maths
//==================================================================
double MinStopDistance()
  {
   double dist = (double)g_stopsLevel * g_point;
   double spread = SpreadPrice();
   if(dist < spread)
      dist = spread;
   if(dist < g_tick)
      dist = g_tick;
   return dist;
  }

double DesiredStopLevel(int dir, double extreme, bool firstStop)
  {
   double dist = TrailDistance();
   if(firstStop && g_initStop > 0.0)
      dist = g_initStop;
   double level = (dir > 0) ? (extreme - dist) : (extreme + dist);

   // breakeven lock once the trade has paid for itself
   if(g_beAt > 0.0 && g_posOpen > 0.0)
     {
      double profit = (dir > 0) ? (Bid() - g_posOpen) : (g_posOpen - Bid());
      if(profit >= g_beAt)
        {
         double be = (dir > 0) ? (g_posOpen + g_cost) : (g_posOpen - g_cost);
         if(dir > 0 && be > level)
            level = be;
         if(dir < 0 && be < level)
            level = be;
        }
     }

   double guard = MinStopDistance();
   if(dir > 0)
     {
      double maxLevel = Bid() - guard;
      if(level > maxLevel)
         level = maxLevel;
     }
   else
     {
      double minLevel = Ask() + guard;
      if(level < minLevel)
         level = minLevel;
     }
   return NormPrice(level);
  }

bool InsideFreezeZone(double level)
  {
   if(g_freezeLevel <= 0)
      return false;
   double freeze = (double)g_freezeLevel * g_point;
   return (MathAbs(Bid() - level) < freeze || MathAbs(Ask() - level) < freeze);
  }

//==================================================================
// day figures and history table
//==================================================================
double DailyClosedProfit()
  {
   if(!HistorySelect(DayStartOf(TimeCurrent()), TimeCurrent() + 60))
      return g_dayPL;
   double total = 0.0;
   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic)
         continue;
      long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT
         && entry != DEAL_ENTRY_OUT_BY)
         continue;
      total += HistoryDealGetDouble(ticket, DEAL_PROFIT);
      total += HistoryDealGetDouble(ticket, DEAL_SWAP);
      total += HistoryDealGetDouble(ticket, DEAL_COMMISSION);
     }
   return total;
  }

double DayProfit(bool force = false)
  {
   ulong now = GetTickCount64();
   if(force || g_dayPLStamp == 0 || (now - g_dayPLStamp) > 2000)
     {
      g_dayPL = DailyClosedProfit();
      g_dayPLStamp = now;
     }
   return g_dayPL;
  }

// Live consecutive loss tracker, today only. Fed the net result of the trade
// that just closed (positive net = win, resets the streak; negative or zero
// net = loss, extends it). Reset to zero every RollDay, so a bad run on one
// day can never lock the EA out of a later day, and a single win clears it
// immediately rather than needing history replay to catch up.
void UpdateConsecLosses(double closedTradeNet)
  {
   if(closedTradeNet > 0.0)
      g_consecLosses = 0;
   else
      g_consecLosses++;
  }

void ClearDayStat(DayStat &d)
  {
   d.day = 0;
   d.flips = 0;
   d.wins = 0;
   d.losses = 0;
   d.net = 0.0;
   d.grossWin = 0.0;
   d.grossLoss = 0.0;
   d.best = 0.0;
   d.worst = 0.0;
   d.costs = 0.0;
  }

void BuildStats(bool force = false)
  {
   ulong now = GetTickCount64();
   if(!force && !g_statDirty && g_statStamp != 0 && (now - g_statStamp) < 5000)
      return;
   g_statStamp = now;
   g_statDirty = false;

   int days = MathMax(1, MathMin(InpHistoryDays, 31));
   ArrayResize(g_days, days);
   datetime today = DayStartOf(TimeCurrent());
   for(int i = 0; i < days; i++)
     {
      ClearDayStat(g_days[i]);
      g_days[i].day = today - (datetime)((days - 1 - i) * 86400);
     }
   ClearDayStat(g_total);

   datetime from = g_days[0].day;
   if(!HistorySelect(from, TimeCurrent() + 60))
      return;

   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic)
         continue;
      long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT
         && entry != DEAL_ENTRY_OUT_BY)
         continue;

      datetime when = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      int idx = (int)((DayStartOf(when) - from) / 86400);
      if(idx < 0 || idx >= days)
         continue;

      double comm = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      double swap = HistoryDealGetDouble(ticket, DEAL_SWAP);
      double net  = HistoryDealGetDouble(ticket, DEAL_PROFIT) + comm + swap;

      g_days[idx].flips++;
      g_days[idx].net += net;
      g_days[idx].costs += comm + swap;
      if(net >= 0.0)
        {
         g_days[idx].wins++;
         g_days[idx].grossWin += net;
        }
      else
        {
         g_days[idx].losses++;
         g_days[idx].grossLoss += -net;
        }
      if(net > g_days[idx].best)
         g_days[idx].best = net;
      if(net < g_days[idx].worst)
         g_days[idx].worst = net;

      g_total.flips++;
      g_total.net += net;
      g_total.costs += comm + swap;
      if(net >= 0.0)
        {
         g_total.wins++;
         g_total.grossWin += net;
        }
      else
        {
         g_total.losses++;
         g_total.grossLoss += -net;
        }
      if(net > g_total.best)
         g_total.best = net;
      if(net < g_total.worst)
         g_total.worst = net;
     }
  }

double WinRate(const DayStat &d)
  {
   int n = d.wins + d.losses;
   return (n > 0) ? (100.0 * d.wins / n) : 0.0;
  }

double ProfitFactor(const DayStat &d)
  {
   return (d.grossLoss > 0.0) ? (d.grossWin / d.grossLoss) : 0.0;
  }

//==================================================================
// csv log
//==================================================================
void WriteLogHeaderIfNeeded()
  {
   if(!InpWriteCsvLog || FileIsExist(g_logFile))
      return;
   int h = FileOpen(g_logFile, FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
   if(h == INVALID_HANDLE)
     {
      Warn("cannot create " + g_logFile + " error " + IntegerToString(GetLastError()));
      return;
     }
   FileWrite(h, "time", "tag", "reason", "dir", "lots", "entry", "exit", "extreme",
             "trail", "spread", "atr", "er", "cost", "need_swing", "have_swing",
             "flips_today", "day_net", "equity");
   FileClose(h);
  }

void LogFill(string tag, int dir, double entry, double exitPrice, double extreme)
  {
   if(!InpWriteCsvLog)
      return;
   int h = FileOpen(g_logFile, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
   if(h == INVALID_HANDLE)
      return;
   FileSeek(h, 0, SEEK_END);
   FileWrite(h,
             TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS),
             tag, g_lastReason,
             (dir > 0 ? "buy" : (dir < 0 ? "sell" : "flat")),
             DoubleToString(g_posVol, 2),
             F(entry), F(exitPrice), F(extreme),
             F(TrailDistance()), F(SpreadPrice()), F(g_atr),
             DoubleToString(g_er, 3), F(g_cost), F(g_needSwing), F(g_haveSwing),
             IntegerToString(g_flipsToday),
             DoubleToString(DayProfit(true), 2),
             DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY), 2));
   FileClose(h);
  }

//==================================================================
// chop guard
//==================================================================
void RegisterFlip()
  {
   int n = ArraySize(g_flipTimes);
   ArrayResize(g_flipTimes, n + 1);
   g_flipTimes[n] = TimeCurrent();
   if(n + 1 > 200)
     {
      int keep = ArraySize(g_flipTimes) - 100;
      for(int i = 0; i < keep; i++)
         g_flipTimes[i] = g_flipTimes[i + 100];
      ArrayResize(g_flipTimes, keep);
     }

   if(!InpUseChopGuard || InpChopWindowMin <= 0)
      return;
   datetime cut = TimeCurrent() - (datetime)(InpChopWindowMin * 60);
   int recent = 0;
   for(int i = ArraySize(g_flipTimes) - 1; i >= 0; i--)
     {
      if(g_flipTimes[i] >= cut)
         recent++;
      else
         break;
     }
   if(recent >= InpMaxFlipsInWindow)
     {
      g_chopUntil = TimeCurrent() + (datetime)(InpChopCooldownMin * 60);
      Warn(StringFormat("%d entries in %d minutes, cooling off until %s", recent,
                        InpChopWindowMin, TimeToString(g_chopUntil, TIME_MINUTES)));
     }
  }

int FlipsInWindow()
  {
   if(InpChopWindowMin <= 0)
      return 0;
   datetime cut = TimeCurrent() - (datetime)(InpChopWindowMin * 60);
   int recent = 0;
   for(int i = ArraySize(g_flipTimes) - 1; i >= 0; i--)
     {
      if(g_flipTimes[i] >= cut)
         recent++;
      else
         break;
     }
   return recent;
  }

//==================================================================
// guards
//==================================================================
// Equity peak (drawdown lock) and today's starting equity (daily loss cap)
// live in terminal global variables, keyed to this symbol and magic so
// multiple chart instances cannot collide, and survive a terminal or EA
// restart that would otherwise silently reset either guard mid drawdown or
// mid trading-day.
string GV_EquityPeak()   { return StringFormat("SAR3_%s_%I64u_peak", _Symbol, InpMagic); }
string GV_DayStartEq()   { return StringFormat("SAR3_%s_%I64u_daystart_eq", _Symbol, InpMagic); }
string GV_DayStartDay()  { return StringFormat("SAR3_%s_%I64u_daystart_day", _Symbol, InpMagic); }

void RollDay()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(dt.day_of_year == g_dayOfYear)
      return;
   g_dayOfYear = dt.day_of_year;
   g_flipsToday = 0;
   g_dayBlocked = false;
   g_dayBlockWhy = "";
   g_edgeHalt = false;
   g_chopUntil = 0;
   g_consecLosses = 0;      // yesterday's losing streak does not carry over
   RefreshNewsCalendar();    // pull today's qualifying release times, once
   g_statDirty = true;
   g_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   GlobalVariableSet(GV_DayStartEq(), g_dayStartEquity);
   GlobalVariableSet(GV_DayStartDay(), (double)DayStartOf(TimeCurrent()));
   ArrayFree(g_flipTimes);
   ArrayInitialize(g_blockHits, 0);
   Say("new trading day, counters reset");
  }

// checks that apply to any new position, signal aside
ENUM_BLOCK BaseBlock()
  {
   if(!InpEnableTrading)
      return BLK_DISABLED;
   if(g_dayBlocked)
     {
      if(g_dayBlockWhy == "daily loss limit")
         return BLK_DAYLOSS;
      if(g_dayBlockWhy == "daily target reached")
         return BLK_DAYTARGET;
      if(g_dayBlockWhy == "daily entry cap")
         return BLK_FLIPCAP;
      if(g_dayBlockWhy == "equity floor")
         return BLK_EQUITY;
      if(g_dayBlockWhy == "drawdown lock")
         return BLK_DRAWDOWN;
      if(g_dayBlockWhy == "consecutive losses")
         return BLK_CONSEC;
      if(g_dayBlockWhy == "edge monitor")
         return BLK_EDGE_HALT;
      return BLK_SEND;
     }
   if(g_edgeHalt)
      return BLK_EDGE_HALT;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
      return BLK_TERMINAL;
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT) || !AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))
      return BLK_EXPERT;

   long tradeMode = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_MODE);
   if(tradeMode != SYMBOL_TRADE_MODE_FULL && tradeMode != SYMBOL_TRADE_MODE_LONGONLY
      && tradeMode != SYMBOL_TRADE_MODE_SHORTONLY)
      return BLK_SYMBOL;
   if(!MarketOpenNow())
      return BLK_MARKET;
   if(!QuotesFresh() || Bid() <= 0.0 || Ask() <= 0.0)
      return BLK_STALE;
   if(!g_dataReady)
      return BLK_DATA;

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(InpMinEquityUSD > 0.0 && equity < InpMinEquityUSD)
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "equity floor";
      return BLK_EQUITY;
     }
   if(InpEquityDDLockPct > 0.0 && g_equityPeak > 0.0
      && equity < g_equityPeak * (1.0 - InpEquityDDLockPct / 100.0))
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "drawdown lock";
      return BLK_DRAWDOWN;
     }
   if(InpMaxConsecLosses > 0 && g_consecLosses >= InpMaxConsecLosses)
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "consecutive losses";
      return BLK_CONSEC;
     }
   if(InpUseSpreadFilter && g_maxSpread > 0.0 && SpreadPrice() > g_maxSpread)
      return BLK_SPREAD;
   // during a news window the ordinary spread filter may be off, but spread
   // still spikes hard at the release itself, so cap it separately here
   if(InpUseNewsFilter && InpNewsWidenSpread && SpreadPrice() > InpNewsMaxSpread)
      return BLK_SPREAD;
   if(InpUseNewsFilter && !InNewsWindow())
      return BLK_NEWS_WINDOW;
   if(!InSessionWindow())
      return BLK_SESSION;
   if(InRolloverWindow())
      return BLK_ROLLOVER;
   if(FridayFlattenTime())
      return BLK_FRIDAY;
   if(InpMaxFlipsPerDay > 0 && g_flipsToday >= InpMaxFlipsPerDay)
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "daily entry cap";
      return BLK_FLIPCAP;
     }

   double dayPL = DayProfit();
   if(InpMaxDailyLossUSD > 0.0 && dayPL <= -MathAbs(InpMaxDailyLossUSD))
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "daily loss limit";
      return BLK_DAYLOSS;
     }
   // Measured against equity (closed + floating), not just closed deals, so
   // an open loser that has not been stopped out yet still counts toward
   // the day's loss budget instead of being invisible until it closes.
   if(InpMaxDailyLossPct > 0.0 && g_dayStartEquity > 0.0
      && (equity - g_dayStartEquity) <= -g_dayStartEquity * InpMaxDailyLossPct / 100.0)
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "daily loss limit";
      return BLK_DAYLOSS;
     }
   if(InpMaxDailyProfitUSD > 0.0 && dayPL >= MathAbs(InpMaxDailyProfitUSD))
     {
      g_dayBlocked = true;
      g_dayBlockWhy = "daily target reached";
      return BLK_DAYTARGET;
     }
   if(InpUseChopGuard && g_chopUntil > 0 && TimeCurrent() < g_chopUntil)
      return BLK_CHOP;

   if(InpUseMinAtr && g_atr < g_atrMin)
      return BLK_ATR_LOW;
   if(InpUseAtrSpread && AtrToSpread() < InpMinAtrToSpread)
      return BLK_ATR_SPREAD;
   if(InpUseER && g_er < InpMinER)
      return BLK_ER_LOW;
   if(InpUseSwingGate && g_haveSwing < g_needSwing)
      return BLK_SWING_MATH;
   if(HourIsBad(CurrentHour()))
      return BLK_HOUR_PROFILE;

   if(InpMinFlipIntervalMs > 0 && g_lastEntryMs > 0 && !MQLInfoInteger(MQL_TESTER)
      && (GetTickCount64() - g_lastEntryMs) < (ulong)InpMinFlipIntervalMs)
      return BLK_INTERVAL;

   return BLK_OK;
  }

//==================================================================
// position lifecycle
//==================================================================
// Reconstructs the favorable extreme reached since the position opened from
// the symbol's own price history, rather than only from entry price vs. the
// current tick. Without this, a terminal restart mid-trade forgets how far
// price had already run and can hand back trail distance it already earned.
// Falls back to entry-vs-current when history for the range is unavailable.
double ExtremeSinceOpen(int dir, double openPrice, datetime openTime)
  {
   double fallback = (dir > 0) ? MathMax(openPrice, Bid()) : MathMin(openPrice, Ask());
   if(openTime <= 0)
      return fallback;

   double best = openPrice;
   if(dir > 0)
     {
      double hi[];
      ArraySetAsSeries(hi, false);
      int got = CopyHigh(_Symbol, PERIOD_CURRENT, openTime, TimeCurrent(), hi);
      if(got <= 0)
         return fallback;
      int idx = ArrayMaximum(hi, 0, got);
      if(idx >= 0 && hi[idx] > best)
         best = hi[idx];
      return MathMax(best, Bid());
     }

   double lo[];
   ArraySetAsSeries(lo, false);
   int got = CopyLow(_Symbol, PERIOD_CURRENT, openTime, TimeCurrent(), lo);
   if(got <= 0)
      return fallback;
   int idx = ArrayMinimum(lo, 0, got);
   if(idx >= 0 && lo[idx] < best)
      best = lo[idx];
   return MathMin(best, Ask());
  }

void AdoptPosition(ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return;
   g_posTicket = ticket;
   g_posDir  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
   g_posOpen = PositionGetDouble(POSITION_PRICE_OPEN);
   g_posVol  = PositionGetDouble(POSITION_VOLUME);
   g_posTime = (datetime)PositionGetInteger(POSITION_TIME);
   g_extreme = ExtremeSinceOpen(g_posDir, g_posOpen, g_posTime);
   double sl = PositionGetDouble(POSITION_SL);
   g_stopLevel = (sl > 0.0) ? sl : 0.0;
  }

void ForgetPosition()
  {
   g_posTicket = 0;
   g_posDir = 0;
   g_posOpen = 0.0;
   g_posVol = 0.0;
   g_extreme = 0.0;
   g_stopLevel = 0.0;
   g_posTime = 0;
   g_exitTime = TimeCurrent();
  }

void UpdateExtreme()
  {
   if(g_posDir > 0)
     {
      double b = Bid();
      if(b > g_extreme)
         g_extreme = b;
     }
   else
      if(g_posDir < 0)
        {
         double a = Ask();
         if(a < g_extreme || g_extreme <= 0.0)
            g_extreme = a;
        }
  }

double TakeProfitLevel(int dir, double open)
  {
   if(g_tp <= 0.0)
      return 0.0;
   return NormPrice((dir > 0) ? (open + g_tp) : (open - g_tp));
  }

void ManageStopLoss()
  {
   if(!PositionSelectByTicket(g_posTicket))
      return;
   double current = PositionGetDouble(POSITION_SL);
   bool first = (current <= 0.0);
   double wanted = DesiredStopLevel(g_posDir, g_extreme, first);
   double step = MathMax(g_step, 0.0);

   bool improves = first;
   if(!first)
      improves = (g_posDir > 0) ? (wanted > current + step) : (wanted < current - step);
   if(!improves || InsideFreezeZone(wanted))
      return;

   if(SetStops(g_posTicket, wanted, TakeProfitLevel(g_posDir, g_posOpen)))
     {
      g_stopLevel = wanted;
      Say("stop to " + F(wanted) + " extreme " + F(g_extreme));
     }
  }

// the pending order is an extra, the stop loss always stays in place
void ManagePending()
  {
   ManageStopLoss();
   if(InpEntryMode == ENTRY_BREAKOUT)
      return;      // no automatic reversal in pure breakout mode

   double wanted = DesiredStopLevel(g_posDir, g_extreme, false);
   if(g_pendTicket == 0)
     {
      if(BaseBlock() != BLK_OK || InsideFreezeZone(wanted))
         return;
      // Sized the same as any other entry, not doubled: a stop-and-reverse
      // should carry the same risk as a fresh signal, never twice as much.
      double vol = LotForTrade(-g_posDir);
      if(vol <= 0.0 || vol > g_volMax)
         return;
      PlacePendingStop(-g_posDir, wanted, vol);
      return;
     }
   if(!OrderSelect(g_pendTicket))
     {
      g_pendTicket = 0;
      return;
     }
   double old = OrderGetDouble(ORDER_PRICE_OPEN);
   double step = MathMax(g_step, 0.0);
   bool improves = (g_posDir > 0) ? (wanted > old + step) : (wanted < old - step);
   if(improves && !InsideFreezeZone(wanted))
      ModifyPendingStop(g_pendTicket, wanted);
  }

void CheckTimeStop()
  {
   if(InpTimeStopMin <= 0 || g_posTicket == 0 || g_posTime == 0)
      return;
   if((TimeCurrent() - g_posTime) < InpTimeStopMin * 60)
      return;
   if(!PositionSelectByTicket(g_posTicket))
      return;
   double profit = (g_posDir > 0) ? (Bid() - g_posOpen) : (g_posOpen - Bid());
   if(profit > g_cost)
      return;
   Say(StringFormat("time stop after %d minutes with no progress", InpTimeStopMin));
   ClosePositionTicket(g_posTicket);
  }

void FlattenAll(string why)
  {
   ulong tickets[];
   int count = 0;
   FindOurPositions(tickets, count);
   for(int i = 0; i < count; i++)
      ClosePositionTicket(tickets[i]);
   ulong pending = FindOurPendingStop();
   if(pending != 0)
      RemoveOrderTicket(pending);
   g_pendTicket = 0;
   if(g_posTicket != 0)
     {
      LogFill("flatten", g_posDir, g_posOpen, (g_posDir > 0 ? Bid() : Ask()), g_extreme);
      ForgetPosition();
     }
   g_wantDir = 0;
   Say("flattened: " + why);
  }

//==================================================================
// the entry decision
//==================================================================
// returns +1, -1 or 0 and fills the reason
int DecideEntry(string &reason)
  {
   reason = "";
   int signal = BreakoutSignal();

   if(InpEntryMode == ENTRY_BREAK_REVERSE && g_wantDir != 0)
     {
      if(signal == g_wantDir)
        {
         reason = StringFormat("reverse confirmed by breakout, ER %.2f", g_er);
         return g_wantDir;
        }
      // the reverse has to earn it, otherwise stay flat
      g_wantDir = 0;
     }

   if(signal == 0)
      return 0;

   if(InpNewBarOnly && g_lastBarTime == g_decidedBar)
      return 0;

   reason = StringFormat("%s of %d bar range, ER %.2f, ATR %s, swing %s vs need %s",
                         (signal > 0 ? "upside break" : "downside break"),
                         InpBreakoutBars, g_er, F(g_atr), F(g_haveSwing), F(g_needSwing));
   return signal;
  }

//==================================================================
// dashboard
//==================================================================
void SetLabel(string name, int x, int y, string text, color clr, int size)
  {
   string full = PANEL_PFX + name;
   if(ObjectFind(0, full) < 0)
     {
      ObjectCreate(0, full, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, full, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, full, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, full, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, full, OBJPROP_BACK, false);
     }
   ObjectSetInteger(0, full, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, full, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, full, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, full, OBJPROP_FONTSIZE, size);
   ObjectSetString(0, full, OBJPROP_FONT, InpPanelFont);
   ObjectSetString(0, full, OBJPROP_TEXT, text);
  }

void BuildPanelFrame(int lines)
  {
   string bg = PANEL_PFX + "bg";
   int width = 420 + 14 * InpPanelFontSize;
   int height = lines * (InpPanelFontSize + 6) + 20;
   if(ObjectFind(0, bg) < 0)
     {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, bg, OBJPROP_BACK, false);
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_WIDTH, 1);
     }
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpPanelX - 8);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpPanelY - 8);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, InpPanelBg);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, InpPanelEdge);
   g_panelBuilt = true;
  }

string TopBlockers()
  {
   int b1 = -1, b2 = -1;
   for(int i = 1; i < BLK_COUNT; i++)
     {
      if(b1 < 0 || g_blockHits[i] > g_blockHits[b1])
        {
         b2 = b1;
         b1 = i;
        }
      else
         if(b2 < 0 || g_blockHits[i] > g_blockHits[b2])
            b2 = i;
     }
   string s = "none";
   if(b1 >= 0 && g_blockHits[b1] > 0)
      s = StringFormat("%s x%d", BlockText((ENUM_BLOCK)b1), g_blockHits[b1]);
   if(b2 >= 0 && g_blockHits[b2] > 0)
      s = s + StringFormat("   %s x%d", BlockText((ENUM_BLOCK)b2), g_blockHits[b2]);
   return s;
  }

void DrawLevels()
  {
   string sl = PANEL_PFX + "exit";
   string hi = PANEL_PFX + "donhi";
   string lo = PANEL_PFX + "donlo";
   if(!InpDrawLevels)
     {
      ObjectDelete(0, sl);
      ObjectDelete(0, hi);
      ObjectDelete(0, lo);
      return;
     }

   if(g_stopLevel > 0.0 && g_posDir != 0)
     {
      if(ObjectFind(0, sl) < 0)
        {
         ObjectCreate(0, sl, OBJ_HLINE, 0, 0, g_stopLevel);
         ObjectSetInteger(0, sl, OBJPROP_STYLE, STYLE_SOLID);
         ObjectSetInteger(0, sl, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, sl, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, sl, OBJPROP_HIDDEN, true);
        }
      ObjectSetInteger(0, sl, OBJPROP_COLOR, (g_posDir > 0 ? InpPanelDown : InpPanelUp));
      ObjectSetDouble(0, sl, OBJPROP_PRICE, g_stopLevel);
     }
   else
      ObjectDelete(0, sl);

   if(g_dataReady && NeedsBreakoutData())
     {
      if(ObjectFind(0, hi) < 0)
        {
         ObjectCreate(0, hi, OBJ_HLINE, 0, 0, g_donHigh);
         ObjectSetInteger(0, hi, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, hi, OBJPROP_COLOR, InpPanelAccent);
         ObjectSetInteger(0, hi, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, hi, OBJPROP_HIDDEN, true);
        }
      ObjectSetDouble(0, hi, OBJPROP_PRICE, g_donHigh + g_breakBuf);
      if(ObjectFind(0, lo) < 0)
        {
         ObjectCreate(0, lo, OBJ_HLINE, 0, 0, g_donLow);
         ObjectSetInteger(0, lo, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, lo, OBJPROP_COLOR, InpPanelAccent);
         ObjectSetInteger(0, lo, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, lo, OBJPROP_HIDDEN, true);
        }
      ObjectSetDouble(0, lo, OBJPROP_PRICE, g_donLow - g_breakBuf);
     }
  }

void DrawHourMap(int x, int y)
  {
   if(!InpShowHourMap)
      return;
   int cell = InpPanelFontSize + 4;
   int now = CurrentHour();
   for(int h = 0; h < 24; h++)
     {
      string txt = ".";
      color c = InpPanelDim;
      if(g_hourCount[h] > 0)
        {
         txt = (g_hourNet[h] >= 0.0) ? "+" : "-";
         c = (g_hourNet[h] >= 0.0) ? InpPanelUp : InpPanelDown;
         if(HourIsBad(h))
            txt = "x";
        }
      if(h == now)
         c = (g_hourCount[h] > 0 ? c : InpPanelAccent);
      SetLabel("hr" + IntegerToString(h), x + h * cell, y, txt, c, InpPanelFontSize);
     }
  }

void DrawPanel(ENUM_BLOCK block)
  {
   if(!InpShowPanel)
      return;
   ulong now = GetTickCount64();
   if(g_panelStamp != 0 && (now - g_panelStamp) < 500)
      return;
   g_panelStamp = now;

   BuildStats();
   int days = ArraySize(g_days);
   int lines = 23 + days + (InpUseNewsFilter ? 1 : 0);
   if(!g_panelBuilt)
      BuildPanelFrame(lines);

   int step = InpPanelFontSize + 6;
   int x = InpPanelX, y = InpPanelY, row = 0, fs = InpPanelFontSize;

   double floating = 0.0;
   if(g_posTicket != 0 && PositionSelectByTicket(g_posTicket))
      floating = PositionGetDouble(POSITION_PROFIT);

   string state = "FLAT";
   color stateClr = InpPanelDim;
   if(g_posDir != 0)
     {
      state = StringFormat("%s %.2f @ %s", (g_posDir > 0 ? "LONG " : "SHORT"),
                           g_posVol, F(g_posOpen));
      stateClr = (g_posDir > 0) ? InpPanelUp : InpPanelDown;
     }

   SetLabel("l0", x, y, StringFormat("SAR ADAPTIVE REVERSE  v3.15    %s  %s", _Symbol,
                                     EnumToString((ENUM_TIMEFRAMES)Period())),
            InpPanelAccent, fs + 1);
   row = 1;

   SetLabel("l1", x, y + step * row,
            StringFormat("%-10s %s   %s   %s   magic %I64u", "SETUP",
                         (g_hedging ? "hedging" : "netting"),
                         (InpEntryMode == ENTRY_BREAKOUT ? "breakout only" : "breakout + reverse"),
                         (InpLotMode == LOT_FIXED ? "fixed lots" : "risk percent"),
                         InpMagic), InpPanelDim, fs);
   row++;
   SetLabel("l2", x, y + step * row, "------------------------------------------------------------",
            InpPanelEdge, fs);
   row++;

   SetLabel("l3", x, y + step * row, StringFormat("%-10s %s", "STATE", state), stateClr, fs);
   row++;
   SetLabel("l4", x, y + step * row,
            StringFormat("%-10s extreme %s   exit %s   open %s", "TRADE",
                         (g_posDir == 0 ? "-" : F(g_extreme)),
                         (g_stopLevel <= 0.0 ? "-" : F(g_stopLevel)), Money(floating)),
            (floating >= 0.0 ? InpPanelText : InpPanelDown), fs);
   row++;
   SetLabel("l5", x, y + step * row,
            StringFormat("%-10s %s  (%.0f pts)  %s   reason %s", "TRAIL",
                         F(TrailDistance()), ToPoints(TrailDistance()),
                         (InpTrailMode == TRAIL_ATR ? "ATR adaptive" : "fixed"),
                         g_lastReason), InpPanelText, fs);
   row++;
   SetLabel("l6", x, y + step * row, "------------------------------------------------------------",
            InpPanelEdge, fs);
   row++;

   int sig = BreakoutSignal();
   SetLabel("l7", x, y + step * row,
            StringFormat("%-10s break up %s   break dn %s   signal %s", "SIGNAL",
                         F(g_donHigh + g_breakBuf), F(g_donLow - g_breakBuf),
                         (sig > 0 ? "LONG" : (sig < 0 ? "SHORT" : "none"))),
            (sig != 0 ? InpPanelAccent : InpPanelDim), fs);
   row++;
   SetLabel("l8", x, y + step * row,
            StringFormat("%-10s ATR %s   ER %.2f   ATR/spread %.1f   spread %s", "REGIME",
                         F(g_atr), g_er, AtrToSpread(), F(SpreadPrice())),
            InpPanelText, fs);
   row++;

   bool mathOk = (g_haveSwing >= g_needSwing);
   SetLabel("l9", x, y + step * row,
            StringFormat("%-10s cost %s   need swing %s   have %s   %s", "COST MATH",
                         F(g_cost), F(g_needSwing), F(g_haveSwing),
                         (mathOk ? "clears" : "FAILS")),
            (mathOk ? InpPanelUp : InpPanelDown), fs);
   row++;
   SetLabel("l10", x, y + step * row, "------------------------------------------------------------",
            InpPanelEdge, fs);
   row++;

   string edge = (g_edgeN < InpEdgeMinTrades)
                 ? StringFormat("sample %d of %d", g_edgeN, InpEdgeMinTrades)
                 : StringFormat("mean %.2f   t %.2f   %s", g_edgeMean, g_edgeT,
                                (g_edgeHalt ? "HALTED" : "holding"));
   SetLabel("l11", x, y + step * row, StringFormat("%-10s %s", "EDGE", edge),
            (g_edgeHalt ? InpPanelDown : (g_edgeMean >= 0.0 ? InpPanelUp : InpPanelWarn)), fs);
   row++;

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double ddPct = (g_equityPeak > 0.0) ? (100.0 * (equity - g_equityPeak) / g_equityPeak) : 0.0;
   SetLabel("l12", x, y + step * row,
            StringFormat("%-10s lots %.2f   consec loss %d   dd %.2f%%   entries today %d",
                         "RISK", LotForTrade(g_posDir != 0 ? g_posDir : 1), g_consecLosses, ddPct, g_flipsToday),
            InpPanelText, fs);
   row++;
   SetLabel("l13", x, y + step * row, StringFormat("%-10s %s", "GUARD", BlockText(block)),
            (block == BLK_OK ? InpPanelUp : InpPanelWarn), fs);
   row++;
   if(InpUseNewsFilter)
     {
      bool inWin = InNewsWindow();
      SetLabel("lnews", x, y + step * row,
               StringFormat("%-10s %s   %d today   next/current %s", "NEWS",
                            (inWin ? "IN WINDOW" : "waiting"), ArraySize(g_newsTimes),
                            (g_nextNewsTime > 0
                             ? TimeToString(g_nextNewsTime, TIME_MINUTES) : "none")),
               (inWin ? InpPanelUp : InpPanelDim), fs);
      row++;
     }
   SetLabel("l14", x, y + step * row, StringFormat("%-10s %s", "LAST SEND", g_lastRetTxt),
            (g_lastRetcode == 10009 || g_lastRetcode == 10008 || g_lastRetcode == 0
             ? InpPanelDim : InpPanelDown), fs);
   row++;
   SetLabel("l15", x, y + step * row, StringFormat("%-10s %s", "BLOCKERS", TopBlockers()),
            InpPanelDim, fs);
   row++;
   SetLabel("l16", x, y + step * row,
            (g_foreignPos ? "WARNING    another position on this symbol is not ours"
             : StringFormat("%-10s window %d entries   cooldown %s   market %s", "TURNOVER",
                            FlipsInWindow(),
                            (g_chopUntil > TimeCurrent() ? TimeToString(g_chopUntil, TIME_MINUTES) : "none"),
                            (MarketOpenNow() ? "open" : "closed"))),
            (g_foreignPos ? InpPanelWarn : InpPanelDim), fs);
   row++;
   SetLabel("l17", x, y + step * row, "------------------------------------------------------------",
            InpPanelEdge, fs);
   row++;

   int di = days - 1;
   SetLabel("l18", x, y + step * row,
            StringFormat("%-10s net %s   trades %d   win %.0f%%   balance %.2f   equity %.2f",
                         "TODAY", Money(di >= 0 ? g_days[di].net : 0.0),
                         (di >= 0 ? g_days[di].flips : 0),
                         (di >= 0 ? WinRate(g_days[di]) : 0.0),
                         AccountInfoDouble(ACCOUNT_BALANCE), equity),
            ((di >= 0 && g_days[di].net >= 0.0) ? InpPanelUp : InpPanelDown), fs);
   row++;

   SetLabel("l19", x, y + step * row, "HOURS 0..23", InpPanelDim, fs);
   DrawHourMap(x + 90, y + step * row);
   row++;

   SetLabel("l20", x, y + step * row,
            "DATE         TRADES      NET   WIN%     BEST    WORST", InpPanelDim, fs);
   row++;

   for(int i = 0; i < days; i++)
     {
      color c = InpPanelText;
      if(g_days[i].flips == 0)
         c = InpPanelDim;
      else
         if(g_days[i].net > 0.0)
            c = InpPanelUp;
         else
            if(g_days[i].net < 0.0)
               c = InpPanelDown;
      SetLabel("d" + IntegerToString(i), x, y + step * row,
               StringFormat("%-12s %6d %8.2f %5.0f%% %8.2f %8.2f",
                            TimeToString(g_days[i].day, TIME_DATE), g_days[i].flips,
                            g_days[i].net, WinRate(g_days[i]), g_days[i].best,
                            g_days[i].worst), c, fs);
      row++;
     }

   SetLabel("l21", x, y + step * row,
            StringFormat("%-12s %6d %8.2f %5.0f%%   pf %.2f   costs %.2f",
                         IntegerToString(days) + "-DAY", g_total.flips, g_total.net,
                         WinRate(g_total), ProfitFactor(g_total), g_total.costs),
            (g_total.net >= 0.0 ? InpPanelUp : InpPanelDown), fs);
   row++;
   SetLabel("l22", x, y + step * row,
            StringFormat("%-10s %s%s", "MODE",
                         (InpEnableTrading ? "live" : "TRADING DISABLED"),
                         (InpDryRun ? "   DRY RUN" : "")),
            (InpEnableTrading && !InpDryRun ? InpPanelDim : InpPanelWarn), fs);

   ChartRedraw(0);
  }

void ClearPanel()
  {
   ObjectsDeleteAll(0, PANEL_PFX);
   Comment("");
  }

//==================================================================
// preflight and heartbeat
//==================================================================
void Preflight()
  {
   if(!InpPreflight)
      return;
   long fill = 0;
   SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE, fill);

   Print(SAR_TAG + " ================= PREFLIGHT =================");
   PrintFormat("%s %s  digits %d  point %s  tick %s  pip %s  contract %.2f",
               SAR_TAG, _Symbol, g_digits, F(g_point), F(g_tick), F(g_pip), g_contract);
   PrintFormat("%s entry mode %d  breakout bars %d  buffer %s  ER min %.2f",
               SAR_TAG, (int)InpEntryMode, InpBreakoutBars, F(g_breakBuf), InpMinER);
   PrintFormat("%s trail mode %s  fixed %s  atr mult %.2f  floor %s  cap %s",
               SAR_TAG, (InpTrailMode == TRAIL_ATR ? "ATR" : "fixed"), F(g_trailFixed),
               InpAtrTrailMult, F(g_atrTrailMin), F(g_atrTrailMax));
   PrintFormat("%s cost now %s = spread %s + slippage %s x2 + commission %s",
               SAR_TAG, F(CostPerTrade()), F(SpreadPrice()), F(g_slip),
               F(g_contract > 0.0 ? InpCommissionPerLot / g_contract : 0.0));
   PrintFormat("%s swing gate: need %s, ATR offers %s, %s",
               SAR_TAG, F(g_needSwing), F(g_haveSwing),
               (g_haveSwing >= g_needSwing ? "clears" : "FAILS right now"));
   PrintFormat("%s broker stops level %d points  freeze %d  min stop distance %s",
               SAR_TAG, (int)g_stopsLevel, (int)g_freezeLevel, F(MinStopDistance()));
   PrintFormat("%s volume min %.2f max %.2f step %.2f  sizing %s  lot now %.2f",
               SAR_TAG, g_volMin, g_volMax, g_volStep,
               (InpLotMode == LOT_FIXED ? "fixed" : "risk percent"), LotForTrade(g_posDir != 0 ? g_posDir : 1));
   PrintFormat("%s account %s  %s  equity %.2f  algo %s  terminal algo %s",
               SAR_TAG, (g_hedging ? "hedging" : "netting"),
               AccountInfoString(ACCOUNT_COMPANY), AccountInfoDouble(ACCOUNT_EQUITY),
               (AccountInfoInteger(ACCOUNT_TRADE_EXPERT) ? "allowed" : "BLOCKED"),
               (TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) ? "on" : "OFF"));
   PrintFormat("%s filling flags %d  deal %d  pending %d  exec mode %d",
               SAR_TAG, (int)fill, (int)g_fillDeal, (int)g_fillPend, (int)g_execMode);
   PrintFormat("%s market open %s  quotes %s  last tick %s  running in %s",
               SAR_TAG, (MarketOpenNow() ? "yes" : "no"),
               (QuotesFresh() ? "live" : "STALE"),
               TimeToString(LastTickTime(), TIME_DATE | TIME_SECONDS),
               (MQLInfoInteger(MQL_TESTER) ? "tester" : "live terminal"));
   PrintFormat("%s data ready %s  ATR %s  ER %.2f  range %s to %s",
               SAR_TAG, (g_dataReady ? "yes" : "no"), F(g_atr), g_er,
               F(g_donLow), F(g_donHigh));

   if(InpUseNewsFilter)
     {
      int cnt = ArraySize(g_newsTimes);
      PrintFormat("%s news filter ON: currency %s  high-only %s  %d event(s) "
                  "today  window -%dmin/+%dmin  next %s",
                  SAR_TAG, InpNewsCurrency, (InpNewsHighOnly ? "yes" : "no"),
                  cnt, InpNewsPreMin, InpNewsPostMin,
                  (g_nextNewsTime > 0
                   ? TimeToString(g_nextNewsTime, TIME_DATE | TIME_MINUTES)
                   : "none scheduled today"));
      if(cnt == 0)
         Warn("news filter is on but no qualifying events were found for "
              "today, so no entries will be allowed at all");
     }
   if(!InpEnableTrading)
      Warn("InpEnableTrading is false, no orders will be sent");
   if(InpDryRun)
      Warn("dry run is on, no orders will be sent");
   if(g_trailFixed > 0.0 && g_trailFixed < MinStopDistance())
      Warn("fixed trail is tighter than the broker minimum, it will be clamped");
   if(InpUseSpreadFilter && g_maxSpread <= SpreadPrice())
      Warn("max spread is at or below the current spread, entries will be blocked");
   if(g_foreignPos)
      Warn("a position on this symbol is not ours");
   Print(SAR_TAG + " =============================================");
  }

// Answers the question the panel can only hint at: every condition, its
// current value, its threshold and whether it passes right now.
void GateReport()
  {
   if(!InpExplainGates || InpGateReportMin <= 0)
      return;
   if(g_lastGateReport != 0
      && (TimeCurrent() - g_lastGateReport) < InpGateReportMin * 60)
      return;
   g_lastGateReport = TimeCurrent();

   int sig = BreakoutSignal();
   Print(SAR_TAG + " ---------------- GATE REPORT ----------------");
   PrintFormat("%s signal        %s   price %s   break up %s   break dn %s",
               SAR_TAG, (sig > 0 ? "LONG" : (sig < 0 ? "SHORT" : "none")),
               F(Bid()), F(g_donHigh + g_breakBuf), F(g_donLow - g_breakBuf));
   PrintFormat("%s data ready    %s", SAR_TAG, (g_dataReady ? "pass" : "FAIL"));
   PrintFormat("%s ATR           %s vs min %s   %s", SAR_TAG, F(g_atr), F(g_atrMin),
               (!InpUseMinAtr ? "off" : (g_atr >= g_atrMin ? "pass" : "FAIL")));
   PrintFormat("%s ATR/spread    %.2f vs min %.2f   %s", SAR_TAG, AtrToSpread(),
               InpMinAtrToSpread,
               (!InpUseAtrSpread ? "off"
                : (AtrToSpread() >= InpMinAtrToSpread ? "pass" : "FAIL")));
   PrintFormat("%s efficiency    %.3f vs min %.3f   %s", SAR_TAG, g_er, InpMinER,
               (!InpUseER ? "off" : (g_er >= InpMinER ? "pass" : "FAIL")));
   PrintFormat("%s swing maths   have %s vs need %s   (giveback %.0f x trail %s "
               "+ cost %s) x %.2f   %s",
               SAR_TAG, F(g_haveSwing), F(g_needSwing), g_giveback,
               F(TrailDistance()), F(g_cost), InpCostMargin,
               (!InpUseSwingGate ? "off"
                : (g_haveSwing >= g_needSwing ? "pass" : "FAIL")));
   PrintFormat("%s spread        %s vs max %s   %s", SAR_TAG, F(SpreadPrice()),
               F(g_maxSpread),
               (!InpUseSpreadFilter ? "off"
                : (SpreadPrice() <= g_maxSpread ? "pass" : "FAIL")));
   PrintFormat("%s hour %d       net %.2f over %d trades   %s", SAR_TAG,
               CurrentHour(), g_hourNet[CurrentHour()], g_hourCount[CurrentHour()],
               (HourIsBad(CurrentHour()) ? "FAIL" : "pass"));
   PrintFormat("%s edge monitor  n %d  mean %.2f  t %.2f   %s", SAR_TAG, g_edgeN,
               g_edgeMean, g_edgeT, (g_edgeHalt ? "HALTED" : "pass"));
   PrintFormat("%s session       %s   rollover %s   market %s   quotes %s",
               SAR_TAG, (InSessionWindow() ? "pass" : "FAIL"),
               (InRolloverWindow() ? "FAIL" : "pass"),
               (MarketOpenNow() ? "open" : "CLOSED"),
               (QuotesFresh() ? "live" : "STALE"));
   if(InpUseNewsFilter)
     {
      PrintFormat("%s news          %s   next/current %s   %s", SAR_TAG,
                  (InNewsWindow() ? "inside window" : "outside window"),
                  (g_nextNewsTime > 0
                   ? TimeToString(g_nextNewsTime, TIME_MINUTES) : "none today"),
                  (InNewsWindow() ? "pass" : "FAIL"));
     }
   PrintFormat("%s day state     entries %d  net %.2f  consec loss %d  blocked %s",
               SAR_TAG, g_flipsToday, DayProfit(), g_consecLosses,
               (g_dayBlocked ? g_dayBlockWhy : "no"));
   PrintFormat("%s verdict       %s", SAR_TAG, BlockText(BaseBlock()));
   Print(SAR_TAG + " --------------------------------------------");
  }

void Heartbeat()
  {
   if(InpHeartbeatMin <= 0)
      return;
   if(g_lastBeat != 0 && (TimeCurrent() - g_lastBeat) < InpHeartbeatMin * 60)
      return;
   g_lastBeat = TimeCurrent();
   PrintFormat("%s heartbeat state %s  entries today %d  day net %.2f  ATR %s  "
               "ER %.2f  cost %s  edge n %d mean %.2f t %.2f  guard %s",
               SAR_TAG, (g_posDir > 0 ? "long" : (g_posDir < 0 ? "short" : "flat")),
               g_flipsToday, DayProfit(true), F(g_atr), g_er, F(g_cost),
               g_edgeN, g_edgeMean, g_edgeT, g_lastBlockTxt);
  }

//==================================================================
// core cycle
//==================================================================
void Process()
  {
   RollDay();
   RefreshMarketState();
   BuildEdgeStats();

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity > g_equityPeak)
     {
      g_equityPeak = equity;
      GlobalVariableSet(GV_EquityPeak(), g_equityPeak);
     }

   ulong tickets[];
   int count = 0;
   FindOurPositions(tickets, count);
   if(count > 1)
     {
      NetOutHedge(tickets, count);
      FindOurPositions(tickets, count);
     }

   if(count > 0)
     {
      ulong ticket = tickets[0];
      int dir = 0;
      if(PositionSelectByTicket(ticket))
         dir = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      bool flipped = (g_posTicket != 0 && (ticket != g_posTicket || dir != g_posDir));
      if(flipped)
        {
         LogFill("exit", g_posDir, g_posOpen, (g_posDir > 0 ? Bid() : Ask()), g_extreme);
         g_flipsToday++;
         RegisterFlip();
         g_statDirty = true;
         double preClosePL = DayProfit();
         DayProfit(true);
         UpdateConsecLosses(DayProfit() - preClosePL);
         BuildEdgeStats(true);
        }
      if(g_posTicket == 0 || flipped)
        {
         AdoptPosition(ticket);
         g_wantDir = 0;
         g_pendTicket = FindOurPendingStop();
        }
     }
   else
     {
      if(g_posTicket != 0)
        {
         LogFill("exit", g_posDir, g_posOpen, (g_posDir > 0 ? Bid() : Ask()), g_extreme);
         int closedDir = g_posDir;
         ForgetPosition();
         g_statDirty = true;
         double preClosePL = DayProfit();
         DayProfit(true);
         UpdateConsecLosses(DayProfit() - preClosePL);
         BuildEdgeStats(true);
         if(InpEntryMode != ENTRY_BREAKOUT)
            g_wantDir = -closedDir;
        }
     }

   ENUM_BLOCK block = BaseBlock();
   if(block != BLK_OK)
      HitBlock(block);
   else
      g_lastBlockTxt = BlockText(BLK_OK);

   if(g_posTicket != 0)
     {
      bool sessionOut = (InpUseSessionFilter && InpCloseOnSessionEnd && !InSessionWindow());
      bool fridayOut = FridayFlattenTime();
      if(sessionOut || fridayOut || g_dayBlocked)
        {
         FlattenAll(sessionOut ? "session closed" : (fridayOut ? "friday" : g_dayBlockWhy));
         DrawLevels();
         DrawPanel(block);
         return;
        }
     }

   if(g_posTicket != 0)
     {
      UpdateExtreme();
      if(InpExitMode == EXIT_PENDING)
         ManagePending();
      else
         ManageStopLoss();
      NormalizeExposure(g_posVol);
      CheckTimeStop();
     }
   else
     {
      ulong orphan = FindOurPendingStop();
      if(orphan != 0)
        {
         RemoveOrderTicket(orphan);
         g_pendTicket = 0;
        }

      string reason = "";
      int dir = DecideEntry(reason);
      if(dir == 0)
        {
         if(block == BLK_OK)
            HitBlock(BLK_NO_SIGNAL);
        }
      else
         if(block == BLK_OK)
           {
            // Only latch the new-bar marker on a confirmed fill. A rejected
            // or requoted attempt must not burn the rest of the bar's
            // signal - the next tick gets to retry it.
            if(OpenMarket(dir, LotForTrade(dir), reason))
              {
               g_decidedBar = g_lastBarTime;
               g_wantDir = 0;
               FindOurPositions(tickets, count);
               if(count > 0)
                 {
                  AdoptPosition(tickets[0]);
                  g_flipsToday++;
                  RegisterFlip();
                  LogFill("entry", g_posDir, g_posOpen, 0.0, g_extreme);
                  ManageStopLoss();
                 }
              }
           }
     }

   DrawLevels();
   DrawPanel(block);
   if(g_posTicket == 0)
      GateReport();
   Heartbeat();
  }

//==================================================================
// events
//==================================================================
int OnInit()
  {
   ArrayResize(g_blockHits, BLK_COUNT);
   ArrayInitialize(g_blockHits, 0);
   ArrayInitialize(g_hourNet, 0.0);
   ArrayInitialize(g_hourCount, 0);

   g_point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_tick  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   g_digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_stopsLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   g_freezeLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   g_volMin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   g_volMax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   g_volStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   g_contract = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   g_tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   g_execMode = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_EXEMODE);
   g_hedging = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);

   if(g_point <= 0.0)
     {
      Print(SAR_TAG + " cannot read the symbol point, is it in Market Watch");
      return INIT_FAILED;
     }
   if(g_tick <= 0.0)
      g_tick = g_point;
   g_pip = (g_digits == 3 || g_digits == 5) ? g_point * 10.0 : g_point;

   g_trailFixed  = UnitToPrice(InpTrailValue);
   g_initStop    = UnitToPrice(InpInitialStop);
   g_step        = UnitToPrice(InpTrailStep);
   g_tp          = UnitToPrice(InpTakeProfit);
   g_maxSpread   = UnitToPrice(InpMaxSpreadValue);
   g_breakBuf    = UnitToPrice(InpBreakBuffer);
   g_slip        = UnitToPrice(InpSlippageValue);
   g_beAt        = UnitToPrice(InpBreakevenAt);
   g_atrMin      = UnitToPrice(InpMinAtrValue);
   g_atrTrailMin = UnitToPrice(InpAtrTrailMin);
   g_atrTrailMax = UnitToPrice(InpAtrTrailMax);
   g_deviation   = (ulong)MathMax(1.0, MathRound(ToPoints(UnitToPrice(InpDeviationValue))));

   if(InpTrailMode == TRAIL_FIXED && g_trailFixed <= 0.0)
     {
      Print(SAR_TAG + " fixed trail must be above zero");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpLotMode == LOT_FIXED && InpLots <= 0.0)
     {
      Print(SAR_TAG + " lots must be above zero");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpBreakoutBars < 2)
     {
      Print(SAR_TAG + " breakout lookback must be at least 2 bars");
      return INIT_PARAMETERS_INCORRECT;
     }

   ResolveFilling();
   g_atrHandle = iATR(_Symbol, InpAtrTimeframe, MathMax(1, InpAtrPeriod));
   if(g_atrHandle == INVALID_HANDLE)
      Warn("ATR handle failed, volatility gates will block entries");

   g_logFile = StringFormat("SAR3_%s_%I64u.csv", _Symbol, InpMagic);
   WriteLogHeaderIfNeeded();

   // Recover state that must survive a terminal/EA restart: equity peak and
   // today's starting equity, both read back from the global variables
   // RollDay() and Process() keep updated. If today's start is found, seed
   // g_dayOfYear so the RollDay() call below sees "today already started"
   // and does not overwrite it with the (possibly already drawn-down)
   // current equity.
   double savedPeak = GlobalVariableCheck(GV_EquityPeak()) ? GlobalVariableGet(GV_EquityPeak()) : 0.0;
   g_equityPeak = MathMax(savedPeak, AccountInfoDouble(ACCOUNT_EQUITY));
   GlobalVariableSet(GV_EquityPeak(), g_equityPeak);

   g_dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   datetime today = DayStartOf(TimeCurrent());
   if(GlobalVariableCheck(GV_DayStartDay()) && GlobalVariableCheck(GV_DayStartEq())
      && (datetime)GlobalVariableGet(GV_DayStartDay()) == today)
     {
      g_dayStartEquity = GlobalVariableGet(GV_DayStartEq());
      MqlDateTime dt;
      TimeToStruct(TimeCurrent(), dt);
      g_dayOfYear = dt.day_of_year;   // today already started, RollDay() below is a no-op
     }
   RollDay();
   RefreshMarketState();
   BuildEdgeStats(true);

   ulong tickets[];
   int count = 0;
   FindOurPositions(tickets, count);
   if(g_hedging && count > 1)
      NetOutHedge(tickets, count);
   FindOurPositions(tickets, count);
   if(count > 0)
      AdoptPosition(tickets[0]);
   g_pendTicket = FindOurPendingStop();

   Preflight();
   BuildStats(true);
   EventSetTimer(1);
   DrawPanel(BaseBlock());
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ClearPanel();
   if(g_atrHandle != INVALID_HANDLE)
      IndicatorRelease(g_atrHandle);
   PrintFormat("%s stopped, reason %d. Positions and orders left untouched.",
               SAR_TAG, reason);
  }

void OnTick()
  {
   Process();
  }

void OnTimer()
  {
   if(Bid() <= 0.0 || Ask() <= 0.0)
     {
      DrawPanel(BaseBlock());
      return;
     }
   Process();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD
      || trans.type == TRADE_TRANSACTION_ORDER_ADD
      || trans.type == TRADE_TRANSACTION_ORDER_DELETE)
      g_statDirty = true;
  }
//+------------------------------------------------------------------+