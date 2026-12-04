import { build } from 'esbuild'
import { createRequire } from 'node:module'
import { resolve, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { mkdir, writeFile } from 'node:fs/promises'
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const directory = join(root, 'ios/.build-tools')
await mkdir(directory, { recursive: true })
const file = join(directory, 'csv-fixture.cjs')
await build({
  entryPoints: [join(root, 'apps/sheets/src/gateway/csv-import.ts')],
  outfile: file,
  bundle: true,
  platform: 'node',
  format: 'cjs',
  logLevel: 'silent',
})
const require = createRequire(import.meta.url)
const { csvToXlsxBuffer } = require(file)
const output = join(root, 'ios/web/dist/fixtures')
await mkdir(output, { recursive: true })
await writeFile(join(output, 'workbook.xlsx'), await csvToXlsxBuffer('名称,数量\n测试,12\n'))
await writeFile(
  join(root, 'ios/web/dist/acceptance.html'),
  '<!doctype html><html lang="zh"><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>Native bridge acceptance harness</body></html>',
)
