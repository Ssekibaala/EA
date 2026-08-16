//+------------------------------------------------------------------+
//|                                   NY_ORB_TrendFilter_v3_4.mq5    |
//|                                                                    |
//| New York Opening Range Breakout + higher-timeframe EMA trend       |
//| filter, on XAUUSD M15.                                             |
//|                                                                    |
//| v3 CHANGES (structural, from a lookahead-audited re-search):       |
//|   * Hold window 4h -> 8h. In-sample median 33.2R vs 17.8R. This    |
//|     was the single largest structural improvement found.           |
//|   * RR 1.5 -> 2.0.                                                 |
//|   * Trend filter H1 EMA50 -> H1 EMA100.                            |
//|   * London session support REMOVED. It failed in every tested      |
//|     configuration (26-44% of configs positive, negative medians).  |
//|   * Added a weekend guard: the 8h window can now run past the      |
//|     Friday close, so open positions are force-closed beforehand.   |
//|   * Breakeven default moved to 1.5R; trailing now defaults OFF     |
//|     (measured: trailing costs ~3.8R, breakeven at 1.5R is ~free).  |
//|                                                                    |
//| v3.1 FIXES (v3 produced ZERO trades):                              |
//|   * OnInit no longer returns INIT_FAILED when iMA() cannot create  |
//|     a handle. In the Strategy Tester iMA() on a timeframe other    |
//|     than the chart's routinely returns INVALID_HANDLE at init,     |
//|     so v3 aborted before running at all. The handle is now made    |
//|     lazily in OnTick, with retries.                                |
//|   * "trend data unavailable" is now counted and logged SEPARATELY  |
//|     from "the filter disagreed" - v3 merged them, so a data fault  |
//|     looked like a normal rejection.                                |
//|   * Server timezone is auto-detected from TimeGMT(); a non-UTC     |
//|     broker no longer silently shifts the session.                  |
//|   * Full diagnostic counters printed at the end of every run.      |
//|                                                                    |
//| v2 fixes retained: session TIME EXIT (critical - 75% of trades     |
//| exit on it), filter rejection ends the day, lot sizing skips       |
//| rather than over-risking, EMA handle created once.                 |
//|                                                                    |
//| v3.4 FIXES (bug review, Aug 2026):                                 |
//|   * STALE RISK BUG (stop-entry mode, the default): g_initRisk and  |
//|     g_beApplied were never reset when a position closed, and the   |
//|     fill-capture code that seeds them only ran while g_initRisk<=0.|
//|     After the very first trade this gate stayed permanently        |
//|     closed, so every trade after the first silently reused a       |
//|     stale, unrelated risk-per-R distance from a prior trade for    |
//|     its breakeven/trailing math. Now reset on every confirmed      |
//|     close.                                                          |
//|   * WRONG ENTRY VISUAL (stop-entry mode): the pending-order arrow  |
//|     was hardcoded to "long" regardless of which side (buy stop or  |
//|     sell stop) actually got placed. With UseTrendFilter=true       |
//|     (default) only one side is ever placed, so a short setup       |
//|     (the common case, since the filter forces exactly one          |
//|     direction) drew a misleading "long" arrow at a price that was  |
//|     never really the entry - this is very likely why entry/exit    |
//|     markings looked present "sometimes" and absent other times.    |
//|   * OCO NAME COLLISION: when both a BuyStop and SellStop are       |
//|     placed together (UseTrendFilter=false), both used the same     |
//|     object-name tag, so the second ObjectCreate() call silently    |
//|     failed and one side never got drawn.                           |
//|   * NO ENTRY->CLOSE LINE: nothing in the EA ever marked where or   |
//|     when a trade actually closed (SL, TP, time exit, weekend       |
//|     guard, or a broker-side stop-out all looked identical - or     |
//|     invisible - on the chart). Added close-detection (via the      |
//|     position's own deal history, so it also catches SL/TP fills    |
//|     the EA didn't explicitly trigger) that draws a dotted trend    |
//|     line from the real entry point to the real close point, plus   |
//|     a close marker, colored green/red by outcome. The SL           |
//|     projection line is now also refreshed when breakeven/trailing  |
//|     move the stop, instead of staying frozen at the original SL.   |
//|                                                                    |
//| ---------------------------------------------------------------   |
//| PERFORMANCE - READ THIS BEFORE RISKING MONEY                       |
//| Backtest XAUUSDm M15, 2022.05.09-2024.12.30, fully lookahead-      |
//| audited, fills at next-bar open, real spread charged:              |
//|                                                                    |
//|   In-sample  (used to select this config): 224 trades, PF 1.68     |
//|   HELD-OUT   (never used for selection):   150 trades, PF 1.09,    |
//|                                            +0.03R/trade, p=0.67    |
//|                                                                    |
//| The held-out number is the honest forward expectation: roughly     |
//| BREAKEVEN, not statistically significant. The in-sample PF of      |
//| 1.68 does NOT carry forward. Do not size this as a proven edge.    |
//|                                                                    |
//| What IS robust: the trend filter matters (unfiltered is negative   |
//| out-of-sample at every RR above 1.0), New York works better than   |
//| London, and the 8h window beats 4h.                                |
//|                                                                    |
//| NOT modelled by the backtest: swap/rollover (the 8h window can     |
//| cross the ~21:00-22:00 UTC rollover), commission, and slippage.    |
//| At an edge this small those costs can erase it entirely. Demo      |
//| forward-test before going live.                                    |
//|                                                                    |
//| LIVE "NO TRADES" TROUBLESHOOTING - the EA already tells you why    |
//| every day was skipped. Check the Experts/Journal log for lines     |
//| starting "NY_ORB v3.4:" and the diagnostic block printed on        |
//| OnDeinit. In particular:                                            |
//|   * g_diagRejNoData high  -> the TrendTF (H1) history for this     |
//|     symbol is not loading. Open an H1 chart of the symbol once to  |
//|     force the terminal to sync it.                                 |
//|   * g_diagRejSpread high  -> MaxSpreadPoints (default 350) is      |
//|     tighter than this broker's real live spread. The backtest      |
//|     assumed real spread but NOT slippage/commission - check your   |
//|     broker's typical XAUUSD spread in points and raise the input   |
//|     if needed.                                                      |
//|   * g_diagRejTrend high   -> normal by design: the filter forces   |
//|     exactly one direction (or none) per day and this is often the  |
//|     majority outcome. Not a malfunction.                            |
//|   * Verify the printed "server clock detected as UTC..." offset    |
//|     matches this broker's actual documented UTC offset. A wrong    |
//|     auto-detected offset silently shifts the whole session.        |
//+------------------------------------------------------------------+
#property copyright "Lookahead-audited candidate strategy - demo test before live use"
#property version   "3.40"
#property strict

