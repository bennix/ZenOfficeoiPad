import { native, emit, nativeFetch } from './transport'
import {
  defaultAiSettings,
  resolveAiSettings,
  setAiFetch,
  askSystemOne,
  chatForProvider,
  chatZenMux,
  streamForProvider,
  generateZenMuxImage,
  AiTimeoutError,
  AiCreditsError,
} from '@genoffice/ai-provider'
import { buildDeckPptxBytes } from '@genoffice/pptx-engine'
import { slidesCall } from './slides'
import { sheetsCall } from './sheets'
import { pdfCall } from './pdf'
setAiFetch(nativeFetch)
const activeStreams = new Map<string, AbortController>()
const settingsSnapshots = new WeakMap<object, any>()
let lastSettingsSnapshot: any
async function readSettings() {
  const stored = await native('ai:get-settings')
  const judge = stored.providers?.zenmux?.jevModel
  const resolved = resolveAiSettings(stored, defaultAiSettings())
  if (judge === '') resolved.providers.zenmux.jevModel = ''
  return resolved
}
async function settingsForRequest(incoming: any) {
  const fresh = await readSettings()
  const baseline = settingsSnapshots.get(incoming) ?? lastSettingsSnapshot ?? incoming
  if (!incoming || !baseline) return fresh
  const merged = structuredClone(fresh)
  if (incoming.provider !== baseline.provider) merged.provider = incoming.provider
  for (const id of Object.keys(merged.providers) as Array<keyof typeof merged.providers>) {
    const supplied = incoming.providers?.[id] ?? {},
      old = baseline.providers?.[id] ?? {}
    for (const [key, value] of Object.entries(supplied)) {
      if (JSON.stringify(value) !== JSON.stringify(old[key]))
        (merged.providers[id] as any)[key] = value
    }
  }
  return merged
}
export async function handleLocal(
  channel: string,
  args: any[],
): Promise<{ handled: boolean; value?: any }> {
  const handled = (value: any) => ({ handled: true, value })
  if (channel === 'ai:get-settings') {
    const settings = await readSettings()
    lastSettingsSnapshot = structuredClone(settings)
    settingsSnapshots.set(settings, lastSettingsSnapshot)
    return handled(settings)
  }
  if (channel === 'ai:chat') {
    const request = args[0],
      settings = await settingsForRequest(request.settings),
      provider = settings.provider ?? 'zenmux',
      config = settings.providers[provider]
    if (!config.model?.trim()) throw new Error('请先在 AI 设置中填写文字模型。')
    return handled(
      provider === 'zenmux'
        ? await chatZenMux(config, request.system, request.user, request.images ?? [])
        : await chatForProvider(
            provider,
            config,
            request.system,
            request.user,
            undefined,
            nativeFetch,
          ),
    )
  }
  if (channel === 'ai:stream') {
    const request = args[0],
      controller = new AbortController()
    activeStreams.set(request.requestId, controller)
    let settings
    try {
      settings = await settingsForRequest(request.settings)
    } catch (error) {
      activeStreams.delete(request.requestId)
      throw error
    }
    if (controller.signal.aborted) {
      activeStreams.delete(request.requestId)
      return handled(undefined)
    }
    if (!settings.providers[settings.provider]?.apiKey || !settings.providers[settings.provider]?.model?.trim()) {
      activeStreams.delete(request.requestId)
      emit('ai:stream-chunk', {
        requestId: request.requestId,
        type: 'error',
        error: !settings.providers[settings.provider]?.model?.trim() ? '请先在 AI 设置中填写文字模型。' : '请先在 AI 设置中配置 API Key。',
      })
      return handled(undefined)
    }
    let stopReason: string | undefined
    const imageEnabled = Boolean(settings.providers[settings.provider].imageModel?.trim())
    const tools = (request.tools ?? []).filter((tool: { name: string }) => imageEnabled || tool.name !== 'generate_image')
    void streamForProvider(
      settings.provider,
      settings.providers[settings.provider],
      imageEnabled ? request.system : request.system + "\nImage generation is disabled. Continue the requested work without generated illustrations.",
      request.messages,
      tools,
      request.maxTokens ?? 8192,
      {
        signal: controller.signal,
        onStopReason: (reason) => {
          stopReason = reason
        },
        onDelta: (text) =>
          emit('ai:stream-chunk', { requestId: request.requestId, type: 'delta', text }),
        onToolCall: (toolCall) =>
          emit('ai:stream-chunk', { requestId: request.requestId, type: 'tool-call', toolCall }),
        onActivity: () => emit('ai:stream-chunk', { requestId: request.requestId, type: 'ping' }),
      },
    )
      .then(() => emit('ai:stream-chunk', { requestId: request.requestId, type: 'done', ...(stopReason ? { stopReason } : {}) }))
      .catch((error) =>
        emit('ai:stream-chunk', {
          requestId: request.requestId,
          type: 'error',
          error: error.message,
          ...(error instanceof AiTimeoutError
            ? { errorCode: 'timeout' }
            : error instanceof AiCreditsError
              ? { errorCode: 'credits' }
              : {}),
        }),
      )
      .finally(() => activeStreams.delete(request.requestId))
    return handled(undefined)
  }
  if (channel === 'ai:stream-cancel') {
    activeStreams.get(args[0])?.abort()
    return handled(undefined)
  }
  if (channel === 'docs:export-pptx' || channel === 'markdown:export-pptx') {
    const data = await buildDeckPptxBytes(args[0])
    return handled(
      await native('native:write-export', {
        name: args[0].title + '.pptx',
        data,
        openModule: 'slides',
      }),
    )
  }
  if (channel === 'ai:systemone') {
    const settings = await readSettings()
    const config = settings.providers[settings.provider]
    if (!config.jevModel?.trim()) return handled({ ok: false, skipped: true })
    return handled(await askSystemOne({ state: args[0].state, questions: args[0].questions,
      model: config.jevModel, baseUrl: config.baseUrl, apiKey: config.apiKey }))
  }
  if (channel === 'ai:generate-image' || channel === 'pdf:generate-image') {
    const settings = await readSettings(),
      config = settings.providers[settings.provider],
      op = args[0]
    if (!settings.providers[settings.provider]?.imageModel?.trim()) return handled({ skipped: true, reason: '未配置生图模型，已跳过配图。' })
    if (!config.apiKey) return handled({ error: '请先配置 ZenMux API Key' })
    const model = op.model || config.imageModel
    if (!model) return handled({ error: '请先选择图像模型' })
    const controller = new AbortController()
    if (op.requestId) activeStreams.set(op.requestId, controller)
    try {
      return handled(await generateZenMuxImage({ ...op, apiKey: config.apiKey, model, signal: controller.signal }))
    } finally {
      if (op.requestId) activeStreams.delete(op.requestId)
    }
  }
  if (channel === 'ai:insert-image-url') return slidesCall(channel, args)
  if (channel.startsWith('slides:')) return slidesCall(channel, args)
  if (channel.startsWith('workbook:') || channel.startsWith('sheets:'))
    return sheetsCall(channel, args)
  if (channel.startsWith('pdf:')) {
    const result = await pdfCall(channel, args)
    if (result.handled) return result
  }
  return { handled: false }
}
