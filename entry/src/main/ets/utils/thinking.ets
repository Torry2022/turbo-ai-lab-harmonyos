export interface AssistantTextParts {
  hasThinking: boolean
  thinking: string
  answer: string
  thinkingClosed: boolean
}

const ASSISTANT_TEXT_CACHE_LIMIT: number = 240
const assistantTextCache: Map<string, AssistantTextParts> = new Map()

function rememberAssistantText(content: string, parts: AssistantTextParts): AssistantTextParts {
  if (assistantTextCache.size >= ASSISTANT_TEXT_CACHE_LIMIT) {
    const oldest = assistantTextCache.keys().next()
    if (!oldest.done) assistantTextCache.delete(oldest.value)
  }
  assistantTextCache.set(content, parts)
  return parts
}

// Keep at most one growing prefix out of the completed-message cache.
let streamingContent: string = ''
let streamingParts: AssistantTextParts | undefined = undefined

export function parseAssistantText(content: string, streaming: boolean = false): AssistantTextParts {
  if (streaming) {
    if (streamingParts !== undefined && streamingContent === content) return streamingParts
    streamingContent = content
    streamingParts = parseAssistantTextUncached(content, true)
    return streamingParts
  }
  const cached = assistantTextCache.get(content)
  if (cached !== undefined) return cached
  return rememberAssistantText(content, parseAssistantTextUncached(content, false))
}

function parseAssistantTextUncached(content: string, streaming: boolean): AssistantTextParts {
  const openTag = '<think>'
  const closeTag = '</think>'
  const trimmed = content.trimStart()
  // Until the first non-space prefix is known, even whitespace could belong to a control tag.
  if (!trimmed.startsWith(openTag)) {
    const pending = streaming && openTag.startsWith(trimmed)
    return { hasThinking: false, thinking: '', answer: pending ? '' : content, thinkingClosed: false }
  }
  const body = trimmed.substring(openTag.length)
  const close = body.indexOf(closeTag)
  if (close < 0) {
    // Defer a possible delimiter only while more text can arrive. Never discard a literal suffix.
    const start = streaming ? body.lastIndexOf('<') : -1
    const partial = start >= 0 && closeTag.startsWith(body.substring(start))
    const thinking = (partial ? body.substring(0, start) : body).trim()
    return { hasThinking: !streaming || thinking.length > 0, thinking, answer: '', thinkingClosed: false }
  }
  const thinking = body.substring(0, close).trim()
  return {
    hasThinking: thinking.length > 0,
    thinking,
    answer: body.substring(close + closeTag.length),
    thinkingClosed: thinking.length > 0
  }
}

export function answerTextForContext(content: string): string {
  return parseAssistantText(content).answer
}

export function isLikelyIncompleteAssistantText(content: string): boolean {
  const parts = parseAssistantText(content)
  if (parts.hasThinking && !parts.thinkingClosed) {
    return true
  }

  const answer = parts.answer.trim()
  if (answer.length === 0) {
    return false
  }
  if (/[。！？!?\.…」』”'")）】》]$/.test(answer)) {
    return false
  }
  if (/[，、；：,;:]$/.test(answer)) {
    return true
  }
  return answer.length >= 12
}
