import { execFileSync } from 'node:child_process'
import { mkdir, writeFile } from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
if (!process.argv.includes('--live')) throw new Error('Live probes require explicit --live')
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const settings = JSON.parse(execFileSync('/usr/bin/security', ['find-generic-password', '-s', 'com.genoffice.ipad.development', '-a', 'zenmux', '-w'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }))
const config = settings.providers.zenmux, key = config.apiKey, base = config.baseUrl.replace(/\/$/, '')
const output = join(root, 'ios/build/live-ai'); await mkdir(output, { recursive: true })
const sanitize = (value) => JSON.parse(JSON.stringify(value).replaceAll(key, '[REDACTED]').replace(/sk-[A-Za-z0-9_-]{8,}/g, '[REDACTED]'))
const report = { baseUrl: base, startedAt: new Date().toISOString(), checks: [] }
const headers = { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }
async function persist() { await writeFile(join(output, 'report.json'), JSON.stringify(sanitize(report), null, 2) + '\n') }
async function probe(role, model, run) {
  const started = Date.now(); let result
  try { result = await run() } catch (error) { result = { ok: false, error: error.message } }
  const check = sanitize({ role, model, seconds: Math.round((Date.now() - started) / 100) / 10, ...result })
  report.checks.push(check); await persist(); console.log(JSON.stringify(check))
}
const modelsResponse = await fetch(base + '/models', { headers, signal: AbortSignal.timeout(30000) })
if (!modelsResponse.ok) {
  report.authentication = { ok: false, httpStatus: modelsResponse.status, error: (await modelsResponse.text()).slice(0, 600) }; await persist(); console.log(JSON.stringify(sanitize(report.authentication))); process.exit(1)
}
const listing = await modelsResponse.json(), ids = new Set((listing.data ?? []).map((model) => model.id))
report.catalog = [...new Set([...config.models, config.imageModel, config.jevModel])].map((model) => ({ model, listed: ids.has(model) }))
console.log(JSON.stringify({ catalog: report.catalog })); await persist()
async function chat(model, prompt, stream = true) {
  const started = Date.now(), response = await fetch(base + '/chat/completions', { method: 'POST', headers, signal: AbortSignal.timeout(180000), body: JSON.stringify({ model, messages: [{ role: 'user', content: prompt }], stream, max_tokens: 1024 }) })
  if (!response.ok) return { ok: false, httpStatus: response.status, error: (await response.text()).slice(0, 900) }
  if (!stream) { const data = await response.json(); return { ok: Boolean(data.choices?.[0]?.message?.content), httpStatus: response.status, text: data.choices?.[0]?.message?.content ?? '', usage: data.usage } }
  const reader = response.body.getReader(), decoder = new TextDecoder(); let buffer = '', text = '', chunks = 0, firstDeltaMs
  for (;;) {
    const part = await reader.read(); if (part.done) break
    buffer += decoder.decode(part.value, { stream: true }); const lines = buffer.split('\n'); buffer = lines.pop() ?? ''
    for (const line of lines) {
      if (!line.startsWith('data:') || line.slice(5).trim() === '[DONE]') continue
      let data; try { data = JSON.parse(line.slice(5)) } catch { continue }
      if (data.error) throw new Error(JSON.stringify(data.error))
      const delta = data.choices?.[0]?.delta?.content
      if (delta) { firstDeltaMs ??= Date.now() - started; text += delta; chunks++ }
    }
  }
  return { ok: text.length > 0 && chunks > 0, httpStatus: response.status, firstDeltaMs, deltaChunks: chunks, text, hasMarkdown: /##|\*\*/.test(text), hasLatex: /\$|\\\(|\\\[/.test(text) }
}
const prompt = '这是客户端连通性测试。只输出下面的 Markdown，不要解释：\n## iPad 流式验收\n\n**连接正常**\n\n行内公式 $a^2+b^2=c^2$。\n\n$$E=mc^2$$'
await Promise.allSettled([
  ...config.models.map((model) => probe('文字流式 Markdown/LaTeX', model, () => chat(model, prompt))),
  probe('PPT 修复', config.slideRepairModel, () => chat(config.slideRepairModel, '客户端 PPT 修复模型测试：页面1280x720，正文框x=60,y=650,w=1160,h=140，超出页面。只返回一条 JSON 修复建议，含 x,y,w,h,fontSize，字号至少28px。', false)),
  probe('判断', config.jevModel, async () => {
    const response = await fetch(base + '/systemone', { method: 'POST', headers, signal: AbortSignal.timeout(45000), body: JSON.stringify({ model: config.jevModel, state: { slide: { width: 1280, height: 720 }, box: { x: 60, y: 650, width: 1160, height: 140 } }, questions: { overflow: { type: 'choice', instructions: '判断 box 是否超出 slide 边界。', criteria: { yes: '超出边界', no: '完全位于页面内' } } } }) })
    const data = await response.text(); let parsed; try { parsed = JSON.parse(data) } catch { parsed = {} }
    return { ok: response.ok && Boolean(parsed.answers), httpStatus: response.status, ...(response.ok ? { answers: parsed.answers } : { error: data.slice(0, 900) }) }
  }),
  probe('生图', config.imageModel, async () => {
    const [provider, ...parts] = config.imageModel.split('/'), name = parts.join('/')
    const origin = new URL(base).origin, url = `${origin}/api/vertex-ai/v1/publishers/${provider}/models/${name}:predict`
    const response = await fetch(url, { method: 'POST', headers, signal: AbortSignal.timeout(300000), body: JSON.stringify({ instances: [{ prompt: 'A minimal teal circle and a cream letter Z on a dark navy background, flat vector style, square test icon, no other text.' }], parameters: { sampleCount: 1, aspectRatio: '1:1', imageSize: '1024x1024', quality: 'high', outputOptions: { mimeType: 'image/png' } } }) })
    const text = await response.text(); let data; try { data = JSON.parse(text) } catch { data = {} }
    if (!response.ok) return { ok: false, httpStatus: response.status, error: text.slice(0, 1000) }
    const image = data.predictions?.[0]?.bytesBase64Encoded ?? data.data?.[0]?.b64_json
    if (!image) return { ok: false, httpStatus: response.status, error: 'No image bytes returned', responseKeys: Object.keys(data) }
    const bytes = Buffer.from(image, 'base64'), file = join(output, 'image-model-test.png'); await writeFile(file, bytes)
    return { ok: bytes.length > 100, httpStatus: response.status, bytes: bytes.length, file }
  }),
])
report.finishedAt = new Date().toISOString(); await persist()
