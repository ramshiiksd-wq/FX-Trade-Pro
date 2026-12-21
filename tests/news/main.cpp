#include <cstdio>
#include <cmath>
#include <cstdint>
#include <map>
#include <string>
#include <vector>
#include <sstream>
#include <iostream>
#include <algorithm>
typedef std::string string; typedef unsigned long long ulong_; typedef long long datetime;
#define ulong ulong_
#define long long long
long GMT=0; ulong MS=0; double BID=3616, ASK=3616.4; bool DEMO=true, REFUSE_SELL=false; int timerMs=250; bool netting=false;
struct Ord{ulong t;int side;double px,sl,tp;string tag;datetime exp;}; struct Pos{ulong t;int side;double px,sl,tp;string tag;long open;};
std::vector<Ord> O; std::vector<Pos> P; int selO=-1, selP=-1; ulong nextT=1; std::map<string,double> GV; std::vector<string> LOG, MSG; int posts=0;
long TimeGMT(){return GMT;} long TimeTradeServer(){return GMT+7200;} ulong GetTickCount64(){return MS;}
void EventSetMillisecondTimer(int m){timerMs=m;}
bool GlobalVariableCheck(string n){return GV.count(n);} double GlobalVariableGet(string n){return GV[n];} void GlobalVariableSet(string n,double v){GV[n]=v;}
double MathMax(double a,double b){return std::max(a,b);} double MathMin(double a,double b){return std::min(a,b);}
string IntegerToString(long v){return std::to_string(v);} string DoubleToString(double v,int d=2){char b[64];snprintf(b,64,"%.*f",d,v);return b;}
int StringFind(string a,string b){size_t p=a.find(b);return p==string::npos?-1:(int)p;} long StringToInteger(string s){return atoll(s.c_str());}
int StringSplit(string s,char c,std::vector<string>&o){o.clear();if(s=="")return 0;std::stringstream q(s);string x;while(std::getline(q,x,c))o.push_back(x);return (int)o.size();}
int StringLen(string s){return s.size();}
template<class T> void app(std::ostringstream&o,T v){o<<v;} template<class...A> void Print(A...a){std::ostringstream o;(app(o,a),...);LOG.push_back(o.str());}
string raw(string j,string k){size_t p=j.find("\""+k+"\":");if(p==string::npos)return "";p+=k.size()+3;return j.substr(p);}
double ExtractJsonDouble(string j,string k){return atof(raw(j,k).c_str());}
string ExtractJsonString(string j,string k){string r=raw(j,k);if(r==""||r[0]!='"')return "";return r.substr(1,r.find('"',1)-1);}
bool LbJsonBool(string j,string k,bool&v){string r=raw(j,k);if(r.rfind("true",0)==0){v=true;return true;}if(r.rfind("false",0)==0){v=false;return true;}return false;}
enum{SYMBOL_BID,SYMBOL_ASK,SYMBOL_DIGITS,SYMBOL_TRADE_TICK_SIZE,SYMBOL_POINT,SYMBOL_EXPIRATION_MODE,SYMBOL_EXPIRATION_SPECIFIED=4,ACCOUNT_TRADE_MODE,ACCOUNT_TRADE_MODE_DEMO,POSITION_TIME};
enum ENUM_ORDER_TYPE_TIME{ORDER_TIME_GTC,ORDER_TIME_SPECIFIED};
double SymbolInfoDouble(string,int k){return k==SYMBOL_BID?BID:k==SYMBOL_ASK?ASK:0.01;} long SymbolInfoInteger(string,int k){return k==SYMBOL_DIGITS?2:4;}
long AccountInfoInteger(int){return DEMO?ACCOUNT_TRADE_MODE_DEMO:99;}
int OrdersTotal(){return O.size();} ulong OrderGetTicket(int i){selO=i;return O[i].t;} bool IsOurPending(){return true;} bool OrderLooksLikeTag(string t){return O[selO].tag==t;}
int PositionsTotal(){return P.size();} ulong PositionGetTicket(int i){selP=i;return P[i].t;} bool PositionLooksLikeTag(string t){return P[selP].tag==t;} long PositionGetInteger(int){return P[selP].open+7200;}
struct CTrade{ulong last=0;
 bool add(int s,double px,double sl,double tp,datetime e,string c){if(s<0&&REFUSE_SELL){last=0;return false;}O.push_back({nextT,s,px,sl,tp,c.substr(11),e});last=nextT++;return true;}
 bool BuyStop(double l,double px,string,double sl,double tp,int,datetime e,string c){return add(1,px,sl,tp,e,c);} bool SellStop(double l,double px,string,double sl,double tp,int,datetime e,string c){return add(-1,px,sl,tp,e,c);}
 ulong ResultOrder(){return last;} int ResultRetcode(){return 10006;} string ResultRetcodeDescription(){return "x";}
 bool OrderDelete(ulong t){for(size_t i=0;i<O.size();i++)if(O[i].t==t){O.erase(O.begin()+i);return true;}return false;}
 bool PositionClose(ulong t){for(size_t i=0;i<P.size();i++)if(P[i].t==t){P.erase(P.begin()+i);return true;}return false;}}trade;