#include <Trade/Trade.mqh>
CTrade trade;

//--- Inputs -------------------------------------------------------
input group "=== Session / Opening Range ==="
input int      OR_Minutes         = 30;    // Opening range length (min)
input int      SessionCutoffHours = 8;     // Breakout window AND max hold (v3: 8, was 4)
input bool     UseTimeExit        = true;  // Close at window end. DO NOT disable - core to the edge
input bool     AutoDetectServerTZ = true;  // v3.1: derive the server offset from TimeGMT()
input int      ServerGMTOffsetHours = 0;   // Manual fallback if AutoDetectServerTZ is off

input group "=== Entry Method (v3.2) ==="
input bool     UseStopEntry       = true;   // true = pending stop orders at the range levels
                                              // false = wait for a closed candle beyond the range
                                              // Backtest (NY 30m/8h/RR2.0/H1EMA100, no slippage):
                                              //   stop-entry:    n=497 R=49.2 PF=1.25 held-out=+16.8
                                              //   close-confirm: n=361 R=39.6 PF=1.37 held-out=+5.3
                                              // Stop-entry wins up to ~250-300pts slippage, then they
                                              // converge. Your broker's real fill quality decides which
                                              // is actually better live - this backtest cannot.
input double   StopOffsetPercent  = 0.0;    // extra buffer beyond the range, as % of range width
                                              // (0-20% tested; 0% scored best pre-slippage)
input int      StopOrderExpireBufferMin = 5; // safety margin so pending orders expire before window end

input group "=== Trend Filter ==="
input bool     UseTrendFilter     = true;  // Required - unfiltered is NEGATIVE out-of-sample
input int      TrendEMA_Period    = 100;   // v3: 100 (was 50)
input ENUM_TIMEFRAMES TrendTF     = PERIOD_H1;

input group "=== Risk ==="
input double   RiskRewardRatio    = 2.0;   // v3: 2.0 (was 1.5)
input double   RiskPercent        = 0.5;   // % equity risked per trade
input bool     SkipIfBelowMinLot  = true;  // Skip rather than over-risk on small accounts
input double   MaxSpreadPoints    = 350;   // Skip entry above this spread (points)
input ulong    MagicNumber        = 20260812;
input string   TradeComment       = "NY_ORB_v3";

input group "=== Weekend Guard (new in v3) ==="
input bool     CloseBeforeWeekend = true;  // 8h window can run past the Friday close
input int      FridayCloseHourUTC = 20;    // Force-close Friday positions at this UTC hour

input group "=== Breakeven / Trailing (measured on THIS config) ==="
input bool     UseBreakeven       = true;  // BE at 1.5R: 43.8R vs 44.7R baseline - about free
input double   BreakevenTriggerR  = 1.5;
input double   BreakevenLockR     = 0.0;
input bool     UseTrailing        = false; // Trailing costs ~3.8R but cuts DD to -8.6R. Off by default.
input double   TrailStartR        = 1.5;
input double   TrailDistanceR     = 0.75;

input group "=== Visuals ==="
input bool     ShowVisuals        = true;
input bool     ShowInfoPanel      = true;
input color    ClrORBox           = C'25,60,90';
input color    ClrORLevel         = clrDodgerBlue;
input color    ClrLong            = clrLime;
input color    ClrShort           = clrRed;
input color    ClrSL              = clrCrimson;
input color    ClrTP              = clrMediumSeaGreen;

//--- State --------------------------------------------------------
datetime g_dayStamp=0, g_sessionOpen=0, g_orEnd=0, g_windowEnd=0;
double   g_orHigh=0, g_orLow=0;
bool     g_orCaptured=false, g_dayDone=false;
datetime g_lastBarChecked=0;
int      g_emaHandle=INVALID_HANDLE;
string   g_pfx="NYORB_";
double   g_initRisk=0;
bool     g_beApplied=false;

//--- pending stop-entry state (v3.2) --------------------------------
ulong    g_buyStopTicket=0, g_sellStopTicket=0;
bool     g_pendingPlaced=false;

//--- active-position tracking, for the entry->close connector (v3.4) -
long     g_activePositionId=0;
datetime g_activeEntryTime=0;
double   g_activeEntryPrice=0;
bool     g_activeIsLong=false;
bool     g_haveActive=false;
string   g_activeTag="";

//--- diagnostics (v3.1 / v3.2) --------------------------------------
int g_diagDays=0, g_diagOrOk=0, g_diagOrFail=0, g_diagBreakout=0;
int g_diagRejTrend=0, g_diagRejNoData=0, g_diagRejSpread=0, g_diagRejLot=0;
int g_diagOrders=0, g_diagFilled=0, g_diagHandleFail=0, g_diagCopyFail=0;
int g_diagStopFilled=0, g_diagStopCancelledOCO=0, g_diagStopExpired=0;
bool g_diagOrFlagged=false;

void PrintDiagnostics();
bool HasOpenPosition();   // v3.4: forward-declared - CheckForClosedPosition() needs it earlier in the file

//+------------------------------------------------------------------+
//| US DST: 2nd Sunday March 07:00 UTC -> 1st Sunday Nov 06:00 UTC    |
//+------------------------------------------------------------------+
datetime NthSundayOfMonth(int year,int month,int n)
{
   MqlDateTime m;
   TimeToStruct(StringToTime(StringFormat("%04d.%02d.01 00:00",year,month)),m);
   int firstSunday=(m.day_of_week==0)?1:(8-m.day_of_week);
   return StringToTime(StringFormat("%04d.%02d.%02d 00:00",year,month,firstSunday+(n-1)*7));
}
bool IsUS_DST(datetime t)
{
   MqlDateTime m; TimeToStruct(t,m);
   return (t>=NthSundayOfMonth(m.year,3,2)+7*3600 && t<NthSundayOfMonth(m.year,11,1)+6*3600);
}
//+------------------------------------------------------------------+
//| Server clock offset from UTC, in hours.                           |
//| v3.1: auto-detected from TimeGMT() so a non-UTC broker no longer  |
//| silently shifts the whole session (which produced either wrong-   |
//| time trades or none at all).                                      |
//+------------------------------------------------------------------+
int g_tzOffset=0; bool g_tzLogged=false;

