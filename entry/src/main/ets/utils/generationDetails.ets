import { engineAverageTokenMs, intervalStatistics } from './generationTiming'
import { CLIENT_TTFT_METHOD } from './clientTtft'
import { ChatMessage, PerfMetrics } from '../models/ChatTypes'

export interface RunDetailRow {
  label: string
  value: string
}

function numberText(value: number | undefined, suffix: string = ''): string {
  return value !== undefined && Number.isFinite(value) ? `${Math.round(value * 100) / 100}${suffix}` : '未记录'
}

export function generationDetailRows(message: ChatMessage, includeDiagnostics: boolean = false): RunDetailRow[] {
  const metrics = message.perfMetrics
  const config = metrics?.configuration
  const settings = config?.settings
  const model = config?.model
  const timing = metrics?.outputTiming
  const rows: RunDetailRow[] = [
    { label: '模型', value: model?.name ?? message.modelName ?? '未记录' },
    { label: '首字时延（TTFT）',
      value: numberText(metrics?.ttftMethod === CLIENT_TTFT_METHOD ? metrics.ttft : undefined, ' ms') },
    { label: '请求总耗时', value: numberText(timing?.totalMs ?? (config?.finishedAt !== undefined &&
      config.startedAt !== undefined ? config.finishedAt - config.startedAt : undefined), ' ms') },
    { label: '输入 Token', value: numberText(metrics?.inputTokens) },
    { label: '复用的输入 Token', value: numberText(metrics?.reusedInputTokens) },
    { label: '输出 Token', value: `${metrics?.tokensEstimated ? '约 ' : ''}${numberText(metrics?.tokens)}` },
    { label: '预填充耗时', value: numberText(metrics?.nativeTiming?.prefillMs, ' ms') },
    { label: '解码耗时', value: numberText(metrics?.nativeTiming?.decodeMs, ' ms') }
  ]
  const vision = metrics?.nativeTiming?.visionMs
  if (vision !== undefined && vision > 0) {
    rows.push({ label: '视觉处理耗时', value: numberText(vision, ' ms') })
  }
  if (includeDiagnostics && timing !== undefined) {
    const engine = timing.engine
    rows.push(
      { label: 'App 估算 TPOT', value: numberText(metrics?.tpot, ' ms/Token') },
      { label: '输入准备耗时', value: numberText(timing.preparationMs, ' ms') },
      { label: 'MNN 首 Token 时延', value: numberText(engine?.firstTokenMs, ' ms') },
      { label: 'MNN 平均 Token 间隔', value: numberText(engineAverageTokenMs(engine), ' ms') },
      { label: 'MNN 采样耗时', value: numberText(engine?.samplingMs, ' ms') },
      { label: '输出收尾耗时', value: numberText(timing.completionTailMs, ' ms') }
    )
    const itl = !timing.traceTruncated ? intervalStatistics(engine?.tokenTimesMs ?? []) : undefined
    const chunks = !timing.traceTruncated ? intervalStatistics(timing.receivedChunkTimesMs ?? []) : undefined
    if (itl) rows.push({ label: 'MNN Token 间隔 P95（ITL）', value: numberText(itl.p95Ms, ' ms') + '（' + itl.count + ' 个间隔）' })
    if (chunks) rows.push({ label: 'App 文本块接收间隔 P95（ICL）', value: numberText(chunks.p95Ms, ' ms') + '（' + chunks.count + ' 个间隔）' })
  }
  const speed = metrics?.tokensPerSec
  if (includeDiagnostics && speed !== undefined && Number.isFinite(speed) && speed > 0) {
    const estimated = metrics?.tokensEstimated ? '约 ' : ''
    rows.push({ label: 'App 输出速度', value: `${estimated}${numberText(speed, ' tok/s')}` })
  }
  if (config === undefined) {
    rows.push({ label: '生成配置', value: '此条历史回答未保存' })
    return rows
  }
  return rows.concat([
    { label: '应用版本', value: config.environment?.appVersion ?? '未记录' },
    { label: '请求线程', value: numberText(model?.requestedThreads) },
    { label: '实际线程', value: numberText(model?.actualThreads) },
    { label: '最大输出 Token', value: numberText(config?.maxNewTokens) },
    { label: '深度思考', value: settings === undefined ? '未记录' : settings.thinkingEnabled === undefined ? '模型默认' :
      (settings.thinkingEnabled ? '开启' : '关闭') },
    { label: 'Temperature', value: numberText(settings?.temperature) },
    { label: 'Top-P', value: numberText(settings?.topP) },
    { label: 'Top-K', value: numberText(settings?.topK) },
    { label: '重复惩罚', value: numberText(settings?.repetitionPenalty) },
    { label: '频率惩罚', value: numberText(settings?.frequencyPenalty) },
    { label: '存在惩罚', value: numberText(settings?.presencePenalty) },
    { label: '惩罚窗口', value: numberText(settings?.penaltyWindow) }
  ])
}

