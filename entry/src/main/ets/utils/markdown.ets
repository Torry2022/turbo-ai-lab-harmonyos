export interface InlineFormula {
  display: boolean
  start: number
  end: number
  source: string
}

function escaped(text: string, index: number): boolean {
  let slashes = 0
  while (index > 0 && text[--index] === '\\') slashes++
  return slashes % 2 === 1
}

// Leave unmatched delimiters and monetary amounts untouched, including while streaming.
export function findInlineFormula(text: string, from: number): InlineFormula | undefined {
  for (let start = from; start < text.length; start++) {
    const displayDollar = text.slice(start, start + 2) === '$$'
    const displayBracket = text.slice(start, start + 2) === '\\['
    const display = displayDollar || displayBracket
    const dollar = text[start] === '$' && text[start - 1] !== '$' && text[start + 1] !== '$'
    const paren = text.slice(start, start + 2) === '\\('
    if ((!display && !dollar && !paren) || escaped(text, start)) continue
    const opening = dollar ? 1 : 2
    const close = displayDollar ? '$$' : displayBracket ? '\\]' : dollar ? '$' : '\\)'
    let end = text.indexOf(close, start + opening)
    while (end >= 0 && escaped(text, end)) end = text.indexOf(close, end + close.length)
    if (end < 0) continue
    const raw = text.slice(start + opening, end)
    const trimmed = raw.trim()
    if (!trimmed || (!display && raw.includes('\n'))) continue
    if (dollar) {
      if (/\d/.test(text[end + 1] ?? '') || /^[，、。；：,.!?]+$/.test(trimmed)) continue
      // A price may precede another price or an actual formula on the same line.
      if (/^\d[\d,.]*\s*\/\s*\p{L}+(?:\s+\p{L}|[，。；,;])/u.test(trimmed)) continue
      if (/^\d[\d,.]*$/.test(trimmed)) {
        if (!/\s$/.test(raw) || (/^\s/.test(raw) && /\s/.test(text[end + 1] ?? ''))) start = end
        continue
      }
      if (/^\d[\d,.]*(?:\s|[，。元])/.test(trimmed) &&
        (!/[=+*/^_<>-]|\\[A-Za-z]/.test(trimmed) || /[=+*/^-]$/.test(trimmed))) continue
    }
    return { start, end: end + close.length, source: dollar ? trimmed : raw, display }
  }
  return undefined
}

// Thinking text keeps its original punctuation and Markdown markers, while sharing
// the same formula recognition and code protection as the answer body.
export function parseMathText(text: string): MarkdownSpan[] {
  const spans: MarkdownSpan[] = []
  let start = 0
  let cursor = 0
  while (cursor < text.length) {
    const formula = findInlineFormula(text, cursor)
    const code = text.indexOf('`', cursor)
    if (code >= 0 && (!formula || code < formula.start)) {
      let count = 1
      while (text[code + count] === '`') count++
      const end = text.indexOf('`'.repeat(count), code + count)
      if (end < 0) break
      cursor = end + count
    } else if (formula) {
      if (formula.start > start) spans.push({ text: text.slice(start, formula.start), bold: false })
      spans.push({ text: text.slice(formula.start, formula.end), math: formula.source,
        mathDisplay: formula.display, bold: false })
      start = formula.end
      cursor = formula.end
    } else break
  }
  if (start < text.length) spans.push({ text: text.slice(start), bold: false })
  return spans
}

// Native ImageSpan occupies one character in a selection; copying must retain its TeX source.
export function formulaSelectionOffset(lengths: number[], imageSpans: boolean[], offset: number): number {
  let visual = 0
  let source = 0
  for (let index = 0; index < lengths.length; index++) {
    const count = imageSpans[index] ? 1 : lengths[index]
    if (offset <= visual + count) return source + (imageSpans[index] ? (offset > visual ? lengths[index] : 0) : offset - visual)
    visual += count
    source += lengths[index]
  }
  return source
}

export interface MarkdownSpan {
  text: string
  bold: boolean
  math?: string
  mathDisplay?: boolean
  italic?: boolean
  code?: boolean
  link?: string
  strikethrough?: boolean
}

export interface MarkdownBlock {
  type: string
  text: string
  items: string[]
  language: string
  codeClosed?: boolean
  startNumber?: number
  headers?: string[]
  rows?: string[][]
}