int ServerOffset()
{
   if(!AutoDetectServerTZ) return ServerGMTOffsetHours;
   int off=(int)MathRound((double)(TimeCurrent()-TimeGMT())/3600.0);
   if(off<-12||off>14) off=ServerGMTOffsetHours;   // implausible -> fall back
   if(!g_tzLogged || off!=g_tzOffset)
   {
      Print("NY_ORB v3.4: server clock detected as UTC",(off>=0?"+":""),off,
            "  (server ",TimeToString(TimeCurrent()),", GMT ",TimeToString(TimeGMT()),")");
      g_tzLogged=true;
   }
   g_tzOffset=off;
   return off;
}

datetime ComputeSessionOpen(datetime serverNow)
{
   MqlDateTime m; TimeToStruct(serverNow,m);
   m.hour=0; m.min=0; m.sec=0;
   datetime dayStart=StructToTime(m);
   bool dst=IsUS_DST(dayStart+15*3600);
   int oh=(dst?13:14)+ServerOffset();             // 09:30 EDT=13:30 UTC, EST=14:30 UTC
   return dayStart+oh*3600+30*60;                 // hour may exceed 23; add as seconds
}

//+------------------------------------------------------------------+
//| Build a unique, direction-qualified object tag for a trade event. |
//| v3.4: previously the tag was time-only, so a same-tick BuyStop +  |
//| SellStop OCO placement produced two identical object names and    |
//| the second ObjectCreate() call silently failed.                   |
//+------------------------------------------------------------------+
string BuildTag(datetime t,bool isLong)
{
   string tag=TimeToString(t,TIME_DATE|TIME_MINUTES);
   StringReplace(tag,".",""); StringReplace(tag,":",""); StringReplace(tag," ","_");
   return tag+(isLong?"_L":"_S");
}

//+------------------------------------------------------------------+
//| If a position belonging to this EA is open, record its identity   |
//| so the close-detection logic can later draw the entry->close      |
//| connector. Also called from OnInit so a restart mid-trade doesn't |
//| lose the ability to draw that trade's eventual close line.        |
//+------------------------------------------------------------------+
void CaptureActivePositionIfAny()
{
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=(long)MagicNumber) continue;
      g_activePositionId=(long)PositionGetInteger(POSITION_IDENTIFIER);
      g_activeEntryTime =(datetime)PositionGetInteger(POSITION_TIME);
      g_activeEntryPrice=PositionGetDouble(POSITION_PRICE_OPEN);
      g_activeIsLong    =(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
      g_activeTag       =BuildTag(g_activeEntryTime,g_activeIsLong);
      g_haveActive      =true;
      return;
   }
}

//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(50);

   // v3.1: do NOT create the handle here and do NOT fail init on it.
   // In the Strategy Tester iMA() on a timeframe other than the chart's often
   // returns INVALID_HANDLE at init time because that timeframe's history is
   // not prepared yet. v3 returned INIT_FAILED there, so the EA never ran and
   // produced ZERO trades. The handle is now created lazily, with retries.
   g_emaHandle=INVALID_HANDLE;

   // v3.4: recover tracking for a position opened by a previous instance of
   // this EA (e.g. after a terminal restart), so its close still gets drawn.
   CaptureActivePositionIfAny();

   Print("NY_ORB v3.4 init OK. Trend handle will be created lazily. ",
         "Held-out expectation is roughly BREAKEVEN - demo test first.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   PrintDiagnostics();
   if(g_emaHandle!=INVALID_HANDLE) IndicatorRelease(g_emaHandle);
   if(reason==REASON_REMOVE){ ObjectsDeleteAll(0,g_pfx); Comment(""); }
}

//+------------------------------------------------------------------+
//| Lazily create (and retry) the trend EMA handle                    |
//+------------------------------------------------------------------+
bool EnsureEmaHandle()
{
   if(g_emaHandle!=INVALID_HANDLE) return true;
   g_emaHandle=iMA(_Symbol,TrendTF,TrendEMA_Period,0,MODE_EMA,PRICE_CLOSE);
   if(g_emaHandle==INVALID_HANDLE)
   {
      g_diagHandleFail++;
      return false;
   }
   Print("NY_ORB v3.4: trend EMA handle created (",EnumToString(TrendTF),
         " EMA",TrendEMA_Period,")");
   return true;
}

//+------------------------------------------------------------------+
//| Trend bias from the last CLOSED higher-TF bar (no lookahead).     |
//| Returns +1 / -1 / 0. 0 means "unavailable" and is counted so a    |
//| silent data problem cannot masquerade as "the filter said no".    |
//+------------------------------------------------------------------+
int TrendBias()
{
   if(!EnsureEmaHandle()) return 0;
   double buf[1];
   int copied=CopyBuffer(g_emaHandle,0,1,1,buf);   // index 1 = last CLOSED bar
   if(copied<=0)
   {
      g_diagCopyFail++;
      return 0;
   }
   if(buf[0]==EMPTY_VALUE || !MathIsValidNumber(buf[0]))
   {
      g_diagCopyFail++;
      return 0;
   }
   double c=iClose(_Symbol,TrendTF,1);
   if(c<=0){ g_diagCopyFail++; return 0; }
   if(c>buf[0]) return 1;
   if(c<buf[0]) return -1;
   return 0;
}

//+------------------------------------------------------------------+
//| Diagnostics -- tells you exactly where the logic stopped          |
//+------------------------------------------------------------------+
void PrintDiagnostics()
{
   Print("================ NY_ORB v3.4 DIAGNOSTICS ================");
   Print("  days seen (weekday sessions) : ",g_diagDays);
   Print("  opening range captured       : ",g_diagOrOk);
   Print("  OR capture failed            : ",g_diagOrFail);
   Print("  breakout signals detected    : ",g_diagBreakout);
   Print("  rejected: trend filter        : ",g_diagRejTrend);
   Print("  rejected: trend DATA MISSING  : ",g_diagRejNoData,"   <-- if high, the filter never had data");
   Print("  rejected: spread too wide     : ",g_diagRejSpread);
   Print("  rejected: below min lot       : ",g_diagRejLot);
   Print("  orders attempted              : ",g_diagOrders);
   Print("  orders filled                 : ",g_diagFilled);
   Print("  EMA handle creation failures  : ",g_diagHandleFail);
   Print("  CopyBuffer failures           : ",g_diagCopyFail);
   Print("=========================================================");
}

