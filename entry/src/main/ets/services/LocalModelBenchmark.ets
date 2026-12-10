import { engineAverageTokenMs } from '../utils/generationTiming'
import { common } from '@kit.AbilityKit'
import preferences from '@ohos.data.preferences'
import { ChatTurn, GenerationSettings } from '../models/ChatTypes'
import { NativeInferenceService } from './NativeInferenceService'
import { RuntimeStatsService } from './RuntimeStatsService'
import { CLIENT_TTFT_METHOD, FirstModelOutput, monotonicNowMs } from '../utils/clientTtft'

export const LOCAL_BENCHMARK_OUTPUT_LIMIT: number = 64
export const LOCAL_BENCHMARK_RUNS: number = 3
const BENCHMARK_PREFERENCES = 'local_model_benchmark_v1'
const HISTORY_PREFERENCES = 'local_model_benchmark_history_v1'

interface LocalBenchmarkRun {
  inputTokens: number
  outputTokens: number
  firstOutputMs: number
  requestTotalMs?: number
  prefillMs: number
  decodeMs: number
  engineTokenMs?: number
}

export interface LocalBenchmarkResult {
  completedAt: number
  ttftMethod?: string
  rateMethod?: string
  threads: number
  peakRssBytes: number
  runs: LocalBenchmarkRun[]
}

export interface LocalBenchmarkRecord {
  id: string
  modelId: string
  modelName?: string
  revision?: string
  result: LocalBenchmarkResult
}

export function benchmarkDate(completedAt: number): string {
  const date = new Date(completedAt)
  return `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()} ${date.toTimeString().slice(0, 5)}`
}

export function benchmarkMedian(values: number[]): number {
  const sorted = values.slice().sort((left, right) => left - right)
  return sorted[Math.floor(sorted.length / 2)]
}

export function benchmarkTokens(values: number[]): string {
  return values.every((value: number) => value === values[0]) ? `${values[0]}` : values.join(' / ')
}

export function benchmarkTime(values: number[]): string {
  return `${benchmarkMedian(values).toFixed(0)} ms`
}

function runRate(run: LocalBenchmarkRun, method?: string): number {
  if (method === 'engine_token_ready_v1') {
    return run.engineTokenMs !== undefined && run.engineTokenMs > 0 ? 1000 / run.engineTokenMs : 0
  }
  return run.decodeMs > 0 ? run.outputTokens * 1000 / run.decodeMs : 0
}

export function benchmarkRate(result: LocalBenchmarkResult): string {
  const rates = result.runs.map(run => runRate(run, result.rateMethod)).filter(rate => rate > 0)
  return rates.length === 0 ? '未取得' : `${benchmarkMedian(rates).toFixed(1)} tok/s`
}

export type TrialComparisonMetric = 'firstOutput' | 'prefill' | 'decode' | 'rate' | 'memory'

export interface TrialComparison {
  first?: number
  second?: number
  leading: number
  separated: boolean
  difference: number
}

function trialMeasurements(result: LocalBenchmarkResult, metric: TrialComparisonMetric): number[] {
  if (metric === 'memory') {
    const mib = result.peakRssBytes / 1048576
    return mib > 0 ? [Math.round(mib)] : []
  }
  return result.runs.map(run => {
    if (metric === 'rate') return Math.round(runRate(run, result.rateMethod) * 10) / 10
    if (metric === 'prefill') return Math.round(run.prefillMs)
    if (metric === 'decode') return Math.round(run.decodeMs)
    return Math.round(run.firstOutputMs)
  }).filter(value => Number.isFinite(value) && value > 0)
}

export function compareTrialMetric(first: LocalBenchmarkRecord, second: LocalBenchmarkRecord,
  metric: TrialComparisonMetric): TrialComparison {
  const firstValues = trialMeasurements(first.result, metric)
  const secondValues = trialMeasurements(second.result, metric)
  const comparison: TrialComparison = {
    first: firstValues.length > 0 ? benchmarkMedian(firstValues) : undefined,
    second: secondValues.length > 0 ? benchmarkMedian(secondValues) : undefined,
    leading: 0, separated: false, difference: 0
  }
  // RSS includes the rest of the process. Show each observed peak without ranking it.
  if (metric === 'memory' || comparison.first === undefined || comparison.second === undefined ||
    comparison.first === comparison.second || firstValues.length !== LOCAL_BENCHMARK_RUNS ||
    secondValues.length !== LOCAL_BENCHMARK_RUNS) return comparison
  if (metric === 'rate' && first.result.rateMethod !== second.result.rateMethod) return comparison
  if (metric === 'firstOutput' && first.result.ttftMethod !== second.result.ttftMethod) return comparison

  if (metric !== 'firstOutput') {
    const baseline = first.result.runs[0]
    if (first.modelId !== second.modelId || !first.revision || first.revision !== second.revision ||
      [...first.result.runs, ...second.result.runs].some(run =>
        run.inputTokens !== baseline.inputTokens ||
        (metric !== 'prefill' && run.outputTokens !== baseline.outputTokens))) return comparison
  }

  const higherIsFaster = metric === 'rate'
  comparison.leading = (higherIsFaster ? comparison.first > comparison.second : comparison.first < comparison.second) ? 1 : 2
  comparison.difference = Math.abs(comparison.first - comparison.second)
  const ahead = comparison.leading === 1 ? firstValues : secondValues
  const behind = comparison.leading === 1 ? secondValues : firstValues
  comparison.separated = higherIsFaster ? Math.min(...ahead) > Math.max(...behind) : Math.max(...ahead) < Math.min(...behind)
  return comparison
}

