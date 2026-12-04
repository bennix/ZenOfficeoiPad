/** iPad-only DOM enhancements. Desktop React trees and components are not moved or rewritten. */
export function installIPadUI() {
  if (['docs', 'markdown'].includes(location.pathname.split('/')[2] ?? '')) {
    installEditorCaret()
  }
  const installed = new WeakSet<Element>()
  const placePopovers = () => {
    for (const panel of document.querySelectorAll<HTMLElement>(
      '.ribbon [popover], .ribbon .color-palette, .ribbon .rb-menu, .ribbon .layout-menu, .ribbon .equation-gallery, .ribbon .shape-picker, .ribbon .file-menu',
    )) {
      if (!panel.getClientRects().length) continue
      const anchor = panel.parentElement?.closest<HTMLElement>(
        '.rb-split-wrap, .rb-color-wrap, .file-tab-wrap',
      )
      if (!anchor) continue
      const rect = anchor.getBoundingClientRect(),
        width = panel.getBoundingClientRect().width
      panel.style.position = 'fixed'
      panel.style.top = `${Math.min(rect.bottom + 6, window.innerHeight - Math.min(panel.scrollHeight, window.innerHeight * 0.6) - 8)}px`
      panel.style.left = `${Math.max(8, Math.min(rect.left, window.innerWidth - width - 8))}px`
      panel.style.maxHeight = `${Math.max(120, window.innerHeight - rect.bottom - 18)}px`
      panel.style.overflowY = 'auto'
    }
  }
  const scan = () => {
    for (const row of document.querySelectorAll<HTMLElement>('.ribbon-body, .ribbon-tabs')) {
      if (installed.has(row)) continue
      installed.add(row)
      row.setAttribute('role', 'toolbar')
      row.setAttribute(
        'aria-label',
        row.classList.contains('ribbon-body') ? '编辑工具，可左右滑动' : '功能选项卡，可左右滑动',
      )
      const root = row.closest<HTMLElement>('.ribbon')
      if (!root || !row.classList.contains('ribbon-body')) continue
      const controls: HTMLButtonElement[] = []
      for (const direction of [-1, 1]) {
        const button = document.createElement('button')
        button.type = 'button'
        button.className = `ipad-ribbon-scroll ipad-ribbon-scroll-${direction < 0 ? 'left' : 'right'}`
        button.textContent = direction < 0 ? '‹' : '›'
        button.setAttribute('aria-label', direction < 0 ? '向左滚动工具栏' : '向右滚动工具栏')
        button.addEventListener('pointerdown', (event) => event.preventDefault())
        button.addEventListener('click', () =>
          row.scrollBy({ left: direction * row.clientWidth * 0.65, behavior: 'smooth' }),
        )
        root.append(button)
        controls.push(button)
      }
      const update = () => {
        const maximum = row.scrollWidth - row.clientWidth
        controls[0]!.hidden = row.scrollLeft < 4
        controls[1]!.hidden = maximum - row.scrollLeft < 4
        const top =
          row.getBoundingClientRect().top -
          root.getBoundingClientRect().top +
          (row.offsetHeight - 44) / 2
        controls.forEach((button) => {
          button.style.top = `${top}px`
        })
        placePopovers()
      }
      row.addEventListener('scroll', update, { passive: true })
      new ResizeObserver(update).observe(row)
      new MutationObserver(update).observe(row, { childList: true, subtree: true })
      requestAnimationFrame(update)
    }
    placePopovers()
  }
  if (document.readyState === 'loading')
    document.addEventListener('DOMContentLoaded', scan, { once: true })
  else scan()
  new MutationObserver(scan).observe(document, { childList: true, subtree: true })
  window.addEventListener('resize', scan, { passive: true })
}

