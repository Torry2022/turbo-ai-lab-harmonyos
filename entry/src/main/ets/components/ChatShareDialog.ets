import { prepareShareFormulas, shareFormulaCellWidth } from '../services/ShareFormulas'
import { image } from '@kit.ImageKit'
import { display } from '@kit.ArkUI'
import fileUri from '@ohos.file.fileuri'
import { common } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import { ChatImagePreview } from './ChatImagePreview'
import { ChatShareBadge, ChatShareCard } from './ChatShareCard'
import { ActionButtonStyle } from './ButtonStyles'
import { largeDialogHeight } from './DialogMotion'
import { CHAT_SHARE_MAX_PIXELS, CHAT_SHARE_TABLE_FONT_SIZE, ChatSharePiece, ChatShareTurn, planChatShare,
  chatShareStatus } from '../utils/chatShare'
import { joinChatSharePixels, saveChatShareImage, shareChatShareImage, writeChatShareImage } from '../services/ChatShareImage'

const SHARE_TITLE_LIMIT = 80

@Component
export struct ChatShareDialog {
  @Prop turns: ChatShareTurn[] = []
  @Prop initialId: number = 0
  @Prop keyboardTop: number = -1
  @Prop topInset: number = 0
  @Prop bottomInset: number = 0
  onClose: () => void = () => {}
  @StorageProp('darkAppearance') @Watch('onAppAppearanceChange') private appDark: boolean = false
  @State private selected: number[] = []
  @State private draft: number[] = []
  @State private picking: boolean = false
  @State private options: boolean = false
  @State private full: boolean = false
  @State private presented: boolean = false
  private closing: boolean = false
  @State private title: string = ''
  @State private editingTitle: boolean = false
  @State private appearance: string = '跟随应用'
  @State private thinking: boolean = false
  @State private metrics: boolean = false
  @State private showAllColumns: boolean = false
  @State private hasWideTables: boolean = false
  @State private path: string = ''
  @State private ratio: number = 1
  @State private pending: boolean = true
  @State private failed: boolean = false
  @State private saving: boolean = false
  @State private widthVp: number = 360
  @State private heightVp: number = 720
  @State private previewWidth: number = 300
  @State private previewHeight: number = 360
  @State private previewBottom: number = 0
  private revision: number = 0
  private timer: number = -1
  private handedToSharePanel: boolean = false

  aboutToAppear(): void {
    this.selected = [this.initialId]
    this.refresh()
  }

  aboutToDisappear(): void {
    this.revision++
    if (this.timer >= 0) clearTimeout(this.timer)
  }

