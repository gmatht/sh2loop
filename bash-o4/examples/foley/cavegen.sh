#!/usr/bin/env bash
# cavegen.sh — adaptive cave ambience: echoy drone, water drops, moods,
# INJURED overlay (heartbeat) with fade-in/out.
#
#   ./cavegen.sh demo [seed]              70 s scripted tour (live commands still work)
#   ./cavegen.sh play [seed]              endless ambience, commands on stdin
#   ./cavegen.sh render [seed] [script] < timeline    bake a sample-accurate WAV
#
# commands (one per line):
#   mood spooky|happy|danger     crossfade the mood layer (~2 s)
#   injured on|off               overlay: heartbeat; fades out when removed
#   drop                         water drop now
#   quit                         1.4 s fade-out, exit
#
# render script format: "<seconds> <command>" lines, e.g.
#   0 mood spooky
#   14 injured on
#   22 mood danger
#   34 injured off
#   40 mood happy
#   52 quit
set -euo pipefail

SR=22050; CHUNK=4096
MODE=${1:-demo}; SEED=${2:-}
[[ "$SEED" =~ ^[0-9]+$ ]] || SEED=$(( (RANDOM<<15) ^ RANDOM ^ $$ ))

SPOOL=$(mktemp); STATUS=$(mktemp); PLAYPID=""; DEMOWAV=""; ANNPID=""
cleanup(){ [[ -n "$PLAYPID" ]] && kill "$PLAYPID" 2>/dev/null
           [[ -n "$ANNPID" ]] && kill "$ANNPID" 2>/dev/null
           rm -f "$SPOOL" "$STATUS"; }
trap 'cleanup; exit 130' INT TERM
trap cleanup EXIT
: > "$SPOOL"

ROOT=$(awk -v s="$SEED" 'BEGIN{ srand(s); split("82.41 87.31 92.50 98.00 103.83 110.00",a," "); print a[int(rand()*6)+1] }')

