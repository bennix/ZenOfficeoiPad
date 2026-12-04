import { buildEditableSlidePptx, type EditableHtmlPage } from '../../../apps/slides/src/main/html-to-editable-pptx'
import { measure } from './slide-geometry.js'
import { nativeFetch, base64 } from './transport'

export async function compileSlide(html: string) {
  const input = new DOMParser().parseFromString(html, 'text/html')
  const frame = document.createElement('iframe')
  frame.setAttribute('sandbox', 'allow-same-origin')
  frame.setAttribute('aria-hidden', 'true')
  frame.style.cssText = 'position:fixed;left:-20000px;top:0;width:1280px;height:720px;border:none;pointer-events:none'
  document.body.append(frame)
  try {
    const doc = frame.contentDocument!
    const policy = doc.createElement('meta')
    policy.httpEquiv = 'Content-Security-Policy'
    policy.content = "default-src 'none'; style-src 'unsafe-inline'; img-src data: https:; font-src data:"
    doc.head.append(policy)
    // Reconstruct inert presentation markup. Never attach active elements or event attributes.
    const allowed = new Set('div p span h1 h2 h3 h4 h5 h6 ul ol li section article main header footer figure figcaption strong em b i small blockquote label table thead tbody tr th td img br hr'.split(' '))
    function copy(from: Element, to: Element) {
      for (const child of from.childNodes) {
        if (child.nodeType === Node.TEXT_NODE) { to.append(doc.createTextNode(child.textContent ?? '')); continue }
        if (!(child instanceof Element) || !allowed.has(child.localName)) continue
        const el = doc.createElement(child.localName)
        for (const attr of child.attributes) {
          if (/^(class|id|style|alt|width|height|data-pptx-[\w-]+)$/.test(attr.name) ||
              (child.localName === 'img' && attr.name === 'src' && /^(https:\/\/|data:image\/)/i.test(attr.value))) el.setAttribute(attr.name, attr.value)
        }
        copy(child, el); to.append(el)
      }
    }
    for (const style of input.querySelectorAll('style')) {
      const el = doc.createElement('style'); el.textContent = style.textContent; doc.head.append(el)
    }
    doc.documentElement.style.backgroundColor = 'white'
    doc.body.className = input.body.className
    doc.body.style.cssText = input.body.style.cssText
    copy(input.body, doc.body)
    const win = frame.contentWindow!
    const page = measure(doc, win.getComputedStyle.bind(win), 1280, 720) as EditableHtmlPage
    if (!page.nodes.some(n => n.kind === 'text')) throw Error('此页没有可编辑的文字')
    return await buildEditableSlidePptx(page, async src => {
      if (/^data:image\//i.test(src)) return src
      if (!/^https:\/\//i.test(src)) return null
      const response = await nativeFetch(src, { signal: AbortSignal.timeout(15000) })
      const mime = response.headers.get('content-type')?.split(';')[0]
      if (!response.ok || !mime || !/^image\/(png|jpeg|gif)$/i.test(mime)) return null
      const bytes = new Uint8Array(await response.arrayBuffer())
      return bytes.length <= 25_000_000 ? 'data:' + mime + ';base64,' + base64(bytes) : null
    })
  } finally { frame.remove() }
}
