#!/usr/bin/env bash
# steps.sh — procedural footstep foley, deterministic per seed.
#   ./steps.sh [seed] [surface] [n_steps]     surface: wood|concrete|gravel|metal|grass
#   env: CADENCE=1.9 (steps/s)  GAIN=1.0  SPLIT=1 (one .wav per step, game variants)
#   audio → $OUT (default steps_<seed>_<surface>.wav); sync map → $OUT.times
set -euo pipefail

SEED=${1:-666};   [[ $SEED =~ ^[0-9]+$ ]] || SEED=666
SURF=${2:-concrete}
NSTEPS=${3:-8};   [[ $NSTEPS =~ ^[0-9]+$ ]] || NSTEPS=8
CADENCE=${CADENCE:-1.9}; [[ $CADENCE =~ ^[0-9]+([.][0-9]+)?$ ]] || CADENCE=1.9
GAIN=${GAIN:-1.0}; SPLIT=${SPLIT:-0}
SR=22050
OUT=${OUT:-steps_${SEED}_${SURF}.wav}
case $SURF in wood|concrete|gravel|metal|grass) ;;
  *) echo "usage: $0 [seed] [wood|concrete|gravel|metal|grass] [n_steps]" >&2; exit 1 ;; esac

write_wav_header(){ LC_ALL=C awk -v sr="$2" -v db="$3" '
  function w16(v){ printf "%c%c", v%256, int(v/256)%256 }
  function w32(v){ w16(v%65536); w16(int(v/65536)%65536) }
  BEGIN{ printf "RIFF"; w32(36+db); printf "WAVEfmt "
         w32(16); w16(1); w16(1); w32(sr); w32(sr*2); w16(2); w16(16)
         printf "data"; w32(db) }' > "$1"; }
le32bytes(){ LC_ALL=C awk -v v="$1" 'BEGIN{ printf "%c%c%c%c",
  v%256, int(v/256)%256, int(v/65536)%256, int(v/16777216)%256 }'; }
patch_wav_sizes(){ le32bytes $(( 36 + $2 )) | dd of="$1" bs=1 seek=4  count=4 conv=notrunc 2>/dev/null
                   le32bytes "$2"           | dd of="$1" bs=1 seek=40 count=4 conv=notrunc 2>/dev/null; }

# ---- pass 1: plan the walk (weight walk, L/R asymmetry, cadence drift) ----
PLANF=$(mktemp); trap 'rm -f "$PLANF"' EXIT
LC_ALL=C awk -v seed="$SEED" -v n="$NSTEPS" -v cad="$CADENCE" 'BEGIN{
  srand(seed); tt[1]=0.10; w=1.0
  for(k=1;k<=n;k++){
    w+=(rand()-0.5)*0.06; if(w<0.75)w=0.75; else if(w>1.2)w=1.2
    g[k]=w*(0.85+0.35*rand())*((k%2)?0.93:1.0)
    p[k]=(1+(rand()-0.5)*0.05)*((k%2)?1.02:0.99)
    c=cad*(1+0.07*sin(6.283*0.11*tt[k]+1.3))
    adv[k]=(1/c)*(0.94+0.12*rand())
    if(k<n) tt[k+1]=tt[k]+adv[k]
  }
  gmax=0; for(k=1;k<=n;k++) if(g[k]>gmax)gmax=g[k]
  for(k=1;k<=n;k++) printf "%.4f %.4f %.4f %.4f %d\n", tt[k], adv[k], g[k]/gmax, p[k], k%2
}' > "$PLANF"

