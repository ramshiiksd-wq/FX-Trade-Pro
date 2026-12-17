//+------------------------------------------------------------------+
//| CandleScalper_Demo.mq5                                            |
//| Separate DEMO test EA (not the bridge). Trades the candle         |
//| patterns from the owner's charts on M5 and M15 by itself:         |
//|   Flag / pause, Engulfing, Doji break, Pin bar / shooting star,   |
//|   Inside bar, Big candle after a run, Run-pause-break (v1.20).    |
//| v1.20: fixed small $ SL / TP mode (default SL $2, TP $1.5) + M1.   |
//| v1.30: candle exit: close when an opposite candle closes in profit.|
//| Market orders only, every signal taken at once, SL + TP on each.  |
//| DEMO ONLY by default (InpDemoOnly). Own magic number: the bridge  |
//| EA and the app are not touched.                                   |
//| NOTE: in the 1-year XM test (Jul 2025 - Nov 2026) most 5M candle  |
//| patterns LOST after the spread. Test on demo before any real use. |
//+------------------------------------------------------------------+
#property copyright "FX Trade / XAU Gold Pro"
#property version   "1.30"

#include <Trade\Trade.mqh>

//--- general
input double InpLot            = 0.10;   // Lot per position (rounded to the symbol's min / step)
input int    InpPositionsPerSignal = 3; // v1.10: positions opened at the same time for every signal (1-10)
input bool   InpSplitTP        = false;  // v1.10: false = all positions same TP; true = TPs spread 1R ... full target (e.g. 1R / 2R / 3R)
input bool   InpDemoOnly       = true;   // Trade only on a DEMO account (set false yourself to allow REAL)
input long   InpMagic          = 2612170; // Magic number (different from the bridge EA)
input string InpSymbol         = "";     // Symbol ("" = the chart's symbol, e.g. GOLDmicro)
input double InpMaxSpread      = 1.00;   // Skip a signal when the spread ($) is above this (0 = off)
input int    InpMaxOpen        = 0;      // Max open positions of this EA (0 = no limit)
input double InpBreakevenR     = 0.0;    // Move SL to entry after +R (0 = off, 1 = after +1x the stop)
//--- timeframes
input bool   InpUseM1          = true;   // v1.20: trade M1 candles
input bool   InpUseM5          = true;   // Trade M5 candles
input bool   InpUseM15         = true;   // Trade M15 candles
//--- patterns (ON / OFF)
input bool   InpFlag           = true;   // Flag / pause: strong move, small pause, break (target 3R)
input bool   InpEngulf         = true;   // Engulfing candle (target 2R)
input bool   InpDoji           = true;   // Doji break: doji, next candle closes beyond it (target 2R)
input bool   InpPinBar         = true;   // Pin bar / shooting star: long rejection wick (target 2R)
input bool   InpInsideBar      = true;   // Inside bar break (target 2R)
input bool   InpBigCandle      = true;   // v1.20: big red candle after a run up (SELL) / big green after a run down (BUY)
input bool   InpPauseBreak     = true;   // v1.20: run, 2 small candles at the top/bottom, close beyond them
//--- rules
//--- v1.20 fixed small SL / TP (owner request). XM test 2026-12-17: this LOST on M1/M5/M15 for TP $3-5 / SL $2-5. DEMO first.
input bool   InpFixedUSD       = true;   // true = every order uses the fixed $ SL / TP below; false = old pattern stop + R target
input double InpFixedSL        = 2.0;    // Stop loss in USD price move (e.g. 2.0)
input double InpFixedTP        = 1.5;    // Take profit in USD price move (owner: default 1.5)
//--- v1.30 candle exit (owner request): close a position early when a candle of its timeframe closes
//    the other colour and the position is at least InpCandleExitMin USD in profit. TP then = InpCandleExitMaxTP.
//    XM M1 test 2026-12-17 (SL $2-3, max TP $4, min $0.5-1): still lost overall. DEMO first.
input bool   InpCandleExit     = true;   // Close on opposite candle when in profit
input double InpCandleExitMin  = 1.0;    // Smallest profit (USD price move) to close on an opposite candle
input double InpCandleExitMaxTP = 4.0;   // TP (USD) used when the candle exit is ON (the most a trade can make)
input bool   InpTrendFilter    = true;   // Only with the EMA50 trend (BUY above EMA50, SELL below)
input double InpRR             = 2.0;    // Target = stop x this (Engulfing, Doji, Pin bar, Inside bar)
input double InpFlagRR         = 3.0;    // Target = stop x this (Flag)
input double InpSLBufferATR    = 0.10;   // Stop goes this many ATR beyond the pattern
input double InpMinSLATR       = 0.30;   // Smallest stop (x ATR14)
input double InpMaxSLATR       = 4.00;   // Largest stop (x ATR14); a wider pattern is skipped
input bool   InpLogCSV         = true;   // Save every signal to Files\Common\CandleScalper_signals.csv