//+------------------------------------------------------------------+
//| v3.3: now explains itself. A vague "no pending orders placed"     |
//| line was impossible to diagnose from the log alone - this prints  |
//| the actual $ numbers so an undersized deposit is obvious on the   |
//| FIRST occurrence rather than silently repeating every single day. |
//+------------------------------------------------------------------+
bool g_warnedMinLot=false;

double CalcLotSize(double slDistance,bool &belowMin)
{
   belowMin=false;
   double equity   =AccountInfoDouble(ACCOUNT_EQUITY);
   double riskMoney=equity*(RiskPercent/100.0);
   double tickSize =SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double tickValue=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   if(tickSize<=0||tickValue<=0) return 0.0;
   double lossPerLot=(slDistance/tickSize)*tickValue;
   if(lossPerLot<=0) return 0.0;
   double lots=riskMoney/lossPerLot;
   double minLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double maxLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double step  =SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(lots<minLot)
   {
      belowMin=true;
      double minLotRiskMoney=minLot*lossPerLot;   // $ risk if we took 1 min-lot instead
      if(!g_warnedMinLot)
      {
         g_warnedMinLot=true;
         PrintFormat("NY_ORB v3.4: *** POSITION SIZE TOO SMALL ***  equity=%.2f  "
                     "RiskPercent=%.2f%% => budget $%.2f, but SL distance $%.2f needs %.4f lots "
                     "(broker minimum is %.2f). Taking the minimum lot would risk $%.2f "
                     "(%.2f%% of equity, not %.2f%%). Fix: raise the deposit, raise RiskPercent, "
                     "or set SkipIfBelowMinLot=false to accept the extra risk. "
                     "This will repeat SILENTLY (counted in diagRejLot) until fixed.",
                     equity,RiskPercent,riskMoney,slDistance,lots,minLot,
                     minLotRiskMoney,minLotRiskMoney/equity*100.0,RiskPercent);
      }
      if(SkipIfBelowMinLot) return 0.0;   // rounding up would exceed RiskPercent
      return minLot;
   }
   lots=MathFloor(lots/step)*step;
   return MathMax(minLot,MathMin(maxLot,lots));
}

