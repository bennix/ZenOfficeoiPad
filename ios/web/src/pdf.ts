import { extractPagesBytes, insertPdfBytes, savePageChanges } from '../../../apps/pdf/src/shared/pdf-page-changes'
import type { SavePdfRequest } from '../../../apps/pdf/src/shared/ipc'
import { native } from './transport'

export async function pdfCall(channel: string, args: any[]): Promise<{ handled: boolean; value?: any }> {
  const content = (globalThis as any).ZenPdfContent
  const query = args[0]
  if (['pdf:list-edit-fonts','pdf:list-page-images','pdf:validate-text-edits','pdf:page-image-png','pdf:page-preview-png'].includes(channel)) {
    await content.prepare(channel === 'pdf:list-edit-fonts' || channel === 'pdf:validate-text-edits')
    if (channel === 'pdf:list-edit-fonts') return { handled: true, value: content.listEditFonts() }
    const bytes = new Uint8Array(await native('native:read-bytes', typeof query === 'string' ? query : query.path))
    let value
    switch (channel) {
      case 'pdf:list-page-images': value = await content.listPageImages(bytes); break
      case 'pdf:validate-text-edits': value = await content.validateTextEdits(bytes, query.edits); break
      case 'pdf:page-image-png': value = await content.renderImagePng(bytes, query.pageIndex, query.rect); break
      default: value = await content.renderPagePreviewPng(bytes, query)
    }
    return { handled: true, value }
  }
  if (!['pdf:save', 'pdf:extract-pages', 'pdf:insert-pdf'].includes(channel)) return { handled: false }
  const request: SavePdfRequest = args[0]
  try {
    if (channel === 'pdf:extract-pages') {
      const { pages, suggestedName } = args[0]
      const original = new Uint8Array(await native('native:read-bytes', request.path))
      const bytes = await extractPagesBytes(original, pages)
      const savedPath = await native('native:write-copy', suggestedName || '提取页面.pdf', bytes)
      return { handled: true, value: { ok: true, savedPath } }
    }
    if (channel === 'pdf:insert-pdf') {
      const path = await native('native:pick-pdf')
      if (!path) return { handled: true, value: { ok: true, canceled: true } }
      const original = new Uint8Array(await native('native:read-bytes', request.path))
      const other = new Uint8Array(await native('native:read-bytes', path))
      const { merged, count } = await insertPdfBytes(original, other, args[0].afterPageIndex)
      await native('native:write-bytes', request.path, '文稿.pdf', merged)
      return { handled: true, value: { ok: true, insertedCount: count } }
    }
    const original = new Uint8Array(await native('native:read-bytes', request.path))
    let bytes: Uint8Array
    let skips = {}
    if (request.textEdits?.length || request.imageEdits?.length) {
      await content.prepare(Boolean(request.textEdits?.length))
      const applied = await content.applySaveRequest(original, request)
      await content.verifyContentEdits(applied.bytes, request, applied)
      bytes = applied.bytes
      skips = { skippedTextEdits: applied.skippedTextEdits, skippedImageEdits: applied.skippedImageEdits }
    } else {
      bytes = await savePageChanges(original, request)
    }
    const value = await native('native:write-bytes', request.targetPath ?? request.path, '文稿.pdf', bytes)
    return { handled: true, value: { ...value, ...skips } }
  } catch (error) {
    return { handled: true, value: { ok: false, error: error instanceof Error ? error.message : String(error) } }
  }
}
