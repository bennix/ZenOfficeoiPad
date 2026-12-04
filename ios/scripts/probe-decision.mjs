import { execFileSync } from 'node:child_process'
import { writeFile } from 'node:fs/promises'
import { dirname, resolve, join } from 'node:path'
import { fileURLToPath } from 'node:url'
if (!process.argv.includes('--live')) throw new Error('Requires --live')
const profile = JSON.parse(execFileSync('/usr/bin/security', ['find-generic-password', '-s', 'com.genoffice.ipad.development', '-a', 'zenmux', '-w'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }))
const config = profile.providers.zenmux, model = config.jevModel, base = config.baseUrl.replace(/\/$/, ''), headers = { Authorization: `Bearer ${config.apiKey}`, 'Content-Type': 'application/json' }
const sanitize = (text) => text.replaceAll(config.apiKey, '[REDACTED]').replace(/sk-[A-Za-z0-9_-]{8,}/g, '[REDACTED]')
const listing = await fetch(base + '/models', { headers, signal: AbortSignal.timeout(30000) }).then(r => r.json())
const entry = listing.data?.find(item => item.id === model)
const report = { model, listed: Boolean(entry), attempts: [] }
const state = { slide: { width: 1280, height: 720 }, box: { x: 60, y: 650, width: 1160, height: 140 }, computedBottom: 790, overflowPixels: 70 }
for (const protocol of ['systemone', 'chat']) {
  const started = Date.now()
  try {
    const url = base + (protocol === 'systemone' ? '/systemone' : '/chat/completions')
    const body = protocol === 'systemone' ? { model, state, questions: { overflow: { type: 'choice', instructions: '框的下边界为790，页面下边界为720。判断框是否超出页面。', criteria: { yes: '超出页面', no: '未超出页面' } } } } : { model, max_tokens: 1024, messages: [{ role: 'system', content: 'You judge slide layout. Return only JSON: {"overflow":true|false,"confidence":0..1}. Use the supplied geometry, not subjective appearance.' }, { role: 'user', content: JSON.stringify(state) }] }
    const response = await fetch(url, { method: 'POST', headers, signal: AbortSignal.timeout(90000), body: JSON.stringify(body) })
    const raw = await response.text(); let data; try { data = JSON.parse(raw) } catch { data = {} }
    const result = { protocol, httpStatus: response.status, seconds: Math.round((Date.now() - started) / 100) / 10 }
    if (!response.ok) result.error = sanitize(raw.slice(0, 700))
    else if (protocol === 'systemone') { result.answers = data.answers; result.ok = Boolean(data.answers); result.semanticPass = data.answers?.overflow?.choice === 'yes' }
    else {
      result.text = data.choices?.[0]?.message?.content ?? ''
      let answer; try { answer = JSON.parse(result.text.replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/, '')) } catch {}
      result.ok = typeof answer?.overflow === 'boolean'; result.semanticPass = answer?.overflow === true; result.confidence = answer?.confidence
    }
    report.attempts.push(result); console.log(sanitize(JSON.stringify({ model, ...result })))
    if (result.ok && result.semanticPass) break
  } catch (error) { const result = { protocol, ok: false, error: sanitize(error.message) }; report.attempts.push(result); console.log(JSON.stringify(result)) }
}
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..'); await writeFile(join(root, 'ios/build/live-ai/decision-report.json'), sanitize(JSON.stringify(report, null, 2)) + '\n')
