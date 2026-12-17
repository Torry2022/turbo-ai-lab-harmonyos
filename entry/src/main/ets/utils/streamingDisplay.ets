import { graphemeBoundaries, pendingEmoji } from './graphemeBoundaries'

export const STREAM_DISPLAY_INTERVAL_MS: number = 16

// Pace each burst over a short interval, independent of the screen refresh rate.
const BURST_MS: number = 64

export class StreamingDisplay {
  text: string = ''
  pending: boolean = false
  private remainingMs: number = BURST_MS

  reset(): void {
    this.text = ''
    this.pending = false
    this.remainingMs = BURST_MS
  }

  advance(received: string, elapsedMs: number): string {
    if (!received.startsWith(this.text)) {
      this.reset()
      this.text = received
      return this.text
    }
    const tail = received.substring(this.text.length)
    const ends = graphemeBoundaries(tail)
    const lastStart = ends.length > 1 ? ends[ends.length - 2] : 0
    const hold = pendingEmoji(tail.substring(lastStart))
    const count = ends.length - (hold ? 1 : 0)
    if (count <= 0) {
      this.pending = false
      return this.text
    }
    const elapsed = Math.max(1, elapsedMs)
    if (!this.pending) this.remainingMs = BURST_MS
    const step = Math.min(count, Math.max(1, Math.floor(count * elapsed / this.remainingMs)))
    this.text = received.substring(0, this.text.length + ends[step - 1])
    this.pending = step < count
    this.remainingMs = Math.max(1, this.remainingMs - elapsed)
    return this.text
  }
}
