import systemDateTime from '@ohos.systemDateTime'

export const CLIENT_TTFT_METHOD: string = 'client_model_text_v1'

export function monotonicNowMs(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, true) / 1_000_000
}

const THINK_BOUNDARIES: string[] = ['<think>', '</think>']

// Only the leading control text is removed. Reasoning and answer text both count.
export class FirstModelOutput {
  private pending: string = ''
  private firstAt?: number

  observe(chunk: string, observedAt?: number): void {
    if (this.firstAt !== undefined || chunk.length === 0) return
    const receivedAt = observedAt ?? monotonicNowMs()
    this.pending = (this.pending + chunk).trimStart()
    while (this.pending.length > 0) {
      const boundary = THINK_BOUNDARIES.find(tag => this.pending.startsWith(tag))
      if (boundary !== undefined) {
        this.pending = this.pending.slice(boundary.length).trimStart()
        continue
      }
      if (THINK_BOUNDARIES.some(tag => tag.startsWith(this.pending))) return
      if (this.pending.startsWith('<|')) {
        const control = this.pending.match(/^<\|[a-zA-Z0-9_]+\|>/)
        if (control !== null) {
          this.pending = this.pending.slice(control[0].length).trimStart()
          continue
        }
        if (/^<\|[a-zA-Z0-9_]*\|?$/.test(this.pending)) return
      }
      this.firstAt = receivedAt
      this.pending = ''
      return
    }
  }

  elapsed(startedAt: number): number | undefined {
    return this.firstAt === undefined ? undefined : Math.round(Math.max(0, this.firstAt - startedAt) * 1000) / 1000
  }
}
