//+------------------------------------------------------------------+
//| QuoteFeeder: sends M1 bars + bid/ask of the listed symbols to the |
//| VPS engine on this machine (http://127.0.0.1:8765).               |
//| MT5: Tools > Options > Expert Advisors > allow WebRequest for     |
//| http://127.0.0.1:8765 . Attach to any chart.                      |
//+------------------------------------------------------------------+
#property strict
input string InpUrl     = "http://127.0.0.1:8765/bars";
input string InpSymbols = "GOLD,BTCUSD,ETHUSD,US100Cash,US30Cash,OILCash";   // exact Market Watch names
input int    InpFirstBars = 5000;    // history sent the first time (15m ~3000 M1; 4h EMA200 needs ~48000 — raise this if you trade 4h)
input int    InpSeconds   = 3;       // send interval

string g_sym[];
bool   g_first[];

int OnInit()
{
   int n = StringSplit(InpSymbols, ',', g_sym);
   ArrayResize(g_first, n);
   for(int i = 0; i < n; i++) { StringTrimLeft(g_sym[i]); StringTrimRight(g_sym[i]); SymbolSelect(g_sym[i], true); g_first[i] = true; }
   EventSetTimer(InpSeconds);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason) { EventKillTimer(); }

void OnTimer()
{
   for(int i = 0; i < ArraySize(g_sym); i++)
   {
      string s = g_sym[i];
      double bid = SymbolInfoDouble(s, SYMBOL_BID), ask = SymbolInfoDouble(s, SYMBOL_ASK);
      if(bid <= 0 || ask <= 0) continue;
      MqlRates r[];
      ArraySetAsSeries(r, false);
      int want = g_first[i] ? InpFirstBars : 5;
      int got = CopyRates(s, PERIOD_M1, 0, want, r);
      if(got <= 0) continue;
      int digits = (int)SymbolInfoInteger(s, SYMBOL_DIGITS);
      double spread = (ask >= bid) ? ask - bid : 0;
      double vmin = SymbolInfoDouble(s, SYMBOL_VOLUME_MIN);
      double vstep = SymbolInfoDouble(s, SYMBOL_VOLUME_STEP);
      double vmax = SymbolInfoDouble(s, SYMBOL_VOLUME_MAX);
      string js = "{\"sym\":\"" + s + "\",\"bid\":" + DoubleToString(bid, digits) + ",\"ask\":" + DoubleToString(ask, digits) +
                  ",\"spread\":" + DoubleToString(spread, digits) +
                  ",\"lotMin\":" + DoubleToString(vmin, 2) + ",\"lotStep\":" + DoubleToString(vstep, 2) +
                  ",\"lotMax\":" + DoubleToString(vmax, 2) + ",\"bars\":[";
      for(int k = 0; k < got; k++)
      {
         if(k > 0) js += ",";
         js += "[" + IntegerToString((long)r[k].time) + "," + DoubleToString(r[k].open, digits) + "," + DoubleToString(r[k].high, digits) +
               "," + DoubleToString(r[k].low, digits) + "," + DoubleToString(r[k].close, digits) + "]";
      }
      js += "]}";
      char post[], res[]; string rh;
      int len = StringToCharArray(js, post, 0, StringLen(js));
      ArrayResize(post, len);
      int code = WebRequest("POST", InpUrl, "Content-Type: application/json\r\n", 5000, post, res, rh);
      if(code == 200) g_first[i] = false;
      else if(code == -1) Print("QuoteFeeder: WebRequest failed (", GetLastError(), "). Allow ", InpUrl, " in Tools > Options > Expert Advisors.");
   }
}