//+------------------------------------------------------------------+
//| Visuals                                                           |
//+------------------------------------------------------------------+
void MkTrend(string n,datetime t1,double p1,datetime t2,double p2,color c,int style,int w)
{
   if(ObjectFind(0,n)>=0) return;
   ObjectCreate(0,n,OBJ_TREND,0,t1,p1,t2,p2);
   ObjectSetInteger(0,n,OBJPROP_COLOR,c);
   ObjectSetInteger(0,n,OBJPROP_STYLE,style);
   ObjectSetInteger(0,n,OBJPROP_WIDTH,w);
   ObjectSetInteger(0,n,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
}
void DrawORVisuals()
{
   if(!ShowVisuals) return;
   string tag=TimeToString(g_sessionOpen,TIME_DATE); StringReplace(tag,".","");
   string box=g_pfx+"box_"+tag;
   if(ObjectFind(0,box)<0)
   {
      ObjectCreate(0,box,OBJ_RECTANGLE,0,g_sessionOpen,g_orHigh,g_orEnd,g_orLow);
      ObjectSetInteger(0,box,OBJPROP_COLOR,ClrORBox);
      ObjectSetInteger(0,box,OBJPROP_FILL,true);
      ObjectSetInteger(0,box,OBJPROP_BACK,true);
      ObjectSetInteger(0,box,OBJPROP_SELECTABLE,false);
   }
   MkTrend(g_pfx+"hi_"+tag,g_sessionOpen,g_orHigh,g_windowEnd,g_orHigh,ClrORLevel,STYLE_DASH,1);
   MkTrend(g_pfx+"lo_"+tag,g_sessionOpen,g_orLow ,g_windowEnd,g_orLow ,ClrORLevel,STYLE_DASH,1);
   string vl=g_pfx+"open_"+tag;
   if(ObjectFind(0,vl)<0)
   {
      ObjectCreate(0,vl,OBJ_VLINE,0,g_sessionOpen,0);
      ObjectSetInteger(0,vl,OBJPROP_COLOR,C'70,70,70');
      ObjectSetInteger(0,vl,OBJPROP_STYLE,STYLE_DOT);
      ObjectSetInteger(0,vl,OBJPROP_SELECTABLE,false);
   }
   string ve=g_pfx+"wend_"+tag;
   if(ObjectFind(0,ve)<0)
   {
      ObjectCreate(0,ve,OBJ_VLINE,0,g_windowEnd,0);
      ObjectSetInteger(0,ve,OBJPROP_COLOR,C'90,50,50');
      ObjectSetInteger(0,ve,OBJPROP_STYLE,STYLE_DOT);
      ObjectSetInteger(0,ve,OBJPROP_SELECTABLE,false);
   }
   string lbl=g_pfx+"lbl_"+tag;
   if(ObjectFind(0,lbl)<0)
   {
      ObjectCreate(0,lbl,OBJ_TEXT,0,g_sessionOpen,g_orHigh);
      ObjectSetString(0,lbl,OBJPROP_TEXT,StringFormat("NY ORB %.2f",g_orHigh-g_orLow));
      ObjectSetInteger(0,lbl,OBJPROP_COLOR,ClrORLevel);
      ObjectSetInteger(0,lbl,OBJPROP_FONTSIZE,8);
      ObjectSetInteger(0,lbl,OBJPROP_ANCHOR,ANCHOR_LEFT_LOWER);
      ObjectSetInteger(0,lbl,OBJPROP_SELECTABLE,false);
   }
   ChartRedraw();
}
void DrawEntryVisuals(bool isLong,double entry,double sl,double tp,datetime t)
{
   if(!ShowVisuals) return;
   string tag=BuildTag(t,isLong);
   string ar=g_pfx+"entry_"+tag;
   ObjectCreate(0,ar,isLong?OBJ_ARROW_BUY:OBJ_ARROW_SELL,0,t,entry);
   ObjectSetInteger(0,ar,OBJPROP_COLOR,isLong?ClrLong:ClrShort);
   ObjectSetInteger(0,ar,OBJPROP_WIDTH,2);
   ObjectSetInteger(0,ar,OBJPROP_SELECTABLE,false);
   MkTrend(g_pfx+"sl_"+tag,t,sl,g_windowEnd,sl,ClrSL,STYLE_DOT,1);
   MkTrend(g_pfx+"tp_"+tag,t,tp,g_windowEnd,tp,ClrTP,STYLE_DOT,1);
   ChartRedraw();
}
//+------------------------------------------------------------------+
//| v3.4: keep the SL projection line honest after breakeven/trailing |
//| move the real stop - previously it stayed frozen at the original  |
//| SL for the life of the trade.                                     |
//+------------------------------------------------------------------+
void UpdateSLVisual(double newSLPrice)
{
   if(!ShowVisuals || g_activeTag=="") return;
   string n=g_pfx+"sl_"+g_activeTag;
   if(ObjectFind(0,n)>=0) ObjectDelete(0,n);
   ObjectCreate(0,n,OBJ_TREND,0,g_activeEntryTime,newSLPrice,g_windowEnd,newSLPrice);
   ObjectSetInteger(0,n,OBJPROP_COLOR,ClrSL);
   ObjectSetInteger(0,n,OBJPROP_STYLE,STYLE_DOT);
   ObjectSetInteger(0,n,OBJPROP_WIDTH,1);
   ObjectSetInteger(0,n,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
}
//+------------------------------------------------------------------+
//| v3.4: the actual feature that was missing - a straight dotted     |
//| line from where the trade was really entered to where it really   |
//| closed (whatever the reason), plus a close marker. Colored by     |
//| outcome so a glance at the chart tells you win vs loss.            |
//+------------------------------------------------------------------+
void DrawExitLine(bool isLong,double entryPrice,double closePrice,datetime entryTime,datetime closeTime,string tag)
{
   if(!ShowVisuals || tag=="") return;
   if(closeTime<=entryTime) closeTime=entryTime+60;   // degenerate same-second close: keep the line visible

   bool win=isLong?(closePrice>=entryPrice):(closePrice<=entryPrice);
   color c=win?ClrTP:ClrSL;

   string ln=g_pfx+"close_"+tag;
   if(ObjectFind(0,ln)>=0) ObjectDelete(0,ln);
   ObjectCreate(0,ln,OBJ_TREND,0,entryTime,entryPrice,closeTime,closePrice);
   ObjectSetInteger(0,ln,OBJPROP_COLOR,c);
   ObjectSetInteger(0,ln,OBJPROP_STYLE,STYLE_DOT);
   ObjectSetInteger(0,ln,OBJPROP_WIDTH,2);
   ObjectSetInteger(0,ln,OBJPROP_RAY_RIGHT,false);
   ObjectSetInteger(0,ln,OBJPROP_RAY_LEFT,false);
   ObjectSetInteger(0,ln,OBJPROP_SELECTABLE,false);

   string ar=g_pfx+"xmark_"+tag;
   if(ObjectFind(0,ar)>=0) ObjectDelete(0,ar);
   ObjectCreate(0,ar,OBJ_ARROW,0,closeTime,closePrice);
   ObjectSetInteger(0,ar,OBJPROP_ARROWCODE,108);   // small filled circle
   ObjectSetInteger(0,ar,OBJPROP_COLOR,c);
   ObjectSetInteger(0,ar,OBJPROP_WIDTH,2);
   ObjectSetInteger(0,ar,OBJPROP_SELECTABLE,false);
   ChartRedraw();
}
//+------------------------------------------------------------------+
//| v3.4: detect that the (single) position this EA owns has closed - |
//| whether by our own PositionClose() call (time exit / weekend      |
//| guard) or by the broker filling the SL/TP directly - and draw the |
//| entry->close connector from the position's own deal history.      |
//| Using history rather than "the price when we called PositionClose"|
//| means SL/TP fills are covered too, not just our own explicit      |
//| closes.                                                            |
//+------------------------------------------------------------------+
void CheckForClosedPosition()
{
   if(!g_haveActive) return;
   if(HasOpenPosition()) return;

   double closePrice=0; datetime closeTime=0; bool found=false;
   if(HistorySelectByPosition(g_activePositionId))
   {
      int deals=HistoryDealsTotal();
      for(int i=deals-1;i>=0;i--)
      {
         ulong dealTicket=HistoryDealGetTicket(i);
         ENUM_DEAL_ENTRY entry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTicket,DEAL_ENTRY);
         if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY)
         {
            closePrice=HistoryDealGetDouble(dealTicket,DEAL_PRICE);
            closeTime =(datetime)HistoryDealGetInteger(dealTicket,DEAL_TIME);
            found=true;
            break;
         }
      }
   }
   if(found)
      DrawExitLine(g_activeIsLong,g_activeEntryPrice,closePrice,g_activeEntryTime,closeTime,g_activeTag);
   else
      Print("NY_ORB v3.4: position closed but the close deal could not be resolved from history "
            "(position id ",g_activePositionId,") - no close line drawn for this trade.");

   g_haveActive=false;
   g_initRisk=0;        // v3.4: stop the next trade from inheriting this trade's risk-per-R
   g_beApplied=false;
}
void UpdateInfoPanel(string state)
{
   if(!ShowInfoPanel) return;
   int b=UseTrendFilter?TrendBias():0;
   Comment(StringFormat(
      "NY ORB v3.4  |  %s EMA%d filter\n"
      "Session open : %s   window end: %s\n"
      "OR high/low  : %.2f / %.2f  (range %.2f)\n"
      "H1 bias      : %s\n"
      "RR           : %.1f    risk/trade: %.2f%%\n"
      "State        : %s\n"
      "NOTE: held-out expectation ~breakeven. Demo test.",
      EnumToString(TrendTF),TrendEMA_Period,
      TimeToString(g_sessionOpen,TIME_MINUTES),TimeToString(g_windowEnd,TIME_MINUTES),
      g_orHigh,g_orLow,(g_orHigh-g_orLow),
      (b>0?"UP":(b<0?"DOWN":"flat/unavailable")),
      RiskRewardRatio,RiskPercent,state));
}

