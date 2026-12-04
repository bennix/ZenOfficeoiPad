import { Buffer } from 'buffer'
import { installIPadUI } from './ipad-ui'
Object.assign(globalThis, { Buffer })
document.documentElement?.setAttribute('data-ipad-module', location.pathname.split('/')[2] ?? '')
installIPadUI()

import { native } from './transport'
if (window === window.top) {
  let waiting = false
  const update = () => {
    const next = !!document.querySelector('[data-ppt-ai-waiting], .ipad-ai-progress, .ai-stop-btn, .ipad-ppt-stop')
    if (next !== waiting) {
      waiting = next
      void native('native:ai-waiting', next).catch(() => {})
    }
  }
  new MutationObserver(update).observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'data-ppt-ai-waiting'] })
  window.addEventListener('pagehide', () => { if (waiting) { waiting = false; void native('native:ai-waiting', false).catch(() => {}) } })
}
