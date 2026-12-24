FX Trade for Windows 4.18.0 (the same app as on the phone)

Start: double-click "Start FX Trade.bat".
Keep config.js in this folder: it holds your own connection and stays on this PC.

THIS PC: VIEW ONLY  = shows everything, sends nothing to the EA. The phone trades.
THIS PC: TRADE      = this PC sends orders and settings. Put Power OFF on the phone first,
                      or every signal is sent twice. Auto Trade must be ON too.

Against tab (also on the phone from 4.19.0), three switches, all OFF at first:
  Against Trade (opposite) = takes every Analyze signal the other way (BUY = SELL). Lost money in the 17-month test.
  After failure            = waits until the Analyze trade hits its SL, then trades the other way. Best on 1H.
  Same time against        = trades against the method at the moment of the signal, with its own SL and TP. Use 1H and 4H.
While one of them is ON, only this tab trades; Analyze Trade switches OFF. Use DEMO first.

Copy the phone's settings: phone app 4.18.0, Connect tab, "Copy settings to PC".
Keep this window open while it trades. The files of the older version are in "old version".