const INLINE_MARKDOWN_CACHE_LIMIT: number = 360
const BLOCK_MARKDOWN_CACHE_LIMIT: number = 160
const inlineMarkdownCache: Map<string, MarkdownSpan[]> = new Map()
const blockMarkdownCache: Map<string, MarkdownBlock[]> = new Map()
// Reuse one growing answer without filling the history cache with its earlier prefixes.
let streamingBlockText: string | undefined = undefined
let streamingBlocks: MarkdownBlock[] = []

function rememberInlineMarkdown(text: string, spans: MarkdownSpan[]): MarkdownSpan[] {
  if (inlineMarkdownCache.size >= INLINE_MARKDOWN_CACHE_LIMIT) {
    const oldest = inlineMarkdownCache.keys().next()
    if (!oldest.done) inlineMarkdownCache.delete(oldest.value)
  }
  inlineMarkdownCache.set(text, spans)
  return spans
}

function rememberBlockMarkdown(content: string, blocks: MarkdownBlock[]): MarkdownBlock[] {
  if (blockMarkdownCache.size >= BLOCK_MARKDOWN_CACHE_LIMIT) {
    const oldest = blockMarkdownCache.keys().next()
    if (!oldest.done) blockMarkdownCache.delete(oldest.value)
  }
  blockMarkdownCache.set(content, blocks)
  return blocks
}

function emptyBlock(type: string): MarkdownBlock {
  const block: MarkdownBlock = {
    type: type,
    text: '',
    items: [],
    language: ''
  }
  return block
}

function flushParagraph(blocks: MarkdownBlock[], paragraphLines: string[]): void {
  if (paragraphLines.length <= 0) {
    return
  }
  const block = emptyBlock('paragraph')
  block.text = paragraphLines.join('\n').trim()
  if (block.text.length > 0) {
    blocks.push(block)
  }
  paragraphLines.length = 0
}

function flushList(blocks: MarkdownBlock[], listItems: string[], ordered: boolean, startNumber: number = 1): void {
  if (listItems.length <= 0) {
    return
  }
  const block = emptyBlock(ordered ? 'ordered-list' : 'unordered-list')
  if (ordered) {
    block.startNumber = startNumber
  }
  listItems.forEach((item: string) => {
    block.items.push(item)
  })
  blocks.push(block)
  listItems.length = 0
}

function isTableLine(line: string): boolean {
  const trimmed = line.trim()
  return trimmed.indexOf('|') >= 0 && trimmed.replace(/[|]/g, '').trim().length > 0
}

function isTableAlignLine(line: string): boolean {
  const trimmed = line.trim()
  return trimmed.indexOf('|') >= 0 && trimmed.replace(/[\|\:\-\s]/g, '').length === 0
}

function parseTableHeader(line: string): string[] {
  return parseTableCells(line)
}

function parseTableRow(line: string): string[] {
  return parseTableCells(line)
}

function parseTableCells(line: string): string[] {
  const cells: string[] = []
  let cell = ''
  const value = line.trim()
  let formula = findInlineFormula(value, 0)
  for (let index = 0; index < value.length; index++) {
    if (formula && formula.start === index) {
      cell += value.slice(index, formula.end)
      index = formula.end - 1
      formula = findInlineFormula(value, index + 1)
    } else if (value[index] === '|' && !escaped(value, index)) {
      cells.push(cell.trim())
      cell = ''
    } else cell += value[index]
  }
  cells.push(cell.trim())
  if (cells.length > 0 && cells[0].length <= 0) {
    cells.shift()
  }
  if (cells.length > 0 && cells[cells.length - 1].length <= 0) {
    cells.pop()
  }
  return cells
}

function normalizeTableCells(cells: string[], columnCount: number): string[] {
  const normalized: string[] = []
  for (let index = 0; index < columnCount; index += 1) {
    normalized.push(index < cells.length ? cells[index] : '')
  }
  return normalized
}

interface CandidateMarker {
  m: string
  weight: number
}

function isPartOfTripleBacktick(text: string, index: number): boolean {
  const isTripleStart = text.substring(index, index + 3) === '```'
  const isTripleMiddle = index > 0 && text.substring(index - 1, index + 2) === '```'
  const isTripleEnd = index > 1 && text.substring(index - 2, index + 1) === '```'
  return isTripleStart || isTripleMiddle || isTripleEnd
}

