import { chatImageUris, ChatContextSelection, ChatMessage, ChatTurn, ImagePayload, PreparedChatInput,
  VISION_MAX_REQUEST_PIXELS } from '../models/ChatTypes'

interface ContextConfig {
  llm_config?: string
  max_position_embeddings?: number
  context_length?: number
  text_config?: ContextConfig
}

const MAX_CHAT_CONTEXT_TOKENS = 8192
const UNKNOWN_MODEL_HISTORY_INPUT_TOKENS = 2048

export interface PreparedChatContext {
  selection: ChatContextSelection
  input: PreparedChatInput
  contextTokens: number
  exceedsContext: boolean
}

function readContextConfig(text: string): ContextConfig | undefined {
  try {
    return JSON.parse(text) as ContextConfig
  } catch (_) {
    return undefined
  }
}

export function modelMetadataFilename(configText: string): string {
  const name = readContextConfig(configText)?.llm_config
  return typeof name === 'string' ? name : 'llm_config.json'
}

export function declaredContextTokens(configText: string, metadataText: string = ''): number {
  const config = readContextConfig(configText)
  const metadata = readContextConfig(metadataText)
  // MNN overlays model metadata on the main config and merges nested objects.
  const baseText = metadata?.text_config === undefined ||
    (metadata.text_config !== null && typeof metadata.text_config === 'object') ? config?.text_config : undefined
  const nested = metadata?.text_config
  const position = nested?.max_position_embeddings !== undefined ? nested.max_position_embeddings :
    baseText?.max_position_embeddings
  const length = nested?.context_length !== undefined ? nested.context_length : baseText?.context_length
  const rootPosition = metadata?.max_position_embeddings !== undefined ? metadata.max_position_embeddings :
    config?.max_position_embeddings
  const rootLength = metadata?.context_length !== undefined ? metadata.context_length : config?.context_length
  const tokens = position ?? length ?? rootPosition ?? rootLength
  return typeof tokens === 'number' && Number.isSafeInteger(tokens) && tokens > 0 && tokens <= 2147483647 ? tokens : 0
}

export function chatContextWindowTokens(declared: number): number {
  return Math.min(declared || MAX_CHAT_CONTEXT_TOKENS, MAX_CHAT_CONTEXT_TOKENS)
}

export async function fitConversationImages(selection: ChatContextSelection, messages: ChatMessage[],
  decode: (uri: string) => Promise<ImagePayload>, isCancelled: () => boolean): Promise<ImagePayload[]> {
  const historyIds = selection.historyMessageIds
  const turns = selection.turns
  const firstQuestion = turns.length - 1 - historyIds.length
  const groups: ImagePayload[][] = []
  const removedTurns = new Set<ChatTurn>()
  const removedIds = new Set<number>()
  let remainingPixels = VISION_MAX_REQUEST_PIXELS
  let omitOlderImages = false

  // Give this question priority, then keep the newest complete image exchanges that fit.
  for (let i = turns.length - 1; i >= firstQuestion; i -= 2) {
    const uris = chatImageUris(turns[i])
    if (uris.length === 0) continue
    const group: ImagePayload[] = []
    let pixels = 0
    if (!omitOlderImages) {
      for (const uri of uris) {
        if (isCancelled()) throw new Error('已取消准备')
        const image = await decode(uri)
        pixels += image.width * image.height
        if (pixels > remainingPixels) {
          omitOlderImages = true
          break
        }
        group.push(image)
      }
    }
    if (!omitOlderImages) {
      remainingPixels -= pixels
      groups.push(group)
      continue
    }
    if (i === turns.length - 1) {
      const error = new Error('本轮图片的总像素过多，请减少图片或缩小尺寸')
      error.name = 'InvalidImageError'
      throw error
    }
    removedTurns.add(turns[i])
    removedTurns.add(turns[i + 1])
    removedIds.add(historyIds[i - firstQuestion])
    removedIds.add(historyIds[i - firstQuestion + 1])
  }
  if (removedIds.size > 0) {
    selection.turns = turns.filter((turn: ChatTurn) => !removedTurns.has(turn))
    selection.historyMessageIds = historyIds.filter((id: number) => !removedIds.has(id))
    messages.forEach((message: ChatMessage) => {
      if (removedIds.has(message.id)) selection.omitted.push({ messageId: message.id, role: message.role,
        content: message.content, reason: '历史图片超出本次图片容量' })
    })
  }
  return groups.reverse().flat()
}

