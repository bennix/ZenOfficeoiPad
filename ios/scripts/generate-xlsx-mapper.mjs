import ts from 'typescript'
import { readFile, writeFile } from 'node:fs/promises'
import { resolve, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const path = join(root, 'apps/sheets/src/main/sheets-main.ts')
const source = ts.createSourceFile(path, await readFile(path, 'utf8'), ts.ScriptTarget.Latest, true)
const fn = source.statements.find(
  (node) => ts.isFunctionDeclaration(node) && node.name?.text === 'writeWorkbookTo',
)
if (!fn?.body)
  throw new Error('Desktop workbook save mapper has moved; update the iPad adapter before building')
const statements = fn.body.statements
const position = statements.findIndex(
  (node) =>
    ts.isVariableStatement(node) &&
    node.declarationList.declarations.some((decl) => decl.name.getText(source) === 'mutation'),
)
const mutation = statements[position].declarationList.declarations[0].initializer.expression
if (
  !ts.isCallExpression(mutation) ||
  mutation.expression.getText(source) !== 'saveWorkbookViaSidecar'
)
  throw new Error('Unexpected desktop save contract')
const object = mutation.arguments[0]
const properties = object.properties.filter(
  (prop) => !['client', 'sourcePath', 'targetPath'].includes(prop.name.getText(source)),
)
const imports = `// Generated from the desktop writeWorkbookTo mapper. Do not edit; run scripts/generate-xlsx-mapper.mjs.\nimport type { WorkbookSaveRequest } from '../../../apps/sheets/src/shared/desktop-api'\nimport type { CellEdit, SheetStructuralOps } from '../../../apps/sheets/src/gateway/xlsx-gateway'\nimport type { SheetEditPlan } from '../../../apps/sheets/src/gateway/xlsx-sheets'\n`
await writeFile(
  join(root, 'ios/web/src/xlsx-save-mapping.ts'),
  imports +
    `export function mapWorkbookSave(session: { sheetNames: Map<string, string> }, request: WorkbookSaveRequest) {\n${statements
      .slice(0, position)
      .map((node) => node.getText(source))
      .join('\n')}\nreturn {${properties.map((prop) => prop.getText(source)).join(',\n')}}\n}\n`,
)
