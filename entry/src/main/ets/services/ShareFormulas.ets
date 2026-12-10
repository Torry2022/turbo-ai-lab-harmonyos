import { ChatShareTurn, CHAT_SHARE_CONTENT_WIDTH, CHAT_SHARE_TABLE_CELL_PADDING } from '../utils/chatShare'
import { parseInlineMarkdown, parseMathText } from '../utils/markdown'
import { mathRenderer } from './MathRenderer'

export function shareFormulaCellWidth(text: string, dark: boolean): number {
  let width = 0
  for (const span of parseInlineMarkdown(text)) {
    if (span.math === undefined) continue
    const image = mathRenderer.peek(span.math, span.mathDisplay === true, 12,
      span.mathDisplay ? CHAT_SHARE_CONTENT_WIDTH : 0, dark ? '#eaf4ff' : '#292929')
    if (image && !image.error) width = Math.max(width, image.width)
  }
  return width
}

async function prepareText(text: string, size: number, width: number, ink: string, plain: boolean = false): Promise<number> {
  let widest = 0
  for (const span of (plain ? parseMathText(text) : parseInlineMarkdown(text))) {
    if (span.math === undefined) continue
    const formula = await mathRenderer.render(span.math, span.mathDisplay === true, size, span.mathDisplay ? width : 0, ink)
    if (!formula.error) widest = Math.max(widest, Math.ceil(formula.width))
  }
  return widest
}

export async function prepareShareFormulas(turns: ChatShareTurn[], thinking: boolean, dark: boolean): Promise<number> {
  const ink = dark ? '#eaf4ff' : '#292929'
  let width = CHAT_SHARE_CONTENT_WIDTH
  for (const turn of turns) {
    for (const block of turn.blocks) {
      if (block.type === 'code') continue
      if (block.type === 'math') {
        const formula = await mathRenderer.render(block.text, true, 17, CHAT_SHARE_CONTENT_WIDTH, ink)
        if (!formula.error) width = Math.max(width, Math.ceil(formula.width))
      } else {
        const text = [block.text, ...block.items, ...(block.headers ?? []), ...(block.rows ?? []).reduce(
          (cells: string[], row: string[]) => cells.concat(row), [])]
        const size = block.type === 'table' ? 12 : 15
        const color = block.type === 'blockquote' ? (dark ? '#a5b8cc' : '#58677a') : ink
        for (const value of text) {
          const formulaWidth = await prepareText(value, size, CHAT_SHARE_CONTENT_WIDTH, color)
          // Table sections reserve up to half the canvas for the row identifier.
          // Each indivisible formula must fit in either column, including cell padding.
          const required = block.type === 'table' && formulaWidth > 0 ?
            2 * (formulaWidth + 2 * CHAT_SHARE_TABLE_CELL_PADDING + 2) : formulaWidth
          width = Math.max(width, required)
        }
      }
    }
    if (thinking) width = Math.max(width, await prepareText(turn.thinking, 13, CHAT_SHARE_CONTENT_WIDTH - 20,
      dark ? '#92a6b8' : '#626262', true))
  }
  if (width > 1600) throw new Error('Formula exceeds share image width')
  // All pieces use one canvas width. Reflow display formulae for the exact canvas before snapshots.
  for (const turn of turns) {
    for (const block of turn.blocks) {
      if (block.type === 'math') await mathRenderer.render(block.text, true, 17, width, ink)
    }
    if (thinking) await prepareText(turn.thinking, 13, width - 20, dark ? '#92a6b8' : '#626262', true)
  }
  return width
}
