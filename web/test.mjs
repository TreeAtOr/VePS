import { createHasher, hamming, rgbaToCHW, verifier, witnessGenerator } from './veps.mjs';

async function test(path) {
  const url = new URL('../testdata/' + path, import.meta.url);
  if (url.protocol === 'file:') return (await import('node:fs/promises')).readFile(url);
  return new Uint8Array(await (await fetch(url)).arrayBuffer());
}

const expected = [
  'a3e8e23eed62ef32edbb64c83574a1e45148749efbf61dfd347fbb0a8e8c858a',
  '7784a25057844dd5816649fb33d46c891b735339843166fc4394ea730b11d268'
];

function assert(condition, message) {
  if (!condition) throw Error(message);
}

export async function run(log = console.log, mode = 'all') {
  const zero = new Uint8Array(64);
  assert(hamming(zero, zero) === 0 && hamming(zero, zero.map(() => 255)) === 512, 'popcount');
  const rgba = new Uint8ClampedArray(128 * 128 * 4);
  rgba.set([1, 2, 3, 255]);
  const chw = rgbaToCHW(rgba);
  assert(chw[0] === 1 && chw[16384] === 2 && chw[32768] === 3, 'CHW');

  if (mode === 'all' || mode === 'hash') {
    const hash = await createHasher();
    let reference;
    for (let i = 0; i < 4; i++) {
      const rgb = await test(i % 2 + '/input.chw');
      const start = performance.now();
      const code = hash(rgb);
      log('forward ' + i + ' ' + (performance.now() - start).toFixed(1) + ' ms');
      reference ??= code;
      assert(hamming(code, await test(i % 2 + '/hash.bin')) === 0, 'Forward mismatch');
      assert(hamming(code, reference) === (i % 2) * 159, 'Distance mismatch');
    }
  }
  if (mode === 'all' || mode === 'verify') {
    const verify = await verifier(await test('vk.bin'));
    const reference = await test('0/hash.bin');
    for (let i = 0; i < 2; i++) {
      const [proof, pub, code] = await Promise.all(
        ['proof.bin', 'public.bin', 'hash.bin'].map(f => test(i + '/' + f)));
      const start = performance.now();
      assert(verify.distance(proof, pub, reference) === 159 * i, 'Verified distance');
      log('verify ' + i + ' ' + (performance.now() - start).toFixed(1) + ' ms');
      assert(verify(proof, pub, code), 'Proof rejected');
      assert(!verify(proof, pub, zero), 'Wrong hash accepted');
      proof[3] ^= 1;
      let rejected = false;
      try {
        verify.distance(proof, pub, reference);
      } catch (error) {
        rejected = error.message === 'Invalid VePS proof';
      }
      assert(rejected, 'Invalid proof accepted');
      proof[3] ^= 1;
      pub[8] ^= 1;
      assert(verify.verifiedHash(proof, pub) === null, 'Invalid RLC accepted');
    }
  }
  if (mode === 'all' || mode === 'witness') {
    const generate = await witnessGenerator();
    for (let i = 0; i < 2; i++) {
      const rgb = await test(i + '/input.chw');
      const start = performance.now();
      const wtns = generate(rgb);
      const ms = performance.now() - start;
      const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', wtns));
      assert(Array.from(hash, x => x.toString(16).padStart(2, '0')).join('') === expected[i], 'WTNS mismatch');
      log('witness ' + i + ' ' + ms.toFixed(1) + ' ms');
    }
  }
  log('PASS');
}
if (globalThis.process?.versions?.node) await run(console.log, process.argv[2]);
