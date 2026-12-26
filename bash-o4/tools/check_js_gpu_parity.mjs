#!/usr/bin/env node
// Repeatable parity check: render the fixed tris dump with jcmd
// vertex/fragment shader rules (JS reference) and compare to the
// GPU-rendered PPM of the same scene.
//
// Usage:
//   node bash-o4/tools/check_js_gpu_parity.mjs \
//     --dump /tmp/tris-dump4.bin \
//     --gpu /tmp/gpu32-1280x720.ppm \
//     --oracle /tmp/jcmd-oracle-1280x720.ppm \
//     --texdir /tmp --texsize 32 --w 1280 --h 720
//
// Exit 0 when GPU matches the JS reference (0 differing pixels).
// Prints mismatch counts vs JS reference and vs oracle.

import fs from 'fs';

function arg(name, def) {
  const i = process.argv.indexOf(name);
  return i >= 0 && i + 1 < process.argv.length ? process.argv[i + 1] : def;
}
const dumpPath = arg('--dump', '/tmp/tris-dump4.bin');
const gpuPath = arg('--gpu', '');
const oraclePath = arg('--oracle', '');
const texDir = arg('--texdir', '/tmp');
const texSize = parseInt(arg('--texsize', '32'), 10);
const W = parseInt(arg('--w', '1280'), 10);
const H = parseInt(arg('--h', '720'), 10);
const outPpm = arg('--out', '');
const snapMode = arg('--snapmode', 'round'); // round|trunc|floor
const baryMode = arg('--barymode', 'snap'); // snap|unsnap
const covMode = arg('--covmode', 'snap'); // snap|unsnap
const f32Mode = parseInt(arg('--f32interp', '0'), 10);
const maskPath = arg('--mask', ''); // overlay-only PPM; nonzero px excluded
const fuEps = parseFloat(arg('--fueps', '0')); // subtract from uu (Q units)
const fvEps = parseFloat(arg('--fveps', '0')); // subtract from vv (Q units)

function loadPpm(p) {
  const b = fs.readFileSync(p);
  // P6 header: "P6\nW H\n255\n"
  let i = 0;
  function tok() { while (i < b.length && (b[i]===32||b[i]===10||b[i]===13||b[i]===9)) i++; let s=''; while (i<b.length && !(b[i]===32||b[i]===10||b[i]===13||b[i]===9)) { s+=String.fromCharCode(b[i++]); } return s; }
  const magic = tok(); const w = +tok(); const h = +tok(); const max = +tok();
  while (i < b.length && (b[i]===32||b[i]===10||b[i]===13||b[i]===9)) i++;
  return { w, h, max, data: b.subarray(i, i + w*h*3) };
}
function savePpm(p, w, h, data) {
  const hdr = Buffer.from(`P6\n${w} ${h}\n255\n`);
  fs.writeFileSync(p, Buffer.concat([hdr, Buffer.from(data)]));
}

const INV = {1:'stone',2:'sandstone',3:'water',4:'brick',5:'grass',6:'leaves',7:'wood',8:'dirt',10:'obsidian'};
function loadTex(slot) {
  if (slot === 0) return null;
  const name = INV[slot];
  if (!name) return null;
  const p = `${texDir}/mimecroft-tex-${name}-${texSize}-20240812-10`;
  if (!fs.existsSync(p)) return null;
  const words = fs.readFileSync(p, 'utf8').trim().split(/\s+/).map(x=>parseInt(x,10));
  // format: first word is size, then interleaved RGB
  const px = words.slice(1);
  return { size: texSize, px };
}
const texCache = new Map();
function getTex(slot) { if (!texCache.has(slot)) texCache.set(slot, loadTex(slot)); return texCache.get(slot); }
function texel(slot, u, v) {
  const t = getTex(slot);
  if (!t) return [255,255,255];
  const sz = t.size;
  // jcmd frag: texture2D(uTex, fract(vUv)) samples the texture.
  // builder stores UV as world*65536 (Q). The shader does floor(uwd/iwd).
  // u,v here are integer Q16.16 values (may be negative).
  let fuq = ((u % 65536) + 65536) % 65536;
  let fvq = ((v % 65536) + 65536) % 65536;
  let iu = Math.floor(fuq * sz / 65536);
  let iv = Math.floor(fvq * sz / 65536);
  if (iu >= sz) iu = sz - 1;
  if (iv >= sz) iv = sz - 1;
  // sample centre like GLSL texture() on nearest? JS oracle uses texture2D
  // with fract(vUv) and NEAREST (webgldev sets NEAREST). So direct texel fetch.
  const idx = (iv * sz + iu) * 3;
  return [t.px[idx], t.px[idx+1], t.px[idx+2]];
}

