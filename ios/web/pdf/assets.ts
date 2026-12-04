import { Buffer } from 'buffer'
const cache = new Map<string, Buffer>()
const pending = new Map<string, Promise<void>>()
const root = 'zenoffice://app/pdf-engine/'
async function load(name: string) {
  if (!pending.has(name)) pending.set(name, fetch(root + name).then(async response => {
    if (!response.ok) throw new Error('无法加载 PDF 编辑资源 ' + name)
    cache.set(name, Buffer.from(await response.arrayBuffer()))
  }).catch(error => { pending.delete(name); throw error }))
  await pending.get(name)
}
export async function prepare(text: boolean) {
  await load('pdfium.wasm')
  if (text) {
    await load('fonts.json')
    await Promise.all(['hb-subset.wasm', ...JSON.parse(readFileSync('fonts.json').toString())].map(load))
  }
}
export function readFileSync(name: string) {
  const data = cache.get(name)
  if (!data) throw new Error('无法读取字体或引擎资源 ' + name)
  return data
}
export function existsSync(name: string) { return cache.has(name) }
export const pdfiumWasmPath = () => 'pdfium.wasm'
export const hbSubsetWasmPath = () => 'hb-subset.wasm'