# ---- WAV plumbing (the fixed byte-emitters, reused for render mode) ----
write_wav_header(){ LC_ALL=C awk -v sr="$2" -v db="$3" '
  function w16(v){ printf "%c%c", v%256, int(v/256)%256 }
  function w32(v){ w16(v%65536); w16(int(v/65536)%65536) }
  BEGIN{ printf "RIFF"; w32(36+db); printf "WAVEfmt "
         w32(16); w16(1); w16(1); w32(sr); w32(sr*2); w16(2); w16(16)
         printf "data"; w32(db) }' > "$1"; }
le32bytes(){ LC_ALL=C awk -v v="$1" 'BEGIN{
  printf "%c%c%c%c", v%256, int(v/256)%256, int(v/65536)%256, int(v/16777216)%256 }'; }
patch_wav_sizes(){
  le32bytes $(( 36 + $2 )) | dd of="$1" bs=1 seek=4  count=4 conv=notrunc 2>/dev/null
  le32bytes "$2"           | dd of="$1" bs=1 seek=40 count=4 conv=notrunc 2>/dev/null
}

read -r -d '' SYNTH <<'AWK' || true
BEGIN{
  TAU=6.283185307179586
  srand(seed); w0=TAU*root; tt=0; t=0; n=-1
  # ---- cave reverb geometry ----
  LP=2048; PD=882                                   # 2048 ring, 40 ms predelay
  split("419 749 1168 1676",TO," "); split("0.42 0.31 0.22 0.15",TG," ")  # early taps
  NC=4; split("1033 1811 2687 3571",CD," ")         # comb delays (47/82/122/162 ms)
  split("0.790 0.762 0.812 0.778",CG," ")           # comb feedback -> multi-second tail
  split("0.38 0.41 0.35 0.33",CDP," ")              # damping: stone eats highs
  NA=2; split("347 113",AD," "); split("0.62 0.68",AG," ")  # diffusion allpasses
  for(k=1;k<=NC;k++) cwi[k]=0
  for(k=1;k<=NA;k++) awi[k]=0
  pwi=0
  # ---- mood / modifier envelopes ----
  mS=1; mH=0; mD=0; mI=0; tS=1; tH=0; tD=0; tI=0
  kM=1-exp(-1/(SR*1.6)); kI=1-exp(-1/(SR*0.9))      # fade time constants
  dread=0.35; quitting=0; stop=0; gFade=1
  nextNote=1.0; nextStab=0; nextDrop=2+3*rand()
  NV=16; ND=4; vnext=1; dnext=1; deg=0
  hbA=0.45; hbB=-1; hpA=0; hpB=0; hbP=0.84
  lp1=0; wa=0; hn=0
}
function spawnVoice(f0,a,idx,dec,att,rat,snd,life,  k){
  k=vnext; vnext=vnext%NV+1
  vOn[k]=1; vT0[k]=tt; vF[k]=f0; vAmp[k]=a; vIdx[k]=idx
  vDec[k]=dec; vAtt[k]=att; vRat[k]=rat; vSnd[k]=snd; vLife[k]=life
}
function spawnDrop(t0,is2,  k){
  k=dnext; dnext=dnext%ND+1
  dOn[k]=1; dT0[k]=t0; dPH[k]=0
  dF0[k]=260+240*rand(); dF1[k]=900+900*rand()
  dTd[k]=0.05+0.07*rand(); dAmp[k]=0.32+0.22*rand()
  if(!is2 && rand()<0.35) spawnDrop(t0+0.13+0.08*rand(),1)   # "drip-drop"
}
function deg2semi(d,  o,q){ o=int(d/7); q=d-7*o; if(q<0){q+=7;o--}
  return 12*o+SC[q+1] }
function apply(A,  cmd,q){
  cmd=A[2]; q=A[3]
  if(cmd=="mood"){
    tS=(q=="spooky")?1:0; tH=(q=="happy")?1:0; tD=(q=="danger")?1:0
    if(live) printf "[%5.0fs] mood -> %s\n", t, q > "/dev/stderr"
  }
  else if(cmd=="injured"){
    tI=(q=="on"||q=="1")?1:0
    if(live) printf "[%5.0fs] injured %s\n", t, (tI?"on":"off") > "/dev/stderr"
  }
  else if(cmd=="drop"){ spawnDrop(tt+0.02,0); if(live) printf "[%5.0fs] water drop\n", t > "/dev/stderr" }
  else if(cmd=="quit"){ quitting=1 }
}
BEGIN{
  while(!stop){
    # ---------- per-chunk housekeeping: poll command spool ----------
    j=0
    while((getline ln < spool)>0){
      j++
      if(done[j]) continue
      split(ln,A," ")
      if(A[1]+0 <= t+0.001){ done[j]=1; apply(A) }   # time-gated: future cmds wait
    }
    close(spool)
    if(maxt>0 && t>=maxt) quitting=1
    close(status)
    printf "%.1f %.2f %.2f %.2f %.2f\n", t, mS, mH, mD, mI > status
    dread+=0.10*(rand()-0.5)+0.03*(0.45-dread)       # mean-reverting tension walk
    if(dread<0)dread=0; else if(dread>1)dread=1
    # ---------- render one chunk ----------
    for(ci=0; ci<chunk && !stop; ci++){
      n++; tt=n/SR; t=tt
      mS+=(tS-mS)*kM; mH+=(tH-mH)*kM; mD+=(tD-mD)*kM; mI+=(tI-mI)*kI
      S=mS+mH+mD; if(S<1e-4){S=1;mS=1}
      wS=mS/S; wH=mH/S; wD=mD/S                      # normalized: crossfade, no jump
      tension=wS*dread+wH*0.08+wD*0.97
      dry=0; rin=0
      # ---- drones (per-mood layers, blended by envelope levels) ----
      if(mS>0.003){
        e=(0.50+0.30*tension)*(0.85+0.15*sin(0.27*tt+1.1))
        v=e*(sin(w0*tt)+0.80*sin(1.007*w0*tt+1.3)+0.50*sin(0.5*w0*tt))
        g=(tension-0.55)/0.10; if(g<0)g=0; else if(g>1)g=1; g=g*g*(3-2*g)
        if(g>0) v+=0.40*g*e*(sin(1.41421*w0*tt)+0.70*sin(1.42194*w0*tt+0.7))
        dry+=mS*0.50*v; rin+=mS*0.30*v
      }
      if(mH>0.003){
        e=0.42+0.10*sin(0.40*tt+2.0)
        v=e*(sin(w0*tt)+0.70*sin(1.49831*w0*tt)+0.50*sin(2.0*w0*tt)+0.30*sin(1.25992*w0*tt+0.5))
        dry+=mH*0.45*v; rin+=mH*0.26*v
      }
      if(mD>0.003){
        p=0.5+0.5*sin(TAU*2.1*tt); p*=p
        v=(0.40+0.45*p*p)*(sin(w0*tt)+0.70*sin(0.5*w0*tt)+0.45*sin(1.05946*w0*tt)+0.30*sin(1.49831*w0*tt))
        v+=0.10*(0.5+0.5*sin(TAU*5.1*tt))*(sin(6.02*w0*tt+2.5*sin(TAU*0.7*tt))+0.60*sin(6.73*w0*tt))
        dry+=mD*0.45*v; rin+=mD*0.18*v
      }
      # ---- wind ----
      z=2*rand()-1
      lp1+=0.045*(z-lp1); wa+=0.002*(z-wa); hn+=0.08*(z-hn)
      wamp=wS*(0.10+0.45*tension)+wH*0.05+wD*0.16
      wv=(0.70+0.60*wa)*wamp*lp1*5
      dry+=wv; rin+=0.5*wv
      # ---- melody scheduler (roulette picks scale during crossfades) ----
      if(tt>=nextNote){
        iv=wS*(2.3-1.5*tension)+wH*0.42
        if(iv<0.08){ nextNote=tt+0.30 }
        else{
          nextNote=tt+iv*(0.80+0.40*rand())
          if(wS+wH>0.02){
            if(rand()<wS/(wS+wH)){
              split("0 2 3 5 7 8 10",SC," ")         # natural minor
              r=rand()
              if(r<0.32) st=0
              else if(r<0.62) st=(rand()<0.5?1:-1)
              else if(r<0.84) st=(rand()<0.5?2:-2)
              else st=(rand()<0.5?7:-5)
              deg+=st
              if(deg>11 && st>0) deg-=2; else if(deg<-7 && st<0) deg+=2
              spawnVoice(root*2^(deg2semi(deg)/12), 0.50+0.35*tension,
                         0.9+2.2*rand(), 1.4+0.8*rand(), 0.30, 2.01, 0.55, 8.0)
            }else{
              split("0 2 4 7 9",SC," ")              # major pentatonic, music box
              r=rand()
              if(r<0.22) st=0
              else if(r<0.75) st=(rand()<0.68?1:-1)
              else st=(rand()<0.68?2:-2)
              deg+=st
              if(deg>9 && st>0) deg-=2; else if(deg<-4 && st<0) deg+=2
              spawnVoice(2*root*2^(deg2semi(deg)/12), 0.42, 1.1, 0.55, 0.006, 3.02, 0.45, 2.2)
            }
          }
        }
      }
      # ---- danger stabs ----
      if(mD>0.003 && tt>=nextStab){
        nextStab=tt+0.22+0.04*sin(TAU*0.16*tt)
        spawnVoice(0.5*root, 0.95*mD, 5.0, 0.13, 0.003, 1.50, 0.35, 0.6)
      }
      # ---- plucked voices (analytic phase: no per-voice phase state) ----
      for(k=1;k<=NV;k++) if(vOn[k]){
        dt=tt-vT0[k]
        if(dt>vLife[k]){ vOn[k]=0; continue }
        ph=TAU*vF[k]*dt+0.25*sin(TAU*5.3*dt+0.7)
        env=(1-exp(-dt/vAtt[k]))*exp(-dt/vDec[k])
        xv=vAmp[k]*env*(sin(ph+vIdx[k]*sin(vRat[k]*ph))+0.45*sin(1.0058*ph+0.9)+0.20*sin(0.5*ph))
        dry+=xv; rin+=vSnd[k]*xv
      }
      # ---- INJURED heartbeat: lub-dub, pitch-drop thumps (mostly dry) ----
      hbA+=1.0/SR
      if(hbA>=hbP){ hbA=0; hbB=-0.30; hpA=0; hpB=0; hbP=0.80+0.09*rand() }
      if(mI>0.003){
        hpA+=TAU*(36+40*exp(-hbA/0.05))/SR
        th=exp(-hbA/0.10)*sin(hpA)
        if(hbA<0.004) th*=hbA/0.004
        th+=0.8*exp(-hbA/0.018)*hn                   # noise transient = "flesh"
        if(hbB>=0){
          hpB+=TAU*(36+40*exp(-hbB/0.05))/SR
          th+=0.55*exp(-hbB/0.10)*sin(hpB)
        }
        hbv=mI*1.15*th
        dry+=hbv; rin+=0.12*hbv
      }
      # ---- water drops: bubble chirp f0*(f1/f0)^(t/Td) ----
      if(tt>=nextDrop){ spawnDrop(tt,0); nextDrop=tt+4+8*rand() }
      for(k=1;k<=ND;k++) if(dOn[k]){
        dtd=tt-dT0[k]
        if(dtd<0) continue
        if(dtd>1.4){ dOn[k]=0; continue }
        u=dtd/dTd[k]
        f=u<1 ? dF0[k]*exp(u*log(dF1[k]/dF0[k])) : dF1[k]
        dPH[k]+=TAU*f/SR
        a=(dtd<0.004?dtd/0.004:1)*exp(-dtd/0.16)
        xv=dAmp[k]*a*(sin(dPH[k])+0.35*sin(2.756*dPH[k]+1.1))
        dry+=xv; rin+=0.85*xv                        # drops echo hard: wet send 0.85
      }
      # ---- cave reverb: predelay + early taps + 4 damped combs + 2 allpasses ----
      pwi++; if(pwi>=LP) pwi=0
      PR[pwi]=rin
      x=PR[(pwi+LP-PD)%LP]
      w=TG[1]*PR[(pwi+LP-TO[1])%LP]+TG[2]*PR[(pwi+LP-TO[2])%LP] \
       +TG[3]*PR[(pwi+LP-TO[3])%LP]+TG[4]*PR[(pwi+LP-TO[4])%LP]
      for(k=1;k<=NC;k++){
        s=cwi[k]; y=CB[k,s]
        clp[k]+=CDP[k]*(y-clp[k])                    # in-loop LP = absorbing walls
        CB[k,s]=x+CG[k]*clp[k]
        s++; if(s>=CD[k]) s=0; cwi[k]=s
        w+=0.16*y
      }
      for(k=1;k<=NA;k++){
        s=awi[k]; bo=AB[k,s]
        y=bo-AG[k]*x
        AB[k,s]=x+AG[k]*bo
        x=y
        s++; if(s>=AD[k]) s=0; awi[k]=s
      }
      out=0.80*dry+0.85*w
      if(tt<1.5){ gIn=tt/1.5; gIn*=gIn*(3-2*gIn) } else gIn=1
      if(quitting){ gFade-=1.0/(SR*1.4); if(gFade<=0){ gFade=0; stop=1 } }
      out*=gIn*gFade
      if(out>0.98) out=0.98; else if(out<-0.98) out=-0.98
      v16=int(out*30000)
      if(v16>32767) v16=32767; else if(v16<-32768) v16=-32768
      if(v16<0) v16+=65536
      printf "%c%c", v16%256, int(v16/256)
    }
    if(live) fflush("")                              # flush pipe (no fork per chunk)
  }
  fflush("")
}
AWK

state(){ read -r T MS MH MD MI < "$STATUS" 2>/dev/null || true
  printf '  [t=%ss | spooky %s | happy %s | danger %s | injured %s]\n' \
         "${T:-0}" "${MS:-1}" "${MH:-0}" "${MD:-0}" "${MI:-0}"; }
send(){ local t; t=$(cat "$STATUS" 2>/dev/null || echo 0)
  printf '%s %s\n' "$t" "$*" >> "$SPOOL"; }

cmd_loop(){
  local line rc t c
  while kill -0 "$PLAYPID" 2>/dev/null; do
    rc=0; IFS= read -r -t 1 line || rc=$?
    if (( rc == 0 )); then
      [[ -z "$line" || "$line" == \#* ]] && continue
      c=${line%% *}
      [[ "$c" == stop ]] && line=quit
      case "$c" in mood|injured|drop|quit) send "$line"; state ;;
                    *) echo "  ? unknown: $line" >&2 ;; esac
    elif (( rc == 1 )); then                          # stdin EOF
      [[ "$MODE" == play ]] && send quit
      break
    fi                                                # timeout -> keep looping
  done
  wait "$PLAYPID" 2>/dev/null || true
}

render_timeline(){
  local out=$1 maxt=$2 bytes
  write_wav_header "$out" "$SR" 0
  LC_ALL=C awk -v SR="$SR" -v chunk="$CHUNK" -v seed="$SEED" \
      -v root="$ROOT" -v spool="$SPOOL" -v status="$STATUS" -v maxt="$maxt" -v live=0 \
      "$SYNTH" >> "$out"
  bytes=$(wc -c < "$out")
  patch_wav_sizes "$out" $(( bytes - 44 ))
}

play_wav(){
  local f=$1 p
  for p in pw-play paplay aplay; do
    command -v "$p" >/dev/null 2>&1 || continue
    case $p in aplay) aplay -q "$f" ;; *) "$p" "$f" ;; esac
    return 0
  done
  if command -v ffplay >/dev/null 2>&1; then
    ffplay -nodisp -autoexit -loglevel quiet "$f"; return 0
  fi
  echo "no audio player found; file: $f" >&2
}

