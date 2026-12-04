import { execFileSync, spawnSync } from 'node:child_process'
import { readFile, rm, mkdir, writeFile } from 'node:fs/promises'
import { join, resolve, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
if (!process.argv.includes('--live')) throw new Error('Requires explicit --live approval')
const device = process.argv[2], root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
if (!device || device.startsWith('--')) throw new Error('Provide iPad simulator UDID')
const profile = JSON.parse(execFileSync('/usr/bin/security', ['find-generic-password', '-s', 'com.genoffice.ipad.development', '-a', 'zenmux', '-w'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }))
const configured = structuredClone(profile); configured.providers.zenmux.model = 'openai/gpt-6.2-sol'
const container = execFileSync('xcrun', ['simctl', 'get_app_container', device, 'com.genoffice.ipad', 'data'], { encoding: 'utf8' }).trim()
const reportPath = join(container, 'Documents/.diagnostics/live-ai.json'); await rm(reportPath, { force: true })
const launched = spawnSync('xcrun', ['simctl', 'launch', '--terminate-running-process', device, 'com.genoffice.ipad'], { env: { ...process.env, SIMCTL_CHILD_ZENOFFICE_DEVELOPMENT_AI_SETTINGS: JSON.stringify(configured), SIMCTL_CHILD_ZENOFFICE_LIVE_AI_CHECK: '1' }, stdio: ['ignore', 'pipe', 'pipe'] })
if (launched.status !== 0) throw new Error('Could not start live iPad test')
for (let count = 0; count < 210; count++) {
  let report
  try { report = JSON.parse(await readFile(reportPath, 'utf8')) } catch {}
  if (report) {
    const text = JSON.stringify(report, null, 2).replaceAll(profile.providers.zenmux.apiKey, '[REDACTED]').replace(/sk-[A-Za-z0-9_-]{8,}/g, '[REDACTED]')
    const out = join(root, 'ios/build/live-ai'); await mkdir(out, { recursive: true }); await writeFile(join(out, 'ipad-ui-report.json'), text + '\n'); console.log(text)
    process.exitCode = report.ok ? 0 : 1; break
  }
  if (count === 209) { console.log('Live iPad test has not returned a report within 210 seconds'); process.exitCode = 1 }
  await new Promise(resolve => setTimeout(resolve, 1000))
}