export function generationDetailsText(message: ChatMessage): string {
  const lines = generationDetailRows(message, true).map(row => `${row.label}：${row.value}`)
  return ['运行记录', ...lines].join('\n')
}

// Export only approved numeric/configuration fields. Never serialize the message or settings wholesale.
export function generationDetailsJson(message: ChatMessage): string {
  const source = message.perfMetrics
  const config = source?.configuration
  const settings = config?.settings
  const model = config?.model
  const timing = source?.outputTiming
  const engine = timing?.engine
  const metrics: PerfMetrics | undefined = source === undefined ? undefined : {
    outputTiming: timing === undefined ? undefined : {
      method: timing.method, totalMs: timing.totalMs, preparationMs: timing.preparationMs,
      completionTailMs: timing.completionTailMs, traceTruncated: timing.traceTruncated,
      receivedChunkTimesMs: timing.receivedChunkTimesMs, dispatchDelaysMs: timing.dispatchDelaysMs,
      engine: engine === undefined ? undefined : {
        elapsedMs: engine.elapsedMs, firstTokenMs: engine.firstTokenMs, lastTokenMs: engine.lastTokenMs,
        samplingMs: engine.samplingMs, observedTokens: engine.observedTokens, terminalTokens: engine.terminalTokens,
        tokenTimingComplete: engine.tokenTimingComplete, traceTruncated: engine.traceTruncated,
        tokenTimesMs: engine.tokenTimesMs, chunkTimesMs: engine.chunkTimesMs, chunkTokenCounts: engine.chunkTokenCounts
      }
    },
    ttft: source.ttftMethod === CLIENT_TTFT_METHOD ? source.ttft : undefined, ttftMethod: source.ttftMethod, tpot: source.tpot, tokensPerSec: source.tokensPerSec, tokens: source.tokens,
    tokensEstimated: source.tokensEstimated, inputTokens: source.inputTokens,
    reusedInputTokens: source.reusedInputTokens, nativeTiming: source.nativeTiming === undefined ? undefined : {
      prefillMs: source.nativeTiming.prefillMs, decodeMs: source.nativeTiming.decodeMs,
      visionMs: source.nativeTiming.visionMs },
    configuration: config === undefined ? undefined : {
      environment: config.environment === undefined ? undefined : {
        appVersion: config.environment.appVersion, appVersionCode: config.environment.appVersionCode,
        deviceModel: config.environment.deviceModel, osVersion: config.environment.osVersion },
      maxNewTokens: config.maxNewTokens, startedAt: config.startedAt, finishedAt: config.finishedAt,
      model: model === undefined ? undefined : { id: model.id, name: model.name,
        sourceRepository: model.sourceRepository, sourceRevision: model.sourceRevision,
        requestedThreads: model.requestedThreads, actualThreads: model.actualThreads,
        runtimeLibrarySha256: model.runtimeLibrarySha256, configurationSha256: model.configurationSha256, fileManifestSha256: model.fileManifestSha256 },
      settings: { temperature: settings!.temperature, topP: settings!.topP, topK: settings!.topK,
        repetitionPenalty: settings!.repetitionPenalty, frequencyPenalty: settings!.frequencyPenalty,
        presencePenalty: settings!.presencePenalty, penaltyWindow: settings!.penaltyWindow,
        thinkingEnabled: settings!.thinkingEnabled }
    }
  }
  return JSON.stringify({ version: 1, stopReason: message.stopReason, metrics }, null, 2)
}
