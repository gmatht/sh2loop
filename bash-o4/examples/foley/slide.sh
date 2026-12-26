#!/usr/bin/env bash
# slide.sh — procedural friction/drag foley (crawling, dragging, body slides).
#   ./slide.sh [seed] [surface] [seconds]    surface: wood|concrete|gravel|metal|grass
#   env: SPEED=1.0  CRAWL=1 (press rhythm + hand/knee thumps)  LOOP=1 (seamless)  GAIN=1.0
set -euo pipefail

SEED=${1:-666};  [[ $SEED =~ ^[0-9]+$ ]] || SEED=666
SURF=${2:-concrete}
DUR=${3:-4};     [[ $DUR =~ ^[0-9]+([.][0-9]+)?$ ]] || DUR=4
SPEED=${SPEED:-1.0}; CRAWL=${CRAWL:-0}; LOOP=${LOOP:-0}; GAIN=${GAIN:-1.0}
SR=22050
OUT=${OUT:-slide_${SEED}_${SURF}.wav}
case $SURF in wood|concrete|gravel|metal|grass) ;;
  *) echo "usage: $0 [seed] [wood|concrete|gravel|metal|grass] [seconds]" >&2; exit 1 ;; esac

write_wav_header(){ LC_ALL=C awk -v sr="$2" -v db="$3" '
  function w16(v){ printf "%c%c", v%256, int(v/256)%256 }
  function w32(v){ w16(v%65536); w16(int(v/65536)%65536) }
  BEGIN{ printf "RIFF"; w32(36+db); printf "WAVEfmt "
         w32(16); w16(1); w16(1); w32(sr); w32(sr*2); w16(2); w16(16)
         printf "data"; w32(db) }' > "$1"; }

NS=$(LC_ALL=C awk -v d="$DUR" -v l="$LOOP" -v sr="$SR" \
     'BEGIN{ print int(d*sr) - (l+0 ? int(0.09*sr) : 0) }')
write_wav_header "$OUT" "$SR" $(( NS*2 ))

LC_ALL=C awk -v SR="$SR" -v DUR="$DUR" -v surf="$SURF" -v seed="$SEED" \
   -v speed="$SPEED" -v crawl=$(( CRAWL ? 1 : 0 )) -v loop=$(( LOOP ? 1 : 0 )) \
   -v gain="$GAIN" '
function spawnCatch(t0,amp,low,  k,i1,i2){          # catch = mini impact voice
  for(k=1;k<=6;k++) if(!cOn[k]) break
  if(k>6) return
  cOn[k]=1; cT0[k]=t0; cA[k]=amp; cLP[k]=0; cSq[k]=0
  cP1[k]=6.28318530717959*rand(); cP2[k]=6.28318530717959*rand()
  if(low){ cFc[k]=480; cF1[k]=72; cT1[k]=.09; cF2[k]=150; cT2[k]=.05 }
  else{
    cFc[k]=1400+1800*rand()
    i1=1+int(rand()*CNM); cF1[k]=CF[i1]*(1+0.06*(rand()-0.5)); cT1[k]=CT[i1]
    i2=1+int(rand()*CNM); cF2[k]=CF[i2]*(1+0.06*(rand()-0.5)); cT2[k]=CT[i2]
    if(surf=="metal" && rand()<0.25){ cSq[k]=1; cSqf[k]=900+900*rand() }  # squeal
  }
  cdur[k]=6*(cT1[k]>cT2[k]?cT1[k]:cT2[k])
}
BEGIN{
  TAU=6.28318530717959; srand(seed)
  if(surf=="wood"){ FMN=700;FMX=1400;D=.50;CA=.14;RA=.60;CG0=.45;CG1=1.0;CAMP=.60
    CNM=split("110 320",CF," "); split(".07 .045",CT," ") }
  else if(surf=="gravel"){ FMN=1100;FMX=2100;D=.65;CA=.18;RA=.55;CG0=.15;CG1=.40;CAMP=.42
    CNM=split("200 550",CF," "); split(".04 .03",CT," ") }
  else if(surf=="metal"){ FMN=800;FMX=1500;D=.50;CA=.12;RA=.50;CG0=.50;CG1=1.2;CAMP=.70
    CNM=split("620 1370 2130",CF," "); split(".16 .14 .08",CT," ") }
  else if(surf=="grass"){ FMN=600;FMX=1200;D=.45;CA=.50;RA=.45;CG0=.60;CG1=1.4;CAMP=.30
    CNM=split("120",CF," "); split(".07",CT," ") }
  else { FMN=900;FMX=1700;D=.55;CA=.20;RA=.50;CG0=.50;CG1=1.1;CAMP=.55
    CNM=split("170 380",CF," "); split(".05 .04",CT," ") }
  fcFmin=FMN*speed; fcFmax=FMX*speed
  fcF=1200*speed; fss=12*speed; sphi=2*rand(); cphi=0; swc=0
  afR=1-exp(-TAU*170/SR); afRum=1-exp(-TAU*110/SR)
  afC=1-exp(-TAU*3600/SR); afH=1-exp(-TAU*1100/SR)
  aAtt=1-exp(-1/(SR*0.10)); aRel=1-exp(-1/(SR*0.30))
  nextCatch=0.25+0.4*rand(); env=0; caT=CA
  for(k=1;k<=6;k++) cOn[k]=0
  N=int(DUR*SR); Lw=int(0.09*SR)
  for(n=0;n<N;n++){
    tt=n/SR; z=2*rand()-1
    if(n%32==0){                                    # control-rate wander
      fss+=(2*rand()-1)*0.6; if(fss<7)fss=7; else if(fss>18)fss=18
      fcF+=(2*rand()-1)*70; if(fcF<fcFmin)fcF=fcFmin; else if(fcF>fcFmax)fcF=fcFmax
      afF=1-exp(-TAU*fcF/SR); caT=CA*(0.7+0.6*rand())
    }
    lp1+=afF*(z-lp1); lp2+=afR*(lp1-lp2); fr=lp1-lp2     # friction band
    sphi+=TAU*fss/SR; sl=sin(sphi); fm=1-D+D*(sl>0?sl^5:0)   # stick-slip AM
    lp3+=afRum*(z-lp3)                                        # body rumble
    lp4+=afC*(z-lp4); hp4+=afH*(lp4-hp4); sw=lp4-hp4          # cloth band
    env+=(1-env)*aAtt
    if(!loop && tt>DUR-0.30) env+=(0-env)*aRel
    if(crawl){                                          # knee/hand press cycle
      cphi+=TAU*1.15*speed/SR
      if(cphi>=TAU){ cphi-=TAU; swc++
        spawnCatch(tt+0.01,(swc%2?0.42:0.58),1) }       # alternating thumps
      cs=sin(cphi); sw2=0.45+0.55*(cs>0?cs^3:0)
    } else sw2=1
    press=1+0.15*sin(TAU*0.21*tt+2.1)
    v=env*sw2*press*(0.62*fr*fm*2.4 + RA*lp3*(0.6+0.4*fm) + caT*sw*2.0)
    if(tt>=nextCatch){                                  # Poisson catches
      spawnCatch(tt+0.005,CAMP*(0.5+0.8*rand()),0)
      nextCatch=tt+CG0+rand()*(CG1-CG0)
    }
    for(k=1;k<=6;k++) if(cOn[k]){
      dt=tt-cT0[k]
      if(dt>cdur[k]){ cOn[k]=0; continue }
      cLP[k]+=(1-exp(-TAU*cFc[k]/SR))*(z-cLP[k])
      en=(dt<0.002?dt/0.002:1)*exp(-dt/0.02)
      vc=cA[k]*(en*cLP[k]*1.6 \
              +0.8*exp(-dt/cT1[k])*sin(TAU*cF1[k]*dt+cP1[k]) \
              +0.5*exp(-dt/cT2[k])*sin(TAU*cF2[k]*dt+cP2[k]))
      if(cSq[k]) vc+=cA[k]*0.45*exp(-dt/0.28)* \
                    sin(TAU*cSqf[k]*dt+3*sin(TAU*6.3*dt)+cP1[k])
      v+=vc
    }
    s[n]=v
  }
  if(loop){ for(i=0;i<Lw;i++){ u=i/Lw; s[i]=s[i]*u+s[N-Lw+i]*(1-u) }; N-=Lw }
  peak=0; for(i=0;i<N;i++){ x=s[i]; if(x<0)x=-x; if(x>peak)peak=x }
  if(peak<=0)peak=1
  sc=0.85*32767*gain/peak
  for(i=0;i<N;i++){
    v16=int(s[i]*sc)
    if(v16>32767)v16=32767; else if(v16<-32768)v16=-32768; if(v16<0)v16+=65536
    printf "%c%c", v16%256, int(v16/256)
  }
  fflush("")
}' >> "$OUT"

echo "wrote $OUT ($(du -h "$OUT" | cut -f1)) | seed=$SEED surf=$SURF dur=${DUR}s \
loop=$LOOP crawl=$CRAWL speed=$SPEED"
