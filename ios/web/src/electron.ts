import { emit, native, on } from './transport'
import { handleLocal } from './services'
const removers = new WeakMap<Function, Map<string, () => void>>()
export const contextBridge = {
  exposeInMainWorld(name: string, value: unknown) {
    // The template picker requires the desktop library on disk.
    if (name === 'slidesApi' && value && typeof value === 'object' && 'gorden' in value) {
      value = { ...value, gorden: undefined }
    }
    Object.defineProperty(window, name, { value, configurable: true })
  },
}
export const ipcRenderer = {
  async invoke(channel: string, ...args: any[]) {
    const local = await handleLocal(channel, args)
    return local.handled ? local.value : native(channel, ...args)
  },
  send(channel: string, ...args: any[]) {
    void this.invoke(channel, ...args).catch((error) => {
      console.error(error.message)
    })
  },
  on(channel: string, listener: (...args: any[]) => void) {
    const off = on(channel, listener)
    const group = removers.get(listener) ?? new Map()
    group.set(channel, off)
    removers.set(listener, group)
    return this
  },
  removeListener(channel: string, listener: Function) {
    removers.get(listener)?.get(channel)?.()
    removers.get(listener)?.delete(channel)
    return this
  },
  removeAllListeners() {
    throw new Error('请通过订阅的 unsubscribe 释放 iPad 事件')
  },
}
export const webUtils = {
  getPathForFile(file: File) {
    return (file as File & { path?: string }).path ?? ''
  },
}
export { emit }
