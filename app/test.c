#include <stdio.h>
#include <stdlib.h>
#include "gesture.h"
static int c[G_COUNT],bad;static void em(Gesture g,void*x){c[g]++;}static Engine e;static double T;static Config K;
static void fr(Pt*f,int n){T+=.01;engineFeed(&e,f,n,T,&K,em,0);}
static void ck(const char*name,int want,int times){fr(0,0);int ok=1;for(int i=0;i<G_EDGE_BEGIN;i++)if(c[i]!=(i==want?times:0))ok=0;bad+=!ok;printf("%s %s",ok?"ok  ":"FAIL",name);if(!ok)for(int i=0;i<G_EDGE_BEGIN;i++)if(c[i])printf("  [%d]=%d",i,c[i]);puts("");memset(c,0,sizeof c);}
static void grp(double x,double y,int n){Pt f[5];for(int j=0;j<n;j++)f[j]=(Pt){x+(j-(n-1)/2.)*.13,y};fr(f,n);}
static void tap(double x,double y,int n){for(int k=1;k<=n;k++)grp(x,y,k);for(int i=0;i<10;i++)grp(x,y,n);}
static void line(double x0,double y0,double x1,double y1,int n){for(int i=0;i<=50;i++)grp(x0+(x1-x0)*i/50,y0+(y1-y0)*i/50,n);}
static double J(){return (rand()/(double)RAND_MAX-.5);}
// polyline in "trackpad height" units, centred, with wobble
static void poly(const double*p,int m,double sc,double wob,int n,int rev){for(int s=0;s<m-1;s++)for(int i=0;i<20;i++){int a=rev?m-1-s:s,b=rev?a-1:a+1;double u=i/20.,X=p[a*2]*(1-u)+p[b*2]*u,Y=p[a*2+1]*(1-u)+p[b*2+1]*u;grp(.5+(X*sc+J()*wob)/PAD_ASPECT,.5+Y*sc+J()*wob,n);}}
static void circ(double r,double laps,int n,double st,double sq){for(int i=0;i<=80;i++){double a=st+laps*6.28318*i/80;grp(.5+r*cos(a)/PAD_ASPECT,.5+r*sq*sin(a),n);}}
static const double V_[]={-.5,.5,0,-.5,.5,.5},Z_[]={-.5,.5,.5,.5,-.5,-.5,.5,-.5},TRI[]={0,.5,.5,-.4,-.5,-.4,0,.5},CHK[]={-.5,0,-.15,-.4,.5,.5},L_[]={-.3,.5,-.3,-.5,.4,-.5},S_[]={-.5,.5,.5,.5,.5,-.5,-.5,-.5,-.5,.5};
static void teach(int i,const double*p,int m){Pt q[200];int k=0;for(int s=0;s<m-1;s++)for(int j=0;j<20;j++)q[k++]=(Pt){p[s*2]*(1-j/20.)+p[s*2+2]*j/20.,p[s*2+1]*(1-j/20.)+p[s*2+3]*j/20.};makeShape(q,k,&K.shape[i]);}
int main(){K=(Config){.rightEdge=1,.slideFingers=1,.tapFingers=3,.extraFingers=4,.shapeFingers=2,.edgeWidth=.08,.slideStep=.05,.tapTime=.35,.shapeMin=.18};circleShape(&K.shape[0]);
line(.96,.2,.96,.77,1);ck("right edge up",G_RIGHT_UP,10);line(.96,.77,.95,.2,1);ck("right edge down",G_RIGHT_DOWN,10);
line(.5,.2,.5,.8,1);ck("pointer move",-1,0);line(.96,.5,.4,.6,1);ck("pointer from edge inward",-1,0);line(.9,.2,.9,.8,2);ck("2-finger scroll at edge",-1,0);
const char*nm[]={"top left","top centre","top right","middle left","centre","middle right","bottom left","bottom centre","bottom right"};
for(int z=0;z<9;z++){tap((double[]){.22,.5,.78}[z%3],(double[]){.8,.5,.2}[z/3],3);char b[60];sprintf(b,"3-finger tap %s",nm[z]);ck(b,G_ZONE+z,1);}
tap(.5,.5,4);ck("4-finger tap",G_EXTRA,1);tap(.5,.5,2);ck("2-finger tap ignored",-1,0);
circ(.2,1,2,1.57,1);ck("circle",G_SHAPE,1);circ(.2,-1.08,2,0,.8);ck("squashed circle, other way, other start",G_SHAPE,1);circ(.2,.5,2,0,1);ck("half circle",-1,0);circ(.05,1,2,0,1);ck("tiny circle",-1,0);circ(.2,1,1,0,1);ck("1-finger circle",-1,0);
for(int i=0;i<3;i++){line(.5,.3,.52,.7,2);line(.52,.7,.5,.3,2);}ck("scroll up and down",-1,0);line(.3,.5,.7,.5,2);ck("sideways scroll",-1,0);line(.3,.3,.7,.7,2);ck("diagonal scroll",-1,0);
for(int i=0;i<=40;i++)grp(.5+.03*sin(i/40.*3.1),.25+.5*i/40,2);ck("slightly curved scroll",-1,0);
teach(1,V_,3);teach(2,Z_,4);teach(3,TRI,4);
for(int r=0;r<2;r++){poly(V_,3,.4,.03,2,r);ck(r?"V backwards":"V",G_SHAPE+1,1);poly(Z_,4,.4,.03,2,r);ck(r?"Z backwards":"Z",G_SHAPE+2,1);poly(TRI,4,.45,.03,2,r);ck(r?"triangle backwards":"triangle",G_SHAPE+3,1);}
circ(.2,1,2,.7,1);ck("circle with 4 shapes saved",G_SHAPE,1);line(.5,.2,.5,.8,2);ck("scroll with 4 shapes saved",-1,0);
for(int i=0;i<2;i++){line(.5,.3,.52,.7,2);line(.52,.7,.5,.3,2);}ck("up-down scroll with 4 shapes saved",-1,0);
teach(1,CHK,3);teach(2,L_,3);teach(3,S_,5);poly(CHK,3,.4,.03,2,0);ck("tick",G_SHAPE+1,1);poly(L_,3,.4,.03,2,0);ck("L",G_SHAPE+2,1);poly(S_,5,.4,.02,2,0);ck("square, not circle",G_SHAPE+3,1);circ(.2,1,2,.3,1);ck("circle, not square",G_SHAPE,1);
K.slideFingers=2;line(.88,.2,.88,.77,2);ck("2-finger edge slide",G_RIGHT_UP,10);line(.96,.2,.96,.77,1);ck("1 finger when 2 are set",-1,0);
K.shapeFingers=3;circ(.2,1,3,0,1);ck("3-finger circle",G_SHAPE,1);tap(.5,.8,3);ck("tap still works with 3-finger shapes",G_ZONE+1,1);
K.tapFingers=5;K.extraFingers=3;tap(.5,.2,5);ck("5-finger tap",G_ZONE+7,1);tap(.5,.2,3);ck("extra tap set to 3",G_EXTRA,1);
K.leftEdge=1;K.slideFingers=1;line(.04,.2,.04,.77,1);ck("left edge",G_LEFT_UP,10);
K.leftEdge=0;K.shapeFingers=1;K.tapFingers=3;K.extraFingers=4;circleShape(&K.shape[0]);teach(1,V_,3);teach(2,Z_,4);teach(3,TRI,4);
circ(.25,1,1,1,1);ck("1-finger circle when set",G_SHAPE,1);circ(.25,-1.05,1,3,.88);ck("1-finger uneven circle",G_SHAPE,1);poly(V_,3,.5,.02,1,0);ck("1-finger V",G_SHAPE+1,1);poly(Z_,4,.5,.02,1,0);ck("1-finger Z",G_SHAPE+2,1);poly(TRI,4,.5,.02,1,0);ck("1-finger triangle",G_SHAPE+3,1);
circ(.12,1,1,1,1);ck("small 1-finger circle ignored",-1,0);circ(.2,1,2,0,1);ck("2-finger circle when 1 is set",-1,0);
{int hits=0,N=20000;for(int k=0;k<N;k++){double x=.2+.6*(J()+.5),y=.2+.6*(J()+.5);int seg=1+rand()%3;for(int s=0;s<seg;s++){double X=.1+.75*(J()+.5),Y=.1+.8*(J()+.5),b=J()*.25;for(int i=0;i<25;i++){double u=i/25.,w=sin(u*3.1416)*b;Pt f={x+(X-x)*u+w*(Y-y),y+(Y-y)*u-w*(X-x)};fr(&f,1);}x=X;y=Y;}fr(0,0);}for(int i=G_SHAPE;i<G_EDGE_BEGIN;i++){hits+=c[i];printf("  accidental shape %d: %d\n",i-G_SHAPE+1,c[i]);}printf("accidental 1-finger matches: %d of %d random pointer moves\n",hits,N);memset(c,0,sizeof c);}
K.shapeFingers=2;K.tapFingers=1;K.tapDouble=0;
#define GAP(s) for(int i=0;i<(s)*100;i++)fr(0,0)
GAP(1);tap(.5,.2,1);ck("1-finger single tap, bottom centre",G_ZONE+7,1);line(.5,.5,.53,.5,1);ck("small pointer nudge",-1,0);for(int i=0;i<12;i++)grp(.5+.002*i,.5,1);ck("quick tiny nudge",-1,0);
K.tapDouble=1;GAP(1);tap(.5,.2,1);ck("one tap when double is set",-1,0);GAP(1);tap(.2,.2,1);GAP(.1);tap(.21,.2,1);ck("1-finger double-tap, bottom left",G_ZONE+6,1);
GAP(1);tap(.5,.5,1);GAP(.6);tap(.5,.5,1);ck("two slow taps",-1,0);GAP(1);tap(.2,.2,1);GAP(.1);tap(.8,.8,1);ck("two taps far apart",-1,0);
GAP(1);tap(.8,.2,1);GAP(.1);line(.5,.5,.7,.5,1);GAP(.05);tap(.8,.2,1);ck("tap, move, tap",-1,0);GAP(1);for(int i=0;i<3;i++){tap(.8,.2,1);GAP(.1);}ck("triple tap fires once",G_ZONE+8,1);
line(.96,.2,.96,.77,1);ck("edge slide still works",G_RIGHT_UP,10);tap(.5,.5,4);ck("extra tap still works",G_EXTRA,1);
Pt q[60];for(int i=0;i<60;i++)q[i]=(Pt){i/60.,.02*sin(i/9.)};printf("bend: line %.3f",pathBend(q,60));Shape s;circleShape(&s);printf(" circle %.3f V %.3f L %.3f tick %.3f\n",pathBend(s.p,64),(teach(1,V_,3),pathBend(K.shape[1].p,64)),pathBend(K.shape[2].p,64),(teach(1,CHK,3),pathBend(K.shape[1].p,64)));
printf("bad=%d\n",bad);return bad;}
