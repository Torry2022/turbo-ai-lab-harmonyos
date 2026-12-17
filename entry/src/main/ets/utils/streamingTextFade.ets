import { graphemeBoundaries } from './graphemeBoundaries'
import { MarkdownSpan } from './markdown'

export const STREAM_TEXT_FADE_MS: number = 120

interface TextBirth {
  start: number
  end: number
  time: number
}

export interface FadingMarkdownSpan {
  span: MarkdownSpan
  start: number
  opacity: number
}

function sliceSpan(span: MarkdownSpan, text: string): MarkdownSpan {
  return { text, math: span.math, mathDisplay: span.mathDisplay, bold: span.bold, italic: span.italic, code: span.code,
    link: span.link, strikethrough: span.strikethrough }
}

// Keep timestamps only for the short, still-fading tail. Completed text stays a single span.
export class StreamingTextFade {
  private text: string = ''
  private lastClusterStart: number = 0
  private births: TextBirth[] = []

  update(text: string, streaming: boolean, now: number): void {
    this.births = this.births.filter((birth: TextBirth) => now - birth.time < STREAM_TEXT_FADE_MS)
    if (!streaming || !text.startsWith(this.text)) {
      this.births = []
      this.lastClusterStart = text.length
    } else if (text.length > this.text.length) {
      // A combining mark can extend the last visible cluster. Keep it with its base.
      const start = this.lastClusterStart
      const ends = graphemeBoundaries(text.substring(start))
      const firstNew = start < this.text.length ? start + ends[0] : start
      const last = this.births[this.births.length - 1]
      if (last) last.end = firstNew
      if (firstNew < text.length) {
        // All text revealed on the same frame shares a single opacity.
        this.births.push({ start: firstNew, end: text.length, time: now })
      }
      this.lastClusterStart = ends.length > 1 ? start + ends[ends.length - 2] : start
    }
    this.text = text
  }

  active(now: number): boolean {
    return this.births.some((birth: TextBirth) => now - birth.time < STREAM_TEXT_FADE_MS)
  }

  spans(spans: MarkdownSpan[], now: number): FadingMarkdownSpan[] {
    const active = this.births.filter((birth: TextBirth) => now - birth.time < STREAM_TEXT_FADE_MS)
    const result: FadingMarkdownSpan[] = []
    let offset = 0
    spans.forEach((span: MarkdownSpan) => {
      const end = offset + span.text.length
      let cursor = offset
      active.forEach((birth: TextBirth) => {
        if (span.code || span.math !== undefined || birth.end <= cursor || birth.start >= end) return
        const start = Math.max(cursor, birth.start)
        if (start > cursor) {
          result.push({ span: sliceSpan(span, span.text.substring(cursor - offset, start - offset)),
            start: cursor, opacity: 1 })
        }
        const stop = Math.min(end, birth.end)
        const progress = Math.min(1, Math.max(0, (now - birth.time) / STREAM_TEXT_FADE_MS))
        result.push({ span: sliceSpan(span, span.text.substring(start - offset, stop - offset)),
          start, opacity: 1 - 0.72 * (1 - progress) * (1 - progress) })
        cursor = stop
      })
      if (cursor < end) {
        result.push({ span: sliceSpan(span, span.text.substring(cursor - offset)), start: cursor, opacity: 1 })
      }
      offset = end
    })
    return result
  }
}
