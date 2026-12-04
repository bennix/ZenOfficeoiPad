import { sha256 } from '@noble/hashes/sha2.js'
import { Buffer } from 'buffer'
export const randomUUID = () => globalThis.crypto.randomUUID()
export function createHash(algorithm: string) {
  if (algorithm !== 'sha256') throw new Error(`Unsupported browser hash: ${algorithm}`)
  const hash = sha256.create()
  return {
    update(data: Uint8Array | string) {
      hash.update(typeof data === 'string' ? new TextEncoder().encode(data) : data)
      return this
    },
    digest(format?: 'hex' | 'base64') {
      const bytes = hash.digest()
      return format ? Buffer.from(bytes).toString(format) : Buffer.from(bytes)
    },
  }
}