CTrade   trade;
//--- forward declarations
bool   IsDemo();
void   Work();
void   Scan(ENUM_TIMEFRAMES tf, int hAtr, int hEma, string tfName);
void   Fire(int side, double risk, double rr, double atr, string pat, string tfName, string why);
void   Skip(string tag, string sideTxt, string why);
double NormLot(double lot);
int    CountOpen();
void   ManageBreakeven();
void   LogCSV(string tag, string sideTxt, double price, double sl, double tp, string status, string why);
void   ShowStatus();
void   CandleExit(ENUM_TIMEFRAMES tf, string tfName);
string   g_sym;
datetime g_lastM1 = 0, g_lastM5 = 0, g_lastM15 = 0;
int      g_atr1 = INVALID_HANDLE, g_ema1 = INVALID_HANDLE;
int      g_atr5 = INVALID_HANDLE, g_atr15 = INVALID_HANDLE, g_ema5 = INVALID_HANDLE, g_ema15 = INVALID_HANDLE;
int      g_sent = 0, g_skipped = 0;
string   g_last = "";

//+------------------------------------------------------------------+
int OnInit()
{
   g_sym = (InpSymbol == "" ? _Symbol : InpSymbol);
   if(!SymbolSelect(g_sym, true)) { Print("CandleScalper: symbol ", g_sym, " not found"); return INIT_FAILED; }
   g_atr1  = iATR(g_sym, PERIOD_M1, 14);
   g_ema1  = iMA(g_sym, PERIOD_M1, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_atr5  = iATR(g_sym, PERIOD_M5, 14);
   g_atr15 = iATR(g_sym, PERIOD_M15, 14);
   g_ema5  = iMA(g_sym, PERIOD_M5, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_ema15 = iMA(g_sym, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);
   if(g_atr1 == INVALID_HANDLE || g_ema1 == INVALID_HANDLE || g_atr5 == INVALID_HANDLE || g_atr15 == INVALID_HANDLE || g_ema5 == INVALID_HANDLE || g_ema15 == INVALID_HANDLE)
   { Print("CandleScalper: indicator handles failed"); return INIT_FAILED; }
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(g_sym);
   trade.SetDeviationInPoints(100);
   g_lastM1  = iTime(g_sym, PERIOD_M1, 0);
   g_lastM5  = iTime(g_sym, PERIOD_M5, 0);      // start with the next closed candle (no old signals)
   g_lastM15 = iTime(g_sym, PERIOD_M15, 0);
   Print("CandleScalper Demo v1.30 started on ", g_sym, " | account ", (IsDemo() ? "DEMO" : "REAL"),
         (InpDemoOnly && !IsDemo() ? " -> NOT TRADING (InpDemoOnly)" : ""));
   EventSetTimer(1);
   ShowStatus();
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   IndicatorRelease(g_atr1); IndicatorRelease(g_ema1); IndicatorRelease(g_atr5); IndicatorRelease(g_atr15); IndicatorRelease(g_ema5); IndicatorRelease(g_ema15);
   Comment("");
}

bool IsDemo() { return AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO; }

void OnTick()  { Work(); }
void OnTimer() { Work(); }

//+------------------------------------------------------------------+
void Work()
{
   if(InpBreakevenR > 0) ManageBreakeven();
   if(InpUseM1)
   {
      datetime t = iTime(g_sym, PERIOD_M1, 0);
      if(t > 0 && t != g_lastM1) { g_lastM1 = t; if(InpCandleExit) CandleExit(PERIOD_M1, "M1"); Scan(PERIOD_M1, g_atr1, g_ema1, "M1"); }
   }
   if(InpUseM5)
   {
      datetime t = iTime(g_sym, PERIOD_M5, 0);
      if(t > 0 && t != g_lastM5) { g_lastM5 = t; if(InpCandleExit) CandleExit(PERIOD_M5, "M5"); Scan(PERIOD_M5, g_atr5, g_ema5, "M5"); }
   }
   if(InpUseM15)
   {
      datetime t = iTime(g_sym, PERIOD_M15, 0);
      if(t > 0 && t != g_lastM15) { g_lastM15 = t; if(InpCandleExit) CandleExit(PERIOD_M15, "M15"); Scan(PERIOD_M15, g_atr15, g_ema15, "M15"); }
   }
}

//+------------------------------------------------------------------+
//| Patterns on the last CLOSED candle (index 1)                      |
//+------------------------------------------------------------------+
void Scan(ENUM_TIMEFRAMES tf, int hAtr, int hEma, string tfName)
{
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(g_sym, tf, 0, 20, r) < 20) return;
   double atrA[], emaA[];
   ArraySetAsSeries(atrA, true); ArraySetAsSeries(emaA, true);
   if(CopyBuffer(hAtr, 0, 0, 6, atrA) < 6) return;
   if(CopyBuffer(hEma, 0, 0, 2, emaA) < 2) return;
   double atr = atrA[1], ema = emaA[1];
   if(atr <= 0) return;

   double o1 = r[1].open, h1 = r[1].high, l1 = r[1].low, c1 = r[1].close;
   double o2 = r[2].open, h2 = r[2].high, l2 = r[2].low, c2 = r[2].close;
   double h3 = r[3].high, l3 = r[3].low;
   double body1 = MathAbs(c1 - o1), body2 = MathAbs(c2 - o2);
   double buf = InpSLBufferATR * atr;
   bool upOK = (!InpTrendFilter || c1 > ema), dnOK = (!InpTrendFilter || c1 < ema);

   // 1) Flag / pause: close moved >= 2 ATR over 10 candles (bars 14 -> 4), then a 2-candle pause (bars 3, 2) that pulls back
   //    less than half and spans <= 60% of the move; candle 1 closes beyond the pause.
   if(InpFlag)
   {
      double fh = MathMax(r[2].high, r[3].high), fl = MathMin(r[2].low, r[3].low);
      double cend = r[4].close, cst = r[14].close, aImp = atrA[4] > 0 ? atrA[4] : atr;
      double up = cend - cst, dn = cst - cend;
      if(up >= 2 * aImp && fl > cend - 0.5 * up && fh - fl <= 0.6 * up && c1 > fh && upOK)
         Fire(+1, c1 - (fl - buf), InpFlagRR, atr, "FLAG", tfName, StringFormat("bull flag: +%.1f move, pause %.2f-%.2f", up, fl, fh));
      if(dn >= 2 * aImp && fh < cend + 0.5 * dn && fh - fl <= 0.6 * dn && c1 < fl && dnOK)
         Fire(-1, (fh + buf) - c1, InpFlagRR, atr, "FLAG", tfName, StringFormat("bear flag: -%.1f move, pause %.2f-%.2f", dn, fl, fh));
   }
   // 2) Engulfing: candle 1 body swallows the opposite candle 2
   if(InpEngulf)
   {
      if(c2 < o2 && c1 > o1 && o1 <= c2 && c1 >= o2 && body1 > body2 && upOK)
         Fire(+1, c1 - (l1 - buf), InpRR, atr, "ENG", tfName, "bullish engulfing");
      if(c2 > o2 && c1 < o1 && o1 >= c2 && c1 <= o2 && body1 > body2 && dnOK)
         Fire(-1, (h1 + buf) - c1, InpRR, atr, "ENG", tfName, "bearish engulfing");
   }
   // 3) Doji break: candle 2 body <= 25% of its range (range > 0.3 ATR); candle 1 closes beyond it
   if(InpDoji)
   {
      double rg2 = h2 - l2;
      if(rg2 > 0.3 * atr && body2 <= 0.25 * rg2)
      {
         if(c1 > h2 && upOK) Fire(+1, c1 - (l2 - buf), InpRR, atr, "DOJI", tfName, StringFormat("doji %.2f-%.2f broken up", l2, h2));
         if(c1 < l2 && dnOK) Fire(-1, (h2 + buf) - c1, InpRR, atr, "DOJI", tfName, StringFormat("doji %.2f-%.2f broken down", l2, h2));
      }
   }
   // 4) Pin bar / shooting star: wick >= 2x body and >= 60% of the candle, candle > 0.5 ATR
   if(InpPinBar)
   {
      double rg1 = h1 - l1;
      double lw = MathMin(o1, c1) - l1, uw = h1 - MathMax(o1, c1);
      if(rg1 > 0.5 * atr)
      {
         if(lw >= 2 * body1 && lw >= 0.6 * rg1 && upOK) Fire(+1, c1 - (l1 - buf), InpRR, atr, "PIN", tfName, "bullish pin bar (hammer)");
         if(uw >= 2 * body1 && uw >= 0.6 * rg1 && dnOK) Fire(-1, (h1 + buf) - c1, InpRR, atr, "PIN", tfName, "shooting star");
      }
   }
   // 5) Inside bar: candle 2 inside candle 3, candle 1 closes beyond candle 2
   if(InpInsideBar)
   {
      if(h2 < h3 && l2 > l3)
      {
         if(c1 > h2 && upOK) Fire(+1, c1 - (l1 - buf), InpRR, atr, "IB", tfName, "inside-bar break up");
         if(c1 < l2 && dnOK) Fire(-1, (h1 + buf) - c1, InpRR, atr, "IB", tfName, "inside-bar break down");
      }
   }
   // 6) v1.20 Big candle: candle 2 strong (body > 0.5 ATR) at the end of a 2-ATR run (bars 8 -> 2),
   //    candle 1 opposite, body > 80% of candle 2 and closes past the middle of candle 2
   if(InpBigCandle)
   {
      double a = atrA[2] > 0 ? atrA[2] : atr;
      double bg = c2 - o2, br = o1 - c1;
      double lo = r[3].low, hi = r[3].high;
      for(int k = 4; k <= 8; k++) { lo = MathMin(lo, r[k].low); hi = MathMax(hi, r[k].high); }
      if(bg > 0.5 * a && br > 0.8 * bg && c1 < o2 + 0.5 * bg && c2 - lo >= 2 * a && dnOK)
         Fire(-1, MathMax(h1, h2) + buf - c1, InpRR, atr, "BIG", tfName, StringFormat("big red after +%.1f run", c2 - lo));
      if(-bg > 0.5 * a && -br > -0.8 * bg && c1 > o2 + 0.5 * bg && hi - c2 >= 2 * a && upOK)
         Fire(+1, c1 - (MathMin(l1, l2) - buf), InpRR, atr, "BIG", tfName, StringFormat("big green after -%.1f run", hi - c2));
   }
   // 7) v1.20 Run-pause-break: 2-ATR run into bar 4, candles 3 and 2 small (<= 0.6 ATR) near the top/bottom, candle 1 closes beyond them
   if(InpPauseBreak)
   {
      double a = atrA[4] > 0 ? atrA[4] : atr;
      if(h2 - l2 <= 0.6 * a && h3 - l3 <= 0.6 * a)
      {
         double lo = r[4].low, hi = r[4].high, top = MathMax(h1, h2), bot = MathMin(l1, l2);
         for(int k = 5; k <= 14; k++) { lo = MathMin(lo, r[k].low); hi = MathMax(hi, r[k].high); }
         for(int k = 2; k <= 14; k++) { top = MathMax(top, r[k].high); bot = MathMin(bot, r[k].low); }
         double ph = MathMax(h2, h3), pl = MathMin(l2, l3), c4 = r[4].close;
         if(c4 - lo >= 2 * a && ph >= top - 0.3 * a && c1 < pl && dnOK)
            Fire(-1, top + buf - c1, InpRR, atr, "PAUSE", tfName, StringFormat("pause %.2f-%.2f at top broken down", pl, ph));
         if(hi - c4 >= 2 * a && pl <= bot + 0.3 * a && c1 > ph && upOK)
            Fire(+1, c1 - (bot - buf), InpRR, atr, "PAUSE", tfName, StringFormat("pause %.2f-%.2f at bottom broken up", pl, ph));
      }
   }
   ShowStatus();
}

//+------------------------------------------------------------------+
//| One market order with SL and TP from the live price              |
//+------------------------------------------------------------------+
void Fire(int side, double risk, double rr, double atr, string pat, string tfName, string why)
{
   string tag = pat + "-" + tfName;
   string sideTxt = (side > 0 ? "BUY" : "SELL");
   if(InpDemoOnly && !IsDemo()) { Skip(tag, sideTxt, "REAL account and InpDemoOnly is ON"); return; }
   if(InpFixedUSD) risk = InpFixedSL;                              // v1.20: fixed small $ stop
   else if(risk < InpMinSLATR * atr) risk = InpMinSLATR * atr;
   if(!InpFixedUSD && risk > InpMaxSLATR * atr) { Skip(tag, sideTxt, StringFormat("stop $%.2f is wider than %.1f ATR", risk, InpMaxSLATR)); return; }
   if(InpMaxOpen > 0 && CountOpen() >= InpMaxOpen) { Skip(tag, sideTxt, "max open positions reached"); return; }

   double ask = SymbolInfoDouble(g_sym, SYMBOL_ASK), bid = SymbolInfoDouble(g_sym, SYMBOL_BID);
   if(ask <= 0 || bid <= 0) { Skip(tag, sideTxt, "no price"); return; }
   if(InpMaxSpread > 0 && ask - bid > InpMaxSpread) { Skip(tag, sideTxt, StringFormat("spread %.2f > %.2f", ask - bid, InpMaxSpread)); return; }

   int    digits = (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS);
   double point  = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   double minStop = (double)SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL) * point + (ask - bid);
   if(risk < minStop) risk = minStop;

   double lot = NormLot(InpLot);
   int    nPos = MathMax(1, MathMin(10, InpPositionsPerSignal));
   for(int k = 0; k < nPos; k++)                                   // v1.10: several positions at once, one market order each
   {
      if(InpMaxOpen > 0 && CountOpen() >= InpMaxOpen) { Skip(tag, sideTxt, "max open positions reached"); return; }
      ask = SymbolInfoDouble(g_sym, SYMBOL_ASK); bid = SymbolInfoDouble(g_sym, SYMBOL_BID);
      double price = (side > 0 ? ask : bid);
      double rrK = rr;
      if(InpSplitTP && nPos > 1) rrK = 1.0 + (rr - 1.0) * k / (nPos - 1);   // e.g. 1R, 2R, 3R
      double sl = NormalizeDouble(price - side * risk, digits);
      double tp = NormalizeDouble(price + side * (InpFixedUSD ? (InpCandleExit ? InpCandleExitMaxTP : InpFixedTP) : risk * rrK), digits);   // v1.20: fixed $ TP
      string cmt = "CS-" + tag + (nPos > 1 ? "-" + IntegerToString(k + 1) : "");
      bool ok = (side > 0 ? trade.Buy(lot, g_sym, 0.0, sl, tp, cmt) : trade.Sell(lot, g_sym, 0.0, sl, tp, cmt));
      uint rc = trade.ResultRetcode();
      if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED))
      {
         g_sent++;
         g_last = StringFormat("%s %s %s x%d @%.2f SL %.2f TP %.2f", TimeToString(TimeCurrent(), TIME_MINUTES), sideTxt, tag, k + 1, price, sl, tp);
         Print("CandleScalper SENT ", sideTxt, " ", cmt, " lot ", DoubleToString(lot, 2), " @", DoubleToString(price, digits),
               " SL ", DoubleToString(sl, digits), " TP ", DoubleToString(tp, digits), " (", why, ")");
         LogCSV(cmt, sideTxt, price, sl, tp, "SENT", why);
      }
      else Skip(cmt, sideTxt, "order failed: " + IntegerToString((int)rc) + " " + trade.ResultRetcodeDescription());
   }
}

