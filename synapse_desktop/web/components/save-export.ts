// Saving the export of a pipeline as a file: where the person chooses in the desktop app's window,
// and as a download when the page runs in a browser.

import { save } from '@tauri-apps/plugin-dialog'
import { exportPipeline, exportPipelineTo } from '../domain/pipeline-files.ts'
import { transport } from '../transport/index.ts'
import { inTauri } from '../transport/tauri-link.ts'

function download(fileName: string, text: string): void {
  const url = URL.createObjectURL(new Blob([text], { type: 'application/json' }))
  const link = document.createElement('a')
  link.href = url
  link.download = fileName
  link.click()
  URL.revokeObjectURL(url)
}

// Exports a pipeline to a file. False when the person cancelled the dialog; throws with the
// reason when the pipeline cannot be exported.
export async function saveExport(name: string): Promise<boolean> {
  const fileName = `${name}.json`
  if (!inTauri()) {
    download(fileName, await exportPipeline(transport, name))
    return true
  }
  const path = await save({
    defaultPath: fileName,
    filters: [{ name: 'JSON', extensions: ['json'] }],
  })
  if (path === null) return false
  await exportPipelineTo(transport, name, path)
  return true
}