export function benchmarkMemory(result: LocalBenchmarkResult): string {
  const bytes = result.peakRssBytes
  return bytes > 0 ? `${(bytes / 1048576).toFixed(0)} MiB` : '未取得'
}

export class LocalModelBenchmark {
  private stats: RuntimeStatsService = new RuntimeStatsService()

  async read(context: common.UIAbilityContext, modelId: string): Promise<LocalBenchmarkResult | undefined> {
    return (await this.history(context)).find((record: LocalBenchmarkRecord) => record.modelId === modelId)?.result
  }

  async history(context: common.UIAbilityContext): Promise<LocalBenchmarkRecord[]> {
    const records: LocalBenchmarkRecord[] = []
    const store = await preferences.getPreferences(context, HISTORY_PREFERENCES)
    const keys = Object.keys(await store.getAll())
    for (const key of keys) {
      try {
        const raw = String(await store.get(key, ''))
        const record = JSON.parse(raw) as LocalBenchmarkRecord
        if (record.result.runs.length === LOCAL_BENCHMARK_RUNS) records.push(record)
      } catch (_) {}
    }

    // Keep the previous per-model results available without rewriting old data.
    const legacy = await preferences.getPreferences(context, BENCHMARK_PREFERENCES)
    const modelIds = Object.keys(await legacy.getAll())
    for (const modelId of modelIds) {
      try {
        const raw = String(await legacy.get(modelId, ''))
        const result = JSON.parse(raw) as LocalBenchmarkResult
        if (result.runs.length === LOCAL_BENCHMARK_RUNS) {
          records.push({ id: `legacy:${modelId}`, modelId, result })
        }
      } catch (_) {}
    }
    return records.sort((left, right) => right.result.completedAt - left.result.completedAt)
  }

  async save(context: common.UIAbilityContext, record: LocalBenchmarkRecord): Promise<void> {
    const store = await preferences.getPreferences(context, HISTORY_PREFERENCES)
    await store.put(record.id, JSON.stringify(record))
    await store.flush()
  }

  async run(native: NativeInferenceService, supportsThinking: boolean, canceled: () => boolean,
    reportProgress: (message: string) => void, stripLeadingSeparator: boolean = false): Promise<LocalBenchmarkResult | undefined> {
    const settings: GenerationSettings = {
      thinkingEnabled: supportsThinking ? false : undefined,
      temperature: 0.1, topP: 1, topK: 1, repetitionPenalty: 1,
      frequencyPenalty: 0, presencePenalty: 0, penaltyWindow: 64
    }
    const prompt: ChatTurn[] = [{
      role: 'user',
      content: '请用中文写一段约三百字的短文，介绍城市图书馆如何服务不同年龄的读者。' +
        '从儿童阅读、学习空间、无障碍设施和社区活动四方面展开，每个方面举一个实际例子。直接写正文。'
    }]
    const request = await native.beginChatRequest()
    try {
      const threads = native.modelThreadInfo().chat.actual
      const runs: LocalBenchmarkRun[] = []
      let peakRssBytes = 0
      for (let index = 0; index <= LOCAL_BENCHMARK_RUNS; index++) {
        if (canceled()) return undefined
        reportProgress(index === 0 ? '正在预热' : `正在测速 ${index}/${LOCAL_BENCHMARK_RUNS}`)
        const firstModelOutput = new FirstModelOutput()
        const sampleRss = async (): Promise<void> => {
          try { peakRssBytes = Math.max(peakRssBytes, (await this.stats.readSample()).rssBytes) } catch (_) {}
        }
        const timer = index > 0 ? setInterval(() => { sampleRss() }, 1000) : -1
        try {
          const startedAt = monotonicNowMs()
          const result = await native.generateText(prompt, LOCAL_BENCHMARK_OUTPUT_LIMIT, settings, (chunk: string) => {
            firstModelOutput.observe(chunk, stripLeadingSeparator)
          }, request)
          const requestTotalMs = monotonicNowMs() - startedAt
          const firstOutputMs = firstModelOutput.elapsed(startedAt)
          if (canceled()) return undefined
          const timing = result.nativeTiming
          if ((result.stopReason !== 'eos' && result.stopReason !== 'max_tokens') ||
            result.inputTokens === undefined || result.generatedTokens <= 0 || timing === undefined || firstOutputMs === undefined) {
            throw new Error('测速未取得完整结果')
          }
          if (index > 0) {
            await sampleRss()
            runs.push({ inputTokens: result.inputTokens, outputTokens: result.generatedTokens,
              firstOutputMs, requestTotalMs, prefillMs: timing.prefillMs, decodeMs: timing.decodeMs,
              engineTokenMs: engineAverageTokenMs(result.engineTiming) })
          }
        } finally {
          if (timer >= 0) clearInterval(timer)
        }
      }
      if (canceled()) return undefined
      return { completedAt: Date.now(), ttftMethod: CLIENT_TTFT_METHOD, rateMethod: 'engine_token_ready_v1', threads, peakRssBytes, runs }
    } finally {
      request.release()
    }
  }
}