  private closeDialog(): void {
    if (this.closing) return
    this.closing = true
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseIn,
      onFinish: () => { this.onClose() } }, () => { this.presented = false })
  }

  private visibleTurns(): ChatShareTurn[] {
    return this.turns.filter((turn: ChatShareTurn) => this.selected.includes(turn.id))
  }

  private isDark(): boolean {
    return this.appearance === '深色' || (this.appearance === '跟随应用' && this.appDark)
  }

  private optionsLift(): number {
    return this.keyboardTop < 0 ? 0 : Math.max(0, this.previewBottom - this.keyboardTop)
  }

  private finishTitleEditing(): void {
    if (!this.editingTitle) return
    this.getUIContext().getFocusController().clearFocus()
    this.editingTitle = false
  }

  private closeOptions(): void {
    this.finishTitleEditing()
    this.options = false
  }

  private onAppAppearanceChange(): void {
    if (this.appearance === '跟随应用') this.refresh()
  }

  private refresh(): void {
    this.pending = true
    this.failed = false
    const revision = ++this.revision
    if (this.timer >= 0) clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.timer = -1
      this.renderImage(revision)
    }, 100)
  }

  @Builder
  private Capture(turns: ChatShareTurn[], title: string, dark: boolean, metrics: boolean, piece: ChatSharePiece, width: number) {
    ChatShareCard({ turns: turns, title: title, dark: dark, metrics: metrics, piece: piece, contentWidth: width })
  }

  private async renderImage(revision: number): Promise<void> {
    const snapshots: image.PixelMap[] = []
    let joined: image.PixelMap | undefined
    try {
      const turns = this.visibleTurns()
      const title = this.title.trim()
      const dark = this.isDark()
      const metrics = this.metrics
      const formulaWidth = await prepareShareFormulas(turns, this.thinking, dark)
      if (revision !== this.revision) return
      const context = this.getUIContext()
      const measure = context.getMeasureUtils()
      const layout = planChatShare(turns, this.thinking, metrics, this.showAllColumns, (text: string, header: boolean) => {
        const textWidth = context.px2vp(measure.measureText({ textContent: text, fontSize: CHAT_SHARE_TABLE_FONT_SIZE,
          fontWeight: header ? FontWeight.Medium : FontWeight.Normal }))
        return Math.max(textWidth, shareFormulaCellWidth(text, dark))
      }, formulaWidth)
      this.hasWideTables = layout.hasWideTables
      const maxPieceHeight = display.getDefaultDisplaySync().height
      const snapshot = this.getUIContext().getComponentSnapshot()
      let pixelsTotal = 0
      for (const piece of layout.pieces) {
        if (revision !== this.revision) return
        const hasImage = piece.kind === 'question' && !!turns[piece.index].question.imageUri
        const hasFormula = piece.kind === 'thinking' || piece.block?.type === 'math' || piece.block?.text.includes('$') ||
          piece.block?.text.includes('\\(') || piece.table !== undefined || (piece.block?.items.length ?? 0) > 0
        const pixels = await snapshot.createFromBuilder(() => { this.Capture(turns, title, dark, metrics, piece, formulaWidth) },
          (hasImage || hasFormula) ? 180 : 0, hasImage || hasFormula, { waitUntilRenderFinished: true, scale: 0.8 })
        snapshots.push(pixels)
        const size = (await pixels.getImageInfo()).size
        pixelsTotal += size.width * size.height
        if (size.height >= Math.floor(maxPieceHeight * 0.8) ||
          pixelsTotal > CHAT_SHARE_MAX_PIXELS) throw new Error('Share image exceeds supported dimensions')
      }
      if (revision !== this.revision) return
      joined = await joinChatSharePixels(snapshots, dark, formulaWidth + 40)
      const info = await joined.getImageInfo()
      if (revision !== this.revision) return
      const path = await writeChatShareImage(this.getUIContext().getHostContext() as common.UIAbilityContext, joined)
      if (revision !== this.revision) {
        await fileIo.unlink(path)
        return
      }
      const previous = this.handedToSharePanel ? '' : this.path
      this.handedToSharePanel = false
      this.ratio = info.size.width / Math.max(1, info.size.height)
      this.path = path
      if (previous) fileIo.unlink(previous).catch(() => {})
    } catch (_) {
      if (revision === this.revision) this.failed = true
    } finally {
      if (revision === this.revision) this.pending = false
      if (joined) await joined.release().catch(() => {})
      for (const pixels of snapshots) await pixels.release().catch(() => {})
    }
  }

  private async exportImage(share: boolean): Promise<void> {
    if (this.pending || this.failed || this.saving || !this.path) return
    this.closeOptions()
    this.saving = true
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    try {
      if (share) {
        this.handedToSharePanel = true
        await shareChatShareImage(context, this.path)
      } else if (await saveChatShareImage(context, this.path)) {
        this.getUIContext().getPromptAction().showToast({ message: '图片已保存到相册' })
      }
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: share ? '无法打开系统分享，请重试' : '图片保存失败，请重试' })
    } finally {
      this.saving = false
    }
  }

  @Builder
  private Preview() {
    ChatImagePreview({ uri: this.path, topInset: this.topInset, bottomInset: this.bottomInset,
      shareAppearance: this.isDark() ? 'dark' : 'light', onClose: () => { this.full = false } })
  }

  @Builder
  private TitleEditor() {
    Row() {
      Text('分享标题').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_title'))
      Blank()
      Button('完成', { type: ButtonType.Normal }).height(30).padding({ left: 8, right: 8 }).borderRadius(6)
        .fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.control_accent')).backgroundColor(Color.Transparent)
        .onClick(() => this.finishTitleEditing())
    }.width('100%')
    TextArea({ text: this.title, placeholder: '选填' })
      .id('share-image-title')
      .width('100%').height(Math.max(44, Math.min(122, this.previewHeight - this.optionsLift() - 120)))
      .maxLength(SHARE_TITLE_LIMIT).inputFilter('[^\\r\\n]')
      .fontSize(14).lineHeight(20)
      .backgroundColor($r('app.color.input_background')).fontColor($r('app.color.input_text'))
      .placeholderColor($r('app.color.input_placeholder')).caretColor($r('app.color.control_accent'))
      .borderRadius($r('app.float.button_radius')).border({ width: 1, color: $r('app.color.divider') }).padding(10)
      .enterKeyType(EnterKeyType.Done).onSubmit(() => this.finishTitleEditing())
      .onAppear(() => this.getUIContext().getFocusController().requestFocus('share-image-title'))
      .onChange((value: string) => { this.title = value; this.refresh() })
    Row() {
      if (this.title.length > 0) {
        Text(this.title.length + ' / ' + SHARE_TITLE_LIMIT).fontSize(12).fontColor($r('app.color.text_muted'))
      }
    }.width('100%').height(18).justifyContent(FlexAlign.End)
  }

  @Builder
  private OptionsPanel() {
    Column({ space: 8 }) {
      if (this.editingTitle) {
        this.TitleEditor()
      } else {
        this.OptionsList()
      }
    }.width(Math.min(302, this.widthVp - 88)).padding(14)
      .backgroundColor($r('app.color.dialog')).borderRadius(12).clip(true)
      .border({ width: 1, color: $r('app.color.divider') })
      .shadow({ radius: 18, color: '#50000000', offsetY: 5 })
      .margin({ right: 14, bottom: 14 + this.optionsLift() })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 7 }))
        .animation({ duration: 170, curve: Curve.EaseOut }))
  }

  @Builder
  private OptionsList() {
    Scroll() {
      Column({ space: 8 }) {
        Text('图片外观').width('100%').fontSize(13).fontColor($r('app.color.text_secondary'))
        Row({ space: 2 }) {
          ForEach(['跟随应用', '浅色', '深色'], (choice: string) => {
            Button(choice, { type: ButtonType.Normal }).fontSize(13).fontWeight(FontWeight.Medium)
              .height(32).layoutWeight(1).padding(0).borderRadius(6)
              .fontColor(this.appearance === choice ? $r('app.color.button_primary_text') : $r('app.color.text_body'))
              .backgroundColor(this.appearance === choice ? $r('app.color.button_primary_background') :
                Color.Transparent)
              .accessibilitySelected(this.appearance === choice)
              .onClick(() => { this.appearance = choice; this.refresh() })
          }, (choice: string) => choice)
        }.width('100%').padding(3).borderRadius(9).backgroundColor($r('app.color.button_secondary_background'))
        if (this.visibleTurns().some((turn: ChatShareTurn) => turn.reply.perfMetrics !== undefined)) {
          Row() {
            Text('附上运行数据').fontSize(14).layoutWeight(1).fontColor($r('app.color.text_body'))
            Toggle({ type: ToggleType.Switch, isOn: this.metrics })
              .height(22).selectedColor($r('app.color.control_accent'))
              .accessibilityText('附上运行数据').onChange((value: boolean) => { this.metrics = value; this.refresh() })
          }.width('100%').height(38)
        }
        if (this.visibleTurns().some((turn: ChatShareTurn) => turn.thinking.length > 0)) {
          Row() {
            Text('包含思考过程').fontSize(14).layoutWeight(1).fontColor($r('app.color.text_body'))
            Toggle({ type: ToggleType.Switch, isOn: this.thinking })
              .height(22).selectedColor($r('app.color.control_accent'))
              .accessibilityText('包含思考过程').onChange((value: boolean) => { this.thinking = value; this.refresh() })
          }.width('100%').height(38)
        }
        if (this.hasWideTables) {
          Row() {
            Text('显示表格全部列').fontSize(14).layoutWeight(1).fontColor($r('app.color.text_body'))
            Toggle({ type: ToggleType.Switch, isOn: this.showAllColumns })
              .height(22).selectedColor($r('app.color.control_accent'))
              .accessibilityText('显示表格全部列').onChange((value: boolean) => { this.showAllColumns = value; this.refresh() })
          }.width('100%').height(38)
        }
      }.width('100%')
    }.width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      // Reserve the title field, the panel padding, and the gap around the panel.
      .constraintSize({ maxHeight: Math.max(0, this.previewHeight - this.optionsLift() - 100) })
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(this.title.trim() ? '分享标题' : '添加标题').fontSize(14).fontColor($r('app.color.text_body')).flexShrink(0)
        Text(this.title.trim() || '选填').fontSize(13).fontColor($r('app.color.text_muted'))
          .layoutWeight(1).textAlign(TextAlign.End).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(12)
          .fontColor([$r('app.color.text_muted')]).rotate({ angle: -90 })
      }.width('100%')
    }.width('100%').height(36).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
      .accessibilityText(this.title.trim() ? '编辑分享标题' : '添加分享标题')
      .onClick(() => { this.editingTitle = true })
  }

  @Builder
  private RoundPicker() {
    Scroll() {
      Column() {
        ForEach(this.turns, (turn: ChatShareTurn) => {
          Row({ space: 12 }) {
            Checkbox().select(this.draft.includes(turn.id))
              .accessibilityText(turn.question.content || '图片提问')
              .onChange((checked: boolean) => {
                this.draft = checked ? [...this.draft, turn.id] : this.draft.filter((id: number) => id !== turn.id)
              })
            Column({ space: 4 }) {
              Text(turn.question.content || '图片提问').fontSize(15).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_title')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              ChatShareBadge({ label: chatShareStatus(turn.reply).label, tone: chatShareStatus(turn.reply).tone, dark: this.appDark })
              Text(turn.answer).fontSize(13).fontColor($r('app.color.text_muted'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%').padding({ top: 10, bottom: 10 })
          Divider().color($r('app.color.divider'))
        }, (turn: ChatShareTurn) => String(turn.id))
      }.width('100%')
    }.layoutWeight(1).width('100%').align(Alignment.Top)
    Text('已选 ' + this.draft.length + ' 轮').fontSize(13).fontColor($r('app.color.text_muted'))
      .width('100%').padding({ top: 8, bottom: 8 })
    Row({ space: 8 }) {
      Button('取消', { type: ButtonType.Normal }).attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.text_body'))).layoutWeight(1).onClick(() => { this.picking = false })
      Button('完成', { type: ButtonType.Normal }).attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text'))).layoutWeight(1).enabled(this.draft.length > 0)
        .onClick(() => { this.selected = this.draft; this.picking = false; this.refresh() })
    }.width('100%')
  }

  @Builder
  private SharePreview() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Scroll() {
        Column() {
          if (this.failed) {
            Button('重新生成预览').onClick(() => this.refresh())
          } else if (this.path) {
            Image(fileUri.getUriFromPath(this.path))
              .width(this.previewWidth).height(this.previewWidth / this.ratio)
              .objectFit(ImageFit.Contain).accessibilityText('分享图，点击全屏预览')
              .onClick(() => {
                if (this.options) this.closeOptions()
                else if (!this.pending) this.full = true
              })
          } else {
            LoadingProgress().width(32).height(32).color($r('app.color.control_accent'))
          }
        }.width('100%')
      }.width('100%').height('100%').align(Alignment.Top)
        .onAreaChange((_old: Area, area: Area) => {
          this.previewWidth = Math.max(1, Math.min(520, Number(area.width)))
          this.previewHeight = Number(area.height)
          this.previewBottom = Number(area.globalPosition.y) + this.previewHeight
        })
      if (this.options) {
        Column().width('100%').height('100%').backgroundColor($r('app.color.scrim')).opacity(0.52)
          .onClick(() => this.closeOptions())
          .transition(TransitionEffect.OPACITY.animation({ duration: 170, curve: Curve.EaseOut }))
        this.OptionsPanel()
      }
    }.layoutWeight(1).width('100%').clip(true)
    Row() {
      Button({ type: ButtonType.Normal }) {
        this.DisclosureLabel(this.selected.length + ' 轮问答', false)
      }.height(36).padding({ left: 3, right: 3 }).borderRadius(6).backgroundColor(Color.Transparent)
        .accessibilityText('选择问答，已选 ' + this.selected.length + ' 轮')
        .onClick(() => { this.closeOptions(); this.draft = [...this.selected]; this.picking = true })
      Blank()
      Button({ type: ButtonType.Normal }) {
        this.DisclosureLabel('图片选项', true)
      }.height(36).padding({ left: 3, right: 3 }).borderRadius(6).backgroundColor(Color.Transparent)
        .accessibilityText(this.options ? '收起图片选项' : '展开图片选项')
        .onClick(() => {
          if (this.options) this.closeOptions()
          else this.options = true
        })
    }.width('100%').padding({ top: 8, bottom: 8 })
    Row({ space: 8 }) {
      Button('保存图片', { type: ButtonType.Normal }).attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.text_body'))).layoutWeight(1)
        .enabled(!this.pending && !this.failed && !this.saving && this.path.length > 0)
        .onClick(() => { this.exportImage(false) })
      Button('分享图片', { type: ButtonType.Normal }).attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text'))).layoutWeight(1)
        .enabled(!this.pending && !this.failed && !this.saving && this.path.length > 0)
        .onClick(() => { this.exportImage(true) })
    }.width('100%')
  }

  @Builder
  private DisclosureLabel(label: string, tracksOptions: boolean) {
    Row({ space: 6 }) {
      Text(label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.control_accent'))
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(12).fontWeight(FontWeight.Medium)
        .fontColor([$r('app.color.control_accent')]).rotate({ angle: tracksOptions && this.options ? 180 : 0 })
    }.alignItems(VerticalAlign.Center)
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.scrim'))
        .opacity(this.presented ? 1 : 0).onClick(() => this.closeDialog())
      Column() {
        Row() {
          Text(this.picking ? '选择问答' : '分享为图片').fontSize(20).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          Button({ type: ButtonType.Circle }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(17).fontColor([$r('app.color.text_title')])
          }.width(36).height(36).backgroundColor($r('app.color.button_secondary_background'))
            .accessibilityText('关闭分享预览').onClick(() => this.closeDialog())
        }.width('100%').padding({ bottom: 10 })
        if (this.picking) this.RoundPicker()
        else this.SharePreview()
      }.width(Math.max(1, Math.min(680, this.widthVp - 32))).height(largeDialogHeight(this.widthVp, this.heightVp))
        .padding(16).borderRadius($r('app.float.dialog_radius')).backgroundColor($r('app.color.dialog'))
        .opacity(this.presented ? 1 : 0)
        .scale({ x: this.presented ? 1 : 0.985, y: this.presented ? 1 : 0.985 })
        .translate({ y: this.presented ? 0 : 10 })
        .onAppear(() => {
          this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => { this.presented = true })
        })
    }.width('100%').height('100%')
      .onAreaChange((_old: Area, area: Area) => { this.widthVp = Number(area.width); this.heightVp = Number(area.height) })
      .bindContentCover($$this.full, this.Preview, { modalTransition: ModalTransition.ALPHA })
  }
}
