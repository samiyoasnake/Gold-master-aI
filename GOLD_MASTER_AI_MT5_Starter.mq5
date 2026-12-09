//+------------------------------------------------------------------+
//| GOLD MASTER AI - MT5 Starter Expert Advisor                      |
//| Demo-first educational template.                                  |
//| Strategy: EMA(9/21) closed-bar crossover, ATR stop, staged exits.  |
//+------------------------------------------------------------------+
#property strict
#property version   "1.00"
#property description "GOLD MASTER AI starter EA - demo test before live use"

#include <Trade/Trade.mqh>
CTrade trade;

input ENUM_TIMEFRAMES SignalTimeframe = PERIOD_M15;
input int FastEMA = 9;
input int SlowEMA = 21;
input int ATRPeriod = 14;
input double ATRStopMultiplier = 2.0;
input double RiskPercent = 0.5;          // Risk per trade (% of equity)
input double TP1_R = 1.0;                // First target in R
input double TP2_R = 2.0;                // Second target in R
input double TP3_R = 3.0;                // Final target in R
input double TP1_ClosePercent = 33.0;    // Close this % at TP1
input double TP2_ClosePercent = 33.0;    // Close this % at TP2
input int MaxSpreadPoints = 80;          // Adjust for your Exness gold symbol
input ulong MagicNumber = 9122026;
input bool EnableBuy = true;
input bool EnableSell = true;

int fastHandle = INVALID_HANDLE;
int slowHandle = INVALID_HANDLE;
int atrHandle  = INVALID_HANDLE;
datetime lastBarTime = 0;

string FlagName(const ulong ticket, const string suffix)
{
   return "GMAI_" + (string)MagicNumber + "_" + (string)ticket + "_" + suffix;
}

bool ReadBufferValue(const int handle, const int shift, double &value)
{
   double data[];
   ArraySetAsSeries(data, true);
   if(CopyBuffer(handle, 0, shift, 1, data) != 1)
      return false;
   value = data[0];
   return true;
}

bool IsNewBar()
{
   datetime t = iTime(_Symbol, SignalTimeframe, 0);
   if(t == 0 || t == lastBarTime)
      return false;
   lastBarTime = t;
   return true;
}

double NormalizeVolumeDown(double volume)
{
   double minVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) return 0.0;
   volume = MathMin(maxVol, MathMax(0.0, volume));
   volume = MathFloor(volume / step) * step;
   volume = NormalizeDouble(volume, 8);
   if(volume < minVol) return 0.0;
   return volume;
}

double CalculateLots(const double entry, const double stop)
{
   double equity    = AccountInfoDouble(ACCOUNT_EQUITY);
   double riskMoney = equity * RiskPercent / 100.0;
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double distance  = MathAbs(entry - stop);

   if(tickSize <= 0.0 || tickValue <= 0.0 || distance <= 0.0)
      return 0.0;

   double lossPerLot = (distance / tickSize) * tickValue;
   if(lossPerLot <= 0.0) return 0.0;

   return NormalizeVolumeDown(riskMoney / lossPerLot);
}

bool HasOurPosition()
{
   if(!PositionSelect(_Symbol))
      return false;
   return ((ulong)PositionGetInteger(POSITION_MAGIC) == MagicNumber);
}

void OpenTrade(const bool isBuy, const double atr)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   if(point <= 0.0) return;

   int spread = (int)MathRound((tick.ask - tick.bid) / point);
   if(spread > MaxSpreadPoints)
   {
      Print("GOLD MASTER AI: spread too high: ", spread, " points");
      return;
   }

   double entry = isBuy ? tick.ask : tick.bid;
   double stopDistance = atr * ATRStopMultiplier;
   long stopLevel = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   stopDistance = MathMax(stopDistance, (stopLevel + 2) * point);

   double sl = isBuy ? entry - stopDistance : entry + stopDistance;
   double tp3 = isBuy ? entry + stopDistance * TP3_R : entry - stopDistance * TP3_R;
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   sl  = NormalizeDouble(sl, digits);
   tp3 = NormalizeDouble(tp3, digits);

   double lots = CalculateLots(entry, sl);
   if(lots <= 0.0)
   {
      Print("GOLD MASTER AI: calculated lot is below broker minimum or invalid.");
      return;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(20);

   bool ok = isBuy
      ? trade.Buy(lots, _Symbol, 0.0, sl, tp3, "GOLD MASTER AI BUY")
      : trade.Sell(lots, _Symbol, 0.0, sl, tp3, "GOLD MASTER AI SELL");

   if(!ok)
      Print("GOLD MASTER AI: order failed. Retcode=", trade.ResultRetcode(),
            " ", trade.ResultRetcodeDescription());
   else
      Print("GOLD MASTER AI: ", (isBuy ? "BUY" : "SELL"),
            " opened. Lots=", lots, " SL=", sl, " TP3=", tp3);
}

