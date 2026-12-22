import { fileURLToPath } from 'node:url'
import { resolve, dirname, join } from 'node:path'
import { mkdir, copyFile, readFile, writeFile, rm } from 'node:fs/promises'
import { build as viteBuild, loadConfigFromFile } from 'vite'
import { build as bundle } from 'esbuild'
await import('./generate-xlsx-mapper.mjs')
await import('./generate-slide-reader.mjs')
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const output = join(root, 'ios/web/dist')
await rm(output, { recursive: true, force: true })
await mkdir(join(output, 'bridge'), { recursive: true })
await copyFile(join(root, 'ios/web/ipad.css'), join(output, 'ipad.css'))
for (const module of ['docs', 'markdown', 'sheets', 'slides', 'pdf']) {
  const app = join(root, 'apps', module)
  const loaded = await loadConfigFromFile(
    { command: 'build', mode: 'production' },
    join(app, 'electron.vite.config.ts'),
  )
  const renderer = loaded.config.renderer
  await viteBuild({
    ...renderer,
    define: { ...renderer.define, 'import.meta.env.VITE_ZENOFFICE_TARGET': JSON.stringify('ipad') },
    configFile: false,
    root: join(app, 'src/renderer'),
    base: './',
    build: {
      ...renderer.build,
      target: 'safari17',
      outDir: join(output, 'modules', module),
      emptyOutDir: true,
      sourcemap: false,
    },
    plugins: [
      ...(renderer.plugins ?? []),
      {
        name: 'ipad-viewport',
        transformIndexHtml(html) {
          return html
            .replace(
              /<meta\s+name="viewport"[^>]*>/,
              '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">',
            )
            .replace('</head>', '<link rel="stylesheet" href="../../ipad.css"></head>')
        },
      },
    ],
  })
  const outfile = join(output, 'bridge', module + '.js')
  await bundle({
    entryPoints: [join(app, 'src/preload/index.ts')],
    outfile,
    bundle: true,
    platform: 'browser',
    format: 'iife',
    target: 'safari17',
    minify: false,
    inject: [join(root, 'ios/web/src/bootstrap.ts')],
    define: { 'process.platform': '"ios"', 'process.env.NODE_ENV': '"production"' },
    alias: {
      electron: join(root, 'ios/web/src/electron.ts'),
      'node:fs/promises': join(root, 'ios/web/src/fs.ts'),
      'node:fs': join(root, 'ios/web/src/fs.ts'),
      'node:stream/promises': join(root, 'ios/web/src/node-stream.ts'),
      'node:crypto': join(root, 'ios/web/src/crypto.ts'),
      'node:zlib': join(root, 'ios/web/src/zlib.ts'),
      'node:path': join(root, 'ios/node_modules/path-browserify/index.js'),
    },
    plugins: [
      {
        name: 'ipad-browser-buffer',
        setup(builder) {
          builder.onResolve({ filter: /^buffer$/ }, () => ({
            path: join(root, 'ios/node_modules/buffer/index.js'),
          }))
        },
      },
    ],
    logLevel: 'warning',
  })
  console.log('iPad renderer + native bridge:', module)
}
await copyFile(join(output, 'bridge/docs.js'), join(output, 'bridge/artflow.js'))
await writeFile(
  join(output, 'build.json'),
  JSON.stringify(
    {
      version: JSON.parse(await readFile(join(root, 'ios/package.json'), 'utf8')).version,
      target: 'ipad-landscape',
      modules: ['docs', 'sheets', 'slides', 'pdf', 'markdown', 'artflow'],
    },
    null,
    2,
  ),
)
await import('./generate-fixtures.mjs')
await import('./build-pdf-engine.mjs')
