// Reads from macOS Keychain in memory. Never saves API keys to source or a configuration file.
import { execFileSync, spawnSync } from 'node:child_process'
const device = process.argv[2]
if (!device) throw new Error('Provide an iPad simulator UDID')
const profile = execFileSync('/usr/bin/security', ['find-generic-password', '-s', 'com.genoffice.ipad.development', '-a', 'zenmux', '-w'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim()
const result = spawnSync('xcrun', ['simctl', 'launch', '--terminate-running-process', device, 'com.genoffice.ipad'], { env: { ...process.env, SIMCTL_CHILD_ZENOFFICE_DEVELOPMENT_AI_SETTINGS: profile }, stdio: ['ignore', 'pipe', 'pipe'], encoding: 'utf8' })
if (result.status !== 0) throw new Error('Simulator AI configuration could not be applied')
console.log('AI profile applied to the app Keychain; no credential file was created')
