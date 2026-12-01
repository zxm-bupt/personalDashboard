import { invoke } from '@tauri-apps/api/core'
import { open, save } from '@tauri-apps/plugin-dialog'
import type { ResourceKind } from '../types'

export function isTauri(): boolean {
  if (typeof window === 'undefined') return false
  return '__TAURI_INTERNALS__' in window || '__TAURI__' in window
}

export async function getPlatform(): Promise<string> {
  if (!isTauri()) return 'web'
  return invoke<string>('get_os')
}

export async function openExternal(url: string): Promise<void> {
  if (isTauri()) {
    await invoke('open_external', { url })
    return
  }

  window.open(url, '_blank', 'noopener,noreferrer')
}

export async function pickResource(kind: ResourceKind): Promise<string | null> {
  if (!isTauri() || kind === 'url') return null

  const platform = await getPlatform()
  const selected = await open({
    multiple: false,
    directory: false,
    defaultPath: kind === 'app' && platform === 'macos' ? '/Applications' : undefined,
    title: kind === 'app' ? '选择应用' : '选择文件',
  })

  if (Array.isArray(selected)) return selected[0] ?? null
  return selected ?? null
}

/**
 * 把导出内容存成文件。桌面端弹出系统保存对话框，由 Rust 写入（WKWebView 不处理
 * `<a download>`，那种写法在桌面端点了没反应）；浏览器里走普通下载。
 * 返回 false 表示用户取消了保存对话框。
 */
export async function saveExportFile(
  fileName: string,
  contents: string,
  filter: { name: string; extension: 'csv' | 'json' },
): Promise<boolean> {
  if (isTauri()) {
    const path = await save({
      defaultPath: fileName,
      filters: [{ name: filter.name, extensions: [filter.extension] }],
    })
    if (!path) return false
    await invoke('write_export_file', { path, contents })
    return true
  }

  const type = filter.extension === 'csv' ? 'text/csv;charset=utf-8' : 'application/json'
  const url = URL.createObjectURL(new Blob([contents], { type }))
  const anchor = document.createElement('a')
  anchor.href = url
  anchor.download = fileName
  document.body.appendChild(anchor)
  anchor.click()
  anchor.remove()
  URL.revokeObjectURL(url)
  return true
}
