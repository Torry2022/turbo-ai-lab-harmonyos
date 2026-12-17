import { ChatConversation } from '../models/ChatHistoryTypes'
import { ChatTurn, GenerationResult } from '../models/ChatTypes'
import { parseAssistantText } from '../utils/thinking'

export interface ConversationTitleRequest {
  id: string
  signature: string
  turns: ChatTurn[]
  cancelled: boolean
  discarded?: boolean
}

export function conversationTitleSignature(conversation: ChatConversation): string {
  const question = conversation.messages.find((message) => message.role === 'user' && message.kind !== 'notice')
  if (question === undefined) return ''
  const index = conversation.messages.indexOf(question)
  const answer = conversation.messages.slice(index + 1).find((message) =>
    message.kind !== 'notice' && (message.role === 'user' || message.role === 'assistant'))
  if (answer?.role !== 'assistant' || answer.generationState !== 'complete' || !answer.includeInContext) return ''
  return JSON.stringify([question.id, question.content])
}

function titleExcerpt(text: string, limit: number): string {
  const characters = Array.from(text.trim())
  if (characters.length <= limit) return characters.join('')
  const headLength = Math.floor(limit / 2)
  return characters.slice(0, headLength).join('') + '\n[中间内容省略]\n' +
    characters.slice(-(limit - headLength)).join('')
}

export function prepareConversationTitle(conversation: ChatConversation): ConversationTitleRequest | undefined {
  if (conversation.titleSource !== 'temporary') return undefined
  const signature = conversationTitleSignature(conversation)
  if (!signature) return undefined
  const question = conversation.messages.find((message) => message.role === 'user' && message.kind !== 'notice')!
  const questionText = titleExcerpt(question.content, 512)
  if (!questionText) return undefined
  return {
    id: conversation.id, signature, cancelled: false,
    turns: [
      { role: 'system', content: '为用户的提问生成简短的标题。中文问题用中文，英文问题用英文。' },
      { role: 'user', content: `原文：${questionText}\n将上面的问题改写为标题，保留关键词，删去回答格式要求。不要回答问题。只写标题。` }
    ]
  }
}

export function cleanConversationTitle(result: GenerationResult): string {
  if (result.stopReason !== 'eos') return ''
  const title = parseAssistantText(result.text).answer.trim()
    .replace(/^[“"'「]+|[”"'」]+$/g, '').trim()
  // A small model may solve the question instead of naming it. Keep the question preview.
  if (/^[\d\s.,，。%％+\-−×÷*/=()（）]+$/.test(title)) return ''
  const nonAsciiLength = Array.from(title.replace(/[\x20-\x7E]/g, '')).length
  return title.length > 0 && !/[\r\n]/.test(title) && Array.from(title).length <= 100 &&
    nonAsciiLength <= 32 ? title : ''
}

// One background task per app. Pending requests contain only the bounded prompt and
// first-turn signature; no native calls are queued until the idle timer fires.
export class ConversationTitleService {
  private pending: Map<string, ConversationTitleRequest> = new Map()
  private attempted: Map<string, string> = new Map()
  private active?: ConversationTitleRequest
  private timer: number = -1
  private disposed: boolean = false
  private ready: () => boolean
  private generate: (turns: ChatTurn[]) => Promise<GenerationResult>
  private cancel: () => Promise<void>
  private apply: (request: ConversationTitleRequest, title: string) => Promise<void>

  constructor(
    ready: () => boolean,
    generate: (turns: ChatTurn[]) => Promise<GenerationResult>,
    cancel: () => Promise<void>,
    apply: (request: ConversationTitleRequest, title: string) => Promise<void>
  ) {
    this.ready = ready
    this.generate = generate
    this.cancel = cancel
    this.apply = apply
  }

  enqueue(conversation: ChatConversation): void {
    const request = prepareConversationTitle(conversation)
    if (request === undefined || this.disposed || this.attempted.get(request.id) === request.signature) return
    if (this.active?.id === request.id && this.active.signature === request.signature) return
    this.pending.delete(request.id)
    this.pending.set(request.id, request)
    while (this.pending.size > 8) this.pending.delete(Array.from(this.pending.keys())[0])
    clearTimeout(this.timer)
    this.timer = -1
    this.resume()
  }

  pause(): void {
    clearTimeout(this.timer)
    this.timer = -1
    if (this.active !== undefined && !this.active.cancelled) {
      this.active.cancelled = true
      this.cancel()
    }
  }

  resume(): void {
    if (this.disposed || !this.ready()) {
      this.pause()
      return
    }
    if (this.timer >= 0 || this.active !== undefined || this.pending.size === 0) return
    this.timer = setTimeout(() => { this.drain() }, 1800)
  }

  forget(id?: string): void {
    if (id === undefined) {
      this.pending.clear()
      this.attempted.clear()
    } else {
      this.pending.delete(id)
      this.attempted.delete(id)
    }
    if (this.active !== undefined && (id === undefined || this.active.id === id)) {
      this.active.discarded = true
      this.pause()
    }
  }

  dispose(): void {
    this.disposed = true
    this.pause()
    this.pending.clear()
    this.attempted.clear()
  }

  private async drain(): Promise<void> {
    this.timer = -1
    if (this.disposed || this.active !== undefined || !this.ready()) return
    const requests = Array.from(this.pending.values())
    const request = requests[requests.length - 1]
    if (request === undefined) return
    this.pending.delete(request.id)
    this.active = request
    try {
      const result = await this.generate(request.turns)
      if (result.stopReason === 'user_stop') request.cancelled = true
      if (!request.cancelled && !this.disposed) {
        this.attempted.set(request.id, request.signature)
        while (this.attempted.size > 32) this.attempted.delete(Array.from(this.attempted.keys())[0])
        const title = cleanConversationTitle(result)
        if (title) await this.apply(request, title)
      }
    } catch (_) {
      if (!request.cancelled) this.attempted.set(request.id, request.signature)
    } finally {
      this.active = undefined
      while (this.attempted.size > 32) this.attempted.delete(Array.from(this.attempted.keys())[0])
      if (request.cancelled && !request.discarded && !this.disposed && !this.pending.has(request.id)) {
        const newer = this.pending
        this.pending = new Map()
        this.pending.set(request.id, {
          id: request.id, signature: request.signature, turns: request.turns, cancelled: false
        })
        newer.forEach((item: ConversationTitleRequest, id: string) => this.pending.set(id, item))
        while (this.pending.size > 8) this.pending.delete(Array.from(this.pending.keys())[0])
      }
      this.resume()
    }
  }
}
