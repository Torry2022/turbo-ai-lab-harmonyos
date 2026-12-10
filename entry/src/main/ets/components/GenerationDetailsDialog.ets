import { ChatMessage } from '../models/ChatTypes'
import { generationDetailRows, RunDetailRow } from '../utils/generationDetails'
import { ActionButtonStyle } from './ButtonStyles'

@CustomDialog
export struct GenerationDetailsDialog {
  controller: CustomDialogController
  message: ChatMessage = { id: 0, role: 'assistant', content: '', imageUri: '', time: '',
    includeInContext: false, thinkingExpanded: false }
  onClose: () => void = () => {}
  onExport: () => void = () => {}
  onCopy: () => void = () => {}
  availableHeight: number = 560
  @State private closePressed: boolean = false

  build() {
    Column({ space: 16 }) {
      Row() {
        Text('运行详情').fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) {
          Image(this.closePressed ? $r('app.media.model_market_close_icon_pressed') :
            $r('app.media.model_market_close_icon')).width(24).height(24)
        }
        .width(40).height(40).backgroundColor(Color.Transparent)
        .accessibilityText('关闭运行详情')
        .hoverEffect(HoverEffect.Auto)
        .onTouch((event: TouchEvent) => {
          this.closePressed = event.type === TouchType.Down
        })
        .onClick(() => this.onClose())
      }.width('100%')
      Scroll() {
        Column({ space: 12 }) {
          ForEach(generationDetailRows(this.message), (row: RunDetailRow) => {
            Row({ space: 16 }) {
              Text(row.label).fontSize(14).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              Text(row.value).fontSize(14).fontColor($r('app.color.text_body'))
                .textAlign(TextAlign.End).constraintSize({ maxWidth: '65%' })
            }.width('100%')
          }, (row: RunDetailRow) => row.label)
          Text('首字时延计至应用收到首段有效文本，思考内容计入。推理阶段耗时可能重叠。')
            .fontSize(12).lineHeight(18).fontColor($r('app.color.text_muted')).width('100%')
        }.width('100%').padding({ right: 12 })
      }.width('100%').align(Alignment.TopStart)
        // Leave room for the header, footer, padding and window margins.
        .constraintSize({ maxHeight: Math.max(1, Math.min(380, this.availableHeight - 184)) })
        .scrollBar(BarState.Auto)
      Row({ space: 10 }) {
        Button('导出记录', { type: ButtonType.Normal })
          .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
          .layoutWeight(1).onClick(this.onExport)
        Button('复制记录', { type: ButtonType.Normal })
          .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
          .layoutWeight(1).onClick(this.onCopy)
      }.width('100%')
    }.padding(18).width('90%').constraintSize({ maxWidth: 480 })
      .backgroundColor($r('app.color.dialog')).border({ width: 1, color: $r('app.color.border') })
      .borderRadius($r('app.float.dialog_radius'))
  }
}
