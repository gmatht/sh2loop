// minimal repro: sh2.param("slice","!ref","0","2") via sh2-trace.mjs
import { sh2 } from './harness/sh2-trace.mjs';
sh2._init('t', []);
const r = sh2.param('slice','!ref','0','2');
console.log('result:', JSON.stringify(r));
console.log('typeof:', typeof r);
if (r && typeof r.toString === 'function') console.log('toString:', r.toString());
