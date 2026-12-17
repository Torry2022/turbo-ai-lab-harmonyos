import { FormulaImage, formulaInk, mathRenderer } from '../services/MathRenderer'
import { formulaSelectionOffset } from '../utils/markdown'
import { ColorMetrics, FrameCallback, LengthMetrics } from '@kit.ArkUI'
import { MarkdownSpan, parseInlineMarkdown, parseMathText } from '../utils/markdown'
import { FadingMarkdownSpan, StreamingTextFade } from '../utils/streamingTextFade'

@Component
export struct StreamingText {
  @Prop @Watch('updateText') text: string = ''
  @Prop @Watch('updateText') streaming: boolean = false
  @Prop inlineMarkdown: boolean = true
  @Prop inlineCode: boolean = false
  @Prop bold: boolean = false
  @StorageProp('darkAppearance') @Watch('updateText') private dark: boolean = false
  @Prop @Watch('updateText') color: ResourceColor = $r('app.color.text_body')
  @Prop textSize: number = 14
  @Prop textLineHeight: number = 21
  onSelectionChange: (start: number, end: number, nativeText?: string) => void = () => {}
  onOpenLink: (url: string) => void = () => {}
  @State private formulaWidth: number = 332
  @State private formulas: Map<string, FormulaImage> = new Map()
  private formulaRevision: number = 0
  @State private parts: FadingMarkdownSpan[] = []
  private fade: StreamingTextFade = new StreamingTextFade()
  private fadeFramePending: boolean = false
  private fadeRevision: number = 0
  private spans: MarkdownSpan[] = []

  aboutToAppear(): void {
    this.updateText()
  }

  aboutToDisappear(): void {
    this.cancelFade()
  }

  private inlineSpans(): MarkdownSpan[] {
    return this.inlineMarkdown ? parseInlineMarkdown(this.text, this.streaming) : parseMathText(this.text)
  }

  private updateText(): void {
    this.spans = this.inlineSpans()
    this.updateFormulas()
    const now = Date.now()
    const plain = this.spans.map((span: MarkdownSpan) => span.text).join('')
    this.fade.update(plain, this.streaming, now)
    this.paintFade(now)
  }

  private paintFade(now: number): void {
    this.parts = this.fade.spans(this.spans, now)
    if (!this.fade.active(now)) {
      this.cancelFade()
      return
    }
    if (this.fadeFramePending) return
    this.fadeFramePending = true
    const revision = this.fadeRevision
    this.getUIContext().postFrameCallback(new TextFadeFrame(() => {
      if (revision !== this.fadeRevision) return
      this.fadeFramePending = false
      this.paintFade(Date.now())
    }))
  }

  private updateFormulas(): void {
    const sources = this.spans.filter((span: MarkdownSpan) => span.math !== undefined)
    const revision = ++this.formulaRevision
    if (sources.length === 0) { this.formulas = new Map(); return }
    const color = formulaInk(this.color)
    const ready: Map<string, FormulaImage> = new Map()
    for (const span of sources) {
      const source = span.math ?? ''
      const key = this.formulaKey(span)
      const cached = mathRenderer.peek(source, span.mathDisplay === true, this.textSize, span.mathDisplay ? this.formulaWidth : 0, color)
      if (cached) ready.set(key, cached)
    }
    this.formulas = ready
    for (const span of sources) {
      const source = span.math ?? ''
      const key = this.formulaKey(span)
      if (ready.has(key)) continue
      mathRenderer.render(source, span.mathDisplay === true, this.textSize, span.mathDisplay ? this.formulaWidth : 0, color).then((image: FormulaImage) => {
        if (revision !== this.formulaRevision) return
        const next = new Map(this.formulas)
        next.set(key, image)
        this.formulas = next
      })
    }
  }

  private formulaKey(span: MarkdownSpan): string {
    return (span.mathDisplay ? 'display:' : 'inline:') + (span.math ?? '')
  }

  private formulaAt(index: number): FormulaImage | undefined {
    const formula = this.formulas.get(this.formulaKey(this.parts[index].span))
    return formula && !formula.error ? formula : undefined
  }

  private selectionOffset(offset: number): number {
    return formulaSelectionOffset(this.parts.map((part: FadingMarkdownSpan) => part.span.text.length),
      this.parts.map((_part: FadingMarkdownSpan, index: number) => this.formulaAt(index) !== undefined), offset)
  }

  private cancelFade(): void {
    this.fadeRevision++
    this.fadeFramePending = false
  }

  private spanColor(part: FadingMarkdownSpan): ResourceColor {
    const color = part.span.code && this.inlineCode ? $r('app.color.code_text') :
      (part.span.link ? $r('app.color.link_markdown') : this.color)
    if (part.opacity >= 1) return color
    try {
      const value = ColorMetrics.resourceColor(color)
      return ColorMetrics.rgba(value.red, value.green, value.blue, value.alpha / 255 * part.opacity).color
    } catch (_) {
      return color
    }
  }

  build() {
    Text() {
      ForEach(this.parts, (_part: FadingMarkdownSpan, index: number) => {
        if (this.formulaAt(index)) {
          ImageSpan(this.formulaAt(index)?.uri ?? '')
            .width(this.formulaAt(index)?.width ?? 0).height(this.formulaAt(index)?.height ?? 0)
            .objectFit(ImageFit.Contain).verticalAlign(ImageSpanAlignment.BASELINE)
            .baselineOffset(LengthMetrics.vp(-(this.formulaAt(index)?.depth ?? 0)))
        } else {
        Span(this.parts[index].span.text)
          .fontColor(this.spanColor(this.parts[index]))
          .fontWeight(this.bold || this.parts[index].span.bold ? FontWeight.Bold : FontWeight.Normal)
          .fontStyle(this.parts[index].span.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(this.parts[index].span.code && this.inlineCode ? 'monospace' : 'HarmonyOS Sans')
          .fontSize(this.parts[index].span.code && this.inlineCode ? 13 : this.textSize)
          .decoration({ type: this.parts[index].span.link ? TextDecorationType.Underline :
            (this.parts[index].span.strikethrough ? TextDecorationType.LineThrough : TextDecorationType.None) })
          .onClick(() => {
            if (this.parts[index].span.link) this.onOpenLink(this.parts[index].span.link ?? '')
          })
        }
      }, (_part: FadingMarkdownSpan, index: number) => `${index}`)
    }
    .onTextSelectionChange((start: number, end: number) => {
      const visual = this.parts.map((part: FadingMarkdownSpan, index: number) =>
        this.formulaAt(index) ? '\uFFFC' : part.span.text).join('')
      this.onSelectionChange(this.selectionOffset(start), this.selectionOffset(end), visual.substring(start, end))
    })
    .copyOption(CopyOptions.LocalDevice)
    .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
    .width('100%')
    .onAreaChange((_old: Area, area: Area) => {
      const width = Math.floor(Number(area.width))
      if (width > 0 && width !== this.formulaWidth) { this.formulaWidth = width; this.updateFormulas() }
    })
    .fontSize(this.textSize)
    .lineHeight(this.textLineHeight)
    .textAlign(TextAlign.Start)
  }
}

class TextFadeFrame extends FrameCallback {
  private callback: () => void

  constructor(callback: () => void) {
    super()
    this.callback = callback
  }

  onFrame(_timeNs: number): void {
    this.callback()
  }
}
