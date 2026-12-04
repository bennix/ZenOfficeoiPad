import { build } from 'esbuild'
import { cp, mkdir, readdir, readFile, writeFile } from 'node:fs/promises'
import { resolve, join } from 'node:path'
import { fileURLToPath } from 'node:url'
const root = fileURLToPath(new URL('../../', import.meta.url))
const out = join(root, 'ios/web/dist/pdf-engine')
await mkdir(out, { recursive: true })
const fontDir = join(root, 'apps/pdf/resources/fonts')
await cp(fontDir, join(out, 'fonts'), { recursive: true })
const names = (await readdir(fontDir)).filter(n => /\.(otf|ttf)$/i.test(n)).map(n => 'fonts/' + n)
await writeFile(join(out, 'fonts.json'), JSON.stringify(names))
await cp(join(root, 'node_modules/@embedpdf/pdfium/dist/pdfium.wasm'), join(out, 'pdfium.wasm'))
await cp(join(root, 'apps/pdf/node_modules/harfbuzzjs/hb-subset.wasm'), join(out, 'hb-subset.wasm'))
await build({
  entryPoints: [join(root, 'ios/web/pdf/engine.ts')], outfile: join(out, 'engine.js'),
  bundle: true, format: 'iife', globalName: 'ZenPdfContent', define: { 'import.meta.url': JSON.stringify('zenoffice://app/pdf-engine/engine.js') }, platform: 'browser', target: 'safari17',
  alias: {electron: join(root, 'ios/web/pdf/bitmap.ts'), 'node:fs': join(root, 'ios/web/pdf/assets.ts'), buffer: join(root,'ios/node_modules/buffer/index.js')},
  plugins: [{name: 'ipad-font-resources', setup(b) {
    b.onResolve({filter:/^\.\/wasm-path$/}, () => ({path:join(root,'ios/web/pdf/assets.ts')}))
    b.onLoad({filter:/\/font-bundle\.ts$/}, async ({path}) => {
      const src = await readFile(path,'utf8')
      return {loader:'ts',contents:"import {readFileSync} from 'node:fs'\nexport const bundledFontPath = (name:string) => 'fonts/' + name\n" + src.slice(src.indexOf('const fileCache'))}
    })
    b.onLoad({filter:/\/font-locate\.ts$/}, async ({path}) => {
      const src = await readFile(path,'utf8')
      return {loader:'ts',contents:src.slice(src.indexOf('const norm'),src.indexOf('function fontDirs')) + "\nexport {findAliasedBundledFont as findSystemFont} from './font-bundle'\nexport const isTruetype = (b:Buffer) => b.length >= 4 && b.readUInt32BE(0) !== 0x4f54544f"}
    })
  }}]
})
