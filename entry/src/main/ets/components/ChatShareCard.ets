import { chatImageUris } from '../models/ChatTypes'
import { DisplayFormula } from './DisplayFormula'
import { CodeBlockText } from './CodeBlockText'
import { codeLanguageLabel } from '../utils/codeHighlight'
import fileUri from '@ohos.file.fileuri'
import { StreamingText } from './StreamingText'
import { CHAT_SHARE_CONTENT_WIDTH, CHAT_SHARE_PANEL_WIDTH,
  CHAT_SHARE_TABLE_CELL_PADDING, CHAT_SHARE_TABLE_FONT_SIZE, ChatSharePiece, ChatShareTurn, chatShareStatus } from '../utils/chatShare'
import { MarkdownBlock } from '../utils/markdown'
import { MarkdownTableSection } from '../utils/markdownTable'
import { formatPerfMetrics } from '../utils/generationText'

@Component
export struct ChatShareBadge {
  @Prop label: string = ''
  @Prop tone: string = ''
  @Prop dark: boolean = false

  build() {
    if (this.label.length > 0) {
      Text(this.label).fontSize(11)
        .fontColor(this.tone === 'warning' ? (this.dark ? '#F2B35D' : '#825514') :
          this.tone === 'error' ? (this.dark ? '#FF9E9E' : '#C92A32') : (this.dark ? '#A5BAD0' : '#666666'))
        .backgroundColor(this.tone === 'warning' ? (this.dark ? '#3A2A14' : '#FFF0D4') :
          this.tone === 'error' ? (this.dark ? '#4A2830' : '#FBEAEA') : (this.dark ? '#26384D' : '#E7E7E7'))
        .padding({ left: 7, right: 7, top: 2, bottom: 2 }).borderRadius(4)
    }
  }
}

@Component
export struct ChatShareCard {
  @Prop turns: ChatShareTurn[] = []
  @Prop contentWidth: number = CHAT_SHARE_CONTENT_WIDTH
  @Prop title: string = ''
  @Prop metrics: boolean = false
  @Prop dark: boolean = false
  @Prop piece: ChatSharePiece = { kind: 'top', index: 0 }

  private ink(): string { return this.dark ? '#EAF4FF' : '#292929' }
  private muted(): string { return this.dark ? '#A5B8CC' : '#58677A' }
  private rule(): string { return this.dark ? '#314256' : '#DEE5ED' }
  private accent(): string { return this.dark ? '#89B6FF' : '#3268D6' }
  private inset(): string { return this.dark ? '#172838' : '#F0F3F7' }

  private sharedModel(): boolean {
    return this.turns.length > 0 && this.turns.every((turn: ChatShareTurn) => turn.model === this.turns[0].model)
  }

  private sharedDay(): boolean {
    return this.turns.length > 0 && this.turns.every((turn: ChatShareTurn) => turn.day === this.turns[0].day)
  }

  private localMetadata(turn: ChatShareTurn): string {
    const values: string[] = []
    if (!this.sharedModel() && turn.model) values.push(turn.model)
    if (!this.sharedDay() && turn.day) values.push(turn.day)
    return values.join('  /  ')
  }

  @Builder
  private TableRow(row: string[], table: MarkdownTableSection, header: boolean) {
    Row() {
      ForEach(table.columns, (column: number, index: number) => {
        StreamingText({ text: row[column] ?? '', textSize: CHAT_SHARE_TABLE_FONT_SIZE, color: this.ink(), bold: header, textLineHeight: 18 })
          .padding({ left: CHAT_SHARE_TABLE_CELL_PADDING, right: CHAT_SHARE_TABLE_CELL_PADDING, top: 7, bottom: 7 })
          .width(table.widths[index])
      }, (column: number) => String(column))
    }.width('100%').alignItems(VerticalAlign.Top)
      .backgroundColor(header ? (this.dark ? '#203447' : '#E9EEF3') : Color.Transparent)
  }

