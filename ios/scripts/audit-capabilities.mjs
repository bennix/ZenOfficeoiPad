import ts from 'typescript'
import { readFile, mkdir, writeFile } from 'node:fs/promises'
import { resolve, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const result = {}
for (const module of ['docs', 'sheets', 'slides', 'pdf', 'markdown']) {
  const file = join(root, 'apps', module, 'src/preload/index.ts'),
    text = await readFile(file, 'utf8')
  const source = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true)
  const channels = new Set()
  function visit(node) {
    if (
      ts.isCallExpression(node) &&
      ts.isPropertyAccessExpression(node.expression) &&
      node.expression.expression.getText(source) === 'ipcRenderer'
    ) {
      const action = node.expression.name.text
      if (['invoke', 'send', 'on'].includes(action) && node.arguments[0])
        channels.add(node.arguments[0].getText(source))
    }
    ts.forEachChild(node, visit)
  }
  visit(source)
  result[module] = [...channels].sort()
}
await mkdir(join(root, 'ios/docs'), { recursive: true })
await writeFile(
  join(root, 'ios/docs/desktop-contracts.json'),
  JSON.stringify(result, null, 2) + '\n',
)
console.log(
  Object.entries(result)
    .map(([module, channels]) => `${module}: ${channels.length} IPC contracts`)
    .join('\n'),
)
