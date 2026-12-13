import { ModelLoadStage } from './ModelLoadDiagnostics'
import entry, { EmbeddingResult } from 'libentry.so'
import { ModelProfile } from '../models/ModelProfile'
import { ModelExecutionService } from './ModelExecutionService'
import { NativeInferenceService } from './NativeInferenceService'
import { ModelDirectoryPreflightService } from './ModelDirectoryPreflightService'

export class EmbeddingService {
  loadedId: string = ''
  dimension: number = 0
  requestedThreads: number = 0
  threads: number = 0
  activity: 'idle' | 'loading' | 'running' | 'releasing' = 'idle'

  get busy(): boolean { return this.activity !== 'idle' }

  async load(model: ModelProfile, threads: number,
    onStage?: (stage: ModelLoadStage) => void): Promise<void> {
    if (this.busy || this.loadedId.length > 0) throw new Error('请先释放已加载的向量模型')
    this.activity = 'loading'
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('embedding')
      onStage?.('checking')
      await new ModelDirectoryPreflightService().requireCompatible(model.configPath ?? '', false, [], false, true)
      onStage?.('runtime')
      const result: EmbeddingResult = await entry.embeddingAsync('load', model.configPath ?? '', threads, [])
      this.loadedId = model.id
      this.dimension = result.dimension
      this.requestedThreads = threads
      this.threads = result.threads
    } finally { release?.(); this.activity = 'idle' }
  }

  async encode(texts: string[]): Promise<EmbeddingResult> {
    if (this.busy) throw new Error('向量模型正在使用中')
    if (!this.loadedId) throw new Error('请先加载向量模型')
    this.activity = 'running'
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('embedding')
      return await entry.embeddingAsync('encode', '', 0, texts)
    } finally { release?.(); this.activity = 'idle' }
  }

  async release(): Promise<void> {
    if (this.busy) throw new Error('请等待向量任务结束')
    this.activity = 'releasing'
    let release: (() => void) | undefined
    try {
      await new NativeInferenceService().cancelTitleGeneration()
      release = ModelExecutionService.acquire('embedding')
      await entry.embeddingAsync('release', '', 0, [])
      this.loadedId = ''
      this.dimension = 0
      this.requestedThreads = 0
      this.threads = 0
    } finally { release?.(); this.activity = 'idle' }
  }
}