void Skip(string tag, string sideTxt, string why)
{
   g_skipped++;
   g_last = StringFormat("%s %s %s skipped: %s", TimeToString(TimeCurrent(), TIME_MINUTES), sideTxt, tag, why);
   Print("CandleScalper SKIPPED ", sideTxt, " ", tag, ": ", why);
   LogCSV(tag, sideTxt, 0, 0, 0, "SKIPPED", why);
}

double NormLot(double lot)
{
   double mn = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX), st = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   if(st <= 0) st = 0.01;
   lot = MathMax(mn, MathMin(mx, lot));
   lot = MathFloor(lot / st + 0.5) * st;
   return NormalizeDouble(lot, 2);
}

int CountOpen()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic && PositionGetString(POSITION_SYMBOL) == g_sym) n++;
   }
   return n;
}

//--- optional: stop to entry after +InpBreakevenR x the original stop
void ManageBreakeven()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      double open = PositionGetDouble(POSITION_PRICE_OPEN), sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      long type = PositionGetInteger(POSITION_TYPE);
      if(sl <= 0 || tp <= 0) continue;
      double risk = MathAbs(open - sl);                                // stop distance (before break-even, sl is still the original)
      double cur = (type == POSITION_TYPE_BUY ? SymbolInfoDouble(g_sym, SYMBOL_BID) : SymbolInfoDouble(g_sym, SYMBOL_ASK));
      if(type == POSITION_TYPE_BUY && sl < open && cur - open >= InpBreakevenR * risk) trade.PositionModify(tk, open, tp);
      if(type == POSITION_TYPE_SELL && sl > open && open - cur >= InpBreakevenR * risk) trade.PositionModify(tk, open, tp);
   }
}

