import ts from 'typescript'
import { readFile, writeFile } from 'node:fs/promises'
const source = new URL('../../apps/slides/src/main/html-slide-compiler.ts', import.meta.url)
const tree = ts.createSourceFile('compiler.ts', await readFile(source, 'utf8'), ts.ScriptTarget.Latest, true)
let script
function visit(node) {
  if (ts.isNoSubstitutionTemplateLiteral(node) && node.text.includes('const parseColor') && node.text.includes('return { width: innerWidth')) script = node.text
  ts.forEachChild(node, visit)
}
visit(tree)
if (!script) throw Error('Desktop slide geometry reader missing')
await writeFile(new URL('../web/src/slide-geometry.js', import.meta.url),
  '// Generated from the desktop HTML slide compiler.\nexport function measure(document, getComputedStyle, innerWidth, innerHeight) {return ' + script + '}\n')