function csnap(v) { // 1/256 px grid
  if (snapMode === 'trunc') return Math.trunc(v / 256) * 256;
  if (snapMode === 'floor') return Math.floor(v / 256) * 256;
  if (snapMode === 'rounddown') { const a = v >= 0 ? v + 127 : v - 127; const q = Math.trunc(Math.abs(a) / 256); return (a >= 0 ? q : -q) * 256; }
  const a = v >= 0 ? v + 128 : v - 128; // round-to-nearest, ties away from zero
  const q = Math.trunc(Math.abs(a) / 256);
  return (a >= 0 ? q : -q) * 256;
}
const F32 = (x) => f32Mode ? Math.fround(x) : x;

function covers(xs, ys, cx, cy) {
  const sarea = (xs[1]-xs[0])*(ys[2]-ys[0])-(ys[1]-ys[0])*(xs[2]-xs[0]);
  if (sarea === 0) return false;
  const e0=(xs[1]-xs[0])*(cy-ys[0])-(ys[1]-ys[0])*(cx-xs[0]);
  const e1=(xs[2]-xs[1])*(cy-ys[1])-(ys[2]-ys[1])*(cx-xs[1]);
  const e2=(xs[0]-xs[2])*(cy-ys[2])-(ys[0]-ys[2])*(cx-xs[2]);
  if (sarea >= 0) {
    if (e0 < 0 || e1 < 0 || e2 < 0) return false;
    if (e0 === 0 && !((ys[1]-ys[0]) < 0 || ((ys[1]-ys[0]) === 0 && (xs[1]-xs[0]) < 0))) return false;
    if (e1 === 0 && !((ys[2]-ys[1]) < 0 || ((ys[2]-ys[1]) === 0 && (xs[2]-xs[1]) < 0))) return false;
    if (e2 === 0 && !((ys[0]-ys[2]) < 0 || ((ys[0]-ys[2]) === 0 && (xs[0]-xs[2]) < 0))) return false;
  } else {
    if (e0 > 0 || e1 > 0 || e2 > 0) return false;
    if (e0 === 0 && !((ys[1]-ys[0]) > 0 || ((ys[1]-ys[0]) === 0 && (xs[1]-xs[0]) > 0))) return false;
    if (e1 === 0 && !((ys[2]-ys[1]) > 0 || ((ys[2]-ys[1]) === 0 && (xs[2]-xs[1]) > 0))) return false;
    if (e2 === 0 && !((ys[0]-ys[2]) > 0 || ((ys[0]-ys[2]) === 0 && (xs[0]-xs[2]) > 0))) return false;
  }
  return true;
}

function bary(xs, ys, cx, cy) {
  const sa = (xs[1]-xs[0])*(ys[2]-ys[0])-(ys[1]-ys[0])*(xs[2]-xs[0]);
  let bw0 = ((xs[1]-cx)*(ys[2]-cy)-(ys[1]-cy)*(xs[2]-cx)) / sa;
  let bw1 = ((xs[2]-cx)*(ys[0]-cy)-(ys[2]-cy)*(xs[0]-cx)) / sa;
  if (f32Mode) { bw0 = Math.fround(bw0); bw1 = Math.fround(bw1); }
  const bw2 = f32Mode ? Math.fround(1 - bw0 - bw1) : 1 - bw0 - bw1;
  return [bw0, bw1, bw2];
}

// Read tris dump: 28 int64 little-endian per tri.
const dump = fs.readFileSync(dumpPath);
const nTris = Math.floor(dump.length / (28*8));
const dv = new DataView(dump.buffer, dump.byteOffset, dump.byteLength);
function i64(off) { return Number(dv.getBigInt64(off, true)); } // safe: values fit in int53 here
const tris = [];
for (let i=0;i<nTris;i++){
  const t = [];
  for (let k=0;k<28;k++) t.push(i64(i*224 + k*8));
  tris.push(t);
}

