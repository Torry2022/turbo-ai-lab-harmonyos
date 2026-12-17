import { DisplayFormula } from './DisplayFormula'
import { FormulaImage, mathRenderer } from '../services/MathRenderer'
import { CodeBlockText } from './CodeBlockText'
import { codeLanguageLabel, highlightCode } from '../utils/codeHighlight'
import { canShareChatReply } from '../utils/chatShare'
import { GenerationDetailsDialog } from './GenerationDetailsDialog'
import { generationDetailsText } from '../utils/generationDetails'
import { ChatDataService } from '../services/ChatDataService'
import fileUri from '@ohos.file.fileuri'
import { StreamingText } from './StreamingText'
import { EditQuestionConfirmDialog } from './EditQuestionConfirmDialog'
import { ActionButtonStyle, CompactActionStyle } from './ButtonStyles'
import { chatImageUris, ChatMessage } from '../models/ChatTypes'
import { MarkdownBlock, MarkdownSpan, parseInlineMarkdown, parseLightMarkdown } from '../utils/markdown'
import { CHAT_TABLE_SCROLL_PREFIX, fillTableWidth, tableColumnWidths, tableWidth } from '../utils/markdownTable'
import { parseAssistantText } from '../utils/thinking'
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit'
import { common } from '@kit.AbilityKit'
import { LengthMetrics, SelectionContainer, SelectionContainerAttribute, SelectionContainerController } from '@kit.ArkUI'
import { MessageSelectionPart, joinMessageSelection } from '../utils/messageSelection'
import { formatPerfMetrics } from '../utils/generationText'

const MESSAGE_AUTHOR_FONT_SIZE: number = 11

@Component
struct MessageBubbleHeader {
  @BuilderParam content: () => void
  private primaryHeight: number = 20
  private statusBelow: boolean = false

  onMeasureSize(_self: GeometryInfo, children: Measurable[], constraint: ConstraintSizeOptions): SizeResult {
    const width = Number(constraint.maxWidth)
    const measure = (child: Measurable, maxWidth: number): MeasureResult => {
      return child.measure({ minWidth: 0, maxWidth, minHeight: 0, maxHeight: constraint.maxHeight })
    }
    const actions = measure(children[1], width)
    const remaining = Math.max(0, width - actions.width - 8)
    const author = measure(children[0], remaining)
    const status = children.length > 2 ? measure(children[2], width) : undefined
    this.statusBelow = status !== undefined && author.width + 8 + status.width > remaining
    this.primaryHeight = Math.max(20, author.height, actions.height, this.statusBelow ? 0 : (status?.height ?? 0))
    return { width, height: this.primaryHeight + (status !== undefined && this.statusBelow ? status.height + 4 : 0) }
  }

  onPlaceChildren(self: GeometryInfo, children: Layoutable[]): void {
    const author = children[0].measureResult
    const actions = children[1].measureResult
    children[0].layout({ x: 0, y: (this.primaryHeight - author.height) / 2 })
    children[1].layout({ x: Math.max(0, self.width - actions.width), y: (this.primaryHeight - actions.height) / 2 })
    if (children.length > 2) {
      const status = children[2].measureResult
      children[2].layout(this.statusBelow ? { x: 0, y: this.primaryHeight + 4 } :
        { x: author.width + 8, y: (this.primaryHeight - status.height) / 2 })
    }
  }

  build() {
    this.content()
  }
}

@Component
export struct MessageBubble {
  @Prop message: ChatMessage = {
    id: 0,
    role: 'assistant',
    content: '',
    imageUri: '',
    time: '',
    includeInContext: false,
    thinkingExpanded: false
  }
  onPreviewImage: (uri: string) => void = (_uri: string) => {}
  onToggleThinking: (messageId: number) => void = (_messageId: number) => {}
  onAnswerSelection: () => void = () => {}
  @Prop canSelectVersion: boolean = false
  @Prop availableHeight: number = 560
  onSelectVersion: (index: number) => void = (_index: number) => {}
  @Prop canRegenerate: boolean = false
  @Prop canEdit: boolean = false
  @Prop canBranch: boolean = false
  onBranch: () => void = () => {}
  onShareImage: () => void = () => {}
  @State private failedImageUris: string[] = []
  @State private editing: boolean = false
  @State private editText: string = ''
  private editController: TextAreaController = new TextAreaController()
  @Prop confirmEdit: boolean = false
  onEdit: (text: string, skipConfirmation: boolean) => Promise<boolean> = async (_text: string, _skip: boolean) => false
  private editDialog: CustomDialogController = new CustomDialogController({
    builder: EditQuestionConfirmDialog({
      onCancel: (): void => { this.editDialog.close() },
      onConfirm: (skip: boolean) => {
        this.editDialog.close()
        this.submitEdit(skip)
      }
    }),
    alignment: DialogAlignment.Center,
    customStyle: true,
    autoCancel: true,
    maskColor: $r('app.color.scrim')
  })
  private detailsDialog: CustomDialogController = new CustomDialogController({
    builder: GenerationDetailsDialog({ message: this.message, availableHeight: this.availableHeight,
      onClose: (): void => { this.detailsDialog.close() }, onExport: (): void => { this.exportRun() },
      onCopy: (): void => { this.copyRun() } }),
    alignment: DialogAlignment.Center, customStyle: true, autoCancel: true,
    maskColor: $r('app.color.scrim')
  })