//+------------------------------------------------------------------+
void CheckNewDay(datetime now)
{
   MqlDateTime m; TimeToStruct(now,m);
   m.hour=0; m.min=0; m.sec=0;
   datetime today=StructToTime(m);
   if(today==g_dayStamp) return;
   g_dayStamp=today;
   g_sessionOpen=ComputeSessionOpen(now);
   g_orEnd     =g_sessionOpen+OR_Minutes*60;
   g_windowEnd =g_sessionOpen+SessionCutoffHours*3600;
   g_orHigh=0; g_orLow=0; g_orCaptured=false; g_dayDone=false;
   g_diagOrFlagged=false;
   g_buyStopTicket=0; g_sellStopTicket=0; g_pendingPlaced=false;
   if(m.day_of_week>=1 && m.day_of_week<=5) g_diagDays++;
}

bool CaptureOpeningRange()
{
   if(TimeCurrent()<g_orEnd) return false;
   int need=OR_Minutes/15;
   double hi=-DBL_MAX,lo=DBL_MAX; int found=0;
   for(int i=0;i<300;i++)
   {
      datetime bt=iTime(_Symbol,PERIOD_M15,i);
      if(bt==0) break;
      if(bt<g_sessionOpen) break;
      if(bt>=g_orEnd) continue;
      hi=MathMax(hi,iHigh(_Symbol,PERIOD_M15,i));
      lo=MathMin(lo,iLow (_Symbol,PERIOD_M15,i));
      found++;
   }
   if(found<need||hi<=lo)
   {
      // only count a failure once the window has clearly passed, otherwise
      // every tick during range-building would be counted as a failure
      if(TimeCurrent()>g_orEnd+3600 && !g_diagOrFlagged)
      { g_diagOrFail++; g_diagOrFlagged=true;
        Print("NY_ORB v3.4: OR capture FAILED for ",TimeToString(g_sessionOpen),
              " (found ",found," of ",need," bars). Check ServerGMTOffsetHours."); }
      return false;
   }
   g_orHigh=hi; g_orLow=lo;
   g_diagOrOk++;
   return true;
}

//+------------------------------------------------------------------+
//| Weekend guard: the 8h window can extend past the Friday close     |
//+------------------------------------------------------------------+
bool PastFridayCutoff(datetime now)
{
   if(!CloseBeforeWeekend) return false;
   MqlDateTime m; TimeToStruct(now,m);
   if(m.day_of_week!=5) return false;                       // 5 = Friday
   return (m.hour>=FridayCloseHourUTC+ServerOffset());
}

//+------------------------------------------------------------------+
void ManagePosition(datetime now)
{
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC)!=(long)MagicNumber) continue;

      bool   isLong=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
      double open  =PositionGetDouble(POSITION_PRICE_OPEN);
      double curSL =PositionGetDouble(POSITION_SL);
      double px    =isLong?SymbolInfoDouble(_Symbol,SYMBOL_BID)
                          :SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      int    dg    =(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);

      if(PastFridayCutoff(now))
      { if(trade.PositionClose(tk)) Print("NY_ORB v3.4: weekend guard close, ticket=",tk); continue; }

      if(UseTimeExit && now>=g_windowEnd)
      { if(trade.PositionClose(tk)) Print("NY_ORB v3.4: time exit, ticket=",tk); continue; }

      if(g_initRisk<=0) continue;
      double profitR=isLong?(px-open)/g_initRisk:(open-px)/g_initRisk;
      double newSL=curSL;

      if(UseBreakeven && !g_beApplied && profitR>=BreakevenTriggerR)
      {
         double be=isLong?open+BreakevenLockR*g_initRisk:open-BreakevenLockR*g_initRisk;
         newSL=isLong?MathMax(newSL,be):MathMin(newSL,be);
         g_beApplied=true;
      }
      if(UseTrailing && profitR>=TrailStartR)
      {
         double tr=isLong?px-TrailDistanceR*g_initRisk:px+TrailDistanceR*g_initRisk;
         newSL=isLong?MathMax(newSL,tr):MathMin(newSL,tr);
      }
      newSL=NormalizeDouble(newSL,dg);
      if(MathAbs(newSL-curSL)>SymbolInfoDouble(_Symbol,SYMBOL_POINT))
         if((isLong && newSL>curSL)||(!isLong && (newSL<curSL||curSL==0)))
            if(trade.PositionModify(tk,newSL,PositionGetDouble(POSITION_TP)))
               UpdateSLVisual(newSL);
   }
}

bool HasOpenPosition()
{
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol &&
         PositionGetInteger(POSITION_MAGIC)==(long)MagicNumber) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| STOP-ENTRY: place BuyStop/SellStop at the range levels the moment |
