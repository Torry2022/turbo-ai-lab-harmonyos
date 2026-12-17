import { GenerationResult, PerfMetrics } from '../models/ChatTypes'
import { CLIENT_TTFT_METHOD } from './clientTtft'
import { answerTextForContext, isLikelyIncompleteAssistantText } from './thinking'

export function finalAssistantAnswer(result: GenerationResult): string {
  return result.text
}

export function shouldIncludeAssistantInContext(answer: string, result: GenerationResult): boolean {
  if (result.text.trim().length <= 0 || answerTextForContext(answer).trim().length <= 0) {
    return false
  }
  if (result.stopReason === 'internal_error') return false
  return result.stopReason === 'eos' || result.stopReason === 'max_tokens' ||
    result.stopReason === 'user_stop' || result.stopReason === 'timeout' || !isLikelyIncompleteAssistantText(answer)
}

export function formatGenerationStatus(
  answer: string,
  includeInContext: boolean,
  result: GenerationResult
): string {
  const tokenText = result.generatedTokens > 0 ?
    `，${result.generatedTokensEstimated ? '约 ' : ''}${result.generatedTokens} tokens` : ''
  if (result.stopReason === 'max_tokens') {
    return `生成完成（${answer.length} 字符${tokenText}，达到最大输出）`
  }
  if (result.stopReason === 'user_stop') {
    return `已停止生成（${answer.length} 字符${tokenText}）`
  }
  if (result.stopReason === 'timeout') {
    return `生成超时（${answer.length} 字符${tokenText}，回答可能不完整）`
  }
  if (result.stopReason === 'internal_error') {
    return `生成异常（${answer.length} 字符${tokenText}，回答可能不完整）`
  }
  if (!includeInContext) {
    return `生成完成（${answer.length} 字符${tokenText}，可能被截断）`
  }
  return `生成完成（${answer.length} 字符${tokenText}）`
}

export function calculatePerfMetrics(
  firstChunkAt: number,
  generationFinishedAt: number,
  generatedTokens: number,
  tokensEstimated: boolean = false,
  clientTtftMs?: number
): PerfMetrics {
  const safeTokens = Math.max(0, generatedTokens)
  const decodedTokenIntervals = Math.max(0, safeTokens - 1)
  const decodeDuration = firstChunkAt > 0 ? Math.max(0, generationFinishedAt - firstChunkAt) : 0
  return {
    ttft: clientTtftMs, ttftMethod: CLIENT_TTFT_METHOD,
    tpot: decodedTokenIntervals > 0 ? Math.round(decodeDuration / decodedTokenIntervals * 100) / 100 : 0,
    tokensPerSec: decodedTokenIntervals > 0 && decodeDuration > 0 ?
      Math.round(decodedTokenIntervals / (decodeDuration / 1000) * 10) / 10 : 0,
    tokens: safeTokens,
    tokensEstimated
  }
}

export function formatPerfMetrics(metrics: PerfMetrics): string {
  const approximate = metrics.tokensEstimated ? '约 ' : ''
  const first = metrics.ttftMethod === CLIENT_TTFT_METHOD && metrics.ttft !== undefined ?
    'TTFT ' + Math.round(metrics.ttft) + ' ms' : ''
  const speed = metrics.tokensPerSec === undefined || metrics.tokensPerSec <= 0 ? '' :
    approximate + metrics.tokensPerSec + ' tok/s'
  return [first, speed, approximate + metrics.tokens + ' tokens'].filter((value: string) => value.length > 0).join('，')
}
