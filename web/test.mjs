import {bytes, verifier, witnessGenerator} from './veps.mjs';
const test = path => bytes('../testdata/'+path);
const expected = [
  'a3e8e23eed62ef32edbb64c83574a1e45148749efbf61dfd347fbb0a8e8c858a',
  '7784a25057844dd5816649fb33d46c891b735339843166fc4394ea730b11d268'
];
async function check(raw, want) {
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', raw));
  if (Array.from(hash,x=>x.toString(16).padStart(2,'0')).join('') !== want) throw Error('WTNS mismatch');
}
export async function run(log = console.log, mode = 'both') {
  if (mode !== 'witness') {
    const verify = await verifier(await test('vk.bin'));
    for (let i=0;i<2;i++) {
      const [proof,pub,hash] = await Promise.all(['proof.bin','public.bin','hash.bin'].map(f=>test(i+'/'+f)));
      const start = performance.now();
      if (!verify(proof,pub,hash)) throw Error('Proof rejected');
      log('verify '+i+' '+(performance.now()-start).toFixed(1)+' ms');
      pub[8] ^= 1;
      if (verify(proof,pub,hash)) throw Error('Invalid RLC accepted');
    }
  }
  if (mode !== 'verify') {
    const generate = await witnessGenerator();
    for (let i=0;i<2;i++) {
      const rgb = await test(i+'/input.chw');
      const start = performance.now();
      const hash = generate(rgb);
      const ms = performance.now()-start;
      await check(hash, expected[i]);
      log('witness '+i+' '+ms.toFixed(1)+' ms');
    }
  }
  log('PASS');
}
if (globalThis.process?.versions?.node) await run(console.log,process.argv[2]);
