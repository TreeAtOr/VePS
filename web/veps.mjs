import '../build/wasm_exec.js';

export async function bytes(path) {
  const url = new URL(path, import.meta.url);
  if (url.protocol === 'file:' && globalThis.process?.versions?.node) {
    return new Uint8Array(await (await import('node:fs/promises')).readFile(url));
  }
  const resp = await fetch(url);
  if (!resp.ok) throw Error(url + ' returned ' + resp.status);
  return new Uint8Array(await resp.arrayBuffer());
}

async function load(name) {
  const go = new Go();
  const {instance} = await WebAssembly.instantiate(await bytes('../build/'+name+'.wasm'), go.importObject);
  await go.run(instance);
  return instance.exports;
}

export async function verifier(key) {
  if (key.length !== 720) throw Error('Invalid VK length');
  const vm = await load('verify');
  const offset = vm.input();
  return (proof, signals, expected) => {
    if (proof.length !== 196 || signals.length !== 228 || expected.length !== 64) return false;
    const memory = new Uint8Array(vm.memory.buffer, offset, 1208);
    memory.set(key);
    memory.set(proof, 720);
    memory.set(signals, 916);
    memory.set(expected, 1144);
    return vm.check() === 1;
  };
}

// Instantiate in a Worker. WTNS is private, including the complete source image.
export async function witnessGenerator() {
  const vm = await load('witness');
  const base = vm.input();
  const compressed = await bytes('../build/model.bin.gz');
  const stream = new Blob([compressed]).stream().pipeThrough(new DecompressionStream('gzip'));
  const model = new Uint8Array(vm.memory.buffer, base, 21177356);
  let pos = 0;
  for await (const chunk of stream) {
    model.set(chunk, pos);
    pos += chunk.length;
  }
  if (pos !== model.length) throw Error('Truncated weights');
  return rgb => {
    if (rgb.length !== 49152) throw Error('Expected 128x128 RGB CHW');
    new Uint8Array(vm.memory.buffer, base+21177356, 49152).set(rgb);
    const ptr = vm.witness();
    if (!ptr) throw Error('Witness generation failed');
    return new Uint8Array(vm.memory.buffer, ptr, 76+32*300650).slice();
  };
}
