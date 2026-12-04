import { trackRequest } from './request-progress'
export type Listener = (...args: any[]) => void
const listeners = new Map<string, Set<Listener>>()
const requests = new Map<
  string,
  { resolve(value: any): void; reject(error: Error): void; timer: ReturnType<typeof setTimeout> }
>()
export const emit = (channel: string, ...args: any[]) =>
  listeners.get(channel)?.forEach((listener) => listener({}, ...args))
export const on = (channel: string, listener: Listener) => {
  const group = listeners.get(channel) ?? new Set()
  group.add(listener)
  listeners.set(channel, group)
  return () => {
    group.delete(listener)
  }
}
export function base64(bytes: Uint8Array): string {
  let text = ''
  for (let i = 0; i < bytes.length; i += 8192)
    text += String.fromCharCode(...bytes.subarray(i, i + 8192))
  return btoa(text)
}
export function unbase64(value: string): Uint8Array {
  return Uint8Array.from(atob(value), (char) => char.charCodeAt(0))
}
export function pack(value: any): any {
  if (value instanceof ArrayBuffer) return { __bytes: base64(new Uint8Array(value)) }
  if (ArrayBuffer.isView(value))
    return { __bytes: base64(new Uint8Array(value.buffer, value.byteOffset, value.byteLength)) }
  if (Array.isArray(value)) return value.map(pack)
  if (value && typeof value === 'object')
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, pack(item)]))
  return value ?? null
}
export function unpack(value: any): any {
  if (value?.__bytes) return unbase64(value.__bytes).buffer
  if (Array.isArray(value)) return value.map(unpack)
  if (value && typeof value === 'object')
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, unpack(item)]))
  return value
}
export function native(channel: string, ...args: any[]): Promise<any> {
  return new Promise((resolve, reject) => {
    const id = crypto.randomUUID()
    const timer = setTimeout(() => {
      requests.delete(id)
      reject(new Error(`iPad 平台请求超时：${channel}`))
    }, 125000)
    requests.set(id, { resolve, reject, timer })
    const bridge = (window as any).webkit?.messageHandlers?.zenoffice
    if (!bridge) {
      clearTimeout(timer)
      requests.delete(id)
      reject(new Error('此页面需要在 ZenOffice iPad 应用内运行'))
      return
    }
    bridge.postMessage({ id, channel, args: pack(args) })
  })
}
;(window as any).__iosReply = (reply: any) => {
  const request = requests.get(reply.id)
  if (!request) return
  requests.delete(reply.id)
  clearTimeout(request.timer)
  if (reply.error) request.reject(new Error(reply.error))
  else request.resolve(unpack(reply.value))
}
;(window as any).__iosEvent = (event: any) => emit(event.channel, ...unpack(event.args))

export const nativeFetch: typeof fetch = async (input, init = {}) => {
  const caller = new Request(input, init)
  const local = new AbortController()
  const abortFromCaller = () => local.abort()
  const req = new Request(caller, { signal: local.signal }),
    id = crypto.randomUUID()
  if (!req.url.startsWith('https://')) return originalFetch(input, init)
  caller.signal.addEventListener('abort', abortFromCaller, { once: true })
  if (caller.signal.aborted) local.abort()
  const progress = trackRequest(id, () => local.abort())
  let controller!: ReadableStreamDefaultController<Uint8Array>
  const stream = new ReadableStream<Uint8Array>({
    start(value) {
      controller = value
    },
    cancel() {
      local.abort()
    },
  })
  const offData = on('native:network-data', (_event, chunk) => {
    if (chunk.id === id) {
      const data = unbase64(chunk.base64)
      progress.received(data.byteLength)
      controller.enqueue(data)
    }
  })
  const cleanup = () => {
    progress.finish()
    caller.signal.removeEventListener('abort', abortFromCaller)
    offData()
    offEnd()
    req.signal.removeEventListener('abort', cancel)
  }
  const offEnd = on('native:network-end', (_event, result) => {
    if (result.id !== id) return
    cleanup()
    if (result.error) controller.error(new Error(result.error))
    else controller.close()
  })
  const cancel = () => {
    void native('native:fetch-cancel', id).catch(() => {})
    cleanup()
    controller.error(new DOMException('Aborted', 'AbortError'))
  }
  req.signal.addEventListener('abort', cancel, { once: true })
  if (req.signal.aborted) {
    cancel()
    throw new DOMException('Aborted', 'AbortError')
  }
  try {
    const body = req.body ? base64(new Uint8Array(await req.arrayBuffer())) : undefined
    if (req.signal.aborted) throw new DOMException('Aborted', 'AbortError')
    const response = await native('native:fetch', {
      id,
      url: req.url,
      method: req.method,
      headers: Object.fromEntries(req.headers.entries()),
      ...(body ? { body } : {}),
    })
    if (req.signal.aborted) throw new DOMException('已停止生成', 'AbortError')
    progress.connected()
    return new Response([204, 205, 304].includes(response.status) ? null : stream, {
      status: response.status,
      headers: response.headers,
    })
  } catch (error) {
    void native('native:fetch-cancel', id).catch(() => {})
    cleanup()
    throw error
  }
}
const originalFetch = window.fetch.bind(window)
