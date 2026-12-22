const MODEL_BYTES = 21177356;
const PIXELS = 128 * 128;
const popcount = Uint8Array.from({ length: 256 }, (_, x) => {
  let n = 0;
  while (x) { x &= x - 1; n++; }
  return n;
});

function requireBytes(value, length) {
  if (!(value instanceof Uint8Array) || value.length !== length) {
    throw new TypeError('Expected Uint8Array of length ' + length);
  }
}

// Channel conversion only. Decode, orient and resize before calling this.
export function rgbaToCHW(rgba) {
  if (!(rgba instanceof Uint8Array || rgba instanceof Uint8ClampedArray) ||
      rgba.length !== PIXELS * 4) throw new TypeError('Expected 128x128 RGBA8');
  const rgb = new Uint8Array(PIXELS * 3);
  for (let i = 0; i < PIXELS; i++) {
    rgb[i] = rgba[4 * i];
    rgb[i + PIXELS] = rgba[4 * i + 1];
    rgb[i + 2 * PIXELS] = rgba[4 * i + 2];
  }
  return rgb;
}

export function hamming(a, b) {
  requireBytes(a, 64);
  requireBytes(b, 64);
  let distance = 0;
  for (let i = 0; i < 64; i++) distance += popcount[a[i] ^ b[i]];
  return distance;
}

async function bytes(url) {
  if (url.protocol === 'file:' && globalThis.process?.versions?.node) {
    const fs = await import('node:fs/promises');
    return fs.readFile(url);
  }
  const resp = await fetch(url);
  if (!resp.ok) throw Error(url + ' returned ' + resp.status);
  return new Uint8Array(await resp.arrayBuffer());
}

const defaultBase = new URL('../build/', import.meta.url);

async function load(name, base) {
  await import('../build/wasm_exec.js');
  const go = new globalThis.Go();
  const binary = await bytes(new URL(name + '.wasm', base));
  const { instance } = await WebAssembly.instantiate(binary, go.importObject);
  await go.run(instance);
  return instance.exports;
}

export async function verifier(key, base = defaultBase) {
  requireBytes(key, 720);
  const trusted = new Uint8Array(key);
  const vm = await load('verify', base);
  const offset = vm.input();
  new Uint8Array(vm.memory.buffer, offset, 720).set(trusted);

  function verifiedHash(proof, signals) {
    if (!(proof instanceof Uint8Array) || proof.length !== 196 ||
        !(signals instanceof Uint8Array) || signals.length !== 228) return null;
    const input = new Uint8Array(vm.memory.buffer, offset + 720, 424);
    input.set(proof);
    input.set(signals, 196);
    if (vm.check() !== 1) return null;
    return new Uint8Array(vm.memory.buffer, offset + 1144, 64).slice();
  }

  function verify(proof, signals, expected) {
    if (!(expected instanceof Uint8Array) || expected.length !== 64) return false;
    const code = verifiedHash(proof, signals);
    return code !== null && hamming(code, expected) === 0;
  }

  verify.verifiedHash = verifiedHash;
  verify.distance = (proof, signals, reference) => {
    requireBytes(reference, 64);
    const code = verifiedHash(proof, signals);
    // null would compare <= any nonnegative threshold in JavaScript.
    if (code === null) throw Error('Invalid VePS proof');
    return hamming(code, reference);
  };
  return verify;
}

async function withModel(name, base) {
  const [vm, compressed] = await Promise.all([
    load(name, base), bytes(new URL('model.bin.gz', base))
  ]);
  const offset = vm.input();
  const stream = new Blob([compressed]).stream().pipeThrough(new DecompressionStream('gzip'));
  const model = new Uint8Array(vm.memory.buffer, offset, MODEL_BYTES);
  let pos = 0;
  for await (const chunk of stream) {
    model.set(chunk, pos);
    pos += chunk.length;
  }
  if (pos !== model.length) throw Error('Truncated weights');
  return { vm, offset };
}

function runner(vm, offset, run, size) {
  return rgb => {
    requireBytes(rgb, PIXELS * 3);
    new Uint8Array(vm.memory.buffer, offset, PIXELS * 3).set(rgb);
    const ptr = run();
    if (!ptr) throw Error('VePS computation failed');
    return new Uint8Array(vm.memory.buffer, ptr, size).slice();
  };
}

export async function createHasher(base = defaultBase) {
  const { vm } = await withModel('hash', base);
  const rgb = vm.prepare();
  if (!rgb) throw Error('Wrong model digest');
  return runner(vm, rgb, vm.hash, 64);
}

// WTNS is private, including the complete source image.
export async function witnessGenerator(base = defaultBase) {
  const { vm, offset } = await withModel('witness', base);
  return runner(vm, offset + MODEL_BYTES, vm.witness, 76 + 32 * 300650);
}