# ---- pass 2: render one footfall (independent srand stream → reproducible) ----
RENDER='
function add(n,v){ if(n<NB&&n>=0){ s[n]+=v; if(n>hi)hi=n } }
function contact(t0,g,p,knd,  i,m,f,amp,ta,ph,tt,L,lp,ae,fc){
  L=int(0.05*SR); lp=0                                   # impact: bright->dark sweep
  for(i=0;i<L;i++){ tt=i/SR
    fc=NF1+(NF0-NF1)*exp(-tt/0.009); if(knd==2)fc*=0.6
    lp+=(1-exp(-6.283*fc/SR))*(2*rand()-1-lp)
    ae=(tt<0.0012?tt/0.0012:1)*exp(-tt/(knd==2?TN*1.4:TN))
    add(t0+i,g*0.95*ae*lp) }
  for(m=1;m<=NM;m++){                                    # damped mode bank
    f=Fm[m]*p*(1+0.03*(rand()-0.5)); amp=g*Am[m]*(0.7+0.6*rand())*(knd==2?0.65:1)
    ta=Tm[m]*(knd==2?1.3:1); ph=6.283*rand(); L=int(6*ta*SR); if(L>SR)L=SR
    for(i=0;i<L;i++){ tt=i/SR
      add(t0+i,amp*exp(-tt/ta)*sin(6.283*f*tt+ph)) } }
}
function scuff(t0,g,p,  i,tt,L,lp1,lp2,fc,env){
  L=int(SD*SR); lp1=0; lp2=0
  for(i=0;i<L;i++){ tt=i/SR
    fc=2200*p*(0.6+0.9*tt/SD)                            # foot rolls -> brighter
    lp1+=(1-exp(-6.283*fc/SR))*(2*rand()-1-lp1)
    lp2+=(1-exp(-6.283*260/SR))*(lp1-lp2)
    env=(tt<0.018?tt/0.018:1)*exp(-tt/(SD/2.6))
    add(t0+i,g*SA*env*(lp1-lp2)*2.2) }
}
function grains(t0,g,  j,tg,ta,fc,amp,L,i,tt,lp){        # gravel/metal crackle
  for(j=0;j<GN;j++){
    tg=t0+rand()*0.10; ta=0.0025+0.0045*rand(); fc=2200+4200*rand()
    amp=g*(0.25+0.5*rand()); L=int(6*ta*SR); lp=0
    for(i=0;i<L;i++){ tt=i/SR
      lp+=(1-exp(-6.283*fc/SR))*(2*rand()-1-lp)
      add(tg+i,amp*(tt<0.0006?tt/0.0006:1)*exp(-tt/ta)*lp) } }
}
BEGIN{
  srand(seedR); hi=0; NB=3200000
  if(surf=="wood"){ NM=split("95 190 420 1050 2300",F," ")
    split("1 .5 .3 .4 .15",A," "); split(".07 .05 .03 .06 .022",T," ")
    NF0=3600;NF1=650;TN=.014;SA=.30;SD=.20;GN=0 }
  else if(surf=="concrete"){ NM=split("110 240 700 1800",F," ")
    split("1 .45 .28 .2",A," "); split(".055 .03 .02 .013",T," ")
    NF0=4600;NF1=900;TN=.010;SA=.24;SD=.14;GN=0 }
  else if(surf=="gravel"){ NM=split("130 320 900",F," ")
    split("1 .4 .25",A," "); split(".05 .03 .02",T," ")
    NF0=3200;NF1=900;TN=.015;SA=.22;SD=.18;GN=34 }
  else if(surf=="metal"){ NM=split("180 620 1370 2130 3400",F," ")
    split("1 .5 .38 .22 .1",A," "); split(".07 .16 .2 .14 .07",T," ")
    NF0=5200;NF1=1200;TN=.009;SA=.20;SD=.12;GN=8 }
  else { NM=split("90 160",F," "); split("1 .4",A," "); split(".075 .05",T," ")
    NF0=1700;NF1=350;TN=.018;SA=.50;SD=.30;GN=10 }
  for(m=1;m<=NM;m++){ Fm[m]=F[m]; Am[m]=A[m]; Tm[m]=T[m] }
  p=pj*(1+0.02*(rand()-0.5)); g=lvl                      # per-step jitter, own stream
  contact(0,g,p,1)
  dHT=(0.055+0.05*rand())*p
  contact(dHT,g*0.55,p*1.05,2)
  scuff(dHT+0.005,g*(0.5+0.5*rand()),p)
  if(GN>0){ grains(0,g*0.9); grains(dHT,g*0.5) }
  lim=(adv>0)?int(adv*SR):hi+int(0.012*SR)
  peak=0; for(i=0;i<lim;i++){ x=s[i]; if(x<0)x=-x; if(x>peak)peak=x }
  if(peak<=0)peak=1
  sc=0.85*32767*gain/peak
  for(i=0;i<lim;i++){
    fd=(i>lim-64)?(lim-i)/64:1                           # kill truncation clicks
    v=int(s[i]*sc*lvl*fd)
    if(v>32767)v=32767; else if(v<-32768)v=-32768; if(v<0)v+=65536
    printf "%c%c", v%256, int(v/256)
  }
  fflush("")
}'

TAIL=0.9; [[ $SURF == metal ]] && TAIL=1.5; [[ $SURF == grass ]] && TAIL=1.1
(( SPLIT )) || write_wav_header "$OUT" "$SR" 0
i=0; TOTAL=$(wc -l < "$PLANF")
while read -r t adv lvl p side; do
  i=$((i+1)); a=$adv; l=$lvl
  (( SPLIT )) && { a=0; l=1; }                           # variants: uniform loudness
  (( i==TOTAL && !SPLIT )) && a=$TAIL
  f=$OUT
  if (( SPLIT )); then
    f=$(printf '%s_%02d.wav' "${OUT%.wav}" "$i"); write_wav_header "$f" "$SR" 0
  fi
  LC_ALL=C awk -v SR="$SR" -v surf="$SURF" -v seedR=$(( SEED*7919+i )) \
      -v lvl="$l" -v pj="$p" -v adv="$a" -v gain="$GAIN" "$RENDER" >> "$f"
  if (( SPLIT )); then patch_wav_sizes "$f" $(( $(wc -c < "$f") - 44 ))
  else printf 'STEP %7.3f  %s\n' "$t" "$([[ $side == 1 ]] && echo L || echo R)"; fi
done < "$PLANF" | { (( SPLIT )) && cat || tee "${OUT%.wav}.times"; }
(( SPLIT )) && echo "wrote $TOTAL variants → ${OUT%.wav}_NN.wav (seed=$SEED surf=$SURF)" \
             || patch_wav_sizes "$OUT" $(( $(wc -c < "$OUT") - 44 ))
