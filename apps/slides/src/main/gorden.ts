import { readFile, readdir, stat } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import type { GordenFill, GordenPage, GordenTemplate } from '../shared/gorden'
import * as core from './gorden-core'
export { fillPage } from './gorden-core'

// Read only the user's local assets. Do not ship the non-commercial library or run downloaded code.
const library = join(homedir(), '.codex', 'skills', 'gorden-ppt-skill', 'templates')
function asset(slug: string, file: string) {
  if (!/^[a-z0-9][a-z0-9-]*$/.test(slug)) throw new Error('Invalid Gorden template')
  return join(library, slug, file)
}

async function detail(slug: string): Promise<core.Detail> {
  return JSON.parse(await readFile(asset(slug, 'detail.json'), 'utf8'))
}

export async function listTemplates(): Promise<GordenTemplate[]> {
  const files = await readdir(library, { withFileTypes: true }).catch(() => [])
  const result: GordenTemplate[] = []
  for (const file of files) {
    if (!file.isDirectory()) continue
    const slug = file.name
    try {
      const d = await detail(slug)
      if ((await stat(asset(slug, 'template.pptx'))).size < 1024) continue // Git LFS pointer
      await stat(asset(slug, 'preview.png'))
      result.push({ slug, name: d.name, count: d.slide_count })
    } catch {
      /* A partial download must not block other designs. */
    }
  }
  return result
}

export const previewPath = (slug: string) => asset(slug, 'preview.png')
export const templateBytes = (slug: string) => readFile(asset(slug, 'template.pptx'))

const metadata = (slug: string) => slug.startsWith('custom:') ? null : detail(slug)

export async function availablePages(slug: string, bytes: Uint8Array) {
  return core.availablePages(bytes, await metadata(slug))
}

export async function prepareGordenSource(slug: string, bytes: Uint8Array) {
  return core.prepareGordenSource(bytes, await metadata(slug))
}

export async function buildGorden(
  slug: string,
  bytes: Uint8Array,
  fills: GordenFill[],
  pages?: GordenPage[],
) {
  return core.buildGorden(bytes, fills, pages ?? await availablePages(slug, bytes))
}
