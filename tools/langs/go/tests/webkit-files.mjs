// unpack what jsc needs (it has no fetch, no gzip)
import fs from 'fs'; import zlib from 'zlib';
const w=zlib.gunzipSync(fs.readFileSync('build/go/tools.gz.bin')); fs.writeFileSync('jsc/compile.wasm',w.subarray(1218,1218+48235110)); fs.writeFileSync('jsc/link.wasm',w.subarray(1218+48235110,1218+48235110+11125414));
const g=zlib.gunzipSync(fs.readFileSync('/home/claude/idle-pro/tools/langs/go/go.bin')); const n=g.readUInt32LE(0); let at=4+n; for(const [k,l] of JSON.parse(g.subarray(4,at))){ fs.mkdirSync('jsc/idle',{recursive:true}); fs.writeFileSync('jsc/'+k,g.subarray(at,at+l)); at+=l; }