  @Builder
  private Table(block: MarkdownBlock, table: MarkdownTableSection) {
    Column() {
      if (block.headers) this.TableRow(block.headers, table, true)
      ForEach(block.rows ?? [], (row: string[]) => {
        this.TableRow(row, table, false)
        Divider().color(this.rule()).strokeWidth(1)
      }, (_row: string[], index: number) => String(index))
    }.width('100%').borderRadius(5).clip(true)
  }

  @Builder
  private Block(block: MarkdownBlock) {
    if (block.type === 'math') {
      DisplayFormula({ source: block.text, ink: this.ink(), contentWidth: this.contentWidth, exportImage: true })
    } else if (block.type === 'code') {
      Column({ space: 5 }) {
        if (block.language) {
          Text(codeLanguageLabel(block.language)).fontSize(11).fontColor(this.muted())
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        CodeBlockText({ text: block.text, runs: this.piece.codeRuns ?? [], dark: this.dark,
          ink: this.ink(), textLineHeight: 20 })
      }.width('100%').padding(10).backgroundColor(this.inset()).borderRadius(6)
    } else if (block.type === 'horizontal-rule') {
      Divider().color(this.rule())
    } else if (block.type === 'ordered-list' || block.type === 'unordered-list') {
      Column({ space: 4 }) {
        ForEach(block.items, (item: string, index: number) => {
          Row({ space: 6 }) {
            Text(block.type === 'ordered-list' ? String((block.startNumber ?? 1) + index) + '.' : '•')
              .fontSize(14).fontColor(this.muted()).width(22).textAlign(TextAlign.End)
            StreamingText({ text: item, color: this.ink(), textSize: 15, textLineHeight: 23 }).layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (_item: string, index: number) => String(index))
      }.width('100%')
    } else if (block.type === 'blockquote') {
      StreamingText({ text: block.text, color: this.muted(), textSize: 15, textLineHeight: 23 })
        .padding(9).backgroundColor(this.inset()).borderRadius(5)
    } else {
      StreamingText({ text: block.text, bold: block.type === 'heading',
        color: this.ink(), textSize: 15, textLineHeight: 23 })
    }
  }

  @Builder
  private Question(turn: ChatShareTurn, first: boolean) {
    Column({ space: 8 }) {
      if (first) {
        Text('“').fontSize(34).lineHeight(31).fontWeight(FontWeight.Bold).fontColor(this.accent())
      }
      if (turn.question.content.trim()) {
        Text(turn.question.content.trim()).fontSize(first && this.turns.length === 1 ? 24 : 20)
          .fontWeight(FontWeight.Bold).fontColor(this.ink()).width('100%').wordBreak(WordBreak.BREAK_WORD)
      }
      if (!turn.question.imageUnavailable && chatImageUris(turn.question).length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(chatImageUris(turn.question), (uri: string, _index: number) => {
            Image(uri.startsWith('/') ? fileUri.getUriFromPath(uri) : uri)
              .width(chatImageUris(turn.question).length > 1 ? '49%' : '100%')
              .constraintSize({ maxHeight: chatImageUris(turn.question).length > 1 ? 170 : 320 })
              .objectFit(ImageFit.Contain).borderRadius(7).margin({ bottom: 4 })
          }, (uri: string, index: number) => `${index}-${uri}`)
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private AnswerLabel(turn: ChatShareTurn) {
    Row({ space: 6 }) {
      Column().width(5).height(5).borderRadius(3).backgroundColor(this.accent())
      Text('回答').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.muted()).flexShrink(0)
      Blank()
      if (this.localMetadata(turn)) {
        Text(this.localMetadata(turn)).fontSize(11).fontColor(this.muted()).textAlign(TextAlign.End).flexShrink(1)
      }
    }.width('100%')
  }

  @Builder
  private Footer() {
    if (this.turns.length > 0 && ((this.sharedModel() && this.turns[0].model) ||
      (this.sharedDay() && this.turns[0].day))) {
      Divider().color(this.rule())
      Row() {
        if (this.sharedModel()) Text(this.turns[0].model).fontSize(11).fontColor(this.muted()).flexShrink(1)
        Blank()
        if (this.sharedDay()) Text(this.turns[0].day).fontSize(11).fontColor(this.muted())
      }.width('100%')
    }
  }

  @Builder
  private Section() {
    if (this.piece.kind === 'top') {
      if (this.title) {
        Text(this.title).fontSize(26).fontWeight(FontWeight.Bold).fontColor(this.ink())
          .width('100%').wordBreak(WordBreak.BREAK_WORD)
        Divider().color(this.rule())
      } else {
        Column().height(1)
      }
    } else if (this.piece.kind === 'question') {
      if (this.piece.index > 0 && this.turns[this.piece.index].order - this.turns[this.piece.index - 1].order > 1) {
        Text('中间省略 ' + (this.turns[this.piece.index].order - this.turns[this.piece.index - 1].order - 1) + ' 轮')
          .fontSize(11).fontColor(this.muted()).width('100%').textAlign(TextAlign.Center).margin({ bottom: 15 })
      }
      this.Question(this.turns[this.piece.index], this.piece.index === 0)
    } else if (this.piece.kind === 'thinking') {
      Column({ space: 4 }) {
        if (this.piece.label) {
          Text('深度思考').fontSize(12).fontWeight(FontWeight.Medium)
            .fontColor(this.dark ? '#A9B9C8' : '#626262')
        }
        StreamingText({ text: this.piece.text ?? '', inlineMarkdown: false, textSize: 13, textLineHeight: 20, color: this.dark ? '#92A6B8' : '#626262' }).width('100%')
      }.alignItems(HorizontalAlign.Start).width('100%').padding(10).borderRadius(8)
        .backgroundColor(this.dark ? '#172331' : '#F1F1F1')
    } else if (this.piece.kind === 'answer') {
      this.AnswerLabel(this.turns[this.piece.index])
    } else if (this.piece.block && this.piece.table) {
      this.Table(this.piece.block, this.piece.table)
      if ((this.piece.omittedColumns ?? 0) > 0) {
        Text('另有 ' + this.piece.omittedColumns + ' 列未显示')
          .fontSize(11).fontColor(this.muted()).width('100%')
      }
    } else if (this.piece.block) {
      this.Block(this.piece.block)
    } else if (this.piece.kind === 'tail') {
      ChatShareBadge({ label: chatShareStatus(this.turns[this.piece.index].reply).label,
        tone: chatShareStatus(this.turns[this.piece.index].reply).tone, dark: this.dark })
      if (this.metrics && this.turns[this.piece.index].reply.perfMetrics) {
        Text(this.statistics(this.turns[this.piece.index])).fontSize(11).lineHeight(17).fontColor(this.muted())
      }
    } else if (this.piece.kind === 'footer') {
      this.Footer()
    }
  }

  private statistics(turn: ChatShareTurn): string {
    return turn.reply.perfMetrics ? formatPerfMetrics(turn.reply.perfMetrics) : ''
  }

  build() {
    Column() {
      Column({ space: 8 }) {
        this.Section()
      }.width(this.contentWidth).alignItems(HorizontalAlign.Start)
    }.width(this.contentWidth + 40).alignItems(HorizontalAlign.Center)
      .padding({
        top: this.piece.kind === 'top' ? (this.title ? 22 : 12) :
          this.piece.kind === 'question' ? (this.piece.index === 0 ? 14 : 30) : 8,
        bottom: this.piece.kind === 'footer' ? 24 : this.piece.kind === 'question' ? 8 : 3
      })
      .backgroundColor(this.dark ? '#142232' : '#FDFDFD')
  }
}
