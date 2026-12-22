import { compileSlide } from './compile-slide'
import * as engine from '@genoffice/pptx-engine'
import { buildRenderSlide } from '@genoffice/pptx-render'
import { applyEditParagraphs } from '../../../apps/slides/src/main/edit-text'
import { displaySlide } from '../../../apps/slides/src/main/gorden-display'
import { buildGorden, prepareGordenSource, type Detail } from '../../../apps/slides/src/main/gorden-core'
import { native, base64, unbase64, nativeFetch } from './transport'
let opened: engine.OpenedPptx | undefined
// Reuse the committed snapshot for undo on consecutive generated pages.
let generatedSnapshot: Uint8Array | undefined
let path = ''
let width = 1100
const undo: Uint8Array[] = [],
  redo: Uint8Array[] = []
function remember(stack: Uint8Array[], bytes: Uint8Array) {
  stack.push(bytes)
  let used = stack.reduce((total, snapshot) => total + snapshot.byteLength, 0)
  while (stack.length > 1 && (stack.length > 50 || used > 48 * 1024 * 1024)) {
    used -= stack.shift()!.byteLength
  }
}
function render(index: number) {
  if (!opened) return null
  const slide = opened.deck.slides[index]
  if (!slide) return null
  return buildRenderSlide(displaySlide(opened, slide), opened.deck.size, {
    fitWidthPx: width,
    slideNo: index + 1,
    media: (ref) => {
      const bytes = opened!.archive.readBytes(ref)
      if (!bytes) return undefined
      const ext = ref.split('.').pop()
      const mime = ext === 'svg' ? 'image/svg+xml' : ext === 'jpg' ? 'image/jpeg' : 'image/' + ext
      return `data:${mime};base64,${base64(bytes)}`
    },
  })
}
function result() {
  return {
    path,
    size: opened!.deck.size,
    slides: opened!.deck.slides.map((_, index) => render(index)),
  }
}
async function load(file: string | null, fit: number) {
  liveDraft = undefined
  width = Math.max(300, Number(fit) || width)
  path = file ?? ''
  opened = await engine.openPptx(
    file ? new Uint8Array(await native('native:read-bytes', file)) : await engine.createBlankPptx(),
  )
  undo.length = 0
  redo.length = 0
  return result()
}
// Each iPad editor has its own WebView. Keep the source separate from the editable draft.
type TemplateSource = Awaited<ReturnType<typeof prepareGordenSource>>
let chosen: { slug: string; file: string } | undefined
let prepared: { slug: string; bytes: Uint8Array; source: TemplateSource } | undefined
let liveDraft: { deck: engine.OpenedPptx; path: string; source: TemplateSource } | undefined

async function libraryAsset(slug: string, file: 'detail.json' | 'preview.png' | 'template.pptx') {
  if (!/^[a-z0-9][a-z0-9-]*$/.test(slug)) throw Error('模板名称无效')
  return new Uint8Array(await native('native:read-bytes', 'GordenPPT/' + slug + '/' + file))
}

async function prepareTemplate(slug: string) {
  const custom = chosen?.slug === slug ? chosen : undefined
  const bytes = custom
    ? new Uint8Array(await native('native:read-bytes', custom.file))
    : await libraryAsset(slug, 'template.pptx')
  const detail: Detail | null = custom ? null :
    JSON.parse(new TextDecoder().decode(await libraryAsset(slug, 'detail.json')))
  return { slug, bytes, source: await prepareGordenSource(bytes, detail) }
}

