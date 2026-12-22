/** Directory URL with a trailing slash. Defaults to the bundled assets. */
export type AssetBase = URL | string;
export type HashFunction = (rgbCHW: Uint8Array) => Uint8Array;
export interface Verifier {
  (proof: Uint8Array, signals: Uint8Array, expected: Uint8Array): boolean;
  verifiedHash(proof: Uint8Array, signals: Uint8Array): Uint8Array | null;
  /** Throws on invalid proofs. */
  distance(proof: Uint8Array, signals: Uint8Array, reference: Uint8Array): number;
}
export function verifier(trustedKey: Uint8Array, base?: AssetBase): Promise<Verifier>;
export function createHasher(base?: AssetBase): Promise<HashFunction>;
export function hamming(a: Uint8Array, b: Uint8Array): number;
export function rgbaToCHW(rgba: Uint8Array | Uint8ClampedArray): Uint8Array;
export function witnessGenerator(base?: AssetBase): Promise<(rgbCHW: Uint8Array) => Uint8Array>;
