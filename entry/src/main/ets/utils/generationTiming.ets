import { EngineGenerationTiming, GenerationResult, PerfMetrics } from '../models/ChatTypes'

export interface IntervalStatistics {
  count: number
  meanMs: number
  p50Ms: number
  p95Ms: number
  p99Ms: number
  maxMs: number
}

export const GENERATION_TIMING_METHOD = 'monotonic_output_v1'

export function intervalStatistics(times: number[]): IntervalStatistics | undefined {
  if (times.length < 2) return undefined
  const gaps = times.slice(1).map((time: number, index: number): number => time - times[index])
  if (gaps.some((gap: number): boolean => !Number.isFinite(gap) || gap < 0)) return undefined
  const sorted = gaps.slice().sort((left: number, right: number): number => left - right)
  const count = sorted.length
  return {
    count, meanMs: sorted.reduce((sum: number, gap: number): number => sum + gap, 0) / count,
    p50Ms: sorted[Math.ceil(count * 0.5) - 1], p95Ms: sorted[Math.ceil(count * 0.95) - 1],
    p99Ms: sorted[Math.ceil(count * 0.99) - 1], maxMs: sorted[count - 1]
  }
}

export function engineAverageTokenMs(engine: EngineGenerationTiming | undefined): number | undefined {
  if (!engine?.tokenTimingComplete || engine.observedTokens < 2 ||
    engine.firstTokenMs === undefined || engine.lastTokenMs === undefined) return undefined
  return (engine.lastTokenMs - engine.firstTokenMs) / (engine.observedTokens - 1)
}

export class GenerationOutputTiming {
  private readonly startedAt: number
  private readonly trace: boolean
  private lastChunkAt?: number
  private readonly receivedChunkTimesMs: number[] = []
  private readonly dispatchDelaysMs: number[] = []
  private traceTruncated: boolean = false

  constructor(startedAt: number, trace: boolean = false) {
    this.startedAt = startedAt
    this.trace = trace
  }

  observe(chunk: string, receivedAt: number, dispatchDelayMs?: number): void {
    if (chunk.length === 0) return
    this.lastChunkAt = receivedAt
    if (!this.trace) return
    if (this.receivedChunkTimesMs.length >= 32768) {
      this.traceTruncated = true
      return
    }
    this.receivedChunkTimesMs.push(receivedAt - this.startedAt)
    if (dispatchDelayMs !== undefined) this.dispatchDelaysMs.push(dispatchDelayMs)
  }

  apply(metrics: PerfMetrics, result: GenerationResult, finishedAt: number, preparationMs?: number): void {
    const totalMs = Math.max(0, finishedAt - this.startedAt)
    const tpot = metrics.ttft !== undefined && result.generatedTokens > 1 && totalMs > metrics.ttft ?
      (totalMs - metrics.ttft) / (result.generatedTokens - 1) : undefined
    metrics.tpot = tpot === undefined ? undefined : Math.round(tpot * 100) / 100
    metrics.tokensPerSec = tpot === undefined ? undefined : Math.round(10000 / tpot) / 10
    metrics.outputTiming = {
      method: GENERATION_TIMING_METHOD, totalMs, preparationMs,
      completionTailMs: this.lastChunkAt === undefined ? undefined : Math.max(0, finishedAt - this.lastChunkAt),
      engine: result.engineTiming, traceTruncated: this.traceTruncated || result.engineTiming?.traceTruncated === true,
      receivedChunkTimesMs: this.trace ? this.receivedChunkTimesMs : undefined,
      dispatchDelaysMs: this.trace && this.dispatchDelaysMs.length === this.receivedChunkTimesMs.length ?
        this.dispatchDelaysMs : undefined
    }
  }
}