function countSingleBackticks(text: string): number {
  let count = 0
  for (let i = 0; i < text.length; i += 1) {
    if (text[i] === '`' && !isPartOfTripleBacktick(text, i)) {
      count += 1
    }
  }
  return count
}

function isInsideIncompleteCodeFence(text: string): boolean {
  const matches = text.match(/```/g)
  return matches !== null && matches.length % 2 === 1
}

function completeIncompleteInlineCode(text: string): string {
  if (isInsideIncompleteCodeFence(text) || countSingleBackticks(text) % 2 === 0) {
    return text
  }

  const lastBacktick = text.lastIndexOf('`')
  if (lastBacktick < 0) {
    return text
  }

  const trailing = text.substring(lastBacktick + 1)
  if (trailing.trim().length <= 0 || /^[\s*_~`]*$/.test(trailing)) {
    return text
  }

  return `${text}\``
}

function sameSpanStyle(left: MarkdownSpan, right: MarkdownSpan): boolean {
  return left.math === undefined && right.math === undefined && left.bold === right.bold &&
    left.italic === right.italic &&
    left.code === right.code &&
    left.strikethrough === right.strikethrough &&
    left.link === right.link
}

function cloneSpan(span: MarkdownSpan): MarkdownSpan {
  const cloned: MarkdownSpan = {
    text: span.text,
    bold: span.bold
  }
  cloned.mathDisplay = span.mathDisplay
  cloned.math = span.math
  cloned.italic = span.italic
  cloned.code = span.code
  cloned.link = span.link
  cloned.strikethrough = span.strikethrough
  return cloned
}

function mergeAdjacentSpans(spans: MarkdownSpan[]): MarkdownSpan[] {
  if (spans.length <= 1) {
    return spans
  }

  const result: MarkdownSpan[] = []
  let current: MarkdownSpan = cloneSpan(spans[0])
  for (let i = 1; i < spans.length; i += 1) {
    const next = spans[i]
    if (sameSpanStyle(current, next)) {
      current.text += next.text
      continue
    }
    result.push(current)
    current = cloneSpan(next)
  }
  result.push(current)
  return result
}

export function parseInlineMarkdown(text: string, streaming: boolean = false): MarkdownSpan[] {
  const cacheKey = streaming ? `\u0000${text}` : text
  const cached = inlineMarkdownCache.get(cacheKey)
  if (cached !== undefined) {
    return cached
  }
  return rememberInlineMarkdown(cacheKey, parseInlineMarkdownUncached(text, streaming))
}

function parseInlineMarkdownUncached(text: string, streaming: boolean): MarkdownSpan[] {
  text = completeIncompleteInlineCode(text)
  const spans: MarkdownSpan[] = []
  let i: number = 0
  while (i < text.length) {
    let bestKind: string = ''
    let bestStart: number = -1
    let bestEnd: number = -1
    let bestOpen: boolean = false

    const candidates: CandidateMarker[] = [
      { m: '***', weight: 1 } as CandidateMarker,
      { m: '**', weight: 2 } as CandidateMarker,
      { m: '`', weight: 3 } as CandidateMarker,
      { m: '~~', weight: 4 } as CandidateMarker,
      { m: '*', weight: 5 } as CandidateMarker,
    ]

    for (const c of candidates) {
      const s: number = text.indexOf(c.m, i)
      let foundWeight: number = -1
      for (let ci = 0; ci < candidates.length; ci++) {
        if (candidates[ci].m === bestKind) {
          foundWeight = candidates[ci].weight
          break
        }
      }
      if (s >= 0 && (bestStart < 0 || s < bestStart || (s === bestStart && c.weight < foundWeight))) {
        let e: number = text.indexOf(c.m, s + c.m.length)
        let open: boolean = false
        // Preview an unfinished emphasis span without exposing its delimiters.
        // Completed messages still use the ordinary parser, including literal markers.
        if (e < 0 && streaming && c.m !== '`' &&
          (s === 0 || text[s - 1] !== '\\') &&
          (c.m !== '*' || s === 0 || /[\s([{，。！？：；]/.test(text[s - 1])) &&
          (s + c.m.length === text.length || /\S/.test(text[s + c.m.length]))) {
          e = text.length
          open = true
          for (let partial = c.m.length - 1; partial > 0; partial -= 1) {
            if (text.length - partial >= s + c.m.length && text.endsWith(c.m.substring(0, partial))) {
              e -= partial
              break
            }
          }
        }
        if (e >= 0) {
          bestKind = c.m
          bestStart = s
          bestEnd = e
          bestOpen = open
        }
      }
    }

    const formula = findInlineFormula(text, i)
    if (formula && (bestStart < 0 || formula.start < bestStart)) {
      bestKind = 'math'
      bestStart = formula.start
      bestEnd = formula.end
      bestOpen = false
    }

    // Check for link: [text](url)
    const linkStart = text.indexOf('[', i)
    if (linkStart >= 0 && (bestStart < 0 || linkStart < bestStart)) {
      const linkTextEnd = text.indexOf('](', linkStart + 1)
      const linkUrlEnd = text.indexOf(')', linkTextEnd > 0 ? linkTextEnd + 2 : 0)
      if (linkTextEnd > 0 && linkUrlEnd > 0 &&
        text.substring(linkStart + 1, linkTextEnd).indexOf('[') < 0) {
        bestKind = 'link'
        bestStart = linkStart
        bestEnd = linkUrlEnd
        bestOpen = false
      }
    }

    const urlRegex = /https?:\/\/[^\s<>"')一-鿿。，！？、；：」』》】]+/
    const urlMatch = urlRegex.exec(text.substring(i))
    if (urlMatch !== null && (bestStart < 0 || (i + urlMatch.index) < bestStart)) {
      bestKind = 'url'
      bestStart = i + urlMatch.index
      bestEnd = i + urlMatch.index + urlMatch[0].length
      bestOpen = false
    }

    if (bestStart < 0) {
      const s: MarkdownSpan = { text: text.substring(i), bold: false }
      spans.push(s)
      break
    }

    if (bestStart > i) {
      const s: MarkdownSpan = { text: text.substring(i, bestStart), bold: false }
      spans.push(s)
    }

    const inner: string = text.substring(bestStart + bestKind.length, bestEnd)

    let nextIndex: number = bestEnd + bestKind.length

    if (bestKind === 'math' && formula) {
      spans.push({ text: text.slice(bestStart, bestEnd), bold: false, math: formula.source, mathDisplay: formula.display })
      nextIndex = bestEnd
    } else if (bestOpen && inner.length === 0) {
      // The opening marker alone has no visible text yet.
    } else if (bestKind === '***' && inner.length > 0) {
      spans.push(...parseInlineMarkdown(inner, streaming).map((span: MarkdownSpan) => {
        return { text: span.text, bold: true, italic: true, math: span.math, mathDisplay: span.mathDisplay, code: span.code, link: span.link } as MarkdownSpan
      }))
    } else if (bestKind === '**' && inner.length > 0) {
      spans.push(...parseInlineMarkdown(inner, streaming).map((span: MarkdownSpan) => {
        return { text: span.text, bold: true, italic: span.italic, math: span.math, mathDisplay: span.mathDisplay, code: span.code, link: span.link } as MarkdownSpan
      }))
    } else if (bestKind === '*' && inner.length > 0) {
      spans.push(...parseInlineMarkdown(inner, streaming).map((span: MarkdownSpan) => {
        return { text: span.text, bold: span.bold, italic: true, math: span.math, mathDisplay: span.mathDisplay, code: span.code, link: span.link } as MarkdownSpan
      }))
    } else if (bestKind === '`' && inner.length > 0) {
      const s: MarkdownSpan = { text: inner, bold: false, code: true }
      spans.push(s)
    } else if (bestKind === '~~' && inner.length > 0) {
      const s: MarkdownSpan = { text: inner, bold: false, strikethrough: true }
      spans.push(s)
    } else if (bestKind === 'link') {
      const linkText: string = text.substring(bestStart + 1, text.indexOf('](', bestStart))
      const linkUrl: string = text.substring(text.indexOf('](', bestStart) + 2, bestEnd)
      if (linkText.length > 0) {
        const s: MarkdownSpan = { text: linkText, bold: false, link: linkUrl }
        spans.push(s)
      }
      nextIndex = bestEnd + 1
    } else if (bestKind === 'url') {
      const url: string = text.substring(bestStart, bestEnd)
      const s: MarkdownSpan = { text: url, bold: false, link: url }
      spans.push(s)
      nextIndex = bestEnd
    } else {
      const s: MarkdownSpan = { text: text.substring(bestStart, bestEnd + bestKind.length), bold: false }
      spans.push(s)
    }

    i = nextIndex
  }
  return mergeAdjacentSpans(spans.filter((span: MarkdownSpan) => span.text.length > 0))
}

export function parseLightMarkdown(content: string, streaming: boolean = false): MarkdownBlock[] {
  if (streaming && content === streamingBlockText) return streamingBlocks
  const cached = blockMarkdownCache.get(content)
  if (cached !== undefined) {
    return cached
  }
  const blocks: MarkdownBlock[] = []
  const pattern = /(?:^|\n)[ \t]*(```[^\n]*\n[\s\S]*?(?:\n[ \t]*```[^\n]*(?=\n|$)|$)|\$\$([\s\S]+?)\$\$[ \t]*(?=\n|$)|\\\[([\s\S]+?)\\\][ \t]*(?=\n|$)|\$([^$\n]+)\$[ \t]*(?=\n|$))/g
  const normalized = content.replace(/\r\n/g, '\n')
  let start = 0
  let match = pattern.exec(normalized)
  while (match) {
    const single = match[4]
    const formula = match[2] ?? match[3] ?? (single && /\\[a-zA-Z]|[=^_]/.test(single) ? single : undefined)
    if (formula !== undefined) {
      blocks.push(...parseLightMarkdownUncached(normalized.slice(start, match.index)))
      const block = emptyBlock('math')
      block.text = formula.trim()
      blocks.push(block)
      start = pattern.lastIndex
    }
    match = pattern.exec(normalized)
  }
  blocks.push(...parseLightMarkdownUncached(normalized.slice(start)))
  if (streaming) {
    streamingBlockText = content
    streamingBlocks = blocks
    return blocks
  }
  return rememberBlockMarkdown(content, blocks)
}

function parseLightMarkdownUncached(content: string): MarkdownBlock[] {
  const blocks: MarkdownBlock[] = []
  const paragraphLines: string[] = []
  const codeLines: string[] = []
  const quoteLines: string[] = []
  const tableLines: string[] = []
  let inCode = false
  let codeLanguage = ''
  let inTable = false
  let parentListItems: string[] = []
  let parentListOrdered: boolean | undefined = undefined
  let parentListStart: number = 1
  let childListItems: string[] = []
  let childListOrdered: boolean | undefined = undefined
  let childListStart: number = 1

  const resetListState = () => {
    childListOrdered = undefined
    parentListOrdered = undefined
    childListStart = 1
    parentListStart = 1
  }

  const flushLists = () => {
    flushList(blocks, parentListItems, parentListOrdered ?? false, parentListStart)
    flushList(blocks, childListItems, childListOrdered ?? false, childListStart)
    resetListState()
  }

  const flushQuote = () => {
    if (quoteLines.length > 0) {
      const block = emptyBlock('blockquote')
      block.text = quoteLines.join('\n')
      blocks.push(block)
      quoteLines.length = 0
    }
  }

  const flushTable = () => {
    if (tableLines.length >= 2) {
      const block = emptyBlock('table')
      let startIdx = 0
      // Strip leading separator lines before header
      while (startIdx < tableLines.length && isTableAlignLine(tableLines[startIdx])) {
        startIdx++
      }
      if (startIdx + 1 >= tableLines.length) {
        tableLines.length = 0
        inTable = false
        return
      }
      let headerIdx = startIdx
      if (startIdx + 1 < tableLines.length && isTableAlignLine(tableLines[startIdx + 1])) {
        block.headers = parseTableHeader(tableLines[startIdx])
        headerIdx = startIdx + 2
      } else {
        block.headers = undefined
        headerIdx = startIdx
        if (startIdx < tableLines.length && isTableAlignLine(tableLines[startIdx])) {
          headerIdx = startIdx + 1
        }
      }
      let columnCount = block.headers !== undefined ? block.headers.length : 0
      if (columnCount <= 0) {
        for (let ti = headerIdx; ti < tableLines.length; ti++) {
          if (!isTableAlignLine(tableLines[ti])) {
            columnCount = Math.max(columnCount, parseTableRow(tableLines[ti]).length)
          }
        }
      }
      if (columnCount <= 0) {
        tableLines.length = 0
        inTable = false
        return
      }
      if (block.headers !== undefined) {
        block.headers = normalizeTableCells(block.headers, columnCount)
      }
      block.rows = []
      for (let ti = headerIdx; ti < tableLines.length; ti++) {
        const cells = parseTableRow(tableLines[ti])
        if (cells.length > 0 && !isTableAlignLine(tableLines[ti])) {
          (block.rows as string[][]).push(normalizeTableCells(cells, columnCount))
        }
      }
      blocks.push(block)
    }
    tableLines.length = 0
    inTable = false
  }

  const lines = content.replace(/\r\n/g, '\n').split('\n')
  lines.forEach((line: string) => {
    const trimmed = line.trim()

    if (trimmed.startsWith('```')) {
      flushQuote()
      flushTable()
      if (inCode) {
        const block = emptyBlock('code')
        block.text = codeLines.join('\n')
        block.language = codeLanguage
        block.codeClosed = true
        blocks.push(block)
        codeLines.length = 0
        codeLanguage = ''
        inCode = false
        return
      }
      flushParagraph(blocks, paragraphLines)
      flushLists()
      inCode = true
      codeLanguage = trimmed.substring(3).trim()
      return
    }

    if (inCode) {
      codeLines.push(line)
      return
    }

    if (trimmed.length <= 0) {
      flushParagraph(blocks, paragraphLines)
      flushLists()
      flushQuote()
      flushTable()
      return
    }

    if (/^(-{3,}|\*{3,}|_{3,})$/.test(trimmed)) {
      flushParagraph(blocks, paragraphLines)
      flushLists()
      flushQuote()
      flushTable()
      const block = emptyBlock('horizontal-rule')
      blocks.push(block)
      return
    }

    const headingMatch = trimmed.match(/^(#{1,3})\s+(.+)$/)
    if (headingMatch !== null) {
      flushParagraph(blocks, paragraphLines)
      flushLists()
      flushQuote()
      flushTable()
      const block = emptyBlock('heading')
      block.text = headingMatch[2].trim()
      blocks.push(block)
      return
    }

    if (trimmed.startsWith('>')) {
      flushParagraph(blocks, paragraphLines)
      flushLists()
      flushTable()
      const q = trimmed.substring(1).trim()
      quoteLines.push(q.length > 0 ? q : '')
      return
    }

    if (isTableLine(trimmed)) {
      flushParagraph(blocks, paragraphLines)
      flushLists()
      flushQuote()
      if (!inTable && isTableAlignLine(trimmed)) {
        return
      }
      inTable = true
      tableLines.push(trimmed)
      return
    }

    flushQuote()
    flushTable()

    const unorderedMatch = trimmed.match(/^[-*•]\s+(.+)$/)
    const orderedMatch = trimmed.match(/^(\d+)[.)]\s+(.+)$/)
    if (unorderedMatch !== null || orderedMatch !== null) {
      flushParagraph(blocks, paragraphLines)
      const ordered = orderedMatch !== null
      const orderedNumber = orderedMatch !== null ? Number.parseInt(orderedMatch[1], 10) : 1
      const orderedText = orderedMatch !== null ? orderedMatch[2].trim() : ''
      const unorderedText = unorderedMatch !== null ? unorderedMatch[1].trim() : ''
      const listItemText = orderedText.length > 0 ? orderedText : unorderedText

      // Determine whether this is parent or child list
      if (parentListOrdered === undefined) {
        parentListOrdered = ordered
        parentListStart = ordered ? orderedNumber : 1
        parentListItems.push(listItemText)
        return
      }

      if (ordered === parentListOrdered) {
        if (childListItems.length > 0) {
          flushList(blocks, parentListItems, parentListOrdered ?? false, parentListStart)
          flushList(blocks, childListItems, childListOrdered ?? false, childListStart)
          childListOrdered = undefined
          childListStart = 1
          parentListStart = ordered ? orderedNumber : 1
        }
        parentListItems.push(listItemText)
        return
      }

      // Different type — accumulate as child
      if (childListOrdered === undefined) {
        childListOrdered = ordered
        childListStart = ordered ? orderedNumber : 1
      }
      if (ordered !== childListOrdered) {
        // Child type changed again — flush child, restart
        flushList(blocks, childListItems, childListOrdered ?? false, childListStart)
        childListItems.length = 0
        childListOrdered = ordered
        childListStart = ordered ? orderedNumber : 1
      }
      childListItems.push(listItemText)
      return
    }

    flushLists()
    paragraphLines.push(line)
  })

  if (inCode) {
    const block = emptyBlock('code')
    block.text = codeLines.join('\n')
    block.language = codeLanguage
    blocks.push(block)
  }
  flushParagraph(blocks, paragraphLines)
  flushLists()
  flushQuote()
  flushTable()
  return blocks
}