  private async copyRun(): Promise<void> {
    try {
      if (await this.copyText(generationDetailsText(this.message))) this.showLinkToast('运行记录已复制')
    } catch (_) { this.showLinkToast('复制失败，请重试') }
  }

  private async exportRun(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      if (await new ChatDataService().exportGeneration(context, this.message)) this.showLinkToast('运行记录已导出')
    } catch (_) { this.showLinkToast('导出失败，请重试') }
  }

  @Prop highlighted: boolean = false
  onRegenerate: () => void = () => {}
  @State private modelNamePopup: string = ''
  private authorWidth: number = 0
  private modelNameTouchStartedAt: number = -1
  private modelNameOutsideDismissedAt: number = -1
  @State private selectionSnapshot: string = ''
  @State private tableViewportWidth: number = 0
  @State private tableFormulaRevision: number = 0
  private measuredTableWidths: WeakMap<MarkdownBlock, number[]> = new WeakMap()
  private answerSelection: Map<string, MessageSelectionPart> = new Map()
  private selectionController: SelectionContainerController | undefined = undefined
  @StorageLink('chatMouseInput') private mouseInput: boolean = false
  @StorageProp('darkAppearance') private darkAppearance: boolean = false
  @State private hovered: boolean = false
  @State private actionsFocused: boolean = false
  @State private copied: boolean = false
  private copiedTimer: number = -1

  aboutToAppear(): void {
    if (deviceInfo.apiAvailable('26.0.0')) {
      this.selectionController = new SelectionContainerController()
    }
  }

  private async submitEdit(skipConfirmation: boolean): Promise<void> {
    if (await this.onEdit(this.editText.trim(), skipConfirmation)) {
      this.editController.stopEditing()
      this.editing = false
      this.editText = ''
    }
  }

  aboutToDisappear(): void {
    this.editDialog.close()
    this.detailsDialog.close()
    if (this.copiedTimer >= 0) clearTimeout(this.copiedTimer)
  }

  private inlinePlainText(text: string): string {
    return parseInlineMarkdown(text).map((span: MarkdownSpan) => span.text).join('')
  }

  private updateAnswerSelection(text: string, start: number, end: number,
    block: number, row: number = 0, column: number = 0, kind: string = 'text', nativeText?: string): void {
    if (!deviceInfo.apiAvailable('26.0.0')) return
    const key = `${block}:${row}:${column}`
    if (start < 0 || end <= start) {
      this.answerSelection.delete(key)
    } else {
      this.answerSelection.set(key, { block, row, column, kind, text: text.substring(start, end), nativeText })
    }
  }

  private clearAnswerSelection(): void {
    this.selectionController?.clearTextSelection()
    this.answerSelection.clear()
    this.selectionSnapshot = ''
  }

  private async copyText(text: string): Promise<boolean> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
      this.clearAnswerSelection()
      return true
    } catch (_) {
      this.showLinkToast('复制失败，请重试')
      return false
    }
  }

  private copySelectedAnswer(nativeText: string): boolean {
    const text = joinMessageSelection(Array.from(this.answerSelection.values()), nativeText)
    if (text === nativeText) return true
    this.copyText(text)
    return false
  }

  private async copyMessage(): Promise<void> {
    if (await this.copyText(this.answerText())) {
      this.copied = true
      if (this.copiedTimer >= 0) clearTimeout(this.copiedTimer)
      this.copiedTimer = setTimeout(() => {
        this.copied = false
        this.copiedTimer = -1
      }, 1500)
    }
  }

  private showActions(): boolean {
    return this.message.role !== 'user' || !this.mouseInput || this.hovered || this.actionsFocused
  }

  @Styles
  private actionFrame() {
    .width(20).height(20).padding(0)
    .responseRegion({ x: -6, y: -10, width: 32, height: 40 })
    .borderRadius($r('app.float.button_radius'))
    .backgroundColor(Color.Transparent)
    .hoverEffect(HoverEffect.Auto)
  }

  @Builder
  private MessageAction(icon: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Image(label === '复制' && this.copied ? $r('app.media.icon_message_check') : icon)
        .width(16).height(label === '新建分支' ? 14.5 : 16).objectFit(ImageFit.Fill)
        .fillColor(this.message.role === 'user' ?
          $r('app.color.chat_user_meta') : $r('app.color.text_muted'))
    }
    .id(`message-${this.message.id}-${label}`)
    .actionFrame()
    .accessibilityText(label)
    .bindTips(label, { enableArrow: false })
    .onFocus(() => { this.actionsFocused = true })
    .onBlur(() => { this.actionsFocused = false })
    .onClick(action)
  }

  private answerMenu(): MenuElement[] {
    const items: MenuElement[] = []
    if (canShareChatReply(this.message)) {
      items.push({ value: '分享为图片', action: () => { this.clearAnswerSelection(); this.onShareImage() } })
    }
    if (this.message.perfMetrics !== undefined) {
      items.push({ value: '运行详情', action: () => this.detailsDialog.open() })
    }
    return items
  }

  @Builder
  private MessageActions() {
    Row({ space: 12 }) {
      if (this.message.role === 'assistant' && (this.message.answerVersions?.length ?? 0) > 1) {
        this.AnswerVersions()
      }
      if (this.answerText().length > 0) {
        this.MessageAction($r('app.media.icon_message_copy'), '复制', () => { this.copyMessage() })
      }
      if (this.canEdit) {
        this.MessageAction($r('app.media.icon_message_edit'), '编辑', () => {
          this.clearAnswerSelection()
          this.editText = this.message.content
          this.editing = true
          this.onAnswerSelection()
        })
      }
      if (this.canRegenerate) {
        this.MessageAction($r('app.media.icon_message_regenerate'), '重新生成', () => {
          this.clearAnswerSelection()
          this.onRegenerate()
        })
      }
      if (this.canBranch) {
        this.MessageAction($r('app.media.icon_message_branch'), '新建分支', () => {
          this.clearAnswerSelection()
          this.onBranch()
        })
      }
      if (canShareChatReply(this.message) || (this.message.role === 'assistant' &&
        this.message.perfMetrics !== undefined && this.message.generationState !== 'generating')) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 2.6 }) {
            ForEach([0, 1, 2], (_dot: number) => {
              Column().width(2.5).height(2.5).borderRadius(2).backgroundColor($r('app.color.text_muted'))
            }, (dot: number) => String(dot))
          }.width(16).height(16).justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
        }
        .actionFrame().accessibilityText('更多操作')
        .bindTips('更多操作', { enableArrow: false })
        .bindMenu(this.answerMenu())
      }
    }
    .height(20).flexShrink(0)
    .alignItems(VerticalAlign.Center)
    // Reserve the header actions so hover and keyboard focus never move the text.
    .opacity(this.showActions() ? 1 : 0)
    .hitTestBehavior(this.showActions() ? HitTestMode.Default : HitTestMode.None)
  }

  @Builder
  private VersionButton(forward: boolean) {
    Button({ type: ButtonType.Normal }) {
      Image($r('app.media.icon_message_previous'))
        .width(16).height(16).fillColor($r('app.color.text_muted'))
        .rotate({ angle: forward ? 180 : 0 })
    }
    .id(`message-${this.message.id}-version-${forward ? 'next' : 'previous'}`)
    .actionFrame()
    .enabled(this.canSelectVersion && (forward ?
      (this.message.answerVersionIndex ?? 0) < (this.message.answerVersions?.length ?? 1) - 1 :
      (this.message.answerVersionIndex ?? 0) > 0))
    .accessibilityText(forward ? '下一个回答' : '上一个回答')
    .bindTips(forward ? '下一个回答' : '上一个回答', { enableArrow: false })
    .onClick(() => {
      this.clearAnswerSelection()
      this.copied = false
      this.onAnswerSelection()
      this.onSelectVersion((this.message.answerVersionIndex ?? 0) + (forward ? 1 : -1))
    })
  }

  @Builder
  private AnswerVersions() {
    Row({ space: 2 }) {
      this.VersionButton(false)
      Text(`${(this.message.answerVersionIndex ?? 0) + 1} / ${this.message.answerVersions?.length ?? 1}`)
        .fontSize(11).fontColor($r('app.color.text_muted'))
        .textAlign(TextAlign.Center).constraintSize({ minWidth: 28 })
        .accessibilityText(`第 ${(this.message.answerVersionIndex ?? 0) + 1} 个回答，共 ${this.message.answerVersions?.length ?? 1} 个`)
      this.VersionButton(true)
    }
    .height(20).flexShrink(0).alignItems(VerticalAlign.Center)
  }

  @Builder
  private GenerationStatusTag(text: string, detail: string, color: ResourceColor, background: ResourceColor) {
    Text(text)
      .fontSize(11).fontColor(color)
      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
      .backgroundColor(background).borderRadius(4)
      .bindTips(detail, { enableArrow: false })
      .accessibilityText(detail)
  }

  @Builder
  private GenerationStatus() {
    if (this.message.generationState === 'stopped') {
      this.GenerationStatusTag('已停止生成', '已停止生成',
        $r('app.color.text_muted'), $r('app.color.button_secondary_background'))
    } else if (this.message.generationState === 'interrupted') {
      this.GenerationStatusTag('生成已中断', '生成已中断',
        $r('app.color.tag_amber_text'), $r('app.color.tag_amber_background'))
    } else if (this.message.stopReason === 'max_tokens') {
      this.GenerationStatusTag('达到输出上限', '已达到输出上限，回答可能未完成',
        $r('app.color.tag_amber_text'), $r('app.color.tag_amber_background'))
    } else if (this.message.stopReason === 'timeout') {
      this.GenerationStatusTag('生成超时', '生成超时，回答可能未完成',
        $r('app.color.tag_amber_text'), $r('app.color.tag_amber_background'))
    } else if (this.message.generationState === 'failed') {
      this.GenerationStatusTag('生成失败', this.answerText().length > 0 ? '生成失败，已保留以上内容' : '生成失败',
        $r('app.color.status_error'), $r('app.color.button_danger_background'))
    }
  }

  private hasThinking(): boolean {
    return parseAssistantText(this.message.content, this.message.generationState === 'generating').hasThinking
  }

  private thinkingText(): string {
    return parseAssistantText(this.message.content, this.message.generationState === 'generating').thinking
  }

  private answerText(): string {
    if (this.message.role !== 'assistant') {
      return this.message.content
    }
    return parseAssistantText(this.message.content, this.message.generationState === 'generating').answer
  }

  private thinkingStatus(): string {
    const state = this.message.generationState
    const parts = parseAssistantText(this.message.content, state === 'generating')
    if (parts.answer.length > 0 && !this.message.thinkingExpanded) return '已折叠'
    if (parts.thinkingClosed) return '已完成'
    if (state === 'generating') return '思考中'
    return state === 'stopped' ? '已停止' : '未完成'
  }

  private showLinkToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 1800, bottom: 80 })
    } catch (_) {
    }
  }

  private confirmOpenLink(link: string): void {
    const url = link.trim()
    const promptAction = this.getUIContext().getPromptAction()
    if (!/^https?:\/\//i.test(url)) {
      this.showLinkToast('仅支持打开 HTTP/HTTPS 链接')
      return
    }
    promptAction.showDialog({
      title: '使用系统浏览器打开？',
      message: url,
      buttons: [
        { text: '取消', color: $r('app.color.text_muted') },
        { text: '打开', color: $r('app.color.link_markdown'), primary: true }
      ]
    }).then((result) => {
      if (result.index !== 1) {
        return
      }
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      context.openLink(url).catch(() => {
        this.showLinkToast('无法打开该链接')
      })
    }).catch(() => {
    })
  }

  @Builder
  private MarkdownLine(color: ResourceColor = $r('app.color.text_body'),
    blockIndex: number = 0, rowIndex: number = 0, columnIndex: number = 0, kind: string = 'text') {
    StreamingText({
      text: this.markdownLineText(blockIndex, rowIndex, columnIndex, kind),
      color,
      inlineCode: true,
      streaming: this.message.generationState === 'generating' && this.selectionSnapshot.length === 0 && kind !== 'table',
      onOpenLink: (url: string) => this.confirmOpenLink(url),
      onSelectionChange: (start: number, end: number, nativeText?: string) => {
        this.updateAnswerSelection(this.inlinePlainText(this.markdownLineText(blockIndex, rowIndex, columnIndex, kind)),
          start, end, blockIndex, rowIndex, columnIndex, kind, nativeText)
      }
    })
  }

  @Builder
  private MarkdownBlock(blockIndex: number) {
    if (this.markdownBlock(blockIndex).type === 'heading') {
      StreamingText({
        text: this.markdownBlock(blockIndex).text,
        bold: true,
        color: $r('app.color.text_title'),
        textSize: 15,
        textLineHeight: 22,
        streaming: this.message.generationState === 'generating' && this.selectionSnapshot.length === 0,
        onOpenLink: (url: string) => this.confirmOpenLink(url),
        onSelectionChange: (start: number, end: number, nativeText?: string) => {
          this.updateAnswerSelection(this.inlinePlainText(this.markdownBlock(blockIndex).text), start, end, blockIndex, 0, 0, 'text', nativeText)
        }
      })
    } else if (this.markdownBlock(blockIndex).type === 'math') {
      DisplayFormula({ source: this.markdownBlock(blockIndex).text })
    } else if (this.markdownBlock(blockIndex).type === 'code') {
      Stack({ alignContent: Alignment.TopEnd }) {
        CodeBlockText({
          text: this.codeText(blockIndex),
          runs: highlightCode(this.codeText(blockIndex), this.markdownBlock(blockIndex).language,
            this.markdownBlock(blockIndex).codeClosed === true),
          dark: this.darkAppearance,
          selectable: true,
          onSelectionChange: (start: number, end: number, nativeText?: string) => {
            this.updateAnswerSelection(this.codeText(blockIndex), start, end, blockIndex)
          }
        })
          .width('100%')
          .padding({ top: 44, bottom: 8, left: 8, right: 8 })
          .backgroundColor($r('app.color.code_background'))
          .borderRadius($r('app.float.card_radius'))
        Row() {
          if (this.markdownBlock(blockIndex).language) {
            Text(codeLanguageLabel(this.markdownBlock(blockIndex).language))
              .fontSize(12).fontColor($r('app.color.text_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          }
          Blank()
          Button('复制').attributeModifier(new CompactActionStyle())
            .padding({ left: 8, right: 8 }).flexShrink(0)
            .onClick(() => this.copyText(this.codeText(blockIndex)))
        }.width('100%').padding({ left: 8, right: 4 }).margin({ top: 9 })
      }
      .width('100%')
    } else if (this.markdownBlock(blockIndex).type === 'blockquote') {
      Row() {
        this.MarkdownLine($r('app.color.text_secondary'), blockIndex)
      }
      .width('100%')
      .padding({ left: 11, top: 4, bottom: 4 })
      .border({ width: { left: 3 }, color: $r('app.color.quote_border') })
      .backgroundColor($r('app.color.quote_background'))
      .borderRadius(4)
    } else if (this.markdownBlock(blockIndex).type === 'table') {
      this.MarkdownTable(blockIndex)
    } else if (this.markdownBlock(blockIndex).type === 'horizontal-rule') {
      Divider()
        .strokeWidth(1)
        .color($r('app.color.divider'))
    } else if (this.markdownBlock(blockIndex).type === 'ordered-list' || this.markdownBlock(blockIndex).type === 'unordered-list') {
      Column({ space: 4 }) {
        ForEach(this.markdownBlock(blockIndex).items, (item: string, itemIndex: number) => {
          Row({ space: 6 }) {
            Text(this.markdownBlock(blockIndex).type === 'ordered-list' ? `${(this.markdownBlock(blockIndex).startNumber ?? 1) + itemIndex}.` : '•')
              .onTextSelectionChange((start: number, end: number) => {
                this.updateAnswerSelection(this.markdownBlock(blockIndex).type === 'ordered-list' ? `${(this.markdownBlock(blockIndex).startNumber ?? 1) + itemIndex}.` : '•',
                  start, end, blockIndex, itemIndex, 0, 'list')
              })
              .width(20)
              .fontSize(15)
              .lineHeight(22)
              .fontColor($r('app.color.text_note'))
              .textAlign(TextAlign.End)
            StreamingText({
              text: this.markdownBlock(blockIndex).items[itemIndex],
              textSize: 15,
              textLineHeight: 22,
              streaming: this.message.generationState === 'generating' && this.selectionSnapshot.length === 0,
              onOpenLink: (url: string) => this.confirmOpenLink(url),
              onSelectionChange: (start: number, end: number, nativeText?: string) => {
                this.updateAnswerSelection(this.inlinePlainText(this.markdownBlock(blockIndex).items[itemIndex]),
                  start, end, blockIndex, itemIndex, 1, 'list', nativeText)
              }
            }).layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (_item: string, itemIndex: number) => `${blockIndex}-${itemIndex}`)
      }
      .width('100%')
    } else {
      this.MarkdownLine($r('app.color.text_body'), blockIndex)
    }
  }

  private chatTableWidths(blockIndex: number, viewport: number, _formulaRevision: number): number[] {
    const block = this.markdownBlock(blockIndex)
    let widths = this.measuredTableWidths.get(block)
    if (!widths) {
      const context = this.getUIContext()
      const measure = context.getMeasureUtils()
      widths = tableColumnWidths(block, (text: string, _header: boolean): number => {
        return parseInlineMarkdown(text, false).reduce((total: number, span: MarkdownSpan): number => {
          return total + context.px2vp(measure.measureText({ textContent: span.text, fontSize: span.code ? 13 : 14,
            fontFamily: span.code ? 'monospace' : 'HarmonyOS Sans', fontWeight: span.bold ? FontWeight.Bold : FontWeight.Normal,
            fontStyle: span.italic ? FontStyle.Italic : FontStyle.Normal }))
        }, 0)
      }, 8, 44, 240)
      this.measuredTableWidths.set(block, widths)
      // Plain text may wrap at the normal column cap; an ImageSpan is indivisible.
      // Expand only columns whose actual formula image needs more room.
      for (const row of [block.headers ?? [], ...(block.rows ?? [])]) {
        row.forEach((cell: string, column: number) => {
          for (const span of parseInlineMarkdown(cell)) {
            if (span.math === undefined) continue
            mathRenderer.render(span.math, span.mathDisplay === true, 14, span.mathDisplay ? 224 : 0, '#292929')
              .then((image: FormulaImage) => {
                const current = this.measuredTableWidths.get(block)
                const required = Math.ceil(image.width) + 18
                if (image.error || !current || required <= current[column]) return
                const next = current.slice()
                next[column] = required
                this.measuredTableWidths.set(block, next)
                this.tableFormulaRevision++
              })
          }
        })
      }
    }
    return fillTableWidth(widths, viewport)
  }

  @Builder
  private MarkdownTable(blockIndex: number) {
    Column() {
      Scroll() {
        Column({ space: 0 }) {
          if (this.markdownBlock(blockIndex).headers !== undefined) {
            Row() {
              ForEach(this.markdownBlock(blockIndex).headers, (h: string, hi: number) => {
                Column() {
                  this.MarkdownLine($r('app.color.text_title'), blockIndex, 0, hi, 'table')
                }
                .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                .width(this.chatTableWidths(blockIndex, this.tableViewportWidth, this.tableFormulaRevision)[hi])
              }, (_h: string, hi: number) => `h-${blockIndex}-${hi}`)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .backgroundColor($r('app.color.table_header'))
            .border({ width: { bottom: 0.75 }, color: $r('app.color.divider') })
          }
          if (this.markdownBlock(blockIndex).rows !== undefined) {
            ForEach(this.markdownBlock(blockIndex).rows, (row: string[], ri: number) => {
              Row() {
                ForEach(row, (cell: string, ci: number) => {
                  Column() {
                    this.MarkdownLine($r('app.color.code_text'), blockIndex, ri + 1, ci, 'table')
                  }
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .width(this.chatTableWidths(blockIndex, this.tableViewportWidth, this.tableFormulaRevision)[ci])
                }, (_cell: string, ci: number) => `c-${blockIndex}-${ri}-${ci}`)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .backgroundColor(ri % 2 === 0 ? $r('app.color.card') : $r('app.color.chat_assistant'))
              .border({ width: { bottom: ri + 1 < (this.markdownBlock(blockIndex).rows?.length ?? 0) ? 0.75 : 0 },
                color: $r('app.color.divider') })
            }, (_row: string[], ri: number) => `r-${blockIndex}-${ri}`)
          }
        }
        .width(tableWidth(this.chatTableWidths(blockIndex, this.tableViewportWidth, this.tableFormulaRevision)))
        .border({ width: 1, color: $r('app.color.divider') })
        .borderRadius(6)
        .clip(true)
      }
      .width('100%')
      .align(Alignment.TopStart)
      .scrollable(ScrollDirection.Horizontal)
      .id(`${CHAT_TABLE_SCROLL_PREFIX}${this.message.id}-${blockIndex}`)
      .scrollBar(BarState.Auto)
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(24) })
      .onAreaChange((_oldArea: Area, area: Area) => {
        const width = Number(area.width)
        if (width > 0 && width !== this.tableViewportWidth) this.tableViewportWidth = width
      })
    }
    .width('100%')
    .clip(true)
  }

  private answerBlocks(): MarkdownBlock[] {
    return parseLightMarkdown(this.selectionSnapshot || this.answerText() || '...', this.message.generationState === 'generating')
  }

  @Builder
  private MarkdownContent() {
    Column({ space: 8 }) {
      ForEach(this.answerBlocks(), (block: MarkdownBlock, blockIndex: number) => {
        this.MarkdownBlock(blockIndex)
      }, (block: MarkdownBlock, blockIndex: number) => `${blockIndex}:${block.type}`)
    }
    .width('100%')
  }

  private markdownBlock(blockIndex: number): MarkdownBlock {
    return this.answerBlocks()[blockIndex] ??
      { type: 'paragraph', text: '', items: [], language: '' }
  }

  private markdownLineText(blockIndex: number, rowIndex: number, columnIndex: number, kind: string): string {
    const block = this.markdownBlock(blockIndex)
    if (kind === 'table') {
      return rowIndex === 0 ? block.headers?.[columnIndex] ?? '' : block.rows?.[rowIndex - 1]?.[columnIndex] ?? ''
    }
    return block.text
  }

  private codeText(blockIndex: number): string {
    return this.markdownBlock(blockIndex)?.text ?? ''
  }

  @Builder
  private SelectableAnswer() {
    if (deviceInfo.apiAvailable('26.0.0')) {
      SelectionContainer({ controller: this.selectionController }) {
        this.MarkdownContent()
      }
      .copyOption(CopyOptions.LocalDevice)
      .onTextSelectionChange((texts: string[]) => {
        if (texts.length > 0) {
          if (this.selectionSnapshot.length === 0) {
            this.onAnswerSelection()
            this.selectionSnapshot = this.answerText()
          }
        } else {
          this.answerSelection.clear()
          this.selectionSnapshot = ''
        }
      })
      .onWillCopy((text: string) => this.copySelectedAnswer(text))
      .onCopy(() => this.clearAnswerSelection())
      .width('100%')
    } else {
      this.MarkdownContent()
    }
  }

  @Builder
  private ThinkingBlock() {
    Column({ space: 6 }) {
      Row() {
        Text('深度思考')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_thinking'))
          .layoutWeight(1)
        Text(this.thinkingStatus())
          .fontSize(11)
          .fontColor($r('app.color.text_thinking_meta'))
      }
      .width('100%')
      .onClick(() => {
        if (this.answerText().length > 0) {
          this.onToggleThinking(this.message.id)
        }
      })

      if (this.message.thinkingExpanded || this.answerText().length === 0) {
        StreamingText({
          text: this.thinkingText().length > 0 ? this.thinkingText() : '...',
          inlineMarkdown: false,
          textSize: 13,
          textLineHeight: 20,
          color: $r('app.color.text_thinking_body'),
          streaming: this.message.generationState === 'generating' && this.selectionSnapshot.length === 0
        })
      }
    }
    .width('100%')
    .padding(8)
    .backgroundColor($r('app.color.thinking_background'))
    .borderRadius(8)
  }

  private modelNameIsClipped(name: string): boolean {
    if (this.authorWidth <= 0) return false
    const context = this.getUIContext()
    const fullWidth = context.getMeasureUtils().measureText({ textContent: name, fontSize: MESSAGE_AUTHOR_FONT_SIZE })
    return fullWidth > context.vp2px(this.authorWidth) + 1
  }

  private updateAuthorWidth(width: number): void {
    this.authorWidth = width
    if (this.modelNamePopup.length === 0) return
    // Apply popup state after ArkUI finishes the current layout.
    setTimeout(() => {
      if (this.modelNamePopup.length > 0 && !this.modelNameIsClipped(this.modelNamePopup)) this.modelNamePopup = ''
    }, 0)
  }

  private toggleModelNamePopup(): void {
    const touchStartedAt = this.modelNameTouchStartedAt
    this.modelNameTouchStartedAt = -1
    const name = this.message.modelName
    if (this.message.role !== 'assistant' || !name?.trim().length) return
    // ArkUI can dismiss the popup on pointer down, before delivering the anchor click.
    const activationStartedAt = touchStartedAt < 0 ? Date.now() : touchStartedAt
    const dismissedByThisTap = Math.abs(activationStartedAt - this.modelNameOutsideDismissedAt) <= 60
    if (this.modelNamePopup.length > 0 || dismissedByThisTap) {
      this.modelNamePopup = ''
      return
    }
    if (this.modelNameIsClipped(name)) this.modelNamePopup = name
  }

  @Builder
  private HeaderContent() {
    Text(this.message.role === 'user' ? '你' :
      (this.message.modelName?.trim().length ? this.message.modelName : '助手'))
      .fontSize(MESSAGE_AUTHOR_FONT_SIZE)
      .fontColor(this.message.role === 'user' ? $r('app.color.chat_user_meta') : $r('app.color.text_assistant_meta'))
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .onSizeChange((_old: SizeResult, size: SizeResult) => this.updateAuthorWidth(size.width))
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) this.modelNameTouchStartedAt = Date.now()
        else if (event.type === TouchType.Cancel) this.modelNameTouchStartedAt = -1
      })
      .onClick(() => this.toggleModelNamePopup())
      .bindPopup(this.modelNamePopup.length > 0 && this.modelNamePopup === this.message.modelName, {
        message: this.modelNamePopup,
        placement: Placement.Top,
        mask: false,
        autoCancel: true,
        onWillDismiss: (event: DismissPopupAction) => {
          if (event.reason === DismissReason.TOUCH_OUTSIDE) this.modelNameOutsideDismissedAt = Date.now()
          event.dismiss()
        },
        onStateChange: (event) => { if (!event.isVisible) this.modelNamePopup = '' }
      })
    Row() {
      if (this.message.kind !== 'notice' &&
        (this.answerText().length > 0 || this.canEdit || this.canRegenerate ||
          (this.message.answerVersions?.length ?? 0) > 1)) {
        this.MessageActions()
      }
      Text(this.message.time)
        .fontSize(11)
        .fontColor(this.message.role === 'user' ? $r('app.color.chat_user_time') : $r('app.color.text_caption'))
        .margin({ left: 16 }).flexShrink(0)
    }.alignItems(VerticalAlign.Center)
    if (this.message.role === 'assistant') {
      this.GenerationStatus()
    }
  }

  build() {
    Row() {
      if (this.message.role === 'user') {
        Blank()
      }
      Column({ space: 2 }) {
        Column({ space: this.editing ? 6 : 4 }) {
          if (!this.editing) {
            MessageBubbleHeader({ content: (): void => { this.HeaderContent() } }).width('100%')
          }
          if (this.message.imageUnavailable) {
            Text('有图片未能保存').fontSize(11).fontColor($r('app.color.text_muted'))
          } else if (chatImageUris(this.message).length > 0) {
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(chatImageUris(this.message), (uri: string, index: number) => {
                if (this.failedImageUris.includes(uri)) {
                  Text(`第 ${index + 1} 张图片暂时无法打开`).fontSize(11).fontColor($r('app.color.text_muted'))
                } else {
                  Image(uri.startsWith('/') ? fileUri.getUriFromPath(uri) : uri)
                    .width(chatImageUris(this.message).length > 1 ? '46%' : 132)
                    .constraintSize({ maxWidth: 132 }).height(88).objectFit(ImageFit.Cover).borderRadius(8)
                    .margin({ right: 6, bottom: 6 })
                    .accessibilityText(`预览第 ${index + 1} 张消息图片`)
                    .id(index === 0 ? `message-${this.message.id}-image` : `message-${this.message.id}-image-${index + 1}`)
                    .onError(() => { this.failedImageUris = this.failedImageUris.concat(uri) })
                    .onClick(() => this.onPreviewImage(uri.startsWith('/') ? fileUri.getUriFromPath(uri) : uri))
                }
              }, (uri: string, index: number) => `${index}-${uri}`)
            }.width('100%')
          }
          if (this.message.role === 'assistant' && this.hasThinking()) {
            this.ThinkingBlock()
          }
          if (this.answerText().length > 0 || !this.hasThinking()) {
            if (this.message.role === 'assistant') {
              if (this.answerText().length === 0 && this.message.generationState !== 'generating') {
                Text('尚未生成回答').fontSize(14).fontColor($r('app.color.text_muted')).width('100%')
              } else {
                this.SelectableAnswer()
              }
            } else if (this.editing) {
              TextArea({ text: this.editText, controller: this.editController })
                .id(`edit-question-${this.message.id}`)
                .onAppear(() => {
                  this.getUIContext().getFocusController().requestFocus(`edit-question-${this.message.id}`)
                })
                .height('auto')
                .minLines(2)
                .width('100%')
                .constraintSize({ minHeight: 44, maxHeight: 240 })
                .fontSize(15)
                .lineHeight(22)
                .fontColor($r('app.color.input_text'))
                .caretColor($r('app.color.control_accent'))
                .backgroundColor(Color.Transparent)
                .border({ width: 0 })
                .borderRadius(0)
                .padding(0)
                .onChange((value: string) => { this.editText = value })
              Row({ space: 8 }) {
                Blank()
                Button('取消', { type: ButtonType.Normal })
                  .attributeModifier(new ActionButtonStyle(Color.Transparent, $r('app.color.button_secondary_text')))
                  .height(32).width(64).fontSize(13)
                  .border({ width: 1, color: $r('app.color.text_muted'), radius: $r('app.float.button_radius') })
                  .onClick(() => {
                    this.editController.stopEditing()
                    this.editing = false
                    this.editText = ''
                  })
                Button('发送', { type: ButtonType.Normal })
                  .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
                  .height(32).width(64).fontSize(13)
                  .enabled(this.canEdit && this.editText.trim().length > 0)
                  .onClick(() => {
                    if (this.confirmEdit) this.editDialog.open()
                    else this.submitEdit(false)
                  })
              }.width('100%').margin({ top: 4 })
            } else {
              Text(this.answerText().length > 0 ? this.answerText() : '...')
                .copyOption(CopyOptions.LocalDevice)
                .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
                .width('100%')
                .fontSize(15)
                .lineHeight(22)
                .textAlign(TextAlign.Start)
                .fontColor($r('app.color.chat_user_text'))
            }
          }
          if (this.message.role === 'assistant' && this.message.perfMetrics !== undefined &&
            this.message.stopReason !== 'user_stop') {
            Text(formatPerfMetrics(this.message.perfMetrics))
              .fontSize(10)
              .fontColor($r('app.color.text_stats'))
              .textAlign(TextAlign.Center)
              .width('100%')
          }
        }
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor(this.editing ? $r('app.color.input_background') :
          (this.message.role === 'user' ? $r('app.color.chat_user') : $r('app.color.chat_assistant')))
        .borderRadius(8)
        .border({ width: this.highlighted || this.editing ? 1 : 0, color: $r('app.color.control_accent') })
        .width('100%')
      }
      .width(this.editing ? '100%' : (this.message.role === 'user' ? '84%' : '94%'))
      .constraintSize({ maxWidth: this.editing ? 900 : (this.message.role === 'user' ? 720 : 880) })
      .onHover((hover: boolean, event: HoverEvent) => {
        this.hovered = hover
        if (hover && event.source === SourceType.Mouse) this.mouseInput = true
      })
      if (this.message.role !== 'user') {
        Blank()
      }
    }
    .width('100%')
  }
}