void LogCSV(string tag, string sideTxt, double price, double sl, double tp, string status, string why)
{
   if(!InpLogCSV) return;
   string fn = "CandleScalper_signals.csv";
   bool isNew = !FileIsExist(fn, FILE_COMMON);
   int fh = FileOpen(fn, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
   if(fh == INVALID_HANDLE) return;
   FileSeek(fh, 0, SEEK_END);
   if(isNew) FileWrite(fh, "Server time", "Pattern-TF", "Side", "Price", "SL", "TP", "Status", "Why");
   FileWrite(fh, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), tag, sideTxt,
             DoubleToString(price, 2), DoubleToString(sl, 2), DoubleToString(tp, 2), status, why);
   FileClose(fh);
}

void ShowStatus()
{
   string acct = IsDemo() ? "DEMO" : "REAL";
   string state = (InpDemoOnly && !IsDemo()) ? "NOT TRADING (REAL account, InpDemoOnly ON)" : "TRADING";
   Comment("CandleScalper Demo v1.30 | ", (InpFixedUSD ? StringFormat("SL $%.2f TP $%.2f | ", InpFixedSL, (InpCandleExit ? InpCandleExitMaxTP : InpFixedTP)) : ""), (InpCandleExit ? StringFormat("candle exit >= $%.2f | ", InpCandleExitMin) : ""), "x", MathMax(1, MathMin(10, InpPositionsPerSignal)), " per signal | ", g_sym, " | ", acct, " | ", state,
           "\nTimeframes: ", (InpUseM1 ? "M1 " : ""), (InpUseM5 ? "M5 " : ""), (InpUseM15 ? "M15" : ""),
           " | Patterns: ", (InpFlag ? "Flag " : ""), (InpEngulf ? "Engulf " : ""), (InpDoji ? "Doji " : ""), (InpPinBar ? "Pin " : ""), (InpInsideBar ? "Inside " : ""), (InpBigCandle ? "Big " : ""), (InpPauseBreak ? "Pause" : ""),
           "\nOpen now: ", CountOpen(), " | sent ", g_sent, " | skipped ", g_skipped,
           "\nLast: ", g_last);
}
//+------------------------------------------------------------------+