// Render using the JS shader rules:
// - coverage: snapped verts (1/256 grid) + top-left fill rule
// - interpolation: snapped barycentrics, perspective-correct (u*w)/(iw)
// - UV: floor(uwd/iwd) trunc (JS int-milli equivalent for wide; float for normal)
// - depth: screen-linear z_ndc (slots 19-21), 24-bit quantised round-to-nearest
// - colour: trunc chain (fr=floor(shade*tint/1000)*127/1000 trunc, out=floor(fr*tex/128))
// - wide tris: depth TEST but NO WRITE (oracle bg depthMask 0)
const img = Buffer.alloc(W*H*3, 0);
const covered = new Uint8Array(W*H);
const depth = new Float64Array(W*H);
depth.fill(16777216);

for (let ti=0; ti<nTris; ti++) {
  const t = tris[ti];
  const xsraw = [t[0], t[6], t[12]], ysraw = [t[1], t[7], t[13]];
  const xs = covMode === 'unsnap' ? xsraw : [csnap(t[0]), csnap(t[6]), csnap(t[12])];
  const ys = covMode === 'unsnap' ? ysraw : [csnap(t[1]), csnap(t[7]), csnap(t[13])];
  const xbs = baryMode === 'unsnap' ? xsraw : [csnap(t[0]), csnap(t[6]), csnap(t[12])];
  const ybs = baryMode === 'unsnap' ? ysraw : [csnap(t[1]), csnap(t[7]), csnap(t[13])];
  const minx = Math.max(0, Math.min(...xs.map(v=>Math.floor(v/65536))) - 1);
  const maxx = Math.min(W-1, Math.max(...xs.map(v=>Math.floor(v/65536))) + 1);
  const miny = Math.max(0, Math.min(...ys.map(v=>Math.floor(v/65536))) - 1);
  const maxy = Math.min(H-1, Math.max(...ys.map(v=>Math.floor(v/65536))) + 1);
  const wide = ((t[27] & 0x10000) !== 0);
  const texId = t[26];
  const tint = [t[23], t[24], t[25]];
  const us = [t[3],t[9],t[15]], vs = [t[4],t[10],t[16]], ws = [t[5],t[11],t[17]];
  const ss = [t[2],t[8],t[14]];
  const zndc = [t[19]/1099511627776.0, t[20]/1099511627776.0, t[21]/1099511627776.0];
  for (let y=miny;y<=maxy;y++){
    const cy = y*65536 + 32768;
    for (let x=minx;x<=maxx;x++){
      const cx = x*65536 + 32768;
      if (!covers(xs,ys,cx,cy)) continue;
      covered[y*W+x] = 1;
      const bw = bary(xbs,ybs,cx,cy);
      const zd = bw[0]*zndc[0]+bw[1]*zndc[1]+bw[2]*zndc[2];
      const wd = (zd + 1.0) * 0.5;
      const dq = Math.floor(wd * 16777216.0 + 0.5);
      const di = y*W+x;
      if (dq > depth[di]) continue; // LEQUAL (reject strictly farther)
      let uwd = bw[0]*us[0]*ws[0] + bw[1]*us[1]*ws[1] + bw[2]*us[2]*ws[2];
      let vwd = bw[0]*vs[0]*ws[0] + bw[1]*vs[1]*ws[1] + bw[2]*vs[2]*ws[2];
      let iwd = bw[0]*ws[0] + bw[1]*ws[1] + bw[2]*ws[2];
      if (f32Mode) { uwd = Math.fround(uwd); vwd = Math.fround(vwd); iwd = Math.fround(iwd); }
      let uu, vv;
      if (f32Mode === 2) {
        // world-unit f32: uv in world units = Q/65536, iw world = w/1e12
        const u32 = [F32(us[0]/65536), F32(us[1]/65536), F32(us[2]/65536)];
        const v32 = [F32(vs[0]/65536), F32(vs[1]/65536), F32(vs[2]/65536)];
        const w32 = [F32(ws[0]/1e12), F32(ws[1]/1e12), F32(ws[2]/1e12)];
        let n = F32(F32(bw[0]*F32(u32[0]*w32[0])) + F32(bw[1]*F32(u32[1]*w32[1]))); n = F32(n + F32(bw[2]*F32(u32[2]*w32[2])));
        let d = F32(F32(bw[0]*w32[0]) + F32(bw[1]*w32[1])); d = F32(d + F32(bw[2]*w32[2]));
        let nv = F32(F32(bw[0]*F32(v32[0]*w32[0])) + F32(bw[1]*F32(v32[1]*w32[1]))); nv = F32(nv + F32(bw[2]*F32(v32[2]*w32[2])));
        const uq = F32(n/d) * 65536, vq = F32(nv/d) * 65536;
        uu = Math.floor(uq - fuEps); vv = Math.floor(vq - fvEps);
      } else {
        uu = Math.floor(uwd/iwd - fuEps);
        vv = Math.floor(vwd/iwd - fvEps);
      }
      let sh = Math.floor(bw[0]*ss[0] + bw[1]*ss[1] + bw[2]*ss[2] + 0.5);
      if (sh < 0) sh = 0; if (sh > 1000) sh = 1000;
      const fr = [Math.trunc((Math.trunc(sh*tint[0]/1000))*127/1000),
                  Math.trunc((Math.trunc(sh*tint[1]/1000))*127/1000),
                  Math.trunc((Math.trunc(sh*tint[2]/1000))*127/1000)];
      const tx = texel(texId, uu, vv);
      const o = [Math.trunc(fr[0]*tx[0]/128), Math.trunc(fr[1]*tx[1]/128), Math.trunc(fr[2]*tx[2]/128)];
      img[di*3]=o[0]; img[di*3+1]=o[1]; img[di*3+2]=o[2];
      if (!wide) depth[di]=dq;
    }
  }
}