bool g_goldTradingEnabled=true,g_afOnly=false,InpNwEnabled=false,InpNwAllowLive=false; double g_aiLot=0.1,InpDefaultLot=0.1,InpMaxLot=0;
string GoldTradeSymbol(){return "GOLDmicro";} bool AccountIsNetting(){return netting;} bool AiGoldPauseNow(){return false;} int SameDirCap(){return 5;} int CountOurGoldSameDir(bool){return 0;}
double ClampLotForSymbol(string,double l){return l;} double NormalizePriceToTick(double p,double,int){return std::round(p*100)/100;} string OrderCommentForTag(string t){return "XAUGoldPro-"+t;} void RememberPosTag(ulong,string){}
void SendSignalToApp(string,string,double,double,double,double,string,string,string,string m,bool,bool);
#include "nw.inc"
bool lastTraded=false;
void SendSignalToApp(string,string,double,double,double,double,string,string,string,string m,bool tr,bool){ lastTraded=tr; if(NwHot()) posts+=1000; posts++; MSG.push_back(m);}
int fails=0; void check(bool ok,const char*s){printf("%s: %s\n",ok?"ok":"FAIL",s);if(!ok)fails++;}
const long T0=1799415000; string cfg(bool on,bool live=false){return string("{\"nwOn\":")+(on?"true":"false")+",\"nwLive\":"+(live?"true":"false")+",\"nwDist\":5,\"nwSL\":8,\"nwRR\":2,\"nwLot\":0.1,\"nwSpread\":1,\"nwEv\":\""+std::to_string(T0)+"|NFP;"+std::to_string(T0+500000)+"|CPI\"}";}
void reset(){O.clear();P.clear();GV.clear();LOG.clear();MSG.clear();posts=0;DEMO=true;REFUSE_SELL=false;netting=false;BID=3616;ASK=3616.4;g_nwDone=0;g_nwNote="";g_nwFast=false;GMT=T0-300;NwInit();}
void to(long t){while(GMT<t){GMT++;for(int i=0;i<4;i++){MS+=250;NwTick();}}}
void fill(int side){for(size_t i=0;i<O.size();i++)if(O[i].side==side){P.push_back({O[i].t,side,O[i].px,O[i].sl,O[i].tp,"NW",GMT});O.erase(O.begin()+i);return;}}
int main(){
 reset();check(!g_nwOn,"default OFF");to(T0+10);check(O.empty(),"OFF: no orders");
 reset();NwApplyConfigFromJson(cfg(true));to(T0-61);check(timerMs==250||!g_nwFast,"normal timer before");to(T0-30);check(timerMs==10,"10 ms timer near the release");to(T0-6);check(O.empty(),"nothing 6 s before");
 to(T0-4);check(O.size()==2&&O[0].side==1&&O[0].px==3621.2&&O[0].sl==3613.2&&O[0].tp==3637.2&&O[1].px==3611.2&&O[1].sl==3619.2&&O[1].tp==3595.2,"both orders 5 s before, right levels");
 check(O[0].exp==T0+900+7200,"broker-side expiry 15 min after");check(NwHot()&&MSG.empty(),"no web request in the hot window");
 to(T0+1);fill(-1);MS+=10;NwTick();check(O.empty()&&P.size()==1,"SELL filled: BUY removed on the next 10 ms check");
 to(T0+70);check(MSG.size()==1&&posts==1,"app told after the hot window");check(lastTraded&&MSG[0].find("One side filled")!=string::npos,"told as real orders, with the fill");to(T0+200);check(timerMs==250,"timer back to normal");
 to(T0+4*3600-10);check(P.size()==1,"kept before 4 h");to(T0+4*3600+5);check(P.empty(),"closed after 4 h");
 reset();NwApplyConfigFromJson(cfg(true));to(T0+1);fill(1);P.clear();MS+=10;NwTick();check(O.empty(),"one side filled AND stopped out between two checks: the other side is removed");to(T0+70);check(MSG.size()==1&&MSG[0].find("closed already")!=string::npos,"app told: filled and closed");
 reset();NwApplyConfigFromJson(cfg(true));to(T0-2);to(T0+899);check(O.size()==2,"unfilled orders stay 15 min");to(T0+905);check(O.empty(),"then removed");
 reset();NwApplyConfigFromJson(cfg(true));to(T0-2);NwApplyConfigFromJson(cfg(false));to(T0);check(O.empty(),"switched OFF: pending orders removed");
 reset();NwApplyConfigFromJson(cfg(true));DEMO=false;to(T0+5);check(O.empty(),"live account blocked by default");
 reset();NwApplyConfigFromJson(cfg(true,true));DEMO=false;to(T0-3);check(O.size()==2,"live allowed when switched ON");
 reset();NwApplyConfigFromJson(cfg(true));ASK=3618;to(T0+5);check(O.empty(),"wide spread: no orders");to(T0+70);check(!lastTraded&&MSG.size()==1,"no orders: told as no order");
 reset();NwApplyConfigFromJson(cfg(true));REFUSE_SELL=true;to(T0-3);check(O.empty(),"one side refused: the other is removed");
 reset();GMT=T0+2;NwApplyConfigFromJson(cfg(true));to(T0+20);check(O.empty(),"started after the release: skipped");
 reset();NwApplyConfigFromJson(cfg(true));to(T0-3);NwInit();to(T0-1);check(O.size()==2,"restart after placing: not placed twice");
 reset();NwApplyConfigFromJson(cfg(true));g_nwT[0]=0;g_nwOn=false;NwInit();check(g_nwOn&&g_nwT[0]==T0,"settings survive a restart");
 reset();NwApplyConfigFromJson(cfg(true));netting=true;to(T0-2);check(O.empty(),"netting account: blocked");
 check(NlNewSL(1,100,95,110,108.9,109.3)==0,"near lock: 89% nothing"); check(NlNewSL(1,100,95,110,109,109.4)==105,"near lock: BUY 90% -> +50%"); check(NlNewSL(-1,100,105,90,90.6,91)==95,"near lock: SELL uses the ask"); check(NlNewSL(1,100,106,110,109.5,109.9)==0,"near lock never loosens a stop"); check(NlNewSL(1,100,95,0,109.5,109.9)==0,"no TP: nothing");
 printf(fails?"NEWS EA TEST: %d FAILED\n":"NEWS EA TEST: all passed\n",fails);return fails;}