//--- v1.30: on a new candle of tf, close this EA's positions opened on tf when the closed candle is against them and profit >= min
void CandleExit(ENUM_TIMEFRAMES tf, string tfName)
{
   double o = iOpen(g_sym, tf, 1), c = iClose(g_sym, tf, 1);
   if(o <= 0 || c <= 0 || o == c) return;
   int candle = (c > o ? +1 : -1);
   string key = "-" + tfName;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      string cmt = PositionGetString(POSITION_COMMENT);          // e.g. CS-BIG-M5-2
      int p = StringFind(cmt, key);
      if(p < 0) continue;
      int after = p + StringLen(key);
      if(after < StringLen(cmt) && StringSubstr(cmt, after, 1) != "-") continue;   // "-M1" must not match "-M15"
      long type = PositionGetInteger(POSITION_TYPE);
      int side = (type == POSITION_TYPE_BUY ? +1 : -1);
      if(candle == side) continue;
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double cur = (side > 0 ? SymbolInfoDouble(g_sym, SYMBOL_BID) : SymbolInfoDouble(g_sym, SYMBOL_ASK));
      double prof = side * (cur - open);
      if(prof < InpCandleExitMin) continue;
      if(trade.PositionClose(tk))
      {
         g_last = StringFormat("%s closed %s +$%.2f (opposite %s candle)", TimeToString(TimeCurrent(), TIME_MINUTES), cmt, prof, tfName);
         Print("CandleScalper CANDLE EXIT ", cmt, " +$", DoubleToString(prof, 2));
         LogCSV(cmt, (side > 0 ? "BUY" : "SELL"), cur, 0, 0, "CANDLE EXIT", StringFormat("opposite %s candle, +$%.2f", tfName, prof));
      }
   }
}
