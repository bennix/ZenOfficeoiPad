// One status panel per document. Parallel slide requests share the same stop action.
const jobs = new Map<string, { start: number; received: number; headers: boolean; stop: () => void }>()
let panel: HTMLElement | undefined
let status: HTMLElement | undefined
let timer: ReturnType<typeof setInterval> | undefined

function paint() {
  if (!status || !jobs.size) return
  const active = [...jobs.values()]
  const seconds = Math.floor((Date.now() - Math.min(...active.map(job => job.start))) / 1000)
  const bytes = active.reduce((n, job) => n + job.received, 0)
  const phase = bytes ? '正在接收 · ' + (bytes < 1024 ? bytes + ' B' : Math.round(bytes / 1024) + ' KB')
    : active.some(job => job.headers) ? '已连接，等待内容' : '等待服务响应'
  status.textContent = (active.length > 1 ? active.length + ' 个请求 · ' : '') + phase + ' · ' + seconds + ' 秒'
}

export function trackRequest(id: string, stop: () => void) {
  const job = { start: Date.now(), received: 0, headers: false, stop }
  jobs.set(id, job)
  if (!panel) {
    panel = document.createElement('aside')
    panel.className = 'ipad-ai-progress'
    status = document.createElement('span')
    const button = document.createElement('button')
    button.textContent = '停止生成'
    button.onclick = () => {
      const pending = [...jobs.values()]
      document.querySelector<HTMLButtonElement>('.ai-stop-btn:not(:disabled)')?.click()
      for (const item of pending) item.stop()
    }
    panel.append(status, button)
    document.body.append(panel)
    timer = setInterval(paint, 1000)
  }
  paint()
  return {
    connected() { job.headers = true; paint() },
    received(count: number) { job.received += count },
    finish() {
      jobs.delete(id)
      if (jobs.size) { paint(); return }
      clearInterval(timer)
      panel?.remove()
      panel = status = undefined
    },
  }
}
