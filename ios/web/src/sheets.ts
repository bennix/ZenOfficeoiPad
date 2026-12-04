import { native } from './transport'
import { Buffer } from 'buffer'
import { blankXlsxBuffer, csvToXlsxBuffer, decodeCsvBuffer } from '../../../apps/sheets/src/gateway/csv-import'
import { createHash } from './crypto'
import {
  createBufferEntrySource,
  planCellEditsToXlsx,
  assembleWithJsZip,
} from '../../../apps/sheets/src/gateway/xlsx-gateway'
import { mapWorkbookSave } from './xlsx-save-mapping'
let pending: Promise<string | null> | undefined
let file: any
const engine = (request: Record<string, any>) => native('native:workbook', request)
export async function sheetsCall(channel: string, args: any[]) {
  const done = (value: any) => ({ handled: true, value })
  if (channel === 'sheets:has-queued-workbook' || channel === 'sheets:consume-new-blank') {
    pending ??= native('native:pending-path').then(async (path) => {
      if (path) return path
      return native('native:write-copy', '未命名.xlsx', await blankXlsxBuffer())
    })
    return done(channel === 'sheets:has-queued-workbook' && Boolean(await pending))
  }
  if (channel === 'workbook:select') {
    pending ??= native('native:pending-path')
    let path = await pending
    pending = Promise.resolve(null)
    path ||= await native('native:pick-document')
    if (!path) return done(null)
    if (/\.csv$/i.test(path)) {
      const csv = new Uint8Array(await native('native:read-bytes', path))
      const name = path.split('/').pop()!.replace(/\.csv$/i, '.xlsx')
      const converted = await csvToXlsxBuffer(decodeCsvBuffer(csv))
      path = await native('native:write-copy', name, converted) as string
    }
    file = await open(path)
    return done(file)
  }
  if (channel === 'workbook:save' && file) {
    const bytes = Buffer.from(await native('native:read-bytes', file.path))
    if (createHash('sha256').update(bytes).digest('hex') !== file.sha256)
      throw new Error('文件已被其他窗口修改，请重新打开后再保存。')
    const mapped = mapWorkbookSave(
      { sheetNames: new Map(file.sheets.map((sheet: any) => [sheet.id, sheet.name])) },
      args[0],
    )
    const plan = await planCellEditsToXlsx(
      await createBufferEntrySource(bytes),
      mapped.edits,
      mapped.structuralOps,
      mapped.chartEdits,
      mapped.sheetPlan,
      mapped.filterStates,
      mapped.hyperlinkEdits,
      mapped.cfStates,
      mapped.dvStates,
      mapped.sheetProtections,
      mapped.definedNamesState,
      mapped.visualAdditions,
      mapped.pageSetupStates,
      mapped.noteStates,
      mapped.tableAdditions,
      mapped.pivotAdditions,
      mapped.pivotCacheRefreshPaths,
      mapped.pivotRefreshUpdates,
      mapped.visualEdits,
      mapped.sparklineAdditions,
      mapped.formulaValues,
    )
    const mutation = await assembleWithJsZip(bytes, plan)
    const saved = await native(
      'native:write-bytes',
      args[0].mode === 'save-as' ? '' : file.path,
      file.name,
      mutation.buffer,
    )
    await engine({ command: 'close', sessionId: file.sessionId })
    file = await open(saved.path)
    return done({ canceled: false, file, touchedEntries: mutation.touchedEntries })
  }
  if (channel === 'workbook:read-range')
    return done(await engine({ ...args[0], command: 'read_range' }))
  if (channel === 'workbook:read-formulas')
    return done(await engine({ ...args[0], command: 'read_formula_cells' }))
  if (channel === 'workbook:read-media')
    return done(await engine({ ...args[0], command: 'read_media' }))
  if (channel === 'workbook:close')
    return done(await engine({ command: 'close', sessionId: args[0]?.sessionId ?? args[0] }))
  if (channel === 'workbook:recalc' && file) {
    const names = new Map(file.sheets.map((sheet: any) => [sheet.id, sheet.name]))
    const result = await engine({
      command: 'recalc_cells',
      path: file.path,
      edits: args[0].edits.map((edit: any) => ({
        row: edit.row,
        column: edit.column,
        input: edit.input,
        sheet: names.get(edit.sheetId),
      })),
      reads: args[0].reads.map((read: any) => ({
        sheet: names.get(read.sheetId),
        range: read.range,
      })),
    })
    const ids = new Map(file.sheets.map((sheet: any) => [sheet.name, sheet.id]))
    return done({
      cells: result.cells.map(({ sheet, ...cell }: any) => ({ ...cell, sheetId: ids.get(sheet) })),
    })
  }
  return { handled: false }
}

async function open(path: string) {
  const result = await engine({ command: 'open', path, locale: 'zh' })
  return {
    ...result,
    path,
    sha256: createHash('sha256')
      .update(new Uint8Array(await native('native:read-bytes', path)))
      .digest('hex'),
    readOnly: false,
    needsSaveAs: false,
  }
}
