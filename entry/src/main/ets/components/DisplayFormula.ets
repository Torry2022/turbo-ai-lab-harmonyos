import { pasteboard } from '@kit.BasicServicesKit'
import { FormulaImage, formulaInk, mathRenderer } from '../services/MathRenderer'
import { CHAT_TABLE_SCROLL_PREFIX } from '../utils/markdownTable'

@Component
export struct DisplayFormula {
  @Prop @Watch('updateFormula') source: string = ''
  @Prop @Watch('updateFormula') ink: ResourceColor = $r('app.color.text_body')
  @Prop contentWidth: number = 0
  @Prop exportImage: boolean = false
  @StorageProp('darkAppearance') @Watch('updateFormula') private dark: boolean = false
  @State private viewport: number = 332
  @State private formula: FormulaImage | undefined = undefined
  private revision: number = 0

  aboutToAppear(): void { this.updateFormula() }

  private updateFormula(): void {
    const width = this.contentWidth || this.viewport
    const color = formulaInk(this.ink)
    const revision = ++this.revision
    this.formula = mathRenderer.peek(this.source, true, 17, width, color)
    mathRenderer.render(this.source, true, 17, width, color).then((image: FormulaImage) => {
      if (revision === this.revision) this.formula = image
    })
  }

  private copyFormula(): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
      '$$\n' + this.source + '\n$$')).then(() => {
      this.getUIContext().getPromptAction().showToast({ message: '公式源码已复制' })
    }).catch(() => {})
  }

  @Builder
  private FormulaContent() {
    if (this.formula && !this.formula.error) {
      Image(this.formula.uri).width(this.formula.width).height(this.formula.height)
        .objectFit(ImageFit.Contain).accessibilityText(this.source)
        .gesture(LongPressGesture().onAction(() => this.copyFormula()))
    } else {
      Text(this.source).fontSize(17).fontColor(this.ink).copyOption(CopyOptions.LocalDevice)
        .wordBreak(WordBreak.BREAK_WORD).width('100%')
    }
  }

  build() {
    if (this.exportImage) {
      this.FormulaContent()
    } else {
      Scroll() {
        Row() { this.FormulaContent() }.constraintSize({ minWidth: '100%' }).justifyContent(FlexAlign.Center)
      }.width('100%').padding({ top: 8, bottom: 8 }).scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Auto).id(CHAT_TABLE_SCROLL_PREFIX + 'formula-' + this.getUniqueId())
        .onAreaChange((_old: Area, area: Area) => {
          const width = Math.floor(Number(area.width))
          if (width > 0 && width !== this.viewport) { this.viewport = width; this.updateFormula() }
        })
    }
  }
}