void ManageOpenPosition()
{
   if(!PositionSelect(_Symbol)) return;
   if((ulong)PositionGetInteger(POSITION_MAGIC) != MagicNumber) return;

   ulong ticket = (ulong)PositionGetInteger(POSITION_TICKET);
   ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   bool isBuy = (type == POSITION_TYPE_BUY);

   double entry = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl    = PositionGetDouble(POSITION_SL);
   double tp    = PositionGetDouble(POSITION_TP);
   double vol   = PositionGetDouble(POSITION_VOLUME);

   // Initial risk distance is reconstructed from the original SL.
   // After moving SL to breakeven, use TP3 distance / TP3_R instead.
   double riskDistance = 0.0;
   if(tp > 0.0 && TP3_R > 0.0)
      riskDistance = MathAbs(tp - entry) / TP3_R;
   if(riskDistance <= 0.0) return;

   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick)) return;
   double current = isBuy ? tick.bid : tick.ask;
   double tp1 = isBuy ? entry + riskDistance * TP1_R : entry - riskDistance * TP1_R;
   double tp2 = isBuy ? entry + riskDistance * TP2_R : entry - riskDistance * TP2_R;

   trade.SetExpertMagicNumber(MagicNumber);

   string flag1 = FlagName(ticket, "TP1");
   string flag2 = FlagName(ticket, "TP2");

   if(!GlobalVariableCheck(flag1) &&
      (isBuy ? current >= tp1 : current <= tp1))
   {
      double closeVol = NormalizeVolumeDown(vol * TP1_ClosePercent / 100.0);
      double minVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
      if(closeVol > 0.0 && vol - closeVol >= minVol)
      {
         if(trade.PositionClosePartial(_Symbol, closeVol))
            GlobalVariableSet(flag1, 1.0);
      }
      else
      {
         GlobalVariableSet(flag1, 1.0);
      }

      // Move stop to entry (breakeven) after TP1.
      double newSL = NormalizeDouble(entry, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
      bool improves = isBuy ? (sl < newSL || sl == 0.0) : (sl > newSL || sl == 0.0);
      if(improves)
         trade.PositionModify(_Symbol, newSL, tp);
   }

   if(!GlobalVariableCheck(flag2) &&
      (isBuy ? current >= tp2 : current <= tp2))
   {
      if(PositionSelect(_Symbol))
      {
         double currentVol = PositionGetDouble(POSITION_VOLUME);
         double closeVol = NormalizeVolumeDown(currentVol * TP2_ClosePercent / 100.0);
         double minVol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         if(closeVol > 0.0 && currentVol - closeVol >= minVol)
         {
            if(trade.PositionClosePartial(_Symbol, closeVol))
               GlobalVariableSet(flag2, 1.0);
         }
         else
         {
            GlobalVariableSet(flag2, 1.0);
         }
      }
   }
}

int OnInit()
{
   if(FastEMA <= 0 || SlowEMA <= 0 || FastEMA >= SlowEMA ||
      RiskPercent <= 0.0 || RiskPercent > 1.0 ||
      TP1_R <= 0.0 || TP2_R <= TP1_R || TP3_R <= TP2_R)
   {
      Print("Invalid inputs. Keep RiskPercent between 0 and 1 for this starter EA.");
      return INIT_PARAMETERS_INCORRECT;
   }

   fastHandle = iMA(_Symbol, SignalTimeframe, FastEMA, 0, MODE_EMA, PRICE_CLOSE);
   slowHandle = iMA(_Symbol, SignalTimeframe, SlowEMA, 0, MODE_EMA, PRICE_CLOSE);
   atrHandle  = iATR(_Symbol, SignalTimeframe, ATRPeriod);

   if(fastHandle == INVALID_HANDLE || slowHandle == INVALID_HANDLE ||
      atrHandle == INVALID_HANDLE)
   {
      Print("Could not create indicator handles.");
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(MagicNumber);
   Print("GOLD MASTER AI initialized on ", _Symbol,
         ". Use a DEMO account first.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(fastHandle != INVALID_HANDLE) IndicatorRelease(fastHandle);
   if(slowHandle != INVALID_HANDLE) IndicatorRelease(slowHandle);
   if(atrHandle  != INVALID_HANDLE) IndicatorRelease(atrHandle);
}

void OnTick()
{
   ManageOpenPosition();

   if(!IsNewBar()) return;
   if(HasOurPosition()) return;

   double fast1, fast2, slow1, slow2, atr1;
   if(!ReadBufferValue(fastHandle, 1, fast1) ||
      !ReadBufferValue(fastHandle, 2, fast2) ||
      !ReadBufferValue(slowHandle, 1, slow1) ||
      !ReadBufferValue(slowHandle, 2, slow2) ||
      !ReadBufferValue(atrHandle, 1, atr1))
      return;

   bool bullishCross = (fast2 <= slow2 && fast1 > slow1);
   bool bearishCross = (fast2 >= slow2 && fast1 < slow1);

   if(bullishCross && EnableBuy)
      OpenTrade(true, atr1);
   else if(bearishCross && EnableSell)
      OpenTrade(false, atr1);
}