async function templateCall(channel: string, args: any[]) {
  const [slug] = args
  if (channel === 'slides:gorden-list') return native('native:gorden-list')
  if (channel === 'slides:gorden-preview')
    return 'data:image/png;base64,' + base64(await libraryAsset(slug, 'preview.png'))
  if (channel === 'slides:gorden-pick') {
    const file: string | null = await native('native:gorden-pick')
    if (!file) return null
    if (!/\.pptx$/i.test(file)) throw Error('请选择 PPTX 模板')
    const bytes = new Uint8Array(await native('native:read-bytes', file))
    const count = (await engine.PackageArchive.open(bytes)).readPresentation().slidePaths.length
    chosen = { file, slug: 'custom:' + crypto.randomUUID() }
    return { slug: chosen.slug, name: file.split('/').pop()!.slice(0, -5), count }
  }
  if (channel === 'slides:gorden-layouts') {
    prepared = await prepareTemplate(slug)
    return prepared.source.pages
  }
  if (channel === 'slides:gorden-create') {
    const [, fit, title, fills] = args
    const previous = opened
    const template = prepared && prepared.slug === slug ? prepared : await prepareTemplate(slug)
    prepared = undefined
    const bytes = fills
      ? await buildGorden(template.bytes, fills, template.source.pages)
      : template.bytes
    const next = await engine.openPptx(bytes)
    if (!next.deck.slides.length || (fills && next.deck.slides.length !== fills.length))
      throw Error('模板页数不符')
    const old = previous && await engine.savePptx(previous)
    if (previous !== opened) throw Error('演示文稿已切换')
    const name = String(title || '演示文稿').replace(/\.pptx$/i, '').slice(0, 140)
    const saved = await native('native:write-bytes', '', name + '.pptx', bytes)
    if (previous !== opened) throw Error('演示文稿已切换')
    if (old) remember(undo, old)
    redo.length = 0
    opened = next
    path = saved.path
    width = fit || width
    liveDraft = fills ? { deck: next, path, source: template.source } : undefined
    return result()
  }
  if (!liveDraft || liveDraft.deck !== opened || liveDraft.path !== path || args[0] !== path)
    throw Error('演示文稿已切换，已停止追加。')
  if (channel === 'slides:gorden-append') {
    const [, index, fill] = args
    if (index !== opened.deck.slides.length || index < 1 || index >= 100)
      throw Error('页数已改变，已停止追加。')
    liveDraft.source.append(opened, fill)
    return render(index)
  }
  if (channel === 'slides:gorden-finish') {
    const draft = liveDraft
    const bytes = await engine.savePptx(draft.deck)
    if (draft !== liveDraft || draft.deck !== opened || path !== draft.path)
      throw Error('演示文稿已切换，未覆盖文件。')
    await native('native:write-bytes', draft.path, '', bytes)
    engine.commitSaved(draft.deck)
    if (draft === liveDraft) liveDraft = undefined
    return null
  }
  throw Error('未知模板操作')
}