if (outPpm) savePpm(outPpm, W, H, img);

function diffCount(a,b) {
  let n=0; const first=[];
  for (let y=0;y<H;y++) for (let x=0;x<W;x++){ const j=(y*W+x)*3; if (a[j]!=b[j]||a[j+1]!=b[j+1]||a[j+2]!=b[j+2]){ n++; if(first.length<12) first.push([x,y,[a[j],a[j+1],a[j+2]],[b[j],b[j+1],b[j+2]]]); } }
  return {n, first};
}

let gpu=null, oracle=null;
if (gpuPath && fs.existsSync(gpuPath)) gpu = loadPpm(gpuPath).data;
if (oraclePath && fs.existsSync(oraclePath)) oracle = loadPpm(oraclePath).data;

let overlay = null;
if (maskPath && fs.existsSync(maskPath)) {
  const mp = loadPpm(maskPath);
  if (mp.w !== W || mp.h !== H) { console.log(`warning: mask ${mp.w}x${mp.h} != frame ${W}x${H}; mask ignored`); }
  else {
  const m = mp.data;
  overlay = new Uint8Array(W*H);
  for (let i=0;i<W*H;i++) if (m[i*3]||m[i*3+1]||m[i*3+2]) overlay[i]=1;
  }
}
function maskedDiff(a, b) {
  let n=0; const first=[];
  for (let y=0;y<H;y++) for (let x=0;x<W;x++){ const i=y*W+x; if (!covered[i]) continue; if (overlay && overlay[i]) continue; const j=i*3; if (a[j]!=b[j]||a[j+1]!=b[j+1]||a[j+2]!=b[j+2]){ n++; if(first.length<12) first.push([x,y,[a[j],a[j+1],a[j+2]],[b[j],b[j+1],b[j+2]]]); } }
  return {n, first};
}
console.log(`variant snap=${snapMode} cov=${covMode} bary=${baryMode} f32=${f32Mode} fueps=${fuEps} fveps=${fvEps} mask=${maskPath?'yes':'no'}`);
if (gpu) { const d=diffCount(img,gpu); console.log(`JSref vs GPU : ${d.n} px differ (full)`); const md=maskedDiff(img,gpu); console.log(`JSref vs GPU : ${md.n} px differ (tris-covered, non-overlay)`); if(md.n) console.log(' first:', JSON.stringify(md.first.slice(0,6))); }
if (oracle) { const d=diffCount(img,oracle); console.log(`JSref vs ORACLE: ${d.n} px differ (full)`); const md=maskedDiff(img,oracle); console.log(`JSref vs ORACLE: ${md.n} px differ (tris-covered, non-overlay)`); if(md.n) console.log(' first:', JSON.stringify(md.first.slice(0,6))); }
if (gpu && oracle) { const d=diffCount(gpu,oracle); console.log(`GPU   vs ORACLE: ${d.n} px differ (full)`); }