export async function prepareChatContext(selection: ChatContextSelection, messages: ChatMessage[],
  outputTokens: number, imageInput: boolean,
  measure: (turns: ChatTurn[]) => Promise<PreparedChatInput>, phone: boolean = false,
  measureText?: (turns: ChatTurn[]) => Promise<PreparedChatInput>,
  isCancelled?: () => boolean): Promise<PreparedChatContext> {
  const systemCount = selection.turns[0].role === 'system' ? 1 : 0
  const pairCount = selection.historyMessageIds.length / 2
  const original = selection.turns
  const imagePairs: Set<number> = new Set()
  if (imageInput) {
    for (let pair = 0; pair < pairCount; pair++) {
      if (chatImageUris(original[systemCount + 2 * pair]).length > 0) imagePairs.add(pair)
    }
  }
  const candidates = (count: number): ChatTurn[] => {
    const start = pairCount - count
    const turns = original.slice(0, systemCount)
    for (const pair of imagePairs) {
      if (pair < start) turns.push(original[systemCount + 2 * pair], original[systemCount + 2 * pair + 1])
    }
    return turns.concat(original.slice(systemCount + 2 * start))
  }
  // Start with a bounded suffix so very long conversations are never tokenized in full just to discard them.
  let count = Math.min(8, pairCount)
  let low = -1
  let high = pairCount + 1
  const textProbe = imageInput && pairCount > 0 ? measureText : undefined
  let omittedForHistoryLimit = false
  let visualTokens = 0
  while (true) {
    if (isCancelled?.()) throw new Error('已取消准备')
    const turns = candidates(count)
    let input = await (textProbe ?? measure)(turns)
    const declared = declaredContextTokens(input.modelConfig)
    const contextTokens = chatContextWindowTokens(declared)
    const historyInputBudget = declared ? (phone ? 2048 : 4096) : UNKNOWN_MODEL_HISTORY_INPUT_TOKENS
    if (!Number.isSafeInteger(input.inputTokens) || input.inputTokens < 0) {
      throw new Error('未能计算本次输入的 Token 数，请重试')
    }
    let hasOptionalHistory = false
    for (let pair = pairCount - count; pair < pairCount; pair++) {
      if (!imagePairs.has(pair)) { hasOptionalHistory = true; break }
    }
    const available = contextTokens - outputTokens
    const limit = Math.min(available, hasOptionalHistory ? historyInputBudget : contextTokens)
    let fits = input.inputTokens + visualTokens <= limit
    if (fits) low = count
    else {
      high = count
      omittedForHistoryLimit = input.inputTokens + visualTokens <= available
    }
    if ((fits && count === pairCount) || high - low <= 1) {
      if (!fits && low >= 0) {
        count = low
        continue
      }
      if (textProbe !== undefined) {
        // Text probes avoid re-running the vision encoder for every candidate. Only the exact
        // multimodal result can be submitted, and it must be the last native preparation.
        if (isCancelled?.()) throw new Error('已取消准备')
        const textTokens = input.inputTokens
        input = await measure(turns)
        if (!Number.isSafeInteger(input.inputTokens) || input.inputTokens < 0) {
          throw new Error('未能计算本次图片输入的 Token 数，请重试')
        }
        fits = input.inputTokens <= limit
        if (!fits && count > 0) {
          omittedForHistoryLimit = input.inputTokens <= available
          visualTokens = Math.max(0, input.inputTokens - textTokens)
          low = -1
          high = count
          count = Math.floor((count - 1) / 2)
          continue
        }
      }
      const reason = omittedForHistoryLimit ?
        '带入历史问答时，应用将总输入限制在 ' + historyInputBudget.toLocaleString('en-US') + ' Token 以内' : '为本次问题和输出预留空间'
      const kept: number[] = []
      const removed = new Set<number>()
      selection.historyMessageIds.forEach((id: number, index: number) => {
        const pair = Math.floor(index / 2)
        if (pair >= pairCount - count || imagePairs.has(pair)) kept.push(id)
        else removed.add(id)
      })
      messages.forEach((message: ChatMessage) => {
        if (removed.has(message.id)) selection.omitted.push({ messageId: message.id, role: message.role,
          content: message.content, reason })
      })
      selection.turns = turns
      selection.historyMessageIds = kept
      return { selection, input, contextTokens, exceedsContext: !fits }
    }
    count = high > pairCount ? Math.min(pairCount, Math.max(1, count * 2)) : Math.floor((Math.max(low, -1) + high) / 2)
  }
}
