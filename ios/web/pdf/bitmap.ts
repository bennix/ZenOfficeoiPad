import { PNG } from 'pngjs/browser'
import { Buffer } from 'buffer'
export const nativeImage = {
  createFromBuffer(bytes: Buffer) {
    const png = PNG.sync.read(bytes)
    const data = Buffer.from(png.data)
    for (let i = 0; i < data.length; i += 4) {
      const alpha = data[i + 3] / 255
      const red = data[i]
      data[i] = Math.round(data[i + 2] * alpha)
      data[i + 1] = Math.round(data[i + 1] * alpha)
      data[i + 2] = Math.round(red * alpha)
    }
    return { isEmpty: () => false, getSize: () => png, toBitmap: () => data }
  },
  createFromBitmap(bgra: Buffer, size: { width: number; height: number }) {
    return { toPNG: () => {
      const data = Buffer.from(bgra)
      for (let i = 0; i < data.length; i += 4) {
        const blue = data[i]; data[i] = data[i + 2]; data[i + 2] = blue
      }
      return Buffer.from(PNG.sync.write({ ...size, data }))
    } }
  },
}
