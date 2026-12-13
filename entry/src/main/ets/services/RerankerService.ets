import { ModelLoadStage } from './ModelLoadDiagnostics'
import { ModelExecutionService } from './ModelExecutionService'
import { NativeInferenceService } from './NativeInferenceService'
import entry from 'libentry.so'
import { ModelProfile } from '../models/ModelProfile'
import { ModelDirectoryPreflightService } from './ModelDirectoryPreflightService'

let active: boolean = false
export function isRerankerActive(): boolean { return active }

export class RerankerService {
  loadedId: string = ''
  activity: 'idle' | 'loading' | 'running' | 'releasing' = 'idle'

  get busy(): boolean { return this.activity !== 'idle' }
  private cancelled: boolean = false

  async load(model: ModelProfile, threads: number, tokens: number,
    onStage?: (stage: ModelLoadStage) => void): Promise<void> {
    if (active || this.busy || this.loadedId.length > 0) throw new Error('请先释放已加载的重排模型')
    active = true
    this.activity = 'loading'
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('rerank')
      onStage?.('checking')
      await new ModelDirectoryPreflightService().requireCompatible(model.configPath ?? '', false, [], false)
      onStage?.('runtime')
      await entry.rerankerAsync('load', model.configPath ?? '', threads, tokens, '', [])
      this.loadedId = model.id
    } finally { release?.(); this.activity = 'idle'; active = false }
  }

  async score(query: string, documents: string[], prepare: () => Promise<void>): Promise<number[]> {
    if (active || this.busy) throw new Error('重排模型正在使用中')
    if (this.loadedId.length === 0) throw new Error('请先加载重排模型')
    active = true
    this.activity = 'running'
    this.cancelled = false
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('rerank')
      await prepare()
      if (this.cancelled) throw new Error('重排已取消')
      return await entry.rerankerAsync('score', '', 0, 0, query, documents)
    } finally { release?.(); this.activity = 'idle'; active = false }
  }

  cancel(): void { this.cancelled = true; entry.rerankerCancel() }

  async release(): Promise<void> {
    if (active || this.busy) throw new Error('请等待重排任务结束')
    active = true
    this.activity = 'releasing'
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('rerank')
      await entry.rerankerAsync('release', '', 0, 0, '', [])
      this.loadedId = ''
    } finally { release?.(); this.activity = 'idle'; active = false }
  }
}