/** Keep the insertion point visible while WebKit scrolls or repaints an editable page. */
function installEditorCaret() {
  const caret = document.createElement('span')
  caret.className = 'ipad-editor-caret'
  caret.setAttribute('aria-hidden', 'true')
  let frame = 0
  let composing = false
  // WebKit places the caret for taps inside text. Resolve taps on the surrounding paper too.
  let tap: { id: number; x: number; y: number; scroll: Element; scrollTop: number } | undefined
  const objectSelector = 'button,input,textarea,select,a,img,svg,canvas,[contenteditable="false"],[data-doc-protected]'
  document.addEventListener('pointerdown', e => {
    tap = undefined
    const target = e.target
    if (!e.isPrimary || e.button !== 0 || !(target instanceof Element) || target.closest(objectSelector)) return
    const scroll = target.closest('.editor-scroll')
    if (!scroll) return
    tap = { id: e.pointerId, x: e.clientX, y: e.clientY, scroll, scrollTop: scroll.scrollTop }
  }, true)
  document.addEventListener('pointercancel', () => { tap = undefined }, true)
  document.addEventListener('click', e => {
    const start = tap
    tap = undefined
    const target = e.target
    if (!start || !(target instanceof Element) || !start.scroll.contains(target) ||
      target.closest(objectSelector) || Math.hypot(e.clientX-start.x, e.clientY-start.y)>9 ||
      Math.abs(start.scroll.scrollTop-start.scrollTop)>3 || e.detail>1) return
    const editor = start.scroll.querySelector<HTMLElement>('.ProseMirror[contenteditable="true"]')
    if (!editor) return
    const page = target.closest('.doc-page')
    const scope = page && editor.contains(page) ? page : editor
    const blocks = scope.querySelectorAll<HTMLElement>('p,h1,h2,h3,h4,h5,h6,pre')
    let nearest: HTMLElement | undefined
    let distance = Infinity
    for (const block of blocks) {
      if (!block.isContentEditable || block.closest('[contenteditable="false"]')) continue
      const r = block.getBoundingClientRect()
      if (!r.height || !r.width) continue
      const dx = Math.max(r.left-e.clientX, 0, e.clientX-r.right)
      const dy = Math.max(r.top-e.clientY, 0, e.clientY-r.bottom)
      const d = dx*dx + dy*dy
      if (d < distance) { distance = d; nearest = block }
      if (d === 0) break
    }
    if (!nearest) return
    const bounds = nearest.getBoundingClientRect()
    const x = Math.min(bounds.right-1, Math.max(bounds.left+1,e.clientX))
    const y = Math.min(bounds.bottom-1, Math.max(bounds.top+1,e.clientY))
    const webkit = document as Document & { caretRangeFromPoint(x:number,y:number): Range | null }
    let range = webkit.caretRangeFromPoint(x,y)
    if (!range || !nearest.contains(range.startContainer)) {
      range = document.createRange()
      range.selectNodeContents(nearest)
      range.collapse(e.clientY < bounds.top || (e.clientY <= bounds.bottom && e.clientX < bounds.left))
    }
    if (document.activeElement !== editor) editor.focus({preventScroll:true})
    const selection = getSelection()
    selection?.removeAllRanges()
    selection?.addRange(range)
    schedule()
  })

  function draw() {
    frame = 0
    caret.hidden = true
    const focused = document.activeElement
    if (composing || !(focused instanceof HTMLElement) || !focused.isContentEditable) return
    const scroller = focused.closest('.editor-scroll')
    const selection = document.getSelection()
    if (!scroller || !selection?.rangeCount || !selection.isCollapsed || !focused.contains(selection.anchorNode)) return
    const range = selection.getRangeAt(0)
    let rect = range.getBoundingClientRect()
    const element = range.startContainer.nodeType === Node.ELEMENT_NODE ? range.startContainer as Element : range.startContainer.parentElement
    const empty = element?.closest<HTMLElement>('.doc-textbox-para-empty')
    if (empty && !empty.textContent && focused.classList.contains('doc-textbox-editor')) {
      const line = empty.getBoundingClientRect()
      const align = getComputedStyle(empty).textAlign
      const x = align === 'center' ? (line.left+line.right)/2 : align === 'right' ? line.right : line.left
      rect = new DOMRect(x,line.top,0,line.height)
    } else if (!rect.height) {
      // Empty paragraphs have no glyph bounds. Their placeholder BR supplies the line height.
      const node = range.startContainer
      if (!(node instanceof Element)) return
      const br = node.childNodes[range.startOffset]
      if (!(br instanceof HTMLBRElement)) return
      rect = br.getBoundingClientRect()
    }
    const clip = scroller.getBoundingClientRect()
    const top = Math.max(rect.top, clip.top)
    const bottom = Math.min(rect.bottom, clip.bottom)
    if (bottom <= top || rect.left < clip.left || rect.left > clip.right) return
    if (!caret.isConnected) document.body.append(caret)
    caret.style.left = rect.left + 'px'
    caret.style.top = top + 'px'
    caret.style.height = bottom - top + 'px'
    caret.hidden = false
  }
  function schedule() { if (!frame) frame = requestAnimationFrame(draw) }
  for (const event of ['selectionchange', 'input', 'focusin', 'focusout', 'scroll', 'pointerup', 'keyup'])
    document.addEventListener(event, schedule, true)
  document.addEventListener('compositionstart', () => { composing = true; schedule() })
  document.addEventListener('compositionend', () => { composing = false; schedule() })
  window.addEventListener('resize', schedule)
  window.visualViewport?.addEventListener('resize', schedule)
  window.visualViewport?.addEventListener('scroll', schedule)
}
