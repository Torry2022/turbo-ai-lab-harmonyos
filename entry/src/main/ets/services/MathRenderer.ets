import { common } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import fileUri from '@ohos.file.fileuri'
import { ColorMetrics } from '@kit.ArkUI'

export function formulaInk(color: ResourceColor): string {
  const value = ColorMetrics.resourceColor(color)
  return '#' + [value.red, value.green, value.blue].map(channel => Math.round(channel).toString(16).padStart(2, '0')).join('')
}

export interface FormulaImage {
  uri: string
  width: number
  height: number
  depth: number
  error: boolean
}

interface FormulaRequest {
  id: number
  source: string
  display: boolean
  size: number
  width: number
  ink: string
}

interface FormulaReply extends FormulaImage {
  id: number
  svg: string
}

interface FormulaJob {
  request: FormulaRequest
  resolve: (value: FormulaImage) => void
  timer: number
}

const FAILED_FORMULA: FormulaImage = { uri: '', width: 0, height: 0, depth: 0, error: true }

class MathRenderer {
  private context: common.UIAbilityContext | undefined = undefined
  private execute: ((script: string) => void) | undefined = undefined
  private started: boolean = false
  private serial: number = 0
  private jobs: Map<number, FormulaJob> = new Map()
  private cache: Map<string, Promise<FormulaImage>> = new Map()
  private images: Map<string, FormulaImage> = new Map()
  private files: string[] = []

  attach(context: common.UIAbilityContext, execute: (script: string) => void): void {
    if (!this.context) {
      for (const name of fileIo.listFileSync(context.cacheDir)) {
        if (/^formula-\d+-\d+\.(?:svg|png)$/.test(name)) {
          try { fileIo.unlinkSync(context.cacheDir + '/' + name) } catch (_) {}
        }
      }
    }
    this.context = context
    this.execute = execute
  }

  detach(): void {
    this.execute = undefined
    this.started = false
    for (const job of this.jobs.values()) {
      clearTimeout(job.timer)
      job.resolve(FAILED_FORMULA)
    }
    this.jobs.clear()
    this.cache.clear()
    this.images.clear()
  }

  ready(): void {
    this.started = true
    for (const job of this.jobs.values()) this.dispatch(job.request)
  }

  private dispatch(request: FormulaRequest): void {
    this.execute?.('window.renderFormula(' + JSON.stringify(request) + ')')
  }

  private key(source: string, display: boolean, size: number, width: number, ink: string): string {
    return JSON.stringify([source, display, size, Math.round(width), ink])
  }

  peek(source: string, display: boolean, size: number, width: number, ink: string): FormulaImage | undefined {
    return this.images.get(this.key(source, display, size, width, ink))
  }

  render(source: string, display: boolean, size: number, width: number, ink: string): Promise<FormulaImage> {
    if (!source.trim() || source.length > 16000) return Promise.resolve(FAILED_FORMULA)
    const key = this.key(source, display, size, width, ink)
    const cached = this.cache.get(key)
    if (cached) return cached
    AppStorage.setOrCreate('mathRendererNeeded', true)
    const request: FormulaRequest = { id: ++this.serial, source, display, size, width: Math.round(width), ink }
    const result = new Promise<FormulaImage>((resolve: (value: FormulaImage) => void) => {
      const timer = setTimeout(() => {
        this.jobs.delete(request.id)
        this.cache.delete(key)
        resolve(FAILED_FORMULA)
      }, 30000)
      this.jobs.set(request.id, { request, resolve, timer })
      if (this.started) this.dispatch(request)
    })
    if (this.cache.size >= 192) {
      const oldest = this.cache.keys().next()
      if (!oldest.done) {
        this.cache.delete(oldest.value)
        this.images.delete(oldest.value)
      }
    }
    const cachedResult = result.then((image: FormulaImage) => {
      if (this.cache.has(key)) this.images.set(key, image)
      return image
    })
    this.cache.set(key, cachedResult)
    return cachedResult
  }

  complete(json: string): void {
    let active: FormulaJob | undefined = undefined
    try {
      const reply = JSON.parse(json) as FormulaReply
      const job = this.jobs.get(reply.id)
      if (!job) return
      active = job
      clearTimeout(job.timer)
      this.jobs.delete(reply.id)
      if (reply.error || !this.context || !reply.svg || reply.svg.length > 2000000 ||
        !Number.isFinite(reply.width) || !Number.isFinite(reply.height) || !Number.isFinite(reply.depth) ||
        reply.width <= 0 || reply.height <= 0 || reply.width > 8192 || reply.height > 8192 ||
        reply.width * reply.height > 4000000) {
        job.resolve(FAILED_FORMULA)
        return
      }
      const path = this.context.cacheDir + '/formula-' + reply.id + '-' + Date.now() + '.svg'
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY)
      try { fileIo.writeSync(file.fd, reply.svg) } finally { fileIo.closeSync(file) }
      this.files.push(path)
      // Decoded images remain owned by their UI nodes. Bound the on-disk cache as well.
      if (this.files.length > 384) {
        const oldest = this.files.shift()
        if (oldest) fileIo.unlink(oldest).catch(() => {})
      }
      job.resolve({ uri: fileUri.getUriFromPath(path), width: reply.width, height: reply.height,
        depth: reply.depth, error: false })
    } catch (_) {
      active?.resolve(FAILED_FORMULA)
    }
  }
}

export const mathRenderer = new MathRenderer()