announce_timeline(){
  python3 - "$SPOOL" <<'PYEOF' &
import sys,time
t0=time.time()
for line in open(sys.argv[1]):
    p=line.split()
    if len(p)<2: continue
    try: t=float(p[0])
    except ValueError: continue
    d=t-(time.time()-t0)
    if d>0: time.sleep(d)
    cmd=p[1]; q=p[2] if len(p)>2 else ""
    if cmd=="mood": print(f"[{int(t):5d}s] mood -> {q}", file=sys.stderr, flush=True)
    elif cmd=="injured": print(f"[{int(t):5d}s] injured {q}", file=sys.stderr, flush=True)
    elif cmd=="drop": print(f"[{int(t):5d}s] water drop", file=sys.stderr, flush=True)
PYEOF
}

run_live(){
  local P=""
  if   command -v aplay  >/dev/null 2>&1; then P='aplay -q -f S16_LE -c 1 -r 22050 -t raw -B 8000000 --period-time 250000'
  elif command -v ffplay >/dev/null 2>&1; then P="ffplay -hide_banner -loglevel error -f s16le -ar 22050 -ch_layout mono -i - || ffplay -hide_banner -loglevel error -f s16le -ar 22050 -channels 1 -i -"
  elif command -v mpv    >/dev/null 2>&1; then P="mpv --no-video --really-quiet --demuxer=rawpcm --demuxer-rawpcm-format=s16le --demuxer-rawpcm-rate=22050 --demuxer-rawpcm-ch-layout=mono - || mpv --no-video --really-quiet --demuxer=rawpcm --demuxer-rawpcm-format=s16le --demuxer-rawpcm-rate=22050 --demuxer-rawpcm-channels=1 -"
  else echo "error: need aplay/ffplay/mpv for live modes (or use 'render')" >&2; exit 1; fi
  LC_ALL=C awk -v SR="$SR" -v chunk="$CHUNK" -v seed="$SEED" \
      -v root="$ROOT" -v spool="$SPOOL" -v status="$STATUS" -v maxt=0 -v live=1 \
      "$SYNTH" | sh -c "$P" &
  PLAYPID=$!
  cmd_loop
}