//| the trend permission is known. Whichever fills first wins; the    |
//| other is cancelled (OCO). Backtested as the stronger of the two    |
//| entry methods pre-slippage - see input comments for the numbers.  |
//+------------------------------------------------------------------+
void PlaceStopEntries(datetime now)
{
   if(g_dayDone || g_pendingPlaced) return;
   if(now>g_windowEnd){ g_dayDone=true; UpdateInfoPanel("window expired - no trade"); return; }
   if(PastFridayCutoff(now)){ g_dayDone=true; UpdateInfoPanel("past Friday cutoff - no new trades"); return; }
   if(HasOpenPosition()) return;

   // Direction permission is decided ONCE, right when the range completes -
   // this matches the backtest exactly (bias sampled at range-end, not
   // re-checked per bar the way the close-confirm path re-checks each bar).
   int allowLong=1, allowShort=1;
   if(UseTrendFilter)
   {
      int b=TrendBias();
      if(b==0)
      {
         g_dayDone=true; g_diagRejNoData++;
         Print("NY_ORB v3.4: trend data UNAVAILABLE at ",TimeToString(now),
               " - standing down. If this count is high, the ",EnumToString(TrendTF),
               " history is not loading in the tester.");
         UpdateInfoPanel("trend data unavailable - done for the day");
         return;
      }
      allowLong  = (b>0) ? 1 : 0;
      allowShort = (b<0) ? 1 : 0;
      if(allowLong==0 && allowShort==0)
      { g_dayDone=true; g_diagRejTrend++; UpdateInfoPanel("breakout direction blocked by trend filter"); return; }
   }

   double spread=(double)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(spread>MaxSpreadPoints)
   {
      g_dayDone=true; g_diagRejSpread++;
      Print("NY_ORB v3.4: spread ",spread," pts too wide - skipping");
      UpdateInfoPanel("skipped - spread too wide");
      return;
   }

   double point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   int    dg   =(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   double stopsLevel=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*point;
   double range=g_orHigh-g_orLow;
   double off=StopOffsetPercent/100.0*range;
   double buyLvl =NormalizeDouble(g_orHigh+off,dg);
   double sellLvl=NormalizeDouble(g_orLow -off,dg);
   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK), bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);

   // broker minimum distance from current price - if the level is already
   // inside it, price has moved too far since the OR closed; skip cleanly
   // rather than risk an invalid-stops rejection.
   bool buyTooClose  = allowLong ==1 && (buyLvl -ask < stopsLevel);
   bool sellTooClose = allowShort==1 && (bid-sellLvl < stopsLevel);

   datetime expiry=g_windowEnd-StopOrderExpireBufferMin*60;
   g_diagOrders++;
   bool anyPlaced=false;

   if(allowLong==1 && !buyTooClose)
   {
      double risk=buyLvl-g_orLow;
      if(risk>0)
      {
         double tp=NormalizeDouble(buyLvl+RiskRewardRatio*risk,dg);
         double sl=NormalizeDouble(g_orLow,dg);
         bool belowMin=false;
         double lots=CalcLotSize(risk,belowMin);
         if(lots>0)
         {
            if(trade.BuyStop(lots,buyLvl,_Symbol,sl,tp,ORDER_TIME_SPECIFIED,expiry,TradeComment))
            { g_buyStopTicket=trade.ResultOrder(); anyPlaced=true; }
            else
               Print("NY_ORB v3.4: BuyStop failed retcode=",trade.ResultRetcode()," ",trade.ResultRetcodeDescription());
         }
         else if(belowMin) g_diagRejLot++;
      }
   }
   if(allowShort==1 && !sellTooClose)
   {
      double risk=g_orHigh-sellLvl;
      if(risk>0)
      {
         double tp=NormalizeDouble(sellLvl-RiskRewardRatio*risk,dg);
         double sl=NormalizeDouble(g_orHigh,dg);
         bool belowMin=false;
         double lots=CalcLotSize(risk,belowMin);
         if(lots>0)
         {
            if(trade.SellStop(lots,sellLvl,_Symbol,sl,tp,ORDER_TIME_SPECIFIED,expiry,TradeComment))
            { g_sellStopTicket=trade.ResultOrder(); anyPlaced=true; }
            else
               Print("NY_ORB v3.4: SellStop failed retcode=",trade.ResultRetcode()," ",trade.ResultRetcodeDescription());
         }
         else if(belowMin) g_diagRejLot++;
      }
   }

   if(!anyPlaced)
   {
      g_dayDone=true;
      // v3.3: say exactly which reason applied, instead of one vague catch-all
      // that made every day's skip look identical and undiagnosable.
      string why="";
      if(buyTooClose)  why+=StringFormat("buy level %.3f is within broker min-stop-distance of ask %.3f (%.0f pts); ",buyLvl,ask,stopsLevel/point);
      if(sellTooClose) why+=StringFormat("sell level %.3f is within broker min-stop-distance of bid %.3f (%.0f pts); ",sellLvl,bid,stopsLevel/point);
      if(g_diagRejLot>0 && why=="") why="position size below broker minimum lot (see the POSITION SIZE TOO SMALL warning above / diagRejLot counter)";
      if(why=="") why="no side was permitted by the trend filter, or risk<=0 (range invalid)";
      Print("NY_ORB v3.4: no pending orders placed - ",why);
      UpdateInfoPanel("skipped - "+why);
      return;
   }

   g_pendingPlaced=true;
   // v3.4: draw the visual only for the side(s) that actually got a working
   // order - previously this always drew a "long" arrow even when only a
   // SellStop was placed (the common case, since the trend filter normally
   // allows exactly one direction), so short setups showed a misleading or
   // missing entry marker.
   if(ShowVisuals)
   {
      if(g_buyStopTicket>0)
         DrawEntryVisuals(true, buyLvl, g_orLow,
                     NormalizeDouble(buyLvl+RiskRewardRatio*(buyLvl-g_orLow),dg), now);
      if(g_sellStopTicket>0)
         DrawEntryVisuals(false, sellLvl, g_orHigh,
                     NormalizeDouble(sellLvl-RiskRewardRatio*(g_orHigh-sellLvl),dg), now);
   }
   Print("NY_ORB v3.4: pending orders placed  buyStop=",(g_buyStopTicket>0?buyLvl:0),
         "  sellStop=",(g_sellStopTicket>0?sellLvl:0)," expiry=",TimeToString(expiry));
   UpdateInfoPanel("pending stop order(s) working");
}

//+------------------------------------------------------------------+
//| Watch pending stop orders: cancel the losing side once one fills, |
//| cancel both at window end / Friday cutoff if neither ever fills.  |
//+------------------------------------------------------------------+
void ManagePendingOrders(datetime now)
{
   if(!g_pendingPlaced) return;

   bool haveOpen=HasOpenPosition();
   if(haveOpen)
   {
      // OCO: whichever side is still pending gets cancelled
      if(g_buyStopTicket>0 && OrderSelect(g_buyStopTicket))
      { trade.OrderDelete(g_buyStopTicket); g_diagStopCancelledOCO++; }
      if(g_sellStopTicket>0 && OrderSelect(g_sellStopTicket))
      { trade.OrderDelete(g_sellStopTicket); g_diagStopCancelledOCO++; }
      if(g_initRisk<=0)      // just filled this tick - capture its risk for BE/trailing
      {
         for(int i=PositionsTotal()-1;i>=0;i--)
         {
            ulong tk=PositionGetTicket(i);
            if(tk==0) continue;
            if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
            if(PositionGetInteger(POSITION_MAGIC)!=(long)MagicNumber) continue;
            bool isLong=(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY);
            double sl=PositionGetDouble(POSITION_SL), open=PositionGetDouble(POSITION_PRICE_OPEN);
            g_initRisk=isLong?(open-sl):(sl-open);
            g_beApplied=false;
            g_diagFilled++; g_diagStopFilled++;

            // v3.4: capture the fill for the entry->close connector line
            g_activePositionId=(long)PositionGetInteger(POSITION_IDENTIFIER);
            g_activeEntryTime =(datetime)PositionGetInteger(POSITION_TIME);
            g_activeEntryPrice=open;
            g_activeIsLong    =isLong;
            g_activeTag       =BuildTag(g_activeEntryTime,isLong);
            g_haveActive      =true;
         }
      }
      g_buyStopTicket=0; g_sellStopTicket=0; g_pendingPlaced=false; g_dayDone=true;
      UpdateInfoPanel("IN TRADE (stop-entry filled)");
      return;
   }

   // neither side has filled yet - expire both once the window closes
   if(now>=g_windowEnd || PastFridayCutoff(now))
   {
      if(g_buyStopTicket>0 && OrderSelect(g_buyStopTicket))
      { trade.OrderDelete(g_buyStopTicket); g_diagStopExpired++; }
      if(g_sellStopTicket>0 && OrderSelect(g_sellStopTicket))
      { trade.OrderDelete(g_sellStopTicket); g_diagStopExpired++; }
      g_buyStopTicket=0; g_sellStopTicket=0; g_pendingPlaced=false; g_dayDone=true;
      UpdateInfoPanel("pending orders expired unfilled - done for the day");
   }
}

