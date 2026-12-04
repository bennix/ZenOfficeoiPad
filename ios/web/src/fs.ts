import { native } from './transport'
export async function readFile(path: string) {
  return new Uint8Array(await native('native:read-bytes', path))
}
export async function writeFile(path: string, data: ArrayBuffer) {
  return native('native:write-bytes', path, '', data)
}
export function createWriteStream() {
  throw new Error('请使用 iPad 原生文稿写入接口')
}
export function open() {
  throw new Error('iPad 不提供 Node 文件句柄')
}
export function rename() {
  throw new Error('请使用 iPad 原子文稿写入接口')
}
export function rm() {
  throw new Error('请使用 iPad 文稿管理接口')
}