case "$MODE" in
demo)
  cat > "$SPOOL" <<'TL'
0 mood spooky
16 mood happy
30 injured on
38 mood danger
50 injured off
56 mood spooky
62 drop
70 quit
TL
  echo "demo: spooky → happy → injured on → danger → injured off → spooky → drop"
  [[ -n "${2:-}" ]] || SEED=666                      # stable seed => cached demo
  DEMOWAV=${TMPDIR:-/tmp}/cavegen-demo-$SEED.wav
  if [[ ! -s "$DEMOWAV" ]]; then
    echo "rendering the 70 s demo (CPU-bound, ~1-2 min under load; cached afterwards)…" >&2
    render_timeline "$DEMOWAV" 78
  fi
  announce_timeline
  ANNPID=$!
  play_wav "$DEMOWAV"
  kill "$ANNPID" 2>/dev/null || true
  ANNPID="" ;;
play)
  echo "play: type  mood happy | mood danger | mood spooky | injured on | injured off | drop | quit"
  run_live ;;
render)
  OUT=${OUT:-cave_${SEED}.wav}; SCRIPT=${3:-/dev/stdin}
  grep -v '^[[:space:]]*#' "$SCRIPT" | sort -n > "$SPOOL" || true
  if (( $(wc -l < "$SPOOL") == 0 )); then maxt=${DUR:-45}
  else lastt=$(awk '{if($1+0>m)m=$1+0} END{print m+0}' "$SPOOL")
       maxt=$(awk -v a="$lastt" -v b="${TAIL:-8}" 'BEGIN{printf "%.2f", a+b}'); fi
  write_wav_header "$OUT" "$SR" 0                   # placeholder sizes, patched below
  LC_ALL=C awk -v SR="$SR" -v chunk="$CHUNK" -v seed="$SEED" \
      -v root="$ROOT" -v spool="$SPOOL" -v status="$STATUS" -v maxt="$maxt" -v live=0 \
      "$SYNTH" >> "$OUT"
  bytes=$(wc -c < "$OUT")
  patch_wav_sizes "$OUT" $(( bytes - 44 ))
  echo "wrote $OUT ($(du -h "$OUT" | cut -f1)) | seed=$SEED root=${ROOT}Hz len=${maxt}s" ;;
*)
  echo "usage: $0 demo|play [seed]  |  $0 render [seed] [script] < timeline" >&2; exit 1 ;;
esac