//+------------------------------------------------------------------+
//| CLOSE-CONFIRMATION: wait for a closed M15 bar beyond the range,   |
//| fill at the next bar's open. The v2/v3 behaviour, kept as the     |
//| slippage-robust alternative to stop-entry (see input comments).   |
//+------------------------------------------------------------------+
void CheckBreakoutAndEnter(datetime now)
{
   if(g_dayDone) return;
   if(now>g_windowEnd){ g_dayDone=true; UpdateInfoPanel("window expired - no trade"); return; }
   if(PastFridayCutoff(now)){ g_dayDone=true; UpdateInfoPanel("past Friday cutoff - no new trades"); return; }
   if(HasOpenPosition()) return;

   datetime lastClosed=iTime(_Symbol,PERIOD_M15,1);
   if(lastClosed==g_lastBarChecked) return;
   g_lastBarChecked=lastClosed;
   if(lastClosed<g_orEnd) return;

   double c=iClose(_Symbol,PERIOD_M15,1);
   bool up=c>g_orHigh, dn=c<g_orLow;
   if(up==dn){ UpdateInfoPanel("waiting for breakout"); return; }
   g_diagBreakout++;

   if(UseTrendFilter)
   {
      int b=TrendBias();
      if(b==0)
      {
         // Distinguish "no trend data" from "the filter disagreed". v3 lumped
         // these together, so a data problem looked like a normal rejection.
         g_dayDone=true; g_diagRejNoData++;
         Print("NY_ORB v3.4: trend data UNAVAILABLE at ",TimeToString(TimeCurrent()),
               " - standing down. If this count is high, the ",EnumToString(TrendTF),
               " history is not loading in the tester.");
         UpdateInfoPanel("trend data unavailable - done for the day");
         return;
      }
      if((up&&b<0)||(dn&&b>0))
      {
         g_dayDone=true; g_diagRejTrend++;
         Print("NY_ORB v3.4: ",(up?"UP":"DOWN")," breakout rejected by trend filter - done for the day");
         UpdateInfoPanel("breakout rejected by trend filter - done for the day");
         return;
      }
   }

   double spread=(double)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(spread>MaxSpreadPoints)
   {
      g_dayDone=true; g_diagRejSpread++;
      Print("NY_ORB v3.4: spread ",spread," pts too wide - skipping");
      UpdateInfoPanel("skipped - spread too wide");
      return;
   }

   double ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   int    dg =(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   bool   isLong=up;
   double entry,sl,tp,risk;
   if(isLong){ entry=ask; sl=g_orLow;  risk=entry-sl; }
   else      { entry=bid; sl=g_orHigh; risk=sl-entry; }
   if(risk<=0){ g_dayDone=true; return; }
   tp=isLong?entry+RiskRewardRatio*risk:entry-RiskRewardRatio*risk;
   sl=NormalizeDouble(sl,dg); tp=NormalizeDouble(tp,dg);

   bool belowMin=false;
   double lots=CalcLotSize(risk,belowMin);
   if(lots<=0)
   {
      g_dayDone=true; g_diagRejLot++;
      if(belowMin)
         Print("NY_ORB v3.4: SKIPPED - required lot below broker minimum; taking it would risk more than ",
               RiskPercent,"%. Increase deposit/RiskPercent or set SkipIfBelowMinLot=false.");
      UpdateInfoPanel("skipped - size below minimum lot");
      return;
   }

   g_diagOrders++;
   bool ok=isLong?trade.Buy (lots,_Symbol,0.0,sl,tp,TradeComment)
                 :trade.Sell(lots,_Symbol,0.0,sl,tp,TradeComment);
   if(ok)
   {
      g_diagFilled++;
      g_initRisk=risk; g_beApplied=false;
      Print("NY_ORB v3.4: ",(isLong?"LONG":"SHORT")," lots=",lots," SL=",sl," TP=",tp,
            " OR[",g_orLow,",",g_orHigh,"] risk=",DoubleToString(risk,2));
      DrawEntryVisuals(isLong,(isLong?ask:bid),sl,tp,TimeCurrent());
      UpdateInfoPanel(StringFormat("IN TRADE %s %.2f lots",(isLong?"LONG":"SHORT"),lots));

      // v3.4: capture the fill for the entry->close connector line
      CaptureActivePositionIfAny();
   }
   else
   {
      Print("NY_ORB v3.4: order FAILED retcode=",trade.ResultRetcode()," ",
            trade.ResultRetcodeDescription()," lots=",lots," sl=",sl," tp=",tp);
      UpdateInfoPanel("order failed");
   }
   g_dayDone=true;   // one decision per day either way
}

//+------------------------------------------------------------------+
void OnTick()
{
   datetime now=TimeCurrent();
   CheckNewDay(now);
   if(UseStopEntry) ManagePendingOrders(now);  // OCO cancel / expiry, before position mgmt
   ManagePosition(now);                        // must run every tick
   CheckForClosedPosition();                   // v3.4: draw the entry->close line the moment it closes

   if(now<g_sessionOpen){ UpdateInfoPanel("pre-session"); return; }
   if(!g_orCaptured)
   {
      g_orCaptured=CaptureOpeningRange();
      if(!g_orCaptured){ UpdateInfoPanel("building opening range"); return; }
      DrawORVisuals();
   }
   if(UseStopEntry) PlaceStopEntries(now);
   else             CheckBreakoutAndEnter(now);
}
//+------------------------------------------------------------------+
