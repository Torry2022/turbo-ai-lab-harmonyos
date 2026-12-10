import { ChatMessage } from '../models/ChatTypes'
import { parseAssistantText } from './thinking'
import { findInlineFormula, MarkdownBlock, parseLightMarkdown } from './markdown'
import { CodeRun, highlightCode, sliceCodeRuns } from './codeHighlight'
import { MarkdownTableSection, splitTableColumns, tableColumnWidths } from './markdownTable'

export const CHAT_SHARE_CARD_WIDTH = 420
export const CHAT_SHARE_OUTER_INSET = 24
export const CHAT_SHARE_PANEL_WIDTH = CHAT_SHARE_CARD_WIDTH - 2 * CHAT_SHARE_OUTER_INSET
export const CHAT_SHARE_CONTENT_WIDTH = CHAT_SHARE_PANEL_WIDTH - 2 * 20
export const CHAT_SHARE_MAX_PIXELS = 16_000_000
export const CHAT_SHARE_TABLE_FONT_SIZE = 12
export const CHAT_SHARE_TABLE_CELL_PADDING = 5

export interface ChatShareTurn {
  id: number
  order: number
  question: ChatMessage
  reply: ChatMessage
  answer: string
  thinking: string
  blocks: MarkdownBlock[]
  model: string
  day: string
}

export interface ChatShareStatus {
  label: string
  tone: string
}

export function chatShareStatus(message: ChatMessage): ChatShareStatus {
  if (message.generationState === 'stopped' || message.stopReason === 'user_stop') return { label: '已停止生成', tone: 'muted' }
  if (message.stopReason === 'max_tokens') return { label: '达到输出上限', tone: 'warning' }
  if (message.stopReason === 'timeout') return { label: '生成超时', tone: 'warning' }
  if (message.generationState === 'interrupted') return { label: '生成已中断', tone: 'warning' }
  if (message.generationState === 'failed') return { label: '生成失败', tone: 'error' }
  return { label: '', tone: '' }
}

export function canShareChatReply(message: ChatMessage): boolean {
  return message.role === 'assistant' && message.kind !== 'notice' && message.generationState !== 'generating' &&
    parseAssistantText(message.content).answer.trim().length > 0
}

export function collectChatShareTurns(messages: ChatMessage[]): ChatShareTurn[] {
  const turns: ChatShareTurn[] = []
  let question: ChatMessage | undefined
  let order = 0
  for (const message of messages) {
    if (message.kind === 'notice') continue
    if (message.role === 'user') {
      question = message
      order++
    } else if (question && canShareChatReply(message)) {
      const parts = parseAssistantText(message.content)
      const timestamp = message.completedAt ?? message.createdAt
      const day = timestamp ? new Date(timestamp) : undefined
      const date = day ? [day.getFullYear(), day.getMonth() + 1, day.getDate()].map(value => String(value).padStart(2, '0')).join('-') : ''
      turns.push({ id: message.id, order, question, reply: message, answer: parts.answer.trim(),
        thinking: parts.thinking.trim(), blocks: parseLightMarkdown(parts.answer),
        model: message.modelName || message.perfMetrics?.configuration?.model?.name || message.modelId || '', day: date })
      question = undefined
    }
  }
  return turns
}

export interface ChatSharePiece {
  kind: string
  index: number
  block?: MarkdownBlock
  codeRuns?: CodeRun[]
  table?: MarkdownTableSection
  omittedColumns?: number
  text?: string
  label?: boolean
}

export interface ChatShareLayout {
  pieces: ChatSharePiece[]
  hasWideTables: boolean
}

function splitShareText(text: string, limit: number): string[] {
  const parts: string[] = []
  let start = 0
  while (start < text.length) {
    let end = Math.min(start + limit, text.length)
    if (end < text.length) {
      const line = text.lastIndexOf('\n', end - 1)
      if (line > start + limit / 2) end = line + 1
      let formula = findInlineFormula(text, start)
      while (formula && formula.start < end) {
        if (formula.end > end) {
          end = formula.start > start ? formula.start : formula.end
          break
        }
        formula = findInlineFormula(text, formula.end)
      }
      const last = text.charCodeAt(end - 1)
      if (last >= 0xD800 && last <= 0xDBFF) end--
    }
    parts.push(text.slice(start, end))
    start = end
  }
  return parts
}

export function planChatShare(turns: ChatShareTurn[], thinking: boolean, metrics: boolean, showAllColumns: boolean,
  measureTableCell: (text: string, header: boolean) => number,
  contentWidth: number = CHAT_SHARE_CONTENT_WIDTH): ChatShareLayout {
  const pieces: ChatSharePiece[] = [{ kind: 'top', index: 0 }]
  let hasWideTables = false
  turns.forEach((turn: ChatShareTurn, index: number) => {
    pieces.push({ kind: 'question', index })
    if (thinking && turn.thinking) {
      splitShareText(turn.thinking, 420).forEach((text: string, part: number) =>
        pieces.push({ kind: 'thinking', index, text, label: part === 0 }))
    }
    pieces.push({ kind: 'answer', index })
    for (const block of turn.blocks) {
      if (block.type === 'table') {
        const widths = tableColumnWidths(block, measureTableCell, CHAT_SHARE_TABLE_CELL_PADDING, 36, contentWidth)
        const rows = block.rows ?? []
        const sections = splitTableColumns(widths, contentWidth)
        if (sections.length > 1) hasWideTables = true
        const visible = showAllColumns ? sections : sections.slice(0, 1)
        const omittedColumns = !showAllColumns && sections.length > 1 ? widths.length - sections[0].columns.length : 0
        for (const table of visible) {
          for (let row = 0; row < Math.max(1, rows.length); row += 3) {
            pieces.push({ kind: 'block', index, table, omittedColumns: row + 3 >= rows.length ? omittedColumns : 0,
              block: { type: block.type, text: block.text, items: block.items,
              language: block.language, headers: block.headers, rows: rows.slice(row, row + 3) } })
          }
        }
      } else if (block.type === 'code') {
        const runs = highlightCode(block.text, block.language, block.codeClosed === true)
        let offset = 0
        const parts = block.text.length > 420 ? splitShareText(block.text, 420) : [block.text]
        for (const text of parts) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text, items: block.items,
            language: block.language }, codeRuns: sliceCodeRuns(runs, offset, offset + text.length) })
          offset += text.length
        }
      } else if (block.items.length > 8) {
        for (let item = 0; item < block.items.length; item += 8) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text: block.text,
            items: block.items.slice(item, item + 8), language: block.language,
            startNumber: (block.startNumber ?? 1) + item } })
        }
      } else if (block.type !== 'math' && block.text.length > 420) {
        for (const text of splitShareText(block.text, 420)) {
          pieces.push({ kind: 'block', index, block: { type: block.type, text, items: block.items,
            language: block.language } })
        }
      } else {
        pieces.push({ kind: 'block', index, block })
      }
    }
    if (chatShareStatus(turn.reply).label || (metrics && turn.reply.perfMetrics)) pieces.push({ kind: 'tail', index })
  })
  pieces.push({ kind: 'footer', index: 0 })
  return { pieces, hasWideTables }
}
