//+------------------------------------------------------------------+
//| CandleScalper_Demo.mq5                                            |
//| Separate DEMO test EA (not the bridge). Trades the candle         |
//| patterns from the owner's charts on M5 and M15 by itself:         |
//|   Flag / pause, Engulfing, Doji break, Pin bar / shooting star,   |
//|   Inside bar.                                                     |
//| Market orders only, every signal taken at once, SL + TP on each.  |
//| DEMO ONLY by default (InpDemoOnly). Own magic number: the bridge  |
//| EA and the app are not touched.                                   |
//| NOTE: in the 1-year XM test (Jul 2025 - Nov 2026) most 5M candle  |
//| patterns LOST after the spread. Test on demo before any real use. |
//+------------------------------------------------------------------+
#property copyright "FX Trade / XAU Gold Pro"
#property version   "1.10"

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
input bool   InpUseM5          = true;   // Trade M5 candles
input bool   InpUseM15         = true;   // Trade M15 candles
//--- patterns (ON / OFF)
input bool   InpFlag           = true;   // Flag / pause: strong move, small pause, break (target 3R)
input bool   InpEngulf         = true;   // Engulfing candle (target 2R)
input bool   InpDoji           = true;   // Doji break: doji, next candle closes beyond it (target 2R)
input bool   InpPinBar         = true;   // Pin bar / shooting star: long rejection wick (target 2R)
input bool   InpInsideBar      = true;   // Inside bar break (target 2R)
//--- rules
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
string   g_sym;
datetime g_lastM5 = 0, g_lastM15 = 0;
int      g_atr5 = INVALID_HANDLE, g_atr15 = INVALID_HANDLE, g_ema5 = INVALID_HANDLE, g_ema15 = INVALID_HANDLE;
int      g_sent = 0, g_skipped = 0;
string   g_last = "";

//+------------------------------------------------------------------+
int OnInit()
{
   g_sym = (InpSymbol == "" ? _Symbol : InpSymbol);
   if(!SymbolSelect(g_sym, true)) { Print("CandleScalper: symbol ", g_sym, " not found"); return INIT_FAILED; }
   g_atr5  = iATR(g_sym, PERIOD_M5, 14);
   g_atr15 = iATR(g_sym, PERIOD_M15, 14);
   g_ema5  = iMA(g_sym, PERIOD_M5, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_ema15 = iMA(g_sym, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);
   if(g_atr5 == INVALID_HANDLE || g_atr15 == INVALID_HANDLE || g_ema5 == INVALID_HANDLE || g_ema15 == INVALID_HANDLE)
   { Print("CandleScalper: indicator handles failed"); return INIT_FAILED; }
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetTypeFillingBySymbol(g_sym);
   trade.SetDeviationInPoints(100);
   g_lastM5  = iTime(g_sym, PERIOD_M5, 0);      // start with the next closed candle (no old signals)
   g_lastM15 = iTime(g_sym, PERIOD_M15, 0);
   Print("CandleScalper Demo v1.10 started on ", g_sym, " | account ", (IsDemo() ? "DEMO" : "REAL"),
         (InpDemoOnly && !IsDemo() ? " -> NOT TRADING (InpDemoOnly)" : ""));
   EventSetTimer(1);
   ShowStatus();
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   IndicatorRelease(g_atr5); IndicatorRelease(g_atr15); IndicatorRelease(g_ema5); IndicatorRelease(g_ema15);
   Comment("");
}

bool IsDemo() { return AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_DEMO; }

void OnTick()  { Work(); }
void OnTimer() { Work(); }

//+------------------------------------------------------------------+
void Work()
{
   if(InpBreakevenR > 0) ManageBreakeven();
   if(InpUseM5)
   {
      datetime t = iTime(g_sym, PERIOD_M5, 0);
      if(t > 0 && t != g_lastM5) { g_lastM5 = t; Scan(PERIOD_M5, g_atr5, g_ema5, "M5"); }
   }
   if(InpUseM15)
   {
      datetime t = iTime(g_sym, PERIOD_M15, 0);
      if(t > 0 && t != g_lastM15) { g_lastM15 = t; Scan(PERIOD_M15, g_atr15, g_ema15, "M15"); }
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
   if(risk < InpMinSLATR * atr) risk = InpMinSLATR * atr;
   if(risk > InpMaxSLATR * atr) { Skip(tag, sideTxt, StringFormat("stop $%.2f is wider than %.1f ATR", risk, InpMaxSLATR)); return; }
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
      double tp = NormalizeDouble(price + side * risk * rrK, digits);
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
   Comment("CandleScalper Demo v1.10 | x", MathMax(1, MathMin(10, InpPositionsPerSignal)), " per signal | ", g_sym, " | ", acct, " | ", state,
           "\nTimeframes: ", (InpUseM5 ? "M5 " : ""), (InpUseM15 ? "M15" : ""),
           " | Patterns: ", (InpFlag ? "Flag " : ""), (InpEngulf ? "Engulf " : ""), (InpDoji ? "Doji " : ""), (InpPinBar ? "Pin " : ""), (InpInsideBar ? "Inside" : ""),
           "\nOpen now: ", CountOpen(), " | sent ", g_sent, " | skipped ", g_skipped,
           "\nLast: ", g_last);
}
//+------------------------------------------------------------------+