let pendingTransform: Promise<unknown> = Promise.resolve()
export async function slidesCall(
  channel: string,
  args: any[],
): Promise<{ handled: boolean; value?: any }> {
  const done = (value: any) => ({ handled: true, value })
  const snapshot = generatedSnapshot
  if (channel !== 'slides:get-render-slides' && channel !== 'slides:get-slide-size') {
    generatedSnapshot = undefined
  }
  if (channel.startsWith('slides:gorden-')) return done(await templateCall(channel, args))
  if (channel === 'slides:html-to-pptx') {
    const [pages, fit, mode = 'replace', at = 0, name] = args
    if (!Array.isArray(pages) || !pages.length) return done({ error: '没有可生成的页面' })
    try {
      if (!['append', 'replace', 'insert_at', 'replace_at'].includes(mode)) throw Error('未知页面操作')
      const previous = opened ? snapshot ?? await engine.savePptx(opened) : null
      const deck = previous && mode !== 'replace' ? await engine.openPptx(previous) : null
      let updated = deck
      const offset = deck?.deck.slides.length ?? 0
      const failures: string[] = []
      for (let i = 0; i < pages.length; i++) {
        const { bytes, imageFailures } = await compileSlide(pages[i])
        failures.push(...imageFailures)
        if (!updated) updated = await engine.openPptx(bytes)
        else {
          if (!await engine.mergeSlideFromPptx(updated, bytes)) throw Error('无法合并生成的页面')
          if (mode === 'insert_at' || mode === 'replace_at') {
            const target = at + i
            if (target < 0 || target > updated.deck.slides.length - 1) throw Error('页面位置无效')
            engine.moveSlide(updated, updated.deck.slides.length - 1, target)
            if (mode === 'replace_at') engine.deleteSlide(updated, target + 1)
          }
        }
      }
      if (!updated) throw Error('没有可显示的页面')
      const destination = mode === 'replace' ? '' : path
      const bytes = await engine.savePptx(updated)
      const saved = await native('native:write-bytes', destination, (name || '演示文稿').replace(/\.pptx$/i, '') + '.pptx', bytes)
      if (previous) remember(undo, previous)
      redo.length = 0
      opened = updated; path = saved.path; width = fit || width
      engine.commitSaved(opened)
      if (bytes.byteLength <= 16 * 1024 * 1024) generatedSnapshot = bytes
      if (mode === 'replace_at' && pages.length === 1) {
        return done({ path, updatedSlide: render(at), imageFailures: failures.map(url => ({ page: at + 1, url })) })
      }
      return done({ ...result(), appendedFrom: offset, ...(mode.endsWith('_at') ? { insertedIndex: at } : {}), imageFailures: failures })
    } catch (error) { return done({ error: error instanceof Error ? error.message : String(error) }) }
  }
  if (channel === 'slides:consume-pending-open') {
    const pending = await native('native:pending-path')
    return done(pending ? await load(pending, args[0]) : null)
  }
  if (channel === 'slides:new-blank') return done(await load(null, args[0]))
  if (channel === 'slides:open-path') return done(await load(args[0], args[1]))
  if (channel === 'slides:open') {
    const file = await native('native:pick-document')
    return done(file ? await load(file, args[0]) : null)
  }
  // iPad keeps per-operation undo snapshots; the caller accepts an unbatched run.
  if (channel === 'slides:history-batch-begin') return done(false)
  if (!opened) return { handled: false }
  if (channel === 'slides:get-render-slides') return done(result().slides)
  if (channel === 'slides:get-slide-size') return done(opened.deck.size)
  if (channel === 'slides:save' || channel === 'slides:save-as') {
    const bytes = await engine.savePptx(opened)
    const saved = await native(
      'native:write-bytes',
      channel === 'slides:save' ? path : '',
      '演示文稿.pptx',
      bytes,
    )
    path = saved.path
    engine.commitSaved(opened)
    return done({ ...saved, slides: result().slides })
  }
  if (channel === 'slides:undo' || channel === 'slides:redo') {
    const source = channel === 'slides:undo' ? undo : redo,
      destination = channel === 'slides:undo' ? redo : undo
    const bytes = source.pop()
    if (bytes) {
      remember(destination, await engine.savePptx(opened))
      opened = await engine.openPptx(bytes)
    }
    return done(result().slides)
  }
  if (channel === 'slides:get-notes' || channel === 'slides:get-comments') {
    const slide = opened.deck.slides[args[0]]
    if (channel === 'slides:get-notes')
      return done(slide ? engine.getSlideNotes(opened.archive, slide.path) : '')
    return done(slide ? engine.getSlideComments(opened.archive, slide.path) : [])
  }
  if (channel === 'slides:edit-transform') {
    const deck = opened, op = args[0], slide = deck.deck.slides[op.slideIndex]
    // Touch gestures draw their preview on the canvas and commit once on release.
    if (op.preview) return done(null)
    const commit = pendingTransform.then(async () => {
      if (opened !== deck || !slide || deck.deck.slides[op.slideIndex] !== slide ||
          ![op.fitWidthPx,op.xPx,op.yPx,op.wPx,op.hPx,op.rotationDeg].every(Number.isFinite) ||
          op.fitWidthPx <= 0 || op.wPx < 0 || op.hPx < 0) return null
      const child = op.groupId ? engine.findGroupChild(slide, op.groupId, op.sourceId) : null
      const el = op.groupId ? null : slide.elements.find(e => e.id === op.sourceId)
      if (!child && !el) return null
      const snapshot = await engine.savePptx(deck)
      if (opened !== deck) return null
      const emu = (px: number) => Math.round(px * deck.deck.size.cx / op.fitWidthPx)
      if (child) {
        const outer = child.grp.transform.offset
        const inner = child.grp.childOffset ?? outer
        const sx = inner.cx && outer.cx ? outer.cx / inner.cx : 1
        const sy = inner.cy && outer.cy ? outer.cy / inner.cy : 1
        engine.fitResizedText(child.child, emu(op.wPx/sx), emu(op.hPx/sy), child.grp)
        if (!engine.editGroupChildTransform(slide, op.groupId, op.sourceId, {
          x: inner.x + emu(op.xPx/sx), y: inner.y + emu(op.yPx/sy),
          cx: emu(op.wPx/sx), cy: emu(op.hPx/sy),
        }, op.rotationDeg)) return null
      } else if (el) {
        engine.fitResizedText(el, emu(op.wPx), emu(op.hPx))
        const table = el.type === 'table'
        if (table) engine.resizeTable(slide, el.id, emu(op.wPx), emu(op.hPx))
        el.transform = { ...el.transform, rot: Math.round(op.rotationDeg * 60000),
          offset: { x: emu(op.xPx), y: emu(op.yPx), cx: table ? el.transform.offset.cx : emu(op.wPx),
            cy: table ? el.transform.offset.cy : emu(op.hPx) } }
        el.dirtyTransform = true
        engine.updateConnectorsForMoved(slide, [el.id])
      }
      remember(undo, snapshot)
      redo.length = 0
      width = op.fitWidthPx
      return render(op.slideIndex)
    })
    pendingTransform = commit.catch(() => null)
    return done(await commit)
  }
  if (channel === 'ai:insert-image-url') {
    const op = args[0]
    const deck = opened, slide = deck.deck.slides[op.slideIndex]
    if (!slide || ![op.xPx, op.yPx, op.wPx, op.hPx, op.fitWidthPx].every(Number.isFinite) ||
        Math.min(op.wPx, op.hPx, op.fitWidthPx) <= 0) return done(null)
    const limit = 25 * 1024 * 1024
    let bytes: Uint8Array
    const data = /^data:image\/(?:png|jpeg|gif|webp);base64,/i.exec(op.url)
    if (data) {
      if (op.url.length > limit * 4/3 + 64) return done(null)
      bytes = unbase64(op.url.slice(data[0].length))
    } else {
      if (!/^https:\/\//i.test(op.url)) return done(null)
      const response = await nativeFetch(op.url, {signal: AbortSignal.timeout(20000)})
      if (!response.ok || Number(response.headers.get('content-length')) > limit) return done(null)
      bytes = new Uint8Array(await response.arrayBuffer())
    }
    const ext = bytes[0]===137 && bytes[1]===80 ? 'png' : bytes[0]===255 && bytes[1]===216 ? 'jpg'
      : String.fromCharCode(...bytes.subarray(0,3))==='GIF' ? 'gif'
      : String.fromCharCode(...bytes.subarray(8,12))==='WEBP' ? 'webp' : null
    if (!ext || bytes.length > limit || opened !== deck || deck.deck.slides[op.slideIndex] !== slide) return done(null)
    const before = await engine.savePptx(deck)
    const emu = (px: number) => Math.round(px * deck.deck.size.cx / op.fitWidthPx)
    const picture = engine.addPicture(deck, slide, { bytes, ext, offset: {x:emu(op.xPx), y:emu(op.yPx), cx:emu(op.wPx), cy:emu(op.hPx)} })
    if (!picture) return done(null)
    remember(undo, before)
    redo.length = 0
    return done({slide:render(op.slideIndex),sourceId:picture.id})
  }
  if (channel === 'slides:edit-background' || channel === 'slides:quick-design') {
    const op = args[0]
    const quick = channel === 'slides:quick-design'
    const background = quick ? op.background : op.color
    const size = opened.deck.size
    const targets = op.slideIndex === -1 && !quick ? opened.deck.slides : [opened.deck.slides[op.slideIndex]]
    if (!targets.length || targets.some(s => !s) || !/^#[a-f0-9]{6}$/i.test(background)) return done(null)
    const layout = quick ? op.layout : undefined
    const scale = layout ? size.cx / layout.fitWidthPx : 1
    if (layout && (!Number.isFinite(scale) || scale <= 0 || !Array.isArray(layout.items) ||
        !layout.items.every((item: any) => targets[0].elements.some(el => el.id === item.sourceId) &&
          [item.xPx,item.yPx,item.wPx,item.hPx].every(Number.isFinite) && item.wPx > 0 && item.hPx > 0))) return done(null)
    remember(undo, await engine.savePptx(opened))
    redo.length = 0
    for (const slide of targets) {
      if (layout) {
        for (const item of layout.items) {
          const el = slide.elements.find(el => el.id === item.sourceId)!
          el.transform = { ...el.transform, offset: { x: Math.round(item.xPx*scale), y: Math.round(item.yPx*scale),
            cx: Math.round(item.wPx*scale), cy: Math.round(item.hPx*scale) } }
          el.dirtyTransform = true
        }
        engine.updateConnectorsForMoved(slide, layout.items.map((item: any) => item.sourceId))
      }
      engine.setSlideBackground(slide, background)
      for (const el of slide.elements) {
        if (el.type !== 'shape' && el.type !== 'text') continue
        const box = el.transform.offset
        const runs = el.text?.paragraphs.flatMap(p => p.runs) ?? []
        if (!runs.some(r => r.text.trim())) {
          if (['gradient', 'solid'].includes(el.fill?.type ?? '') &&
              box.x <= size.cx * .05 && box.y <= size.cy * .05 &&
              box.x + box.cx >= size.cx * .95 && box.y + box.cy >= size.cy * .95) {
            el.fill = { type: 'solid', color: background }
            el.dirtyFill = true
          }
        } else if (quick) {
          const title = /title/i.test(el.placeholder ?? '') || (box.y < size.cy * .25 && runs.some(r => (r.fontSize ?? 0) >= 32))
          const pt = title ? (op.large ? 42 : 36) : (op.large ? 28 : 24)
          engine.setElementFont(slide, el.id, { fontFamily: op.font,
            ...(!el.fill || el.fill.type === 'none' ? { color: title ? op.accent : op.color } : {}) })
          // Grow only when the original box has room, preserving larger runs and geometry.
          const usableWidth = Math.max(1, box.cx / 12700 - 16)
          const lines = el.text!.paragraphs.reduce((count, p) => count + Math.max(1, Math.ceil(
            p.runs.reduce((w, r) => w + Array.from(r.text).length * Math.max(pt, r.fontSize ?? 0), 0) / usableWidth)), 0)
          if (lines * 1.35 * Math.max(pt, ...runs.map(r => r.fontSize ?? 0)) <= box.cy / 12700 - 8) {
            for (const run of runs) if ((run.fontSize ?? 0) < pt) { run.fontSize = pt; delete run.fontSizeImplicit }
          }
        }
      }
    }
    return done(quick ? render(op.slideIndex) : result().slides)
  }
  const op = args[0] ?? {},
    index = op.slideIndex ?? 0,
    slide = opened.deck.slides[index]
  if (!slide) return done(null)
  const element = slide.elements.find((el) => el.id === op.sourceId)
  const supported = new Set([
    'slides:batch-edit-transform',
    'slides:group-elements',
    'slides:ungroup-element',
    'slides:delete-element',
    'slides:set-notes',
    'slides:add-comment',
    'slides:delete-comment',
    'slides:edit-text',
    'slides:set-element-font',
    'slides:set-element-paragraph-format',
    'slides:reorder-element',
    'slides:duplicate-slide',
    'slides:add-blank-slide',
    'slides:delete-slide',
    'slides:set-slide-size',
    'slides:set-slide-hidden',
    'slides:set-transition',
    'slides:set-advance-times',
  ])
  if (!supported.has(channel)) return { handled: false }
  remember(undo, await engine.savePptx(opened))
  redo.length = 0
  switch (channel) {
    case 'slides:batch-edit-transform': {
      const scale = opened.deck.size.cx / op.fitWidthPx
      if (!Number.isFinite(scale) || scale <= 0 || !op.items.every((item: any) =>
        slide.elements.some(el => el.id === item.sourceId) &&
        [item.xPx,item.yPx,item.wPx,item.hPx,item.rotationDeg].every(Number.isFinite))) {
        undo.pop()
        return done(null)
      }
      for (const item of op.items) {
        const el = slide.elements.find(el => el.id === item.sourceId)!
        const cx = Math.round(item.wPx * scale), cy = Math.round(item.hPx * scale)
        engine.fitResizedText(el, cx, cy)
        if (el.type === 'table') engine.resizeTable(slide, el.id, cx, cy)
        el.transform = { ...el.transform, offset: { x: Math.round(item.xPx * scale), y: Math.round(item.yPx * scale),
          cx: Math.round(item.wPx * scale), cy: Math.round(item.hPx * scale) }, rot: Math.round(item.rotationDeg * 60000) }
        el.dirtyTransform = true
      }
      engine.updateConnectorsForMoved(slide, op.items.map((item: any) => item.sourceId))
      break
    }
    case 'slides:group-elements': {
      const group = engine.groupElements(opened, index, op.sourceIds)
      if (!group) { undo.pop(); return done(null) }
      return done({ slide: render(index), groupId: group.groupId })
    }
    case 'slides:ungroup-element':
      if (!engine.ungroupElement(opened, index, op.sourceId)) { undo.pop(); return done(null) }
      break
    case 'slides:delete-element':
      if (!engine.deleteElement(slide, op.sourceId)) { undo.pop(); return done(null) }
      break
    case 'slides:set-notes': {
      const ok = engine.setSlideNotes(opened, index, op.text)
      if (!ok) undo.pop()
      return done(ok)
    }
    case 'slides:add-comment':
    case 'slides:delete-comment': {
      const changed = channel === 'slides:add-comment'
        ? engine.addSlideComment(opened, index, { author: 'ZenOffice', text: op.text })
        : engine.deleteSlideComment(opened, index, { authorId: op.authorId, idx: op.idx })
      if (!changed) { undo.pop(); return done(null) }
      return done(engine.getSlideComments(opened.archive, slide.path))
    }
    case 'slides:edit-text':
      if (element && 'text' in element && element.text) {
        element.text.paragraphs = applyEditParagraphs(element.text.paragraphs, op.paragraphs)
        element.dirty = true
      }
      break
    case 'slides:set-element-font':
      for (const id of op.sourceIds ?? [op.sourceId]) engine.setElementFont(slide, id, op)
      break
    case 'slides:set-element-paragraph-format':
      for (const id of op.sourceIds ?? [op.sourceId])
        engine.setElementParagraphFormat(slide, id, op)
      break
    case 'slides:reorder-element':
      if (!engine.reorderElement(slide, op.sourceId, op.dir)) { undo.pop(); return done(null) }
      break
    case 'slides:duplicate-slide':
      engine.duplicateSlide(opened, index)
      return done(result().slides)
    case 'slides:add-blank-slide':
      engine.insertBlankSlide(opened, index)
      return done(result().slides)
    case 'slides:delete-slide':
      engine.deleteSlide(opened, index)
      return done(result().slides)
    case 'slides:set-slide-size':
      engine.setSlideSize(opened, op.cx, op.cy)
      return done(result())
    case 'slides:set-slide-hidden':
      engine.setSlideHidden(slide, op.hidden)
      break
    case 'slides:set-transition':
      engine.setSlideTransition(slide, op.kind)
      break
    case 'slides:set-advance-times':
      engine.setSlideAdvanceTime(slide, op.advanceMs ?? null)
      break
  }
  return done(render(index))
}
