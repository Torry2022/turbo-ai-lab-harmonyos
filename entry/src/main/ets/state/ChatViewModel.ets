import { GenerationOutputTiming } from '../utils/generationTiming'
import { EmbeddingResult } from 'libentry.so'
import { FirstModelOutput, monotonicNowMs } from '../utils/clientTtft'
import { EmbeddingService } from '../services/EmbeddingService'
import { captureGenerationConfiguration } from '../utils/generationSnapshot'
import { ApiGenerationRun } from '../services/OpenAiApiServer'
import { calculatePerfMetrics } from '../utils/generationText'
import { ModelExecutionService, ModelTaskOwner } from '../services/ModelExecutionService'
import { CLI_CONTROL_PORT, CliApiState, CliCommand, CliControlError, CliImportedModel, CliModel,
  CliModelList, CliModelState, CliModelType, CliReady, CliScanResult, CliStatus, parseCliCommand } from '../services/CliControl'
import { ApiServerCallbacks } from '../services/OpenAiApiServer'
import { downloadApiImage, invalidImageError } from '../services/ApiImageDownload'
import fs from '@ohos.file.fs'
import { StreamingDisplay, STREAM_DISPLAY_INTERVAL_MS } from '../utils/streamingDisplay'
import util from '@ohos.util'
import { modelThinkingSupport } from '../utils/modelThinking'
import { RerankerService } from '../services/RerankerService'
import { ConversationTitleService, ConversationTitleRequest, conversationTitleSignature } from '../services/ConversationTitleService'
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit'
import { decide, loadDecision, isDecisionLoaded, isDecisionReady, DecisionRuntimeState, observeDecisionRuntime, releaseDecision, loadedDecisionModel } from '../services/DecisionService'
import { LAYA_MODEL_ID, LAYA_MODEL_DIRECTORY, usesLaya } from '../models/LayaModelConfig'
import { ChatConversation, ChatConversationSummary, ChatHistorySearchResult, conversationTitle } from '../models/ChatHistoryTypes'
import { ChatHistoryService } from '../services/ChatHistoryService'
import { ChatDataService, PendingChatRestore } from '../services/ChatDataService'
import { bundleManager, common } from '@kit.AbilityKit'
import preferences from '@ohos.data.preferences'
import statvfs from '@ohos.file.statvfs'
import { LocalModelBenchmark, LocalBenchmarkRecord, LocalBenchmarkResult } from '../services/LocalModelBenchmark'
import { ModelLoadAttempt, ModelLoadDiagnostics, modelLoadDiagnosticText } from '../services/ModelLoadDiagnostics'
import cryptoFramework from '@ohos.security.cryptoFramework'
import { chatImageUris, setChatImages, ChatContextSnapshot, ChatMessage, ChatTurn, ImagePayload, GenerationResult, GenerationSettings, PerfMetrics } from '../models/ChatTypes'
import { chatContextWindowTokens, declaredContextTokens, fitConversationImages, modelMetadataFilename, prepareChatContext, PreparedChatContext } from '../utils/chatContext'
import { ImportedModelDraft } from '../models/ImportedModelTypes'
import {
  CatalogModelType,
  BuiltinModelDownloadSpec,
  ModelDownloadSource,
  BuiltinModelInstallProgress,
  MODEL_CATALOG_FILTER_ALL,
  ModelCatalogItem,
  isBundledPresetCatalogItem
} from '../models/BuiltinModelDownloadTypes'
import {
  ModelCatalogLoadResult,
  ModelCatalogRefreshResult
} from '../models/ModelCatalogTypes'
import {
  DEFAULT_FREQUENCY_PENALTY,
  DEFAULT_MAX_NEW_TOKENS,
  DEFAULT_PENALTY_WINDOW,
  DEFAULT_PRESENCE_PENALTY,
  DEFAULT_REPETITION_PENALTY,
  DEFAULT_TEMPERATURE,
  DEFAULT_THREAD_NUM,
  DEFAULT_TOP_K,
  DEFAULT_TOP_P,
  GenerationDefaults,
  MAX_GENERATION_TOKENS,
  ModelProfile
} from '../models/ModelProfile'
import { EMPTY_RUNTIME_STATS, EMPTY_STORAGE_STATS, RuntimeStats, StorageStats } from '../models/RuntimeStats'
import { ImagePayloadService } from '../services/ImagePayloadService'
import { BuiltinModelInstallService } from '../services/BuiltinModelInstallService'
import { ModelImportService } from '../services/ModelImportService'
import { ModelCatalogService } from '../services/ModelCatalogService'
import { catalogCapabilityLabels, catalogCompatibilityMessage, isPinnedModelDownload } from '../utils/modelCatalog'
import { NativeInferenceService, ChatRequestExecution } from '../services/NativeInferenceService'
import { BackgroundTaskService } from '../services/BackgroundTaskService'
import {
  ApiGenerationRequest,
  ApiRuntimeSnapshot,
  PreparedApiDecision,
  ApiServerModel,
  OpenAiApiServer
} from '../services/OpenAiApiServer'
import { RuntimeStatsService } from '../services/RuntimeStatsService'
import {
  SpeechRecognitionCallbacks,
  SpeechRecognitionService
} from '../services/SpeechRecognitionService'
import {
  GenerationStreamUpdate,
  GenerationWorkflow,
  GenerationWorkflowResult
} from '../services/GenerationWorkflow'
import { ModelDeleteResult, ModelLifecycleService } from '../services/ModelLifecycleService'
import { calculateDownloadProgress } from '../utils/downloadProgress'
import { formatDownloadError, formatError } from '../utils/formatters'
import { reorderVisibleModelIds } from '../utils/modelDrag'
import { ChatSession } from './ChatSession'
import { ModelManager } from './ModelManager'

export interface ApiServerLogEntry {
  id: number
  time: string
  level: string
  message: string
}

export interface LoadedModelEntry {
  type: ModelTaskOwner
  category: string
  name: string
}

export interface MonitorModelState {
  label: string
  name: string
  status: string
}

interface ConversationDraft {
  text: string
  images: string[]
}

interface ModelDownloadCompletion {
  modelName: string
  category?: CatalogModelType
  autoLoadModelId: string
  startApi: boolean
}

@Observed
export class ChatViewModel {
  messages: ChatMessage[] = []
  inputText: string = ''
  selectedImageUris: string[] = []

  get selectedImageUri(): string { return this.selectedImageUris[0] ?? '' }
  set selectedImageUri(uri: string) { this.selectedImageUris = uri ? [uri] : [] }
  busy: boolean = false
  generating: boolean = false
  generationStopping: boolean = false
  speechRecognitionStarting: boolean = false
  speechRecognizing: boolean = false
  speechRecognitionStopping: boolean = false
  speechDetected: boolean = false
  loaded: boolean = false
  status: string = '模型未加载'
  private statusTone: 'neutral' | 'success' | 'warning' | 'error' = 'neutral'
  conversations: ChatConversationSummary[] = []
  activeConversationId: string = ''
  historyReady: boolean = false
  historyBusy: boolean = false
  historyError: string = ''
  private skipEditConfirmation: boolean = false
  historySearchText: string = ''
  historySearchResults: ChatHistorySearchResult[] = []
  historySearching: boolean = false
  historySearchError: string = ''
  highlightedMessageId: number = 0
  private historySearchTimer: number = -1
  private historySearchSerial: number = 0
  private activeConversation?: ChatConversation
  private historyService: ChatHistoryService = new ChatHistoryService()
  private conversationDrafts: Map<string, ConversationDraft> = new Map()
  private inputRevision: number = 0
  private historyTimer: number = -1
  private historyCloseHandler: () => boolean = () => false
  maxNewTokens: number = DEFAULT_MAX_NEW_TOKENS
  threadMax: number = 16
  decisionThreads: number = 4
  threadNum: number = DEFAULT_THREAD_NUM
  temperature: number = DEFAULT_TEMPERATURE
  topP: number = DEFAULT_TOP_P
  topK: number = DEFAULT_TOP_K
  repetitionPenalty: number = DEFAULT_REPETITION_PENALTY
  frequencyPenalty: number = DEFAULT_FREQUENCY_PENALTY
  presencePenalty: number = DEFAULT_PRESENCE_PENALTY
  penaltyWindow: number = DEFAULT_PENALTY_WINDOW
  private chatLoadCheckSerial: number = 0
  private loadedModelThreads: number = 0
  private loadedModelPath: string = ''
  private decisionLoadedThreads: number = 0
  private rerankLoadedThreads: number = 0
  private rerankLoadedTokens: number = 0
  runtimeConfigDirty: boolean = false
  startupAutoLoadEnabled: boolean = false
  startupModelId: string = ''
  showModelLoadDialog: boolean = false
  modelLoadTarget: 'chat' | 'decision' | 'rerank' | 'embedding' = 'chat'
  private chatReleasing: boolean = false
  modelLoading: boolean = false
  modelLoadElapsedSeconds: number = 0
  modelLoadMessage: string = '准备加载本地模型'
  showBuiltinModelInstallDialog: boolean = false
  builtinModelInstalling: boolean = false
  builtinModelInstallProgress: number = 0
  builtinModelInstallMessage: string = '内置模型目录缺失，请先下载模型文件。'
  builtinModelInstallFileName: string = ''
  builtinModelInstallModelName: string = ''
  builtinModelInstallSourceName: string = 'ModelScope'
  builtinModelInstallSources: ModelDownloadSource[] = []
  builtinModelInstallSelectedSource: string = ''
  builtinModelInstallDownloadedBytes: number = 0
  builtinModelInstallTotalBytes: number = 0
  builtinModelInstallError: string = ''
  builtinModelInstallCanceled: boolean = false
  modelDownloadTaskActive: boolean = false
  private modelDownloadCompletionCategory?: CatalogModelType
  private modelDownloadCompletionTimer: number = -1
  private pendingModelDownloadCompletion?: ModelDownloadCompletion
  private pendingModelDownloadFailure: boolean = false
  localBenchmarkModelId: string = ''
  localBenchmarkMessage: string = ''
  localBenchmarkRunning: boolean = false
  localBenchmarkResult?: LocalBenchmarkResult
  private localBenchmarkCanceled: boolean = false
  modelTrialHistory: LocalBenchmarkRecord[] = []
  modelTrialHistoryLoading: boolean = false
  modelTrialHistoryMessage: string = ''
  modelLoadFailure?: ModelLoadAttempt
  lastModelLoadIssue?: ModelLoadAttempt
  modelDownloadDiscarding: boolean = false
  thinkingSupported: boolean = false
  contextWindowTokens: number = 0
  contextWindowStatus: 'reading' | 'unavailable' | 'notInstalled' | 'default' | 'declared' = 'reading'
  thinkingEnabled: boolean = true
  private thinkingDefaultEnabled: boolean = true
  private thinkingOverrides: Record<string, boolean | undefined> = {}
  private thinkingSettingsReady: boolean = false
  private thinkingReadSerial: number = 0
  modelPageCategory: CatalogModelType = 'chat'
  modelMarketCategory: CatalogModelType = 'chat'
  showModelMarketDialog: boolean = false
  modelMarketSearchText: string = ''
  modelMarketCapabilityFilter: string = MODEL_CATALOG_FILTER_ALL
  private marketInstallCheckSerial: number = 0
  modelMarketInstalledIds: string[] = []
  modelCatalogRefreshing: boolean = false
  modelCatalogStatus: string = '正在读取模型目录...'
  modelCatalogSource: string = '内置目录'
  modelCatalogVersion: number = 0
  modelCatalogPublishedAt: string = ''
  modelImporting: boolean = false
  modelScanning: boolean = false
  modelImportMessage: string = ''
  editingImportedModelId: string = ''
  importedModelNameInput: string = ''
  importedModelShortNameInput: string = ''
  importedModelDescriptionInput: string = ''
  importedModelSystemPromptInput: string = ''
  showDeleteModelDialog: boolean = false
  pendingDeleteModelId: string = ''
  decisionReady: boolean = false
  decisionRuntimeState: DecisionRuntimeState = 'idle'
  apiServerRunning: boolean = false
  apiServerStarting: boolean = false
  apiServerPortInput: string = '8080'
  apiServerRequireKey: boolean = true
  apiServerKey: string = ''
  apiServerAddress: string = 'http://设备局域网 IP:8080'
  apiRequestKind: string = ''
  apiServerStatus: string = 'API 服务未启动'
  apiServerRequestCount: number = 0
  apiServerLogs: ApiServerLogEntry[] = []
  stats: RuntimeStats = EMPTY_RUNTIME_STATS
  storageStats: StorageStats = EMPTY_STORAGE_STATS
  streamingChars: number = 0
  private streamDisplayMessageId: number = 0
  private streamDisplay: StreamingDisplay = new StreamingDisplay()
  private streamDisplayFramePending: boolean = false
  private streamDisplaySerial: number = 0
  private streamDisplayUpdatedAt: number = 0
  private postStreamFrame: (callback: () => void) => void = (callback: () => void) => {
    setTimeout(callback, STREAM_DISPLAY_INTERVAL_MS)
  }
  latestPerfMetrics?: PerfMetrics
  appVersion: string = ''
  appVersionCode: number = 0
  chatScroller: Scroller = new Scroller()

  private filesDir: string = ''
  private context?: common.UIAbilityContext
  private modelLoadTimer: number = -1
  private modelLoadStartedAt: number = 0
  private autoScrollPending: boolean = false
  private autoScrollSmooth: boolean = false
  private streamScrollEnd: number = -1
  private chatScrollTargetId: number = 0
  private chatAutoScrollEnabled: boolean = true
  private notifyCallback: () => void = () => {}
  private toastCallback: (message: string) => void = (_message: string) => {}
  private session: ChatSession = new ChatSession()
  private modelManager: ModelManager = new ModelManager()
  private nativeService: NativeInferenceService = new NativeInferenceService()
  private localBenchmark: LocalModelBenchmark = new LocalModelBenchmark()
  private modelLoadDiagnostics: ModelLoadDiagnostics = new ModelLoadDiagnostics()
  private titleForeground: boolean = true
  private titleService: ConversationTitleService = new ConversationTitleService(
    () => this.canGenerateConversationTitle(),
    (turns: ChatTurn[]) => this.nativeService.generateTitle(turns),
    () => this.nativeService.cancelTitleGeneration(),
    (request: ConversationTitleRequest, title: string) => this.applyConversationTitle(request, title)
  )

  private imageService: ImagePayloadService = new ImagePayloadService()
  private modelCatalogRefreshFailed: boolean = false
  private modelCatalogService: ModelCatalogService = new ModelCatalogService()
  private builtinModelInstallService: BuiltinModelInstallService =
    new BuiltinModelInstallService(this.modelCatalogService)
  private modelImportService: ModelImportService = new ModelImportService()
  private statsService: RuntimeStatsService = new RuntimeStatsService()
  private speechRecognitionService: SpeechRecognitionService = new SpeechRecognitionService()
  private apiCallbacks: ApiServerCallbacks = {
    embeddingModel: () => this.loadedEmbedding(),
    embeddings: (texts: string[]) => this.runApiEmbeddings(texts),
    isEmbeddingBusy: () => this.busy || this.modelLoading || this.embedder.busy,
    rerankModel: () => this.loadedReranker(),
    rerank: (query: string, documents: string[]) => this.runApiRerank(query, documents),
    cancelRerank: () => this.reranker.cancel(),
    isRerankBusy: () => this.reranker.busy || this.rerankLoading || this.busy || this.modelLoading,
    isModelLoaded: () => this.loaded,
    isDecisionLoaded: () => isDecisionLoaded(),
    decisionModel: () => { const model = loadedDecisionModel(); return model ? { id: model.id, name: model.name, laya: usesLaya(model) } : undefined },
    isDecisionBusy: () => this.busy || this.modelLoading || this.reranker.busy,
    isGenerationReady: () => this.loaded && !this.modelScanning && !this.busy && !this.modelLoading,
    currentModel: () => this.apiServerModel(),
    currentSettings: () => this.currentGenerationSettings(),
    currentMaxNewTokens: () => this.maxNewTokens,
    runtimeSnapshot: () => this.readApiRuntimeSnapshot(),
    generate: (request: ApiGenerationRequest, onChunk: (chunk: string) => void) => {
      return this.runApiGeneration(request, onChunk)
    },
    decide: (request: PreparedApiDecision) => this.runDecision(request.state, request.type,
      request.instruction, request.options, request.labels, request.descriptions, request.image),
    stopGeneration: () => this.stopGeneration(),
    onRequestState: (kind: string, active: boolean) => {
      if (active) {
        this.apiServerRequestCount++
        this.apiRequestKind = kind
      } else if (kind === '' || this.apiRequestKind === kind) {
        this.apiRequestKind = ''
      }
      this.notify()
    },
    onStatus: (status: string) => {
      this.apiServerStatus = status
      this.notify()
    },
    onLog: (level: string, message: string) => {
      this.appendApiServerLog(level, message)
    }
  }
  private apiServer: OpenAiApiServer = new OpenAiApiServer(this.apiCallbacks)
  private cliServer: OpenAiApiServer = new OpenAiApiServer(this.apiCallbacks)
  cliControlEnabled: boolean = false
  cliControlChanging: boolean = false
  cliControlKey: string = ''
  private cliMutating: boolean = false
  private cliCatalogReady: boolean = false
  private cliDecisionActualThreads: number = 0
  private apiServerLocalOnly: boolean = false
  private modelStorageStats: Map<string, string> = new Map()
  private generationWorkflow: GenerationWorkflow = new GenerationWorkflow(this.nativeService, this.imageService)
  private modelLifecycleService: ModelLifecycleService = new ModelLifecycleService(
    this.nativeService,
    this.builtinModelInstallService,
    this.modelImportService
  )
  private pendingInstallCatalogItemId: string = ''
  private modelDownloadSpec?: BuiltinModelDownloadSpec
  private autoLoadAfterInstall: boolean = false
  private apiServerStartAfterModelLoad: boolean = false
  private builtinModelInstallCancelRequested: boolean = false
  private readonly modelOrderPreferenceName: string = 'model-settings'
  private readonly modelOrderPreferenceKey: string = 'model-order'
  private specializedModelOrder: string[] = []
  private specializedOrderRevision: number = 0
  private specializedOrderSave: Promise<void> = Promise.resolve()
  private readonly startupAutoLoadPreferenceKey: string = 'startup-auto-load'
  private readonly startupModelPreferenceKey: string = 'startup-model-id'
  private startupSettingsReady: boolean = false
  private startupCatalogReady: boolean = false
  private startupLoadStarted: boolean = false
  private readonly invalidApiPortMessage: string = '端口应为 1024 至 65535'
  private readonly apiServerPreferenceName: string = 'api-server-settings'
  private readonly apiServerPortPreferenceKey: string = 'port'
  private readonly apiServerRequireKeyPreferenceKey: string = 'require-key'
  private readonly apiServerKeyPreferenceKey: string = 'api-key'
  private readonly apiServerLogLimit: number = 100
  private nextApiServerLogId: number = 1

  get modelPath(): string {
    return this.modelManager.modelPath
  }

  get selectedModelId(): string {
    return this.modelManager.selectedModelId
  }

  get maxGenerationTokens(): number {
    return MAX_GENERATION_TOKENS
  }

  get appFilesDir(): string {
    return this.filesDir
  }

  bindNotify(callback: () => void, postFrame?: (callback: () => void) => void): void {
    this.notifyCallback = callback
    // Bind after ArkUI wraps the view model so CLI changes notify its observers.
    this.cliServer = new OpenAiApiServer(this.apiCallbacks, (body: string) => this.handleCliCommand(body))
    if (postFrame !== undefined) this.postStreamFrame = postFrame
  }

  bindToast(callback: (message: string) => void): void {
    this.toastCallback = callback
  }

  diagnosticLoggingEnabled: boolean = false
  private chatDataService: ChatDataService = new ChatDataService()
  private pendingRestore?: PendingChatRestore
  restoreConversationCount: number = 0
  branchSourceAnchorId: number = 0
  private chatKvScope: string = Math.random().toString(36).substring(2)
  private backgroundTasks: BackgroundTaskService = new BackgroundTaskService()
  private appForeground: boolean = true
  private lastContext?: ChatContextSnapshot
  private chatRequestSerial: number = 0

  setDiagnosticLogging(enabled: boolean, showResult: boolean = true): void {
    try {
      const cleared = this.nativeService.setDiagnosticLogging(enabled)
      this.diagnosticLoggingEnabled = enabled
      if (!enabled && !cleared) {
        if (showResult) this.toastCallback('记录已关闭，但文件未能清除，请重试')
        console.warn('Diagnostic logging disabled, but the previous file could not be removed')
      } else if (showResult) {
        this.toastCallback(enabled ? '已开启排查记录，仅本次运行生效' : '已关闭并清除排查记录')
      }
    } catch (error) {
      console.error(`Failed to update diagnostic logging: ${formatError(error as Object)}`)
      if (showResult) this.toastCallback('诊断记录设置未完成，请重试')
    }
    this.notify()
  }

  initialize(context: common.UIAbilityContext): void {
    this.backgroundTasks.initialize(context)
    this.backgroundTasks.onUnavailable = (kind: string) => {
      this.toastCallback(kind === 'download' ? '后台下载暂不可用，请保持应用在前台' : '后台运行暂不可用，请保持应用在前台')
      if (kind === 'compute' && this.apiServerRunning) {
        this.apiServerStatus = 'API 服务运行中，请保持应用在前台'
      }
      this.notifyCallback()
    }
    this.setDiagnosticLogging(false, false)
    this.threadMax = this.nativeService.modelThreadInfo().maxThreads
    this.threadNum = this.clampInferenceThreads(this.threadNum)
    this.rerankThreads = this.clampInferenceThreads(this.rerankThreads)
    this.decisionThreads = this.clampInferenceThreads(this.decisionThreads)
    this.context = context
    this.lastModelLoadIssue = this.modelLoadDiagnostics.restore(context)
    this.filesDir = context.filesDir
    this.loadSpecializedModelOrder()
    this.embeddingThreads = this.clampInferenceThreads(this.embeddingThreads)
    this.initializeEmbeddingProfiles().catch((error: Error) => {
      this.embeddingMessage = error.message; this.notify()
    })
    this.decisionImport.loadImportedProfiles(this.filesDir).then((profiles: ModelProfile[]) => {
      this.decisionProfiles = profiles
      this.legacyLayaInstalled = isDecisionReady(this.filesDir, this.legacyLaya())
      this.decisionSelectedId = this.selectedDecisionModel().id
      this.refreshDecisionReady()
      this.notify()
    }).catch((error: Error) => { this.decisionMessage = error.message; this.notify() })
    this.rerankImport.loadImportedProfiles(this.filesDir).then((profiles: ModelProfile[]) => {
      this.rerankProfiles = profiles
      this.rerankSelectedId = profiles[0]?.id ?? ''
      this.notify()
    }).catch(() => { this.rerankMessage = '无法读取重排模型清单，请重新扫描'; this.notify() })
    observeDecisionRuntime((state: DecisionRuntimeState) => {
      this.decisionRuntimeState = state
      this.refreshDecisionReady()
      this.notify()
    })
    this.decisionReady = isDecisionReady(this.filesDir, this.selectedDecisionModel())
    try {
      const bundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT
      )
      this.appVersion = bundleInfo.versionName
      this.appVersionCode = bundleInfo.versionCode
    } catch (_) {
      this.appVersion = ''
      this.appVersionCode = 0
    }
    this.modelManager.initialize(this.filesDir)
    this.loadModelOrder()
    this.loadStartupModelSettings()
    this.loadChatActionSettings()
    this.loadThinkingSettings()
    this.loadApiServerSettings()
    this.cliControlChanging = true
    this.restoreCliControl().catch(() => {}).finally(() => {
      this.cliControlChanging = false
      this.notify()
    })
    this.resetGenerationSettings(false)
    this.historyService.onAttachmentError = () => {
      this.historyError = '对话文字已保存，但有图片未能保存。请重试。'
      this.notify()
    }
    this.initializeHistory()
    this.session.initializeWelcome(this.currentModel().shortName)
    this.syncMessages()
    this.refreshStats()
    this.refreshStorageStats()
    this.preloadModelStorageStats()
    this.notify()
    this.loadModelCatalog(context).then(async (result: ModelCatalogLoadResult) => {
      this.applyCatalogResult(result)
      this.restoreModelDownloadTask(context)
      await this.migrateBundledCatalogInstalls()
      this.refreshModelMarketInstallStates()
      this.refreshModelCatalog(false)
    }).catch((err: Error) => {
      this.modelCatalogStatus = `读取模型目录失败：${formatError(err as Object)}`
      this.notify()
    }).finally(() => {
      this.startupCatalogReady = true
      this.cliCatalogReady = true
      this.tryStartStartupModelLoad()
    })
    this.modelLifecycleService.loadImportedProfiles(this.filesDir).then((profiles: ModelProfile[]) => {
      this.modelManager.updateImportedProfiles(profiles, this.filesDir)
      this.prepareImportedModelEditor(this.selectedModelId)
      this.preloadModelStorageStats()
      this.tryStartStartupModelLoad()
      this.notify()
    }).catch((err: Error) => {
      this.modelImportMessage = `读取导入模型失败：${formatError(err as Object)}`
      this.notify()
    })
  }

  private async loadModelCatalog(context: common.UIAbilityContext): Promise<ModelCatalogLoadResult> {
    const decoder = util.TextDecoder.create('utf-8')
    let descriptions = ''
    let official = ''
    try {
      const bytes = await context.resourceManager.getRawFileContent('model_descriptions_zh.json')
      descriptions = decoder.decodeToString(bytes)
    } catch (_) {
      console.warn('Unable to read bundled model descriptions; cached or default descriptions will be used')
    }
    try {
      const bytes = await context.resourceManager.getRawFileContent('mnn_model_market.json')
      official = decoder.decodeToString(bytes)
    } catch (_) {
      console.warn('Unable to read bundled official model catalog; cached or supplemental models will be used')
    }
    return this.modelCatalogService.load(this.filesDir, descriptions, official)
  }

  dispose(): void {
    this.cliServer.stop().catch(() => {})
    this.chatRequestSerial++
    this.backgroundTasks.dispose()
    this.clearModelDownloadCompletion()
    if (this.generating) this.generationWorkflow.stop()
    if (this.builtinModelInstalling) {
      this.builtinModelInstallCancelRequested = true
      this.builtinModelInstallService.cancelInstall()
    }
    this.stopStreamDisplay()
    this.titleService.dispose()
    clearTimeout(this.historySearchTimer)
    this.historySearchSerial++
    this.backgroundTasks.saveBeforeSuspend(() => this.flushHistory())
      .catch((error: Error) => console.error(`保存对话失败：${formatError(error as Object)}`))
    this.stopModelLoadTimer()
    this.speechRecognitionService.shutdown()
    this.resetSpeechRecognitionState()
    this.apiServer.stop().catch((_err: Error) => {
    })
    this.apiServerRunning = false
  }

  rerankProfiles: ModelProfile[] = []
  rerankSelectedId: string = ''
  rerankThreads: number = 6
  rerankMaxTokens: number = 2048
  rerankMessage: string = ''
  rerankLoading: boolean = false
  rerankImporting: boolean = false
  readonly reranker: RerankerService = new RerankerService()
  decisionProfiles: ModelProfile[] = []
  decisionSelectedId: string = LAYA_MODEL_ID
  decisionImporting: boolean = false
  decisionMessage: string = ''
  private deletingDecision: boolean = false
  private decisionImport: ModelImportService = new ModelImportService(false, true)

  private legacyLayaInstalled: boolean = false

  private legacyLaya(): ModelProfile {
    return { id: LAYA_MODEL_ID, name: LAYA_MODEL_ID, shortName: 'Laya', directoryName: LAYA_MODEL_DIRECTORY,
      description: '多语言决策模型，支持选择、评分与是非判断。', supportsImage: false, systemPrompt: '', source: 'builtin' }
  }

  decisionModels(): ModelProfile[] {
    return this.orderedSpecializedModels(this.legacyLayaInstalled ?
      [this.legacyLaya()].concat(this.decisionProfiles) : this.decisionProfiles)
  }

orderedSpecializedModels(profiles: ModelProfile[]): ModelProfile[] {
    const ordered: ModelProfile[] = []
    this.specializedModelOrder.forEach((id: string) => {
      const profile = profiles.find((item: ModelProfile) => item.id === id)
      if (profile !== undefined) ordered.push(profile)
    })
    return ordered.concat(profiles.filter((profile: ModelProfile) => !this.specializedModelOrder.includes(profile.id)))
  }

  moveSpecializedModel(type: CatalogModelType, id: string, index: number): void {
    if (type !== 'decision' && type !== 'embedding' && type !== 'rerank') return
    if (this.busy || this.modelLoading || this.builtinModelInstalling || this.decisionImporting ||
      this.rerankImporting || this.embeddingImporting) return
    const profiles = type === 'decision' ? this.decisionModels() :
      this.orderedSpecializedModels(type === 'embedding' ? this.embeddingProfiles : this.rerankProfiles)
    const ids = profiles.map((profile: ModelProfile) => profile.id)
    if (!ids.includes(id) || !Number.isFinite(index)) return
    const allIds = this.specializedModelOrder.concat(ids.filter((value: string) => !this.specializedModelOrder.includes(value)))
    this.specializedModelOrder = reorderVisibleModelIds(allIds, ids, id, index)
    this.specializedOrderRevision++
    const snapshot = JSON.stringify(this.specializedModelOrder)
    if (this.context !== undefined) {
      const context = this.context
      this.specializedOrderSave = this.specializedOrderSave.then(async () => {
        const store = await preferences.getPreferences(context, this.modelOrderPreferenceName)
        await store.put('specialized-model-order', snapshot)
        await store.flush()
      }).catch(() => { this.toastCallback('模型顺序未能保存，请重试') })
    }
    this.notify()
  }

  private async loadSpecializedModelOrder(): Promise<void> {
    if (this.context === undefined) return
    const revision = this.specializedOrderRevision
    try {
      const store = await preferences.getPreferences(this.context, this.modelOrderPreferenceName)
      const value = await store.get('specialized-model-order', '')
      if (typeof value !== 'string' || !value || revision !== this.specializedOrderRevision) return
      const parsed = JSON.parse(value) as string[]
      if (!Array.isArray(parsed) || parsed.some((id: string) => typeof id !== 'string')) return
      this.specializedModelOrder = parsed.filter((id: string, index: number) => parsed.indexOf(id) === index)
      this.notify()
    } catch (_) {}
  }

  selectedDecisionModel(): ModelProfile {
    return this.decisionModels().find((model: ModelProfile) => model.id === this.decisionSelectedId) ?? this.decisionModels()[0] ?? this.legacyLaya()
  }

  loadedDecision(): ModelProfile | undefined { return loadedDecisionModel() }

  selectDecisionModel(id: string): void {
    if (this.busy || this.modelLoading || this.decisionImporting) return
    this.decisionSelectedId = id
    this.refreshModelUsage(this.selectedDecisionModel())
    this.refreshDecisionReady()
    this.notify()
  }

  async importDecisionModel(folder: boolean = false, scan: boolean = false): Promise<void> {
    if (this.context === undefined || this.busy || this.modelLoading || this.decisionImporting) return
    this.decisionImporting = true
    this.decisionMessage = scan ? '正在扫描决策模型目录...' : '请选择 Laya 或 H2O-Lightning 的模型目录或压缩包'
    this.notify()
    try {
      if (scan) {
        const result = await this.decisionImport.scanPushedModelDirectories(this.filesDir, this.decisionProfiles)
        this.decisionProfiles = result.profiles
        this.decisionMessage = result.errors[0] ?? ''
        if (result.addedProfiles.length > 0) this.decisionSelectedId = result.addedProfiles[0].id
      } else {
        const result = await this.decisionImport.pickAndImport(this.context, this.decisionProfiles, folder)
        if (result !== undefined) {
          this.decisionProfiles = await this.decisionImport.loadImportedProfiles(this.filesDir)
          this.decisionSelectedId = result.profile.id
        }
        this.decisionMessage = ''
      }
    } catch (error) { this.decisionMessage = formatError(error as Object) }
    finally { this.decisionImporting = false; this.refreshDecisionReady(); this.notify() }
  }

  requestDeleteDecisionModel(): void {
    if (this.busy || this.modelLoading || this.decisionImporting || this.decisionSelectedId === LAYA_MODEL_ID) return
    this.deletingDecision = true
    this.pendingDeleteModelId = this.decisionSelectedId
    this.showDeleteModelDialog = true
    this.notify()
  }

  private async deleteDecisionModel(): Promise<void> {
    if (this.busy || this.modelLoading || this.decisionImporting) return
    const id = this.pendingDeleteModelId
    this.showDeleteModelDialog = false
    this.decisionImporting = true
    this.notify()
    try {
      if (loadedDecisionModel()?.id === id) await releaseDecision()
      this.decisionProfiles = await this.decisionImport.deleteImportedProfile(this.filesDir, id)
      this.decisionSelectedId = LAYA_MODEL_ID
      this.decisionMessage = ''
    } catch (error) { this.decisionMessage = `删除失败：${formatError(error as Object)}` }
    finally {
      this.deletingDecision = false
      this.pendingDeleteModelId = ''
      this.decisionImporting = false
      this.refreshDecisionReady()
      this.notify()
    }
  }

  private rerankImport: ModelImportService = new ModelImportService(true)
  private deletingReranker: boolean = false

  embeddingProfiles: ModelProfile[] = []
  embeddingSelectedId: string = ''
  embeddingThreads: number = 4
  embeddingMessage: string = ''
  embeddingLoading: boolean = false
  embeddingImporting: boolean = false
  readonly embedder: EmbeddingService = new EmbeddingService()
  private embeddingImport: ModelImportService = new ModelImportService(false, false, true)
  private deletingEmbedding: boolean = false

  private async initializeEmbeddingProfiles(): Promise<void> {
    this.embeddingProfiles = await this.embeddingImport.loadImportedProfiles(this.filesDir)
    this.embeddingSelectedId = this.embeddingProfiles[0]?.id ?? ''
    if (this.context) {
      try {
        const store = await preferences.getPreferences(this.context, this.modelOrderPreferenceName)
        const saved = await store.get('embedding-selected-id', '')
        if (typeof saved === 'string' && this.embeddingProfiles.some((model: ModelProfile) => model.id === saved)) {
          this.embeddingSelectedId = saved
        }
      } catch (_) {}
    }
    this.notify()
  }

  private saveEmbeddingSelection(): void {
    if (!this.context) return
    const selected = this.embeddingSelectedId
    preferences.getPreferences(this.context, this.modelOrderPreferenceName).then((store: preferences.Preferences) => {
      return store.put('embedding-selected-id', selected).then(() => store.flush())
    }).catch(() => { this.embeddingMessage = '未能保存向量模型选择'; this.notify() })
  }

  embeddingRuntimeChanged(): boolean {
    return this.embedder.loadedId.length > 0 && this.embedder.requestedThreads !== this.embeddingThreads
  }

  embeddingRuntimeHint(): string {
    if (!this.embedder.loadedId) return '下次加载时使用此配置'
    return this.embeddingRuntimeChanged() ? '重新加载后生效' : ''
  }

  async reloadEmbeddingModel(): Promise<void> {
    const model = this.selectedEmbeddingModel()
    if (!model || this.busy || this.embedder.busy) return
    await this.releaseEmbeddingModel()
    if (!this.embedder.loadedId) await this.loadEmbeddingModel(model, true)
  }

  private async runApiEmbeddings(texts: string[]): Promise<EmbeddingResult> {
    if (this.busy || this.modelLoading || this.embedder.busy) throw new Error('当前模型任务尚未结束')
    this.busy = true
    this.notify()
    try { return await this.embedder.encode(texts) }
    finally { this.busy = false; this.notify() }
  }

  selectedEmbeddingModel(): ModelProfile | undefined {
    return this.embeddingProfiles.find((model: ModelProfile) => model.id === this.embeddingSelectedId)
  }

  loadedEmbedding(): ModelProfile | undefined {
    return this.embeddingProfiles.find((model: ModelProfile) => model.id === this.embedder.loadedId)
  }

  selectEmbeddingModel(id: string): void {
    if (this.embeddingImporting) return
    this.embeddingSelectedId = id
    this.saveEmbeddingSelection()
    const model = this.selectedEmbeddingModel()
    if (model !== undefined) this.refreshModelUsage(model)
    this.notify()
  }

  async loadEmbeddingModel(model: ModelProfile | undefined = this.selectedEmbeddingModel(), reloading: boolean = false): Promise<void> {
    if (model === undefined || this.decisionRuntimeState === 'loading' || this.decisionRuntimeState === 'running' || this.decisionRuntimeState === 'releasing' || this.busy || this.modelLoading || this.embedder.busy || this.embeddingImporting) return
    this.busy = true
    this.embeddingLoading = true
    this.modelLoadTarget = 'embedding'
    const threads = this.threadsForModelLoad(this.embeddingThreads)
    this.embeddingThreads = threads
    this.beginLoadDiagnostics(model)
    this.showModelLoadDialog = true
    this.modelLoadMessage = `正在加载 ${model.shortName}，请保持应用在前台。`
    this.embeddingMessage = '正在加载向量模型...'
    this.setStatus(`正在加载 ${model.shortName}...`, 'neutral')
    this.startModelLoadTimer()
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      await this.embedder.load(model, threads, (stage) => { this.modelLoadDiagnostics.markStage(stage) })
      this.modelLoadDiagnostics.finish()
      const loadedAt = Date.now()
      await this.modelLifecycleService.recordSuccessfulLoad(model, this.modelLoadStartedAt, loadedAt,
        threads, 'embedding', this.embedder.threads)
      if (reloading) this.toastCallback('运行配置已应用')
      this.embeddingMessage = ''
      this.setStatus(`${model.shortName} 已加载`, 'success')
      this.modelLoadMessage = `${model.shortName} 加载完成，可以用于向量请求。`
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = Math.floor((Date.now() - this.modelLoadStartedAt) / 1000)
      setTimeout(() => {
        if (this.modelLoadTarget === 'embedding' && this.modelLoadDialogComplete()) {
          this.showModelLoadDialog = false
          this.notify()
        }
      }, 450)
    } catch (error) {
      const message = formatError(error as Object)
      this.showModelLoadFailure(message)
      await this.modelLifecycleService.recordFailedLoad(model, this.modelLoadStartedAt, this.embeddingThreads)
      this.embeddingMessage = '加载失败，可重新加载模型。'
      this.setStatus(`${model.shortName} 加载失败`, 'error')
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = 0
    } finally { this.embeddingLoading = false; this.busy = false; this.notify() }
  }

  async releaseEmbeddingModel(): Promise<void> {
    if (this.embedder.busy || this.embeddingLoading) return
    try {
      const releasing = this.embedder.release()
      this.notify()
      await releasing
      this.embeddingMessage = ''
      this.setStatus('向量模型已释放', 'neutral')
    }
    catch (error) { this.embeddingMessage = `释放失败：${formatError(error as Object)}` }
    this.notify()
  }

  requestDeleteEmbedding(): void {
    if (this.busy || this.modelLoading || this.embedder.busy || this.embeddingLoading || this.embeddingImporting || !this.selectedEmbeddingModel()) return
    this.deletingEmbedding = true
    this.pendingDeleteModelId = this.embeddingSelectedId
    this.showDeleteModelDialog = true
    this.notify()
  }

  private async deleteEmbedding(): Promise<void> {
    if (this.busy || this.modelLoading || this.embedder.busy || this.embeddingLoading || this.embeddingImporting) return
    const id = this.pendingDeleteModelId
    this.showDeleteModelDialog = false
    this.embeddingImporting = true
    this.notify()
    try {
      if (id === this.embedder.loadedId) await this.embedder.release()
      const profile = this.embeddingProfiles.find((item: ModelProfile) => item.id === id)
      this.embeddingProfiles = await this.embeddingImport.deleteImportedProfile(this.filesDir, id)
      if (profile?.catalogItemId) await this.removeInstalledCatalogState(profile)
      this.embeddingSelectedId = this.embeddingProfiles[0]?.id ?? ''
      this.saveEmbeddingSelection()
      this.embeddingMessage = ''
    } catch (error) { this.embeddingMessage = `删除失败：${formatError(error as Object)}` }
    finally {
      this.deletingEmbedding = false
      this.pendingDeleteModelId = ''
      this.embeddingImporting = false
      this.notify()
    }
  }

  selectedReranker(): ModelProfile | undefined {
    return this.rerankProfiles.find((model: ModelProfile) => model.id === this.rerankSelectedId)
  }

  loadedReranker(): ModelProfile | undefined {
    return this.rerankProfiles.find((model: ModelProfile) => model.id === this.reranker.loadedId)
  }

  selectReranker(id: string): void {
    if (this.rerankImporting) return
    this.rerankSelectedId = id
    const model = this.selectedReranker()
    if (model !== undefined) this.refreshModelUsage(model)
    this.notify()
  }

  async importSelectedCategory(folder: boolean, scan: boolean = false): Promise<void> {
    const category = this.modelPageCategory
    if (category === 'chat') {
      if (scan) await this.scanPushedModelDirectories()
      else await this.importModelPackage(folder)
    } else if (category === 'decision') await this.importDecisionModel(folder, scan)
    else if (category === 'rerank') await this.importReranker(folder, scan)
    else {
      if (!this.context || this.embeddingImporting || this.embedder.busy || this.busy) return
      this.embeddingImporting = true
      this.embeddingMessage = scan ? '正在扫描向量模型目录' : '请选择向量模型目录或压缩包'
      this.notify()
      try {
        if (scan) {
          const result = await this.embeddingImport.scanPushedModelDirectories(this.filesDir, this.embeddingProfiles)
          this.embeddingProfiles = result.profiles
          this.embeddingMessage = result.errors[0] ?? ''
          if (result.addedProfiles.length > 0) this.embeddingSelectedId = result.addedProfiles[0].id
        } else {
          const result = await this.embeddingImport.pickAndImport(this.context, this.embeddingProfiles, folder)
          this.embeddingMessage = ''
          if (result) {
            this.embeddingProfiles = await this.embeddingImport.loadImportedProfiles(this.filesDir)
            this.embeddingSelectedId = result.profile.id
          }
        }
      } catch (error) { this.embeddingMessage = `导入失败：${formatError(error as Object)}` }
      finally { this.embeddingImporting = false; this.notify() }
    }
  }

  async importReranker(folder: boolean, scan: boolean = false): Promise<void> {
    if (!this.context || this.rerankImporting || this.reranker.busy) return
    this.rerankImporting = true
    this.rerankMessage = scan ? '正在扫描重排模型目录...' : '请选择 Qwen3-Reranker 的完整 MNN 模型目录或 ZIP'
    this.notify()
    try {
      if (scan) {
        const result = await this.rerankImport.scanPushedModelDirectories(this.filesDir, this.rerankProfiles)
        this.rerankProfiles = result.profiles
        this.rerankMessage = result.errors.length > 0 ? result.errors[0] : ''
        if (result.addedProfiles.length > 0) this.rerankSelectedId = result.addedProfiles[0].id
      } else {
        const result = await this.rerankImport.pickAndImport(this.context, this.rerankProfiles, folder)
        if (result !== undefined) {
          this.rerankProfiles = await this.rerankImport.loadImportedProfiles(this.filesDir)
          this.rerankSelectedId = result.profile.id
          this.rerankMessage = ''
        } else { this.rerankMessage = '' }
      }
    } catch (error) { this.rerankMessage = `导入失败：${formatError(error as Object)}` }
    finally { this.rerankImporting = false; this.notify() }
  }

  async loadRerankModel(model: ModelProfile | undefined = this.selectedReranker(), reloading: boolean = false): Promise<void> {
    if (model === undefined || this.decisionRuntimeState === 'loading' || this.decisionRuntimeState === 'running' || this.decisionRuntimeState === 'releasing' || this.busy || this.modelLoading || this.reranker.busy || this.rerankImporting) return
    this.busy = true
    this.rerankLoading = true
    this.modelLoadTarget = 'rerank'
    this.rerankThreads = this.threadsForModelLoad(this.rerankThreads)
    this.beginLoadDiagnostics(model)
    this.showModelLoadDialog = true
    this.modelLoadMessage = `正在加载 ${model.shortName}，请保持应用在前台。`
    this.rerankMessage = '正在加载重排模型...'
    this.setStatus(`正在加载 ${model.shortName}...`, 'neutral')
    this.startModelLoadTimer()
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      await this.reranker.load(model, this.rerankThreads, this.rerankMaxTokens, (stage) => { this.modelLoadDiagnostics.markStage(stage) })
      this.modelLoadDiagnostics.finish()
      const loadedAt = Date.now()
      await this.modelLifecycleService.recordSuccessfulLoad(model, this.modelLoadStartedAt, loadedAt,
        this.rerankThreads, 'rerank')
      this.rerankLoadedThreads = this.rerankThreads
      this.rerankLoadedTokens = this.rerankMaxTokens
      if (reloading) this.toastCallback('运行配置已应用')
      this.rerankMessage = ''
      this.setStatus(`${model.shortName} 已加载`, 'success')
      this.modelLoadMessage = `${model.shortName} 加载完成，可以用于重排请求。`
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = Math.floor((Date.now() - this.modelLoadStartedAt) / 1000)
      setTimeout(() => {
        if (this.modelLoadTarget === 'rerank' && this.modelLoadDialogComplete()) {
          this.showModelLoadDialog = false
          this.notify()
        }
      }, 450)
    } catch (error) {
      const message = formatError(error as Object)
      this.showModelLoadFailure(message)
      await this.modelLifecycleService.recordFailedLoad(model, this.modelLoadStartedAt, this.rerankThreads)
      this.rerankMessage = '加载失败，可重新加载模型。'
      this.setStatus(`${model.shortName} 加载失败`, 'error')
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = 0
    } finally { this.rerankLoading = false; this.busy = false; this.notify() }
  }

  async releaseRerankModel(): Promise<void> {
    if (this.reranker.busy || this.rerankLoading) return
    try {
      const releasing = this.reranker.release()
      this.notify()
      await releasing
      this.rerankMessage = ''
      this.setStatus('重排模型已释放', 'neutral')
    }
    catch (error) { this.rerankMessage = `释放失败：${formatError(error as Object)}` }
    this.notify()
  }

  private async runApiRerank(query: string, documents: string[]): Promise<number[]> {
    if (this.busy || this.modelLoading || this.rerankLoading || this.decisionRuntimeState === 'running' ||
      this.decisionRuntimeState === 'loading' || this.decisionRuntimeState === 'releasing' || this.reranker.busy) throw new Error('当前模型任务尚未结束')
    this.busy = true
    this.rerankMessage = '正在重排候选文本...'
    this.notify()
    try {
      const scores = await this.reranker.score(query, documents, () => this.nativeService.cancelTitleGeneration())
      this.rerankMessage = ''
      return scores
    } catch (error) {
      this.rerankMessage = '重排未完成，请检查输入或模型状态'
      throw new Error((error as Error).message)
    } finally { this.busy = false; this.notify() }
  }

  requestDeleteReranker(): void {
    if (this.reranker.busy || this.rerankLoading || this.rerankImporting || !this.selectedReranker()) return
    this.deletingReranker = true
    this.pendingDeleteModelId = this.rerankSelectedId
    this.showDeleteModelDialog = true
    this.notify()
  }

  private async deleteReranker(): Promise<void> {
    if (this.reranker.busy || this.rerankLoading || this.rerankImporting) return
    const id = this.pendingDeleteModelId
    this.showDeleteModelDialog = false
    this.rerankImporting = true
    this.notify()
    try {
      if (id === this.reranker.loadedId) await this.reranker.release()
      const profile = this.rerankProfiles.find((item: ModelProfile) => item.id === id)
      this.rerankProfiles = await this.rerankImport.deleteImportedProfile(this.filesDir, id)
      if (profile?.catalogItemId) await this.removeInstalledCatalogState(profile)
      this.rerankSelectedId = this.rerankProfiles[0]?.id ?? ''
      this.rerankMessage = ''
    } catch (error) { this.rerankMessage = `删除失败：${formatError(error as Object)}` }
    finally {
      this.deletingReranker = false
      this.pendingDeleteModelId = ''
      this.rerankImporting = false
      this.notify()
    }
  }

  modelProfiles(): ModelProfile[] {
    return this.modelManager.profiles().filter((profile: ModelProfile) => this.shouldShowModelProfile(profile))
  }

  currentModel(): ModelProfile {
    return this.modelManager.currentModel()
  }

  settingFeedback(message: string): void {
    this.notify()
    if (message.length > 0) this.toastCallback(message)
  }

  decisionRuntimeChanged(): boolean {
    return isDecisionLoaded() && this.decisionLoadedThreads !== this.decisionThreads
  }

  decisionRuntimeHint(): string {
    if (!isDecisionLoaded()) return '下次加载时使用此配置'
    return this.decisionRuntimeChanged() ? '重新加载后生效' : ''
  }

  rerankRuntimeChanged(): boolean {
    return this.reranker.loadedId.length > 0 &&
      (this.rerankLoadedThreads !== this.rerankThreads || this.rerankLoadedTokens !== this.rerankMaxTokens)
  }

  rerankRuntimeHint(): string {
    if (this.reranker.loadedId.length === 0) return '下次加载时使用此配置'
    return this.rerankRuntimeChanged() ? '重新加载后生效' : ''
  }

  async reloadDecisionModel(): Promise<void> {
    const model = loadedDecisionModel()
    if (model === undefined || this.busy || this.modelLoading || this.reranker.busy || this.decisionImporting ||
      this.decisionRuntimeState !== 'loaded') return
    this.busy = true
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      await releaseDecision()
    } catch (error) {
      this.settingFeedback(`释放失败：${formatError(error as Object)}`)
      return
    } finally { this.busy = false; this.notify() }
    await this.loadDecisionModel(model, true)
  }

  async reloadRerankModel(): Promise<void> {
    const model = this.loadedReranker()
    if (model === undefined || this.busy || this.modelLoading || this.reranker.busy || this.rerankImporting ||
      this.decisionRuntimeState === 'running' || this.decisionRuntimeState === 'loading' ||
      this.decisionRuntimeState === 'releasing') return
    this.busy = true
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      await this.reranker.release()
    } catch (error) {
      this.settingFeedback(`释放失败：${formatError(error as Object)}`)
      return
    } finally { this.busy = false; this.notify() }
    await this.loadRerankModel(model, true)
  }

  threadConfigHint(): string {
    if (!this.loaded) return '下次加载时使用此配置'
    return this.runtimeConfigDirty ? '重新加载后生效' : ''
  }

  startupModelName(): string {
    const profile = this.modelManager.profiles().find((item: ModelProfile) => item.id === this.startupModelId)
    return profile?.shortName ?? this.startupModelId
  }

  setStartupAutoLoad(enabled: boolean): void {
    if (!enabled && this.startupModelId !== this.selectedModelId) {
      return
    }
    this.startupAutoLoadEnabled = enabled
    if (enabled) {
      this.startupModelId = this.selectedModelId
    }
    this.saveStartupModelSettings()
    this.settingFeedback('下次启动应用时按此设置加载模型')
  }

  modelCatalogItems(): ModelCatalogItem[] {
    const searchText = this.modelMarketSearchText.trim().toLowerCase()
    const filter = this.modelMarketCapabilityFilter
    const visibleItems = this.modelCategoryItems().filter((item: ModelCatalogItem) => {
      if (filter !== MODEL_CATALOG_FILTER_ALL && this.catalogCapabilities(item).indexOf(filter) < 0) {
        return false
      }
      if (searchText.length <= 0) {
        return true
      }
      return item.displayName.toLowerCase().indexOf(searchText) >= 0 ||
        item.shortName.toLowerCase().indexOf(searchText) >= 0 ||
        item.provider.toLowerCase().indexOf(searchText) >= 0
    })
    const regularItems = visibleItems.filter((item: ModelCatalogItem) => !item.recommended)
    const presetItems = visibleItems.filter((item: ModelCatalogItem) => item.recommended)
    return regularItems.concat(presetItems)
  }

  private modelCategoryItems(): ModelCatalogItem[] {
    return this.modelCatalogService.items().filter((item: ModelCatalogItem) =>
      (item.modelType ?? 'chat') === this.modelMarketCategory)
  }

  updateModelPageCategory(type: CatalogModelType): void {
    this.modelPageCategory = type
    this.notify()
  }

  updateModelMarketCategory(type: CatalogModelType): void {
    if (this.modelMarketCategory === type) return
    this.modelMarketCategory = type
    this.modelMarketSearchText = ''
    this.modelMarketCapabilityFilter = MODEL_CATALOG_FILTER_ALL
    this.notify()
  }

  modelMarketStatus(): string {
    if (this.modelCatalogRefreshFailed) return this.modelCatalogStatus
    return this.modelMarketCategory === 'rerank' && !this.modelCatalogRefreshing ?
      this.modelCatalogService.rerankerStatus() : this.modelCatalogStatus
  }

  catalogCapabilities(item: ModelCatalogItem): string[] {
    return catalogCapabilityLabels(item.capabilities)
  }

  modelCatalogFilterTags(): string[] {
    const tags: string[] = [MODEL_CATALOG_FILTER_ALL]
    this.modelCategoryItems().forEach((item: ModelCatalogItem) => {
      this.catalogCapabilities(item).forEach((capability: string) => {
        if (tags.indexOf(capability) < 0) {
          tags.push(capability)
        }
      })
    })
    return tags
  }

  isCatalogItemInstalled(catalogItemId: string): boolean {
    return this.modelMarketInstalledIds.indexOf(catalogItemId) >= 0
  }

  catalogCompatibilityMessage(item: BuiltinModelDownloadSpec): string {
    return catalogCompatibilityMessage(item, this.appVersionCode)
  }

  private rejectIncompatibleCatalogItem(item: BuiltinModelDownloadSpec): boolean {
    const message = this.catalogCompatibilityMessage(item)
    if (message.length === 0) {
      return false
    }
    this.apiServerStartAfterModelLoad = false
    this.setStatus(`${item.displayName}：${message}`, 'neutral')
    this.toastCallback?.(this.status)
    this.notify()
    return true
  }

  openModelMarketDialog(): void {
    if (this.modelLoading || this.modelImporting || this.builtinModelInstalling) {
      return
    }
    this.updateModelMarketCategory(this.modelPageCategory)
    this.showModelMarketDialog = true
    if (this.modelCatalogRefreshFailed) {
      this.refreshModelCatalog(false)
    }
    this.refreshModelMarketInstallStates()
    this.notify()
  }

  closeModelMarketDialog(): void {
    if (this.builtinModelInstalling) {
      return
    }
    this.showModelMarketDialog = false
    this.notify()
  }

  refreshApiServerAddress(): void {
    const port = this.apiServerPort()
    this.apiServer.refreshLanAddress(port).then((address: string) => {
      this.apiServerAddress = address
      this.notify()
    }).catch((_err: Error) => {
    })
  }

  clearApiServerLogs(): void {
    this.apiServerLogs = []
    this.notify()
  }

  updateApiServerPort(value: string): void {
    if (this.apiServerRunning || this.apiServerStarting) {
      return
    }
    this.apiServerPortInput = value.replace(/[^0-9]/g, '').substring(0, 5)
    if (this.apiServerStatus === this.invalidApiPortMessage + '。' && this.validApiPort(this.apiServerPort())) {
      this.apiServerStatus = 'API 服务未启动'
    }
    this.apiServerAddress = `http://设备局域网 IP:${this.apiServerPortInput.length > 0 ? this.apiServerPortInput : '8080'}`
    this.saveApiServerSettings()
    this.notify()
  }

  confirmApiPort(): void {
    if (this.apiServerRunning || this.apiServerStarting) return
    const port = this.apiServerPort()
    this.settingFeedback(this.validApiPort(port) ? '下次启动 API 服务时使用此端口' : this.invalidApiPortMessage)
  }

  updateApiServerRequireKey(value: boolean): void {
    if (this.apiServerRunning || this.apiServerStarting) {
      return
    }
    if (this.apiServerRequireKey === value) return
    this.apiServerRequireKey = value
    this.saveApiServerSettings()
    this.settingFeedback('下次启动 API 服务时生效')
  }

  regenerateApiServerKey(): void {
    if (this.apiServerRunning || this.apiServerStarting) {
      return
    }
    this.createApiServerKey(true)
  }

  async setApiServerEnabled(enabled: boolean, localOnly: boolean = false): Promise<void> {
    if (enabled && this.rejectWhileModelScanning()) {
      return
    }
    if (this.apiServerStarting || enabled === this.apiServerRunning) {
      return
    }
    if (!enabled) {
      this.apiServerStartAfterModelLoad = false
      this.apiServerStarting = true
      this.notify()
      await this.apiServer.stop().then(() => {
        this.apiServerRunning = false
        this.apiServerStarting = false
        this.notify()
      }).catch((err: Error) => {
        this.apiServerStarting = false
        this.apiServerStatus = `停止 API 服务失败：${formatError(err as Object)}`
        this.appendApiServerLog('ERROR', `停止服务失败：${formatError(err as Object)}`)
        this.notify()
      })
      this.notify()
      return
    }
    this.decisionReady = isDecisionReady(this.filesDir, this.selectedDecisionModel())
    this.apiServerStartAfterModelLoad = false
    if (this.busy || this.modelLoading) {
      this.apiServerStatus = '当前任务结束后才能启动 API 服务。'
      this.notify()
      return
    }
    const port = this.apiServerPort()
    if (!this.validApiPort(port)) {
      this.apiServerStatus = this.invalidApiPortMessage + '。'
      this.notify()
      return
    }
    if (this.apiServerRequireKey && this.apiServerKey.length <= 0) {
      this.apiServerStatus = '请先生成 API Key。'
      this.notify()
      return
    }
    this.apiServerStarting = true
    this.saveApiServerSettings()
    this.notify()
    await this.apiServer.start({
      port,
      requireApiKey: this.apiServerRequireKey,
      apiKey: this.apiServerKey,
      localOnly
    }).then((address: string) => {
      this.apiServerAddress = address
      this.apiServerRunning = true
      this.apiServerLocalOnly = localOnly
      this.apiServerStarting = false
      if (!this.backgroundTasks.computeSupported) {
        this.apiServerStatus = 'API 服务运行中，请保持应用在前台'
      }
      this.notify()
    }).catch((err: Error) => {
      this.apiServerRunning = false
      this.apiServerStarting = false
      this.apiServerStatus = `启动 API 服务失败：${formatError(err as Object)}`
      this.appendApiServerLog('ERROR', `启动服务失败：${formatError(err as Object)}`)
      this.notify()
    })
    this.notify()
  }

  updateModelMarketSearchText(value: string): void {
    this.modelMarketSearchText = value
    this.notify()
  }

  updateModelMarketCapabilityFilter(value: string): void {
    this.modelMarketCapabilityFilter = value
    this.notify()
  }

  refreshModelCatalog(showResultToast: boolean = true): void {
    if (this.modelCatalogRefreshing || this.builtinModelInstalling || this.filesDir.length <= 0) {
      return
    }
    this.modelCatalogRefreshing = true
    this.modelCatalogStatus = '正在更新模型广场...'
    this.notify()
    this.modelCatalogService.refresh(this.filesDir).then((result: ModelCatalogRefreshResult) => {
      this.modelCatalogRefreshing = false
      this.modelCatalogRefreshFailed = false
      this.applyCatalogResult(result)
      this.refreshModelMarketInstallStates()
      if (showResultToast) {
        this.toastCallback(result.message)
      }
    }).catch((err: Error) => {
      this.modelCatalogRefreshing = false
      this.modelCatalogRefreshFailed = true
      const errorText = formatError(err as Object)
      const httpIndex = errorText.indexOf('HTTP ')
      const httpStatus = httpIndex >= 0 ?
        errorText.substring(httpIndex, Math.min(errorText.length, httpIndex + 8)) : ''
      this.modelCatalogStatus = httpStatus.length > 0 ?
        `目录更新失败（${httpStatus}），当前目录仍可使用` :
          errorText.includes('2300028') ? '目录更新超时，当前目录仍可使用' : '暂时无法更新目录，当前目录仍可使用'
      if (showResultToast) {
        this.toastCallback(this.modelCatalogStatus)
      }
      this.notify()
    })
  }

  installCatalogItem(catalogItemId: string): void {
    if (this.modelDownloadTaskActive) {
      this.showModelMarketDialog = false
      this.openModelDownloadTask()
      return
    }
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.modelCatalogRefreshing || this.context === undefined) {
      return
    }
    const item = this.modelCatalogService.findMarketItem(catalogItemId)
    if (item === undefined) {
      this.setStatus('安装失败：模型广场条目不存在', 'error')
      this.notify()
      return
    }
    if (this.rejectIncompatibleCatalogItem(item)) {
      return
    }
    this.pendingInstallCatalogItemId = item.id
    this.autoLoadAfterInstall = (item.modelType ?? 'chat') === 'chat' && item.modelId === this.selectedModelId
    this.showModelMarketDialog = false
    this.openBuiltinModelInstallDialog(item, this.autoLoadAfterInstall)
    if (this.builtinModelInstallSources.length < 2) this.startBuiltinModelInstall()
  }

  switchModel(modelId: string): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.apiServerStarting || modelId === this.selectedModelId) {
      return
    }

    this.cancelSpeechRecognition(false)
    const model = this.modelManager.switchModel(modelId, this.filesDir)
    this.applyCurrentModelStorageStats()
    this.prepareImportedModelEditor(model.id)
    this.resetGenerationSettings(false)
    this.runtimeConfigDirty = false
    this.resetLoadedModel(`已切换至 ${model.shortName}，请加载模型。`)
    this.notify()
  }

  updateModelPath(value: string): void {
    if (!this.modelManager.updateModelPath(value)) {
      return
    }
    this.chatLoadCheckSerial++
    this.refreshThinkingMode()
    this.runtimeConfigDirty = this.loaded && (this.modelPath !== this.loadedModelPath ||
      this.threadNum !== this.loadedModelThreads)
    this.setStatus(this.loaded ? '运行配置已修改，重新加载后生效。' : '运行配置已修改，下次加载时生效。', 'neutral')
    this.notify()
  }

  updateInputText(value: string): void {
    if (value.trim()) this.titleService.pause()
    if (value !== this.inputText) this.inputRevision++
    this.inputText = value
    this.notify()
  }

  private storeDraft(): void {
    if (this.inputText.length > 0 || this.selectedImageUris.length > 0) {
      this.conversationDrafts.set(this.activeConversationId, { text: this.inputText, images: this.selectedImageUris })
    }
  }

  private restoreDraft(id: string): void {
    const draft = this.conversationDrafts.get(id)
    this.conversationDrafts.delete(id)
    this.inputText = draft?.text ?? ''
    this.selectedImageUris = draft?.images ?? []
  }

  async startSpeechRecognition(): Promise<void> {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (
      !this.loaded ||
      this.busy ||
      this.context === undefined ||
      this.inputText.trim().length > 0 ||
      this.speechRecognitionStarting ||
      this.speechRecognizing
    ) {
      return
    }

    this.speechRecognitionStarting = true
    this.speechRecognitionStopping = false
    this.speechDetected = false
    this.setStatus('正在准备语音识别...', 'neutral')
    this.notify()
    const callbacks: SpeechRecognitionCallbacks = {
      onStarted: () => {
        this.speechRecognitionStarting = false
        this.speechRecognizing = true
        this.setStatus('正在聆听...', 'neutral')
        this.notify()
      },
      onSpeechActivity: (active: boolean) => {
        this.speechDetected = active
        this.setStatus(active ? '正在识别语音...' : '正在等待继续说话...', 'neutral')
        this.notify()
      },
      onTranscript: (text: string) => {
        this.updateInputText(text)
      },
      onCompleted: () => {
        this.resetSpeechRecognitionState()
        this.setStatus(this.inputText.trim().length > 0 ? '语音识别完成，可编辑后发送' : '未识别到语音', 'success')
        this.notify()
      },
      onError: (message: string) => {
        this.resetSpeechRecognitionState()
        this.setStatus(`语音识别失败：${message}`, 'error')
        this.toastCallback('语音识别失败，请重试')
        this.notify()
      }
    }
    try {
      await this.speechRecognitionService.start(this.context, callbacks)
      if (this.speechRecognitionStarting) {
        this.speechRecognitionStarting = false
        this.speechRecognizing = true
        this.setStatus('正在聆听...', 'neutral')
        this.notify()
      }
    } catch (err) {
      this.resetSpeechRecognitionState()
      console.error(`启动语音识别失败：${formatError(err as Object)}`)
      const message = (err as Error).message
      this.setStatus(message && message.trim().length > 0 ? message : '无法启动语音输入，请重试', 'error')
      this.toastCallback(this.status)
      this.notify()
    }
  }

  stopSpeechRecognition(): void {
    if (!this.speechRecognizing || this.speechRecognitionStopping) {
      return
    }
    this.speechRecognitionStopping = true
    this.setStatus('正在完成语音识别...', 'success')
    try {
      this.speechRecognitionService.finish()
    } catch (err) {
      this.resetSpeechRecognitionState()
      this.setStatus(`停止语音识别失败：${formatError(err as Object)}`, 'error')
    }
    this.notify()
  }

  cancelSpeechRecognition(notify: boolean = true): void {
    if (!this.speechRecognitionStarting && !this.speechRecognizing) {
      return
    }
    this.speechRecognitionService.cancel()
    this.resetSpeechRecognitionState()
    if (notify) {
      this.notify()
    }
  }

  updateMaxNewTokens(value: number, notify: boolean = true): void {
    this.maxNewTokens = Math.round(value)
    if (notify) {
      this.notify()
    }
  }

  clampInferenceThreads(value: number): number {
    return Number.isFinite(value) ? Math.max(1, Math.min(this.threadMax, Math.round(value))) : 1
  }

  private threadsForModelLoad(value: number): number {
    const threads = this.clampInferenceThreads(value)
    if (Number.isFinite(value) && value > this.threadMax) {
      this.toastCallback(`推理线程已从 ${value} 调整为 ${threads}`)
    }
    return threads
  }

  updateThreadNum(value: number): void {
    const nextThreadNum = this.clampInferenceThreads(value)
    if (this.threadNum === nextThreadNum) {
      return
    }
    this.chatLoadCheckSerial++
    this.threadNum = nextThreadNum
    this.runtimeConfigDirty = this.loaded && (this.modelPath !== this.loadedModelPath ||
      this.threadNum !== this.loadedModelThreads)
    this.notify()
  }

  updateTemperature(value: number, notify: boolean = true): void {
    this.temperature = Math.round(value * 100) / 100
    if (notify) {
      this.notify()
    }
  }

  updateTopP(value: number, notify: boolean = true): void {
    this.topP = Math.round(value * 100) / 100
    if (notify) {
      this.notify()
    }
  }

  updateTopK(value: number, notify: boolean = true): void {
    this.topK = Math.round(value)
    if (notify) {
      this.notify()
    }
  }

  updateRepetitionPenalty(value: number, notify: boolean = true): void {
    this.repetitionPenalty = Math.max(1, Math.min(1.5, Math.round(value * 100) / 100))
    if (notify) {
      this.notify()
    }
  }

  updateFrequencyPenalty(value: number, notify: boolean = true): void {
    this.frequencyPenalty = Math.round(value * 100) / 100
    if (notify) {
      this.notify()
    }
  }

  updatePresencePenalty(value: number, notify: boolean = true): void {
    this.presencePenalty = Math.round(value * 100) / 100
    if (notify) {
      this.notify()
    }
  }

  updatePenaltyWindow(value: number, notify: boolean = true): void {
    this.penaltyWindow = Math.round(value)
    if (notify) {
      this.notify()
    }
  }

  resetGenerationSettings(notify: boolean = true): void {
    const defaults = this.generationDefaultsForCurrentModel()
    this.maxNewTokens = defaults.maxNewTokens ?? DEFAULT_MAX_NEW_TOKENS
    this.temperature = defaults.temperature ?? DEFAULT_TEMPERATURE
    this.topP = defaults.topP ?? DEFAULT_TOP_P
    this.topK = defaults.topK ?? DEFAULT_TOP_K
    this.repetitionPenalty = Math.max(1, Math.min(1.5, defaults.repetitionPenalty ?? DEFAULT_REPETITION_PENALTY))
    this.frequencyPenalty = defaults.frequencyPenalty ?? DEFAULT_FREQUENCY_PENALTY
    this.presencePenalty = defaults.presencePenalty ?? DEFAULT_PRESENCE_PENALTY
    this.penaltyWindow = defaults.penaltyWindow ?? DEFAULT_PENALTY_WINDOW
    if (notify) {
      this.notify()
    }
  }

  generationDefaultsForCurrentModel(): GenerationDefaults {
    return this.currentModel().generationDefaults ?? {}
  }

  importModelPackage(folder: boolean = false): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.apiServerStarting) {
      return
    }
    if (!this.context) {
      this.modelImportMessage = '导入失败：上下文不可用'
      this.notify()
      return
    }

    this.busy = true
    this.modelImporting = true
    this.modelImportMessage = folder ? '请选择包含完整 MNN 模型文件的文件夹' : '请选择 MNN 模型 zip 包；解压需要额外空间'
    this.setStatus('正在导入模型...', 'neutral')
    this.notify()

    this.modelLifecycleService.importPickedModel(this.context, this.modelProfiles(), folder).then((result) => {
      if (result === undefined) {
        this.modelImportMessage = '已取消导入模型'
        this.setStatus(this.loaded ? `${this.currentModel().shortName} 已加载` : '模型未加载', this.loaded ? 'success' : 'neutral')
        this.busy = false
        this.modelImporting = false
        this.notify()
        return
      }

      this.modelManager.addImportedProfile(result.profile, this.filesDir)
      this.prepareImportedModelEditor(result.profile.id)
      this.resetLoadedModel(result.message)
      this.modelImportMessage = result.message
      this.busy = false
      this.modelImporting = false
      this.notify()
    }).catch((err: Error) => {
      const message = `导入失败：${err.message || formatError(err as Object)}`
      this.modelImportMessage = message
      this.setStatus(message, 'error')
      this.busy = false
      this.modelImporting = false
      this.refreshStats()
      this.notify()
    })
  }

  async scanPushedModelDirectories(): Promise<void> {
    if (this.modelScanning || this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.apiServerStarting) {
      return
    }

    this.modelScanning = true
    this.modelImportMessage = '正在扫描已推送目录...'
    this.notify()

    try {
      const result = await this.modelLifecycleService.scanPushedModels(this.filesDir, this.modelProfiles())
      const addedProfile = result.addedProfiles.length > 0 ? result.addedProfiles[result.addedProfiles.length - 1] : undefined
      if (addedProfile !== undefined) {
        this.modelManager.updateImportedProfiles(result.profiles, this.filesDir)
        const model = this.modelManager.switchModel(addedProfile.id, this.filesDir)
        this.prepareImportedModelEditor(model.id)
        this.resetGenerationSettings(false)
        this.resetLoadedModel(`已添加 ${result.addedProfiles.length} 个模型，请加载 ${model.shortName}。`)
        this.modelImportMessage = `已添加 ${result.addedProfiles.length} 个模型，请加载 ${model.shortName}。`
        if (result.errors.length > 0) {
          this.modelImportMessage += ` 部分目录未导入：${result.errors[0]}`
        }
      } else {
        this.modelImportMessage = result.errors.length > 0 ?
          `未导入模型：${result.errors[0]}` :
          (result.skippedCount > 0 ?
            '未发现新的可导入 MNN 目录，请检查目录完整性与对话模板。' :
            '未发现新的已推送模型目录。')
        if (result.errors.length === 0) {
          this.toastCallback('未发现新模型，请用电脑 hdc 将完整模型目录推入应用沙箱 files/model-imports 后重试')
        }
      }
    } catch (err) {
      const message = `扫描失败：${formatError(err as Object)}`
      this.modelImportMessage = message
    } finally {
      this.modelScanning = false
      this.notify()
    }
  }

  private rejectWhileModelScanning(): boolean {
    if (!this.modelScanning) {
      return false
    }
    this.toastCallback('正在扫描模型目录，请稍候')
    return true
  }

  prepareImportedModelEditor(modelId: string): void {
    const profile = this.findProfile(modelId)
    if (profile === undefined || profile.source !== 'imported') {
      this.editingImportedModelId = ''
      this.importedModelNameInput = ''
      this.importedModelShortNameInput = ''
      this.importedModelDescriptionInput = ''
      this.importedModelSystemPromptInput = ''
      return
    }
    const draft = this.modelImportService.createDraft(profile)
    this.editingImportedModelId = profile.id
    this.importedModelNameInput = draft.name
    this.importedModelShortNameInput = draft.shortName
    this.importedModelDescriptionInput = draft.description
    this.importedModelSystemPromptInput = draft.systemPrompt
  }

  updateImportedModelName(value: string): void {
    this.importedModelNameInput = value
    this.notify()
  }

  updateImportedModelShortName(value: string): void {
    this.importedModelShortNameInput = value
    this.notify()
  }

  updateImportedModelDescription(value: string): void {
    this.importedModelDescriptionInput = value
    this.notify()
  }

  updateImportedModelSystemPrompt(value: string): void {
    this.importedModelSystemPromptInput = value
    this.notify()
  }

  saveImportedModelProfile(): Promise<boolean> {
    if (this.rejectWhileModelScanning()) {
      return Promise.resolve(false)
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.editingImportedModelId.length <= 0) {
      return Promise.resolve(false)
    }
    const profile = this.findProfile(this.editingImportedModelId)
    if (profile === undefined) {
      this.modelImportMessage = '保存失败：导入模型不存在'
      this.notify()
      return Promise.resolve(false)
    }
    const draft: ImportedModelDraft = {
      name: this.importedModelNameInput,
      shortName: this.importedModelShortNameInput,
      description: this.importedModelDescriptionInput,
      supportsImage: profile.supportsImage,
      systemPrompt: this.importedModelSystemPromptInput
    }
    const updated = this.modelImportService.applyDraft(profile, draft)
    return this.modelLifecycleService.updateImportedProfile(this.filesDir, updated).then((profiles: ModelProfile[]) => {
      this.modelManager.updateImportedProfiles(profiles, this.filesDir)
      this.prepareImportedModelEditor(updated.id)
      this.modelImportMessage = `${updated.shortName} 配置已保存`
      this.setStatus(this.loaded ? `${this.currentModel().shortName} 已加载` : this.status, this.loaded ? 'success' : 'neutral')
      this.notify()
      return true
    }).catch((err: Error) => {
      this.modelImportMessage = `保存失败：${formatError(err as Object)}`
      this.notify()
      return false
    })
  }

  requestDeleteModel(modelId: string): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.apiServerStarting) {
      return
    }
    const profile = this.findProfile(modelId)
    if (profile === undefined || !this.canDeleteModel(modelId)) {
      return
    }
    this.pendingDeleteModelId = modelId
    this.showDeleteModelDialog = true
    this.notify()
  }

  cancelDeleteModel(): void {
    this.deletingDecision = false
    this.deletingReranker = false
    this.deletingEmbedding = false
    this.pendingDeleteModelId = ''
    this.showDeleteModelDialog = false
    this.notify()
  }

  confirmDeleteModel(): void {
    if (this.deletingDecision) { this.deleteDecisionModel(); return }
    if (this.deletingEmbedding) { this.deleteEmbedding(); return }
    if (this.deletingReranker) { this.deleteReranker(); return }
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.pendingDeleteModelId.length <= 0 || this.busy || this.modelLoading || this.modelImporting ||
      this.builtinModelInstalling || this.apiServerStarting) {
      return
    }
    const modelId = this.pendingDeleteModelId
    const profile = this.findProfile(modelId)
    if (profile === undefined) {
      this.cancelDeleteModel()
      return
    }

    this.busy = true
    this.showDeleteModelDialog = false
    this.setStatus(`正在删除 ${profile.shortName}...`, 'neutral')
    this.notify()

    const deletingCurrent = this.selectedModelId === modelId
    if (deletingCurrent) {
      this.chatLoadCheckSerial++
      this.stopApiServerForModelChange(false)
    }
    this.modelLifecycleService.deleteModel(this.filesDir, profile, deletingCurrent && this.loaded)
      .then(async (result: ModelDeleteResult) => {
        if (deletingCurrent) {
          this.loaded = false
        }
        if (result.importedProfiles !== undefined) {
          this.modelManager.updateImportedProfiles(result.importedProfiles, this.filesDir)
        } else {
          await this.removeInstalledCatalogState(profile)
        }
        if (this.startupModelId === modelId) {
          this.startupAutoLoadEnabled = false
          this.startupModelId = ''
          this.saveStartupModelSettings()
        }
        this.prepareImportedModelEditor(this.selectedModelId)
        this.pendingDeleteModelId = ''
        this.setStatus(deletingCurrent ? `${profile.shortName} 已删除，请重新安装或选择其他模型。` : `${profile.shortName} 已删除`, 'success')
        this.busy = false
        this.modelImporting = false
        this.refreshModelMarketInstallStates()
        this.notify()
      }).catch((err: Error) => {
        this.pendingDeleteModelId = ''
        this.setStatus(`删除失败：${formatError(err as Object)}`, 'error')
        this.busy = false
        this.modelImporting = false
        this.notify()
      })
  }

  refreshModelMarketInstallStates(): void {
    const serial = ++this.marketInstallCheckSerial
    const installedIds: string[] = []
    const checks = this.modelCatalogService.knownItems().map(async (item: ModelCatalogItem) => {
      try {
        const installed = await this.builtinModelInstallService.isCatalogItemInstalled(this.filesDir, item)
        const current = !installed && this.modelCatalogService.hasInstalledSnapshot(item.id) ?
          this.modelCatalogService.findMarketItem(item.id) : undefined
        if (installed || (current !== undefined && current.variantGroup !== undefined &&
          await this.builtinModelInstallService.isCatalogItemInstalled(this.filesDir, current))) {
          installedIds.push(item.id)
        }
      } catch (_) {}
    })
    Promise.all(checks).then(() => {
      if (serial !== this.marketInstallCheckSerial) return
      this.modelMarketInstalledIds = installedIds
      this.notify()
    }).catch((_err: Error) => {
    })
  }

  moveModelToIndex(modelId: string, targetIndex: number): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling) {
      return
    }
    const visibleIds = this.modelProfiles().map((profile: ModelProfile) => profile.id)
    const currentIndex = visibleIds.indexOf(modelId)
    const nextIndex = Math.max(0, Math.min(visibleIds.length - 1, Math.round(targetIndex)))
    if (currentIndex < 0 || currentIndex === nextIndex) {
      return
    }
    const allIds = this.modelManager.modelOrderIds()
    const nextOrder = reorderVisibleModelIds(allIds, visibleIds, modelId, nextIndex)
    this.modelManager.setModelOrder(nextOrder)
    this.saveModelOrder()
    this.notify()
  }

  canDeleteModel(modelId: string): boolean {
    const profile = this.findProfile(modelId)
    if (profile === undefined) {
      return false
    }
    if (profile.source === 'imported') {
      return true
    }
    const catalogItemId = this.catalogItemIdForProfile(profile)
    return catalogItemId.length > 0 && this.modelMarketInstalledIds.indexOf(catalogItemId) >= 0
  }

  pendingDeleteModel(): ModelProfile | undefined {
    if (this.pendingDeleteModelId.length <= 0) {
      return undefined
    }
    if (this.deletingDecision) return this.decisionProfiles.find((model: ModelProfile) => model.id === this.pendingDeleteModelId)
    if (this.deletingEmbedding) return this.selectedEmbeddingModel()
    if (this.deletingReranker) return this.selectedReranker()
    return this.findProfile(this.pendingDeleteModelId)
  }

  dismissTopDialogIfIdle(): boolean {
    if (!this.hasVisibleDialog()) {
      return false
    }
    if (this.showBuiltinModelInstallDialog) {
      this.closeBuiltinModelInstallDialog()
      return true
    }
    if (this.isDialogDismissBlocked()) {
      return true
    }
    if (this.showDeleteModelDialog) {
      this.cancelDeleteModel()
      return true
    }
    if (this.showModelMarketDialog) {
      this.closeModelMarketDialog()
      return true
    }
    if (this.showModelLoadDialog) {
      this.closeModelLoadDialog()
      return true
    }
    return true
  }

  private hasVisibleDialog(): boolean {
    return this.showDeleteModelDialog ||
      this.showModelMarketDialog ||
      this.showBuiltinModelInstallDialog ||
      this.showModelLoadDialog
  }

  private isDialogDismissBlocked(): boolean {
    return this.busy ||
      this.generating ||
      this.generationStopping ||
      this.apiServerStarting ||
      this.modelLoading ||
      this.modelImporting ||
      this.builtinModelInstalling
  }

  private async removeInstalledCatalogState(profile: ModelProfile): Promise<void> {
    const catalogItemId = this.catalogItemIdForProfile(profile)
    if (catalogItemId.length <= 0) {
      return
    }
    await this.modelCatalogService.removeInstalled(this.filesDir, catalogItemId)
    this.modelManager.updateCatalogProfiles(this.modelCatalogService.profiles(), this.filesDir)
    this.marketInstallCheckSerial++
    this.modelMarketInstalledIds = this.modelMarketInstalledIds.filter((itemId: string) => itemId !== catalogItemId)
  }

  private async migrateBundledCatalogInstalls(): Promise<void> {
    const bundledItems = this.modelCatalogService.bundledItems()
    let changed = false
    for (let index = 0; index < bundledItems.length; index++) {
      const item = bundledItems[index]
      if (this.modelCatalogService.hasInstalledSnapshot(item.id)) {
        continue
      }
      try {
        if (await this.builtinModelInstallService.isCatalogItemInstalled(this.filesDir, item)) {
          await this.modelCatalogService.recordInstalled(this.filesDir, item)
          changed = true
        }
      } catch (_) {
      }
    }
    if (changed) {
      this.modelManager.updateCatalogProfiles(this.modelCatalogService.profiles(), this.filesDir)
      this.tryStartStartupModelLoad()
    }
  }

  private applyCatalogResult(result: ModelCatalogLoadResult): void {
    this.modelCatalogSource = result.source
    this.modelCatalogVersion = result.catalogVersion
    this.modelCatalogPublishedAt = result.publishedAt
    this.modelCatalogStatus = result.message
    this.modelManager.updateCatalogProfiles(this.modelCatalogService.profiles(), this.filesDir)
    this.tryStartStartupModelLoad()
    this.notify()
  }

  private shouldShowModelProfile(profile: ModelProfile): boolean {
    if (profile.source === 'imported') {
      return true
    }
    const catalogItemId = this.catalogItemIdForProfile(profile)
    if (catalogItemId.length <= 0) {
      return true
    }
    if (profile.source === 'builtin' && isBundledPresetCatalogItem(catalogItemId)) {
      return true
    }
    return this.modelMarketInstalledIds.indexOf(catalogItemId) >= 0
  }

  private catalogItemIdForProfile(profile: ModelProfile): string {
    if (profile.catalogItemId !== undefined && profile.catalogItemId.length > 0) {
      return profile.catalogItemId
    }
    if (profile.downloadId !== undefined && profile.downloadId.length > 0) {
      return profile.downloadId
    }
    return this.modelCatalogService.knownItems().find(item =>
      item.directoryName.toLowerCase() === profile.directoryName.toLowerCase())?.id ?? ''
  }

  clearSelectedImage(index: number = -1): void {
    this.selectedImageUris = index < 0 ? [] : this.selectedImageUris.filter((_uri: string, i: number) => i !== index)
    this.notify()
  }

  toggleMessageThinking(messageId: number): void {
    this.session.toggleThinkingExpanded(messageId)
    this.syncMessages()
    this.notify()
  }

  private updateChatModelNotice(message: string, announce: boolean): void {
    const emptyChat = this.session.messages.every((item: ChatMessage) => item.kind === 'notice')
    if (!emptyChat && !announce) return
    if (emptyChat) this.session.messages = []
    this.session.appendMessage('assistant', message, '', false)
    this.syncMessages()
  }

  async unloadModel(announce: boolean = true): Promise<void> {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.apiServerStarting) {
      return
    }
    this.chatLoadCheckSerial++
    this.cancelSpeechRecognition(false)
    this.stopApiServerForModelChange(false)
    this.titleService.pause()
    this.loaded = false
    this.chatReleasing = true
    this.busy = true
    this.setStatus('正在释放模型...', 'neutral')
    this.notify()
    try {
      await this.modelLifecycleService.reset()
      this.chatReleasing = false
    } catch (error) {
      this.chatReleasing = false
      this.busy = false
      this.loaded = this.nativeService.isLoaded()
      this.setStatus(`释放模型失败：${formatError(error as Object)}`, 'error')
      this.notify()
      return
    }
    this.busy = false
    this.setStatus('模型已释放', 'neutral')
    this.modelLoadMessage = '模型已从内存中释放，可重新加载。'
    this.updateChatModelNotice(this.currentModel().shortName + ' 已从内存中释放。如需继续对话，请重新加载模型。', announce)
    this.refreshStats()
    this.notify()
  }

  newChat(): void {
    if (!this.canManageConversations()) return
    this.beginNewConversation()
  }

  bindHistoryClose(handler: () => boolean): void {
    this.historyCloseHandler = handler
  }

  closeHistoryDrawer(): boolean {
    return this.historyCloseHandler()
  }

  currentConversationTitle(_renderVersion: number = 0): string {
    return this.activeConversation?.title ?? '新对话'
  }

  contextForCurrentConversation(): ChatContextSnapshot | undefined {
    return this.lastContext?.conversationId === this.activeConversationId ? this.lastContext : undefined
  }

  canManageConversations(): boolean {
    return this.historyReady && !this.historyBusy && !this.busy && !this.generating && !this.modelLoading &&
      !this.modelScanning && !this.apiServerStarting
  }

  canEditQuestion(messageId: number): boolean {
    return this.canManageConversations() && this.loaded && !this.speechRecognitionStarting &&
      !this.speechRecognizing && this.session.messages.some((message: ChatMessage) =>
        message.id === messageId && message.role === 'user' && message.kind !== 'notice')
  }

  needsEditQuestionConfirmation(messageId: number): boolean {
    const index = this.session.messages.findIndex((message: ChatMessage) =>
      message.id === messageId && message.role === 'user' && message.kind !== 'notice')
    return !this.skipEditConfirmation && index >= 0 && this.session.messages.slice(index + 1)
      .some((message: ChatMessage) => message.role === 'user' && message.kind !== 'notice')
  }

  async resendEditedQuestion(messageId: number, content: string, skipConfirmation: boolean = false): Promise<boolean> {
    const text = content.trim()
    if (!this.canEditQuestion(messageId) || text.length === 0) return false
    const question = this.session.messages.find((message: ChatMessage) => message.id === messageId)
    if (question === undefined) return false
    if (question.imageUnavailable) {
      this.toastCallback('原问题的图片无法读取，暂不能重发')
      return false
    }
    if (question.imageUri.length > 0 && !this.currentModel().supportsImage) {
      this.toastCallback('当前模型不支持原问题的图片，请先切换模型')
      return false
    }
    const accepted = await this.generateChatMessage(text, chatImageUris(question), question.id, false, true)
    if (accepted && skipConfirmation) this.rememberEditConfirmationChoice()
    return accepted
  }

  canRegenerateAnswer(messageId: number): boolean {
    return this.canManageConversations() && this.loaded && !this.speechRecognitionStarting &&
      !this.speechRecognizing && this.session.lastAnswer()?.id === messageId
  }

  async regenerateAnswer(messageId: number): Promise<void> {
    if (!this.canRegenerateAnswer(messageId)) return
    const question = this.session.lastQuestion()
    if (question === undefined) return
    if (question.imageUnavailable) {
      this.toastCallback('原问题的图片无法读取，暂不能重新生成')
      return
    }
    await this.generateChatMessage(question.content, chatImageUris(question), question.id, false)
  }

  selectAnswerVersion(messageId: number, index: number): void {
    if (!this.canManageConversations()) return
    const keepAtBottom = this.chatScroller.isAtEnd()
    if (!this.session.selectAnswerVersion(messageId, index)) return
    if (keepAtBottom) this.resumeChatAutoScroll()
    else this.pauseChatAutoScroll()
    this.syncMessages()
    this.notifyAndMaybeScroll()
  }

  updateHistorySearch(value: string): void {
    this.historySearchText = value
    clearTimeout(this.historySearchTimer)
    const serial = ++this.historySearchSerial
    this.historySearchResults = []
    this.historySearchError = ''
    this.historySearching = value.trim().length > 0
    this.notify()
    if (!this.historySearching) return
    this.historySearchTimer = setTimeout(async () => {
      try {
        const results = await this.historyService.search(value, () => serial === this.historySearchSerial)
        if (serial === this.historySearchSerial) this.historySearchResults = results
      } catch (_) {
        if (serial === this.historySearchSerial) this.historySearchError = '搜索失败，请重试'
      } finally {
        if (serial === this.historySearchSerial) {
          this.historySearching = false
          this.notify()
        }
      }
    }, 180)
  }

  private historyFailure(action: string, error: Object): string {
    console.error(`${action}：${formatError(error)}`)
    const message = (error as Error).message ?? ''
    if (message === '对话文字已保存，但有图片未能保存。请重试。' ||
      message === '该对话暂时无法读取，记录仍保留在本机。') return message
    return `${action}，请重试。`
  }

  setConversationTitleActive(active: boolean): void {
    this.titleForeground = active
    if (!active) this.titleService.pause()
    else this.titleService.resume()
  }

  setAppForeground(active: boolean): void {
    this.appForeground = active
    this.backgroundTasks.setPerformanceState(active,
      this.apiServerRunning || (this.busy && !this.builtinModelInstalling) || this.reranker.busy)
    this.setConversationTitleActive(active)
    if (active) {
      this.backgroundTasks.refresh()
      const completion = this.pendingModelDownloadCompletion
      this.pendingModelDownloadCompletion = undefined
      if (completion !== undefined) this.presentModelDownloadCompletion(completion)
      if (this.pendingModelDownloadFailure) {
        this.pendingModelDownloadFailure = false
        this.showModelDownloadFailure()
      }
      return
    }
    this.stopLocalBenchmark()
    this.backgroundTasks.saveBeforeSuspend(() => this.flushHistory()).catch((error: Error) => {
      this.historyError = this.historyFailure('保存对话失败', error)
      console.error(`Background history save failed: ${formatError(error as Object)}`)
    })
  }

  private canGenerateConversationTitle(): boolean {
    return this.titleForeground && this.historyReady && !this.historyBusy && this.loaded &&
      !this.busy && !this.generating && !this.modelLoading && !this.modelScanning &&
      !this.apiServerRunning && !this.apiServerStarting && !this.modelImporting && !this.builtinModelInstalling &&
      !this.speechRecognitionStarting && !this.speechRecognizing && !this.inputText.trim() && !this.selectedImageUri
  }

  private async applyConversationTitle(request: ConversationTitleRequest, title: string): Promise<void> {
    const applied = await this.historyService.applyGeneratedTitle(request.id, request.signature, title,
      () => !request.cancelled && !request.discarded)
    if (!applied) return
    if (this.activeConversation?.id === request.id && this.activeConversation.titleSource === 'temporary' &&
      conversationTitleSignature(this.activeConversation) === request.signature) {
      const current = this.activeConversation
      this.activeConversation = {
        version: current.version, id: current.id, title, titleSource: 'generated',
        createdAt: current.createdAt, updatedAt: current.updatedAt, messages: current.messages
      }
    }
    this.conversations = this.historyService.list()
    this.notify()
  }

  private async initializeHistory(): Promise<void> {
    this.historyBusy = true
    try {
      const index = await this.historyService.initialize(this.filesDir)
      this.conversations = this.historyService.list()
      this.historyError = this.historyService.warning
      if (index.activeId.length > 0) {
        this.activeConversation = await this.historyService.load(index.activeId)
        this.activeConversationId = this.activeConversation.id
        this.session.restore(this.activeConversation.messages)
        this.messages = this.session.messages
        await this.saveCurrentConversation()
      }
    } catch (error) {
      this.conversations = this.historyService.list()
      this.historyError = this.historyFailure('读取历史对话失败', error as Object)
    } finally {
      this.historyReady = true
      this.historyBusy = false
      this.notifyAndMaybeScroll()
    }
  }

  async openConversation(id: string, messageId: number = 0, answerVersionIndex?: number): Promise<boolean> {
    if (!this.canManageConversations()) return false
    this.titleService.pause()
    if (id === this.activeConversationId) {
      if (answerVersionIndex !== undefined) this.selectAnswerVersion(messageId, answerVersionIndex)
      if (messageId > 0) this.focusChatMessage(messageId)
      return true
    }
    this.historyBusy = true
    this.cancelSpeechRecognition(false)
    try {
      await this.flushHistory()
      const conversation = await this.historyService.load(id)
      this.chatKvScope = Math.random().toString(36).substring(2)
      this.storeDraft()
      this.activeConversation = conversation
      this.activeConversationId = id
      this.session.restore(conversation.messages)
      if (answerVersionIndex !== undefined) this.session.selectAnswerVersion(messageId, answerVersionIndex)
      this.messages = this.session.messages
      this.restoreDraft(id)
      this.historyError = ''
      await this.saveCurrentConversation()
      this.resumeChatAutoScroll()
      if (messageId > 0) this.focusChatMessage(messageId)
      else this.notifyAndScroll()
      return true
    } catch (error) {
      this.historyError = this.historyFailure('打开对话失败', error as Object)
      return false
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  async renameConversation(id: string, title: string): Promise<void> {
    if (!this.canManageConversations() || title.trim().length === 0) return
    this.titleService.forget(id)
    this.historyBusy = true
    try {
      await this.flushHistory()
      this.titleService.forget(id)
      await this.historyService.rename(id, title)
      if (this.activeConversation?.id === id) {
        this.activeConversation.title = title.trim()
        this.activeConversation.titleSource = 'manual'
      }
      this.conversations = this.historyService.list()
      this.historyError = ''
      if (this.historySearchText.trim()) this.updateHistorySearch(this.historySearchText)
    } catch (error) {
      this.historyError = this.historyFailure('重命名对话失败', error as Object)
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  async deleteConversation(id?: string): Promise<void> {
    if (!this.canManageConversations()) return
    this.setDiagnosticLogging(false, false)
    this.titleService.forget(id)
    this.historyBusy = true
    try {
      await this.flushHistory()
      this.titleService.forget(id)
      if (id === undefined) {
        await this.historyService.clear()
        this.conversationDrafts.clear()
      } else {
        await this.historyService.remove(id)
        this.conversationDrafts.delete(id)
      }
      if (id === undefined || id === this.activeConversationId) this.startEmptyConversation(id !== undefined)
      this.conversations = this.historyService.list()
      this.historyError = ''
      if (this.historySearchText.trim()) this.updateHistorySearch(this.historySearchText)
    } catch (error) {
      this.conversations = this.historyService.list()
      if (!this.conversations.some((item: ChatConversationSummary) => item.id === this.activeConversationId)) {
        this.startEmptyConversation(true)
      }
      this.historyError = this.historyFailure('删除对话失败', error as Object)
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  async exportChatData(all: boolean): Promise<void> {
    if (!this.canManageConversations() || this.context === undefined) return
    if (!all && this.activeConversationId.length === 0) return
    this.historyBusy = true
    this.notify()
    try {
      await this.flushHistory()
      const saved = await this.chatDataService.exportData(this.context, this.historyService,
        all ? undefined : this.activeConversationId)
      if (saved) this.toastCallback(all ? '对话备份已保存' : '对话已导出')
    } catch (error) {
      console.error(`Chat export failed: ${formatError(error as Object)}`)
      this.toastCallback('导出未完成，请检查存储空间和图片是否可读取后重试')
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  canBranchFrom(messageId: number): boolean {
    return this.canManageConversations() && this.activeConversationId.length > 0 &&
      this.session.messages.some((message: ChatMessage) => message.id === messageId &&
        message.kind !== 'notice' && message.role === 'assistant' && message.content.trim().length > 0)
  }

  branchSourceTitle(): string {
    const origin = this.activeConversation?.origin
    if (origin === undefined) return ''
    return this.conversations.find((item: ChatConversationSummary) => item.id === origin.conversationId)?.title ?? origin.title
  }

  canOpenBranchSource(): boolean {
    const origin = this.activeConversation?.origin
    return this.canManageConversations() && origin !== undefined &&
      this.conversations.some((item: ChatConversationSummary) => item.id === origin.conversationId)
  }

  openBranchSource(): void {
    const origin = this.activeConversation?.origin
    if (origin !== undefined && this.canOpenBranchSource()) this.openConversation(origin.conversationId, origin.messageId)
  }

  async branchConversation(messageId: number): Promise<void> {
    if (!this.canBranchFrom(messageId) || this.context === undefined) return
    this.historyBusy = true
    this.notify()
    let created: ChatConversation | undefined = undefined
    try {
      await this.flushHistory()
      created = await this.chatDataService.createBranch(this.context, this.historyService,
        this.activeConversationId, messageId)
      this.conversations = this.historyService.list()
    } catch (error) {
      console.error(`Conversation branch failed: ${formatError(error as Object)}`)
      this.toastCallback('未能创建分支，请检查存储空间和图片后重试')
    } finally {
      this.historyBusy = false
      this.notify()
    }
    if (created !== undefined && await this.openConversation(created.id)) {
      this.lastContext = undefined
      this.toastCallback('已在新对话中创建分支')
    }
  }

  async chooseChatBackup(): Promise<void> {
    if (!this.canManageConversations() || this.context === undefined || this.pendingRestore !== undefined) return
    this.historyBusy = true
    this.notify()
    try {
      await this.flushHistory()
      this.pendingRestore = await this.chatDataService.prepareRestore(this.context, this.historyService)
      this.restoreConversationCount = this.pendingRestore?.archive.conversations.length ?? 0
    } catch (error) {
      console.error(`Chat backup validation failed: ${formatError(error as Object)}`)
      this.toastCallback('无法读取此备份，请检查文件是否完整及存储空间是否充足')
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  async cancelChatRestore(): Promise<void> {
    if (this.historyBusy) return
    const pending = this.pendingRestore
    this.pendingRestore = undefined
    this.restoreConversationCount = 0
    this.notify()
    if (pending !== undefined) {
      try { await this.chatDataService.clearRestore(pending) }
      catch (error) { console.warn(`Restore staging cleanup failed: ${formatError(error as Object)}`) }
    }
  }

  async confirmChatRestore(): Promise<void> {
    const pending = this.pendingRestore
    if (pending === undefined || !this.canManageConversations()) return
    this.historyBusy = true
    this.notify()
    try {
      const count = await this.historyService.restoreArchive(pending.archive, pending.directory)
      this.conversations = this.historyService.list()
      if (this.historySearchText.trim()) this.updateHistorySearch(this.historySearchText)
      this.toastCallback(`已恢复 ${count} 条对话`)
    } catch (error) {
      console.error(`Chat restore failed: ${formatError(error as Object)}`)
      this.toastCallback('恢复未完成，请检查可用存储空间后重试')
    } finally {
      this.historyBusy = false
      await this.cancelChatRestore()
      this.notify()
    }
  }

  async retryHistorySave(): Promise<void> {
    if (this.historyBusy) return
    if (!this.activeConversation && !this.session.messages.some((message: ChatMessage) => message.role === 'user')) {
      await this.initializeHistory()
      return
    }
    this.historyBusy = true
    try {
      await this.flushHistory()
      this.historyError = ''
    } catch (error) {
      this.historyError = this.historyFailure('保存对话失败', error as Object)
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  private async beginNewConversation(): Promise<void> {
    this.titleService.pause()
    this.historyBusy = true
    try {
      await this.flushHistory()
      await this.historyService.selectEmpty()
      this.storeDraft()
      this.startEmptyConversation(this.activeConversationId.length > 0)
      this.historyError = ''
      this.notifyAndScroll()
    } catch (error) {
      this.historyError = this.historyFailure('保存对话失败', error as Object)
    } finally {
      this.historyBusy = false
      this.notify()
    }
  }

  private startEmptyConversation(restorePendingDraft: boolean = false): void {
    this.lastContext = undefined
    this.resumeChatAutoScroll()
    this.cancelSpeechRecognition(false)
    this.chatKvScope = Math.random().toString(36).substring(2)
    this.activeConversation = undefined
    this.activeConversationId = ''
    this.session.newChat(this.loaded, this.currentModel().shortName)
    this.messages = this.session.messages
    if (!restorePendingDraft) this.conversationDrafts.delete('')
    this.restoreDraft('')
    this.setStatus(this.loaded ? `${this.currentModel().shortName} 已加载` : '模型未加载', this.loaded ? 'success' : 'neutral')
  }

  private async flushHistory(): Promise<void> {
    clearTimeout(this.historyTimer)
    this.historyTimer = -1
    await this.saveCurrentConversation()
  }

  private async saveCurrentConversation(): Promise<void> {
    const userMessages = this.session.messages.filter((message: ChatMessage) => message.role === 'user')
    if (userMessages.length === 0) return
    if (!this.activeConversation) {
      const now = Date.now()
      this.activeConversation = {
        version: 1, id: `c-${now.toString(36)}-${Math.random().toString(36).substring(2, 10)}`,
        title: conversationTitle(userMessages[0].content), titleSource: 'temporary', createdAt: userMessages[0].createdAt ?? now,
        updatedAt: now, messages: []
      }
      this.activeConversationId = this.activeConversation.id
      if (this.lastContext?.conversationId === '') this.lastContext.conversationId = this.activeConversationId
    }
    const conversation = this.activeConversation
    conversation.messages = this.session.messages
    conversation.updatedAt = this.session.messages.reduce((latest: number, message: ChatMessage) =>
      Math.max(latest, message.completedAt ?? message.createdAt ?? 0), conversation.updatedAt)
    const imageUris: Map<number, string> = new Map()
    conversation.messages.forEach((message: ChatMessage) => { imageUris.set(message.id, JSON.stringify(chatImageUris(message))) })
    try {
      const saved = await this.historyService.save(conversation)
      if (this.activeConversationId === saved.id) {
        saved.messages.forEach((message: ChatMessage) => {
          const current = this.session.messages.find((item: ChatMessage) => item.id === message.id)
          if (current && JSON.stringify(chatImageUris(current)) === imageUris.get(message.id)) {
            setChatImages(current, chatImageUris(message))
            current.imageUnavailable = message.imageUnavailable
          }
        })
      }
      this.titleService.enqueue(conversation)
    } finally {
      this.conversations = this.historyService.list()
      if (!this.generating && this.historySearchText.trim()) this.updateHistorySearch(this.historySearchText)
      this.notify()
    }
  }

  private scheduleHistorySave(): void {
    if (!this.historyReady || this.historyBusy) return
    if (this.generating && this.session.messages.some((message: ChatMessage) => message.generationState === 'generating')) {
      if (this.historyTimer >= 0) return
      this.historyTimer = setTimeout(() => {
        this.historyTimer = -1
        this.saveCurrentConversation().catch((error: Error) => {
          this.historyError = this.historyFailure('保存对话失败', error as Object)
          this.notify()
        })
      }, 1000)
    } else {
      clearTimeout(this.historyTimer)
      this.historyTimer = -1
      this.saveCurrentConversation().catch((error: Error) => {
        this.historyError = this.historyFailure('保存对话失败', error as Object)
        this.notify()
      })
    }
  }

  private setStatus(text: string, tone: 'neutral' | 'success' | 'warning' | 'error' = 'neutral'): void {
    this.status = text
    this.statusTone = tone
  }

  decisionStatusText(): string {
    if (this.decisionRuntimeState === 'loading') return '正在加载决策模型'
    if (this.decisionRuntimeState === 'running') return '正在执行决策'
    if (this.decisionRuntimeState === 'releasing') return '正在释放'
    if (this.decisionRuntimeState === 'loaded' && loadedDecisionModel()?.id === this.decisionSelectedId) return '已加载'
    return this.decisionReady ? '已安装' : '未安装'
  }

  canLoadDecisionForTrial(): boolean {
    return this.decisionReady && !this.busy && !this.modelLoading && !this.reranker.busy &&
      !this.decisionImporting && this.loadedDecision()?.id !== this.decisionSelectedId
  }

  async loadDecisionForTrial(): Promise<void> {
    if (!this.canLoadDecisionForTrial()) return
    const model = this.selectedDecisionModel()
    if (this.loadedDecision() !== undefined) await this.releaseDecisionModel()
    if (this.decisionSelectedId === model.id) await this.loadDecisionModel(model)
  }

  async loadDecisionModel(model: ModelProfile = this.selectedDecisionModel(), reloading: boolean = false): Promise<void> {
    if (this.busy || this.modelLoading || this.reranker.busy || this.decisionImporting || isDecisionLoaded()) return
    this.busy = true
    this.modelLoadTarget = 'decision'
    this.decisionThreads = this.threadsForModelLoad(this.decisionThreads)
    this.beginLoadDiagnostics(model)
    this.showModelLoadDialog = true
    this.modelLoadMessage = `正在加载 ${model.shortName} 决策模型，请保持应用在前台。`
    this.setStatus(`正在加载 ${model.shortName}...`, 'neutral')
    this.startModelLoadTimer()
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      const actualThreads = await loadDecision(this.filesDir, model, this.decisionThreads, (stage) => { this.modelLoadDiagnostics.markStage(stage) })
      this.modelLoadDiagnostics.finish()
      await this.modelLifecycleService.recordSuccessfulLoad(model, this.modelLoadStartedAt, Date.now(),
        this.decisionThreads, 'decision', actualThreads)
      this.decisionLoadedThreads = this.decisionThreads
      this.cliDecisionActualThreads = actualThreads ?? 0
      if (reloading) this.toastCallback('运行配置已应用')
      this.setStatus(`${model.shortName} 决策模型已加载`, 'success')
      this.modelLoadMessage = `${model.shortName} 加载完成，可以用于决策请求。`
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = Math.floor((Date.now() - this.modelLoadStartedAt) / 1000)
      setTimeout(() => {
        if (this.modelLoadTarget === 'decision' && this.modelLoadDialogComplete()) {
          this.showModelLoadDialog = false
          this.notify()
        }
      }, 450)
    } catch (error) {
      const message = formatError(error as Object)
      this.showModelLoadFailure(message)
      await this.modelLifecycleService.recordFailedLoad(model, this.modelLoadStartedAt, this.decisionThreads)
      this.setStatus(`${model.shortName} 加载失败`, 'error')
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = 0
    } finally {
      this.busy = false
      this.notify()
    }
  }

  async runDecision(state: string, type: string, instruction: string, options: string[],
    labels: string[] = [], descriptions: string[] = [], imageUri: string = ''): Promise<string> {
    if (this.busy || this.modelLoading || this.reranker.busy) throw new Error('当前模型任务尚未结束')
    if (!isDecisionLoaded()) throw new Error('请先加载决策模型')
    this.busy = true
    this.notify()
    try {
      await this.nativeService.cancelTitleGeneration()
      const names = type === 'score' ? options.map((_value: string, index: number) => `${index}`) : labels
      const details = descriptions.length > 0 ? descriptions : options.map((value: string) => {
        const separator = value.indexOf(':')
        return separator >= 0 ? value.substring(separator + 1).trim() : value
      })
      const image = imageUri.length > 0 ? await this.imageService.buildImagePayload(imageUri) : undefined
      return await decide(this.filesDir, state, type, instruction, options, names, details, image)
    } finally {
      this.busy = false
      this.notify()
    }
  }

  async releaseDecisionModel(): Promise<void> {
    if (this.busy || this.modelLoading || this.reranker.busy) return
    this.busy = true
    this.notify()
    try {
      await releaseDecision()
      this.setStatus('决策模型已释放', 'neutral')
    } catch (error) {
      this.toastCallback(formatError(error as Object))
    } finally {
      this.busy = false
      this.notify()
    }
  }

  refreshDecisionReady(): void {
    this.decisionSelectedId = this.selectedDecisionModel().id
    const ready = isDecisionReady(this.filesDir, this.selectedDecisionModel())
    if (ready === this.decisionReady) return
    this.decisionReady = ready
    this.notify()
  }

  modelLoadDialogName(): string {
    if (this.modelLoadFailure !== undefined) return this.modelLoadFailure.modelName
    if (this.modelLoadTarget === 'decision') return `${this.selectedDecisionModel().shortName}（决策模型）`
    if (this.modelLoadTarget === 'embedding') return `${this.selectedEmbeddingModel()?.shortName ?? '向量模型'}（向量模型）`
    if (this.modelLoadTarget === 'rerank') return `${this.selectedReranker()?.shortName ?? '重排模型'}（重排模型）`
    return `${this.currentModel().shortName}（MNN）`
  }

  private beginLoadDiagnostics(model: ModelProfile, useInstalledSnapshot: boolean = true): void {
    const spec = useInstalledSnapshot ? this.builtinModelInstallService.getInstalledDownloadSpec(model) : undefined
    const revision = spec !== undefined && isPinnedModelDownload(spec) ?
      spec.files[0].url.split('/resolve/')[1]?.split('/')[0] : undefined
    this.modelLoadFailure = undefined
    this.lastModelLoadIssue = undefined
    this.modelLoadDiagnostics.begin(model, this.modelLoadTarget, this.appVersion, revision)
  }

  private showModelLoadFailure(reason: string): void {
    const attempt = this.modelLoadDiagnostics.finish(reason)
    this.modelLoadFailure = attempt
    this.lastModelLoadIssue = attempt
    this.modelLoadMessage = this.modelLoadIssueMessage(attempt)
    if (attempt?.modelType === 'chat' && !this.loaded) this.updateChatModelNotice(this.modelLoadMessage, false)
  }

  private modelLoadIssueMessage(attempt?: ModelLoadAttempt): string {
    if (attempt?.outcome === 'interrupted') return '上次加载未完成，可以重新加载。'
    const checking = attempt?.stage === 'checking'
    if (attempt?.modelType === 'chat') {
      const state = this.loaded ? `${this.currentModel().shortName} 仍可使用。` : '当前未加载对话模型。'
      return state + (checking ? '请检查模型文件和配置后重试。' : '请重试或选择其他对话模型。')
    }
    return checking ? '请检查模型文件和配置后重试。' : '模型未能完成加载，可以重新加载。'
  }

  private reportChatModelCheckFailure(model: ModelProfile, error: Error, showDialog: boolean): void {
    if (this.selectedModelId !== model.id || this.busy || this.modelLoading) return
    this.apiServerStartAfterModelLoad = false
    this.modelLoadTarget = 'chat'
    this.beginLoadDiagnostics(model, false)
    this.modelLoadDiagnostics.markStage('checking')
    this.showModelLoadFailure(formatError(error as Object))
    this.showModelLoadDialog = showDialog
    this.setStatus(`${model.shortName} 加载失败`, 'error')
    this.notify()
  }

  openModelLoadIssueDetails(modelId: string): void {
    const attempt = this.lastModelLoadIssue
    if (attempt === undefined || attempt.modelId !== modelId || this.busy || this.modelLoading) return
    this.modelLoadTarget = attempt.modelType
    this.modelLoadFailure = attempt
    this.modelLoadMessage = this.modelLoadIssueMessage(attempt)
    this.showModelLoadDialog = true
    this.notify()
  }

  async copyModelLoadDiagnostics(attempt: ModelLoadAttempt): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, modelLoadDiagnosticText(attempt))
      await pasteboard.getSystemPasteboard().setData(data)
      this.toastCallback('已复制诊断信息')
    } catch (_) {
      this.toastCallback('复制失败，请重试')
    }
  }

  modelLoadDialogBusy(): boolean {
    if (this.modelLoadTarget === 'embedding') return this.embeddingLoading
    if (this.modelLoadTarget === 'decision') return this.decisionRuntimeState === 'loading'
    if (this.modelLoadTarget === 'rerank') return this.rerankLoading
    return this.modelLoading
  }

  modelLoadDialogComplete(): boolean {
    if (this.modelLoadFailure !== undefined) return false
    if (this.modelLoadTarget === 'embedding') return this.loadedEmbedding() !== undefined
    if (this.modelLoadTarget === 'decision') return isDecisionLoaded()
    if (this.modelLoadTarget === 'rerank') return this.loadedReranker() !== undefined
    return this.loaded
  }

  modelLoadDialogCanStart(): boolean {
    if (this.busy || this.modelLoading) return false
    const attempt = this.modelLoadFailure
    if (this.modelLoadTarget === 'decision') {
      return attempt?.modelId === this.decisionSelectedId && this.decisionRuntimeState === 'idle' && !this.decisionImporting
    }
    if (this.modelLoadTarget === 'embedding') {
      return attempt !== undefined && attempt.modelId === this.selectedEmbeddingModel()?.id &&
        !this.embedder.loadedId && !this.embeddingImporting
    }
    if (this.modelLoadTarget === 'rerank') {
      return attempt !== undefined && attempt.modelId === this.selectedReranker()?.id &&
        !this.reranker.loadedId && !this.rerankImporting
    }
    return !this.loaded && (attempt === undefined || attempt.modelId === this.selectedModelId)
  }

  retryModelFromLoadDialog(): void {
    if (!this.modelLoadDialogCanStart()) return
    if (this.modelLoadTarget === 'decision') this.loadDecisionModel()
    else if (this.modelLoadTarget === 'embedding') this.loadEmbeddingModel()
    else if (this.modelLoadTarget === 'rerank') this.loadRerankModel()
    else this.loadModel()
  }

  headerStatus(): string {
    if (this.decisionRuntimeState === 'loading') return '正在加载决策模型...'
    if (this.decisionRuntimeState === 'running') return '正在执行决策...'
    if (this.decisionRuntimeState === 'releasing') return '正在释放决策模型...'
    if (!this.loaded && !this.busy && !this.modelLoading && this.status === '模型未加载' &&
      this.decisionRuntimeState === 'loaded') return `${loadedDecisionModel()?.shortName ?? this.selectedDecisionModel().shortName} 决策模型已加载`
    return this.headerText()
  }

  headerColor(): ResourceColor {
    if (this.decisionRuntimeState === 'loading' || this.decisionRuntimeState === 'running' ||
      this.decisionRuntimeState === 'releasing') return $r('app.color.status_warning')
    if (this.statusTone === 'error') return $r('app.color.status_error_alt')
    if (this.busy || this.modelLoading || this.speechRecognitionStarting || this.speechRecognizing ||
      this.speechRecognitionStopping) return $r('app.color.status_warning')
    if (this.statusTone === 'warning') return $r('app.color.status_warning')
    return this.loaded || this.decisionRuntimeState === 'loaded' || this.statusTone === 'success' ? $r('app.color.status_good') : $r('app.color.text_muted')
  }

  private headerText(): string {
    if (this.status === '等待首个输出片段...') return '正在准备回答...'
    if (this.status === '等待视觉模型...') return '正在处理图片...'
    if (this.statusTone === 'error' && (this.status.includes('code=') || this.status.includes('name='))) {
      return `${this.status.split('：')[0]}，请重试。`
    }
    return this.status
  }

  refreshStats(): void {
    this.stats = this.statsService.readStats()
    this.notify()
  }

  private lastApiGeneration?: ApiGenerationRun

  private async readApiRuntimeSnapshot(): Promise<ApiRuntimeSnapshot> {
    const model = this.currentModel()
    const modelConfig = this.loaded ? this.loadedModelPath : this.modelPath
    const modelDir = modelConfig.substring(0, modelConfig.lastIndexOf('/'))
    const threads = this.nativeService.modelThreadInfo()
    const rerankLoaded = this.reranker.loadedId.length > 0
    // Snapshot model state before either asynchronous resource sample can yield to a model switch.
    return {
      lastChatGeneration: this.lastApiGeneration,
      chatModel: {
        requestedThreads: this.loaded ? threads.chat.requested : 0,
        actualCpuThreads: this.loaded ? threads.chat.actual : 0,
        id: model.id,
        name: model.name,
        loaded: this.loaded,
        loading: this.modelLoading,
        generating: this.generating
      },
      embeddingModel: {
        id: this.embedder.loadedId, name: this.loadedEmbedding()?.name ?? '',
        loaded: this.embedder.loadedId.length > 0, loading: this.embeddingLoading,
        generating: this.embedder.activity === 'running',
        requestedThreads: this.embedder.requestedThreads, actualCpuThreads: this.embedder.threads
      },
      rerankModel: {
        requestedThreads: rerankLoaded ? threads.rerank.requested : 0,
        actualCpuThreads: rerankLoaded ? threads.rerank.actual : 0,
        id: this.reranker.loadedId,
        name: this.loadedReranker()?.name ?? '',
        loaded: rerankLoaded,
        loading: this.rerankLoading,
        generating: this.reranker.activity === 'running'
      },
      metrics: await this.statsService.readSample(),
      storage: await this.statsService.readStorageSample(this.filesDir, modelDir)
    }
  }

  private refreshStorageStats(): void {
    const modelConfig = this.modelPath
    this.readStorageStatsForModel(this.currentModel(), modelConfig).then((storageStats: StorageStats) => {
      this.cacheStorageStats(modelConfig, storageStats)
    }).catch((_err: Error) => {
    })
  }

  readStorageStatsForCurrentModel(): Promise<StorageStats> {
    return this.readStorageStatsForModel(this.currentModel(), this.modelPath)
  }

  storageStatsForCurrentModel(): StorageStats {
    const currentModelStorage = this.modelStorageStats.get(this.modelPath)
    if (currentModelStorage === undefined) {
      return this.storageStats
    }
    return {
      appFiles: this.storageStats.appFiles,
      currentModel: currentModelStorage
    }
  }

  cacheStorageStats(modelConfig: string, storageStats: StorageStats): void {
    this.modelStorageStats.set(modelConfig, storageStats.currentModel)
    if (modelConfig === this.modelPath) {
      this.storageStats = storageStats
    }
  }

  private applyCurrentModelStorageStats(): void {
    this.storageStats = this.storageStatsForCurrentModel()
  }

  private preloadModelStorageStats(): void {
    const profiles = this.modelManager.profiles()
    for (let index = 0; index < profiles.length; index++) {
      const profile = profiles[index]
      const modelConfig = this.modelManager.defaultConfigPath(this.filesDir, profile)
      this.readModelStorage(profile, modelConfig).then((currentModelStorage: string) => {
        this.modelStorageStats.set(modelConfig, currentModelStorage)
      }).catch((_err: Error) => {
      })
    }
  }

  private readStorageStatsForModel(model: ModelProfile, modelConfig: string): Promise<StorageStats> {
    const modelDir = modelConfig.length > 0 ? modelConfig.substring(0, modelConfig.lastIndexOf('/')) : ''
    return this.modelLifecycleService.isInstalled(this.filesDir, model, modelConfig).then((installed: boolean) => {
      return this.statsService.readStorageStats(this.filesDir, installed ? modelDir : '')
    })
  }

  private readModelStorage(model: ModelProfile, modelConfig: string): Promise<string> {
    const modelDir = modelConfig.length > 0 ? modelConfig.substring(0, modelConfig.lastIndexOf('/')) : ''
    return this.modelLifecycleService.isInstalled(this.filesDir, model, modelConfig).then((installed: boolean) => {
      return installed ? this.statsService.readCurrentModelStorage(modelDir) : '未安装'
    })
  }

  openModelLoadDialog(autoStart: boolean = false): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    const model = this.currentModel()
    const isCurrent = this.beginChatLoadCheck()
    this.ensureCurrentModelInstalled(isCurrent).then((installed: boolean) => {
      if (!isCurrent() || !installed) {
        return
      }
      this.modelLoadTarget = 'chat'
      this.showModelLoadDialog = true
      this.modelLoadElapsedSeconds = 0
      this.modelLoadFailure = undefined
      this.modelLoadMessage = this.loaded ? `${this.currentModel().shortName} 已加载，可以开始聊天。` : `${this.currentModel().shortName} 尚未加载，点击加载模型开始。`
      this.notify()
      if (autoStart) {
        setTimeout(() => {
          if (isCurrent() && this.showModelLoadDialog && this.modelLoadTarget === 'chat' && !this.loaded && !this.modelLoading) {
            this.startModelLoad()
          }
        }, 350)
      }
    }).catch((err: Error) => {
      if (isCurrent()) this.reportChatModelCheckFailure(model, err, true)
    })
  }

  closeModelLoadDialog(): void {
    if (this.modelLoadDialogBusy()) return
    this.apiServerStartAfterModelLoad = false
    this.showModelLoadDialog = false
    this.notify()
  }

  loadedModelEntries(): LoadedModelEntry[] {
    const entries: LoadedModelEntry[] = []
    if (this.loaded) entries.push({ type: 'chat', category: '对话', name: this.currentModel().name })
    const decision = loadedDecisionModel()
    if (decision !== undefined) entries.push({ type: 'decision', category: '决策', name: decision.name })
    const embedding = this.loadedEmbedding()
    if (embedding !== undefined) entries.push({ type: 'embedding', category: '向量', name: embedding.name })
    const rerank = this.loadedReranker()
    if (rerank !== undefined) entries.push({ type: 'rerank', category: '重排', name: rerank.name })
    return entries
  }

  monitorModelStates(_renderVersion: number = 0): MonitorModelState[] {
    const rows: MonitorModelState[] = []
    if (this.modelScanning) {
      rows.push({ label: '任务类型', name: '模型目录', status: '扫描中' })
    } else if (this.modelImporting || this.decisionImporting || this.embeddingImporting || this.rerankImporting) {
      const type = this.decisionImporting ? '决策' : this.embeddingImporting ? '向量' : this.rerankImporting ? '重排' : '对话'
      const deleting = this.deletingDecision || this.deletingEmbedding || this.deletingReranker
      rows.push({ label: '任务类型', name: type + '模型', status: deleting ? '删除中' : '导入中' })
    }
    if (this.modelLoading || this.chatReleasing) {
      rows.push({ label: '对话模型', name: this.currentModel().shortName, status: this.chatReleasing ? '释放中' : '加载中' })
    }
    if (this.decisionRuntimeState === 'loading') {
      rows.push({ label: '决策模型', name: this.selectedDecisionModel().shortName, status: '加载中' })
    }
    if (this.embeddingLoading) {
      rows.push({ label: '向量模型', name: this.selectedEmbeddingModel()?.shortName ?? '向量模型', status: '加载中' })
    }
    if (this.rerankLoading) {
      rows.push({ label: '重排模型', name: this.selectedReranker()?.shortName ?? '重排模型', status: '加载中' })
    }
    for (const entry of this.loadedModelEntries()) {
      if ((entry.type === 'chat' && this.modelLoading) || (entry.type === 'decision' && this.decisionRuntimeState === 'loading') ||
        (entry.type === 'embedding' && this.embeddingLoading) || (entry.type === 'rerank' && this.rerankLoading)) continue
      let status = '就绪'
      if (entry.type === 'chat') {
        if (this.localBenchmarkRunning) status = '测速中'
        else if (this.generating) status = this.generationStopping ? '正在停止' : '生成中'
      } else {
        const activity = entry.type === 'decision' ? this.decisionRuntimeState :
          entry.type === 'embedding' ? this.embedder.activity : this.reranker.activity
        if (activity === 'releasing') status = '释放中'
        else if (activity === 'running' || this.apiRequestKind === entry.type) status = '处理中'
      }
      rows.push({ label: entry.category + '模型', name: entry.name, status })
    }
    if (rows.length === 0) {
      rows.push({ label: '所选对话模型', name: this.currentModel().shortName, status: '未加载' })
    }
    return rows
  }

  async refreshModelTrialHistory(): Promise<void> {
    if (this.context === undefined || this.modelTrialHistoryLoading) return
    this.modelTrialHistoryLoading = true
    this.modelTrialHistoryMessage = ''
    this.notify()
    try {
      const profiles = this.modelManager.profiles()
      this.modelTrialHistory = (await this.localBenchmark.history(this.context)).map((record: LocalBenchmarkRecord) => {
        const profile = profiles.find((item: ModelProfile) => item.id === record.modelId)
        record.modelName = record.modelName ?? profile?.name
        return record
      })
    } catch (_) {
      this.modelTrialHistoryMessage = '暂时无法读取测速记录，请重新打开。'
    } finally {
      this.modelTrialHistoryLoading = false
      this.notify()
    }
  }

  showLocalBenchmark(): boolean {
    return this.loaded && this.localBenchmarkModelId === this.currentModel().id && this.modelPageCategory === 'chat'
  }

  async toggleLocalBenchmark(): Promise<void> {
    if (!this.loaded || this.localBenchmarkRunning || this.context === undefined) return
    if (this.showLocalBenchmark()) {
      this.localBenchmarkModelId = ''
      this.notify()
      return
    }
    const modelId = this.currentModel().id
    this.localBenchmarkModelId = modelId
    this.localBenchmarkResult = undefined
    this.localBenchmarkMessage = ''
    this.notify()
    try {
      const saved = await this.localBenchmark.read(this.context, modelId)
      if (this.localBenchmarkModelId === modelId && !this.localBenchmarkRunning) {
        this.localBenchmarkResult = saved
        this.notify()
      }
    } catch (_) {}
  }

  async startLocalBenchmark(): Promise<void> {
    const context = this.context
    if (context === undefined || !this.showLocalBenchmark() || !this.canReleaseLoadedModels()) return
    const modelId = this.localBenchmarkModelId
    const modelName = this.currentModel().name
    const revision = this.modelLifecycleService.sourceRevision()
    this.localBenchmarkCanceled = false
    this.localBenchmarkRunning = true
    this.busy = true
    this.localBenchmarkMessage = '正在准备测速'
    this.notify()
    let measured = false
    try {
      const result = await this.localBenchmark.run(this.nativeService, this.thinkingSupported,
        () => this.localBenchmarkCanceled, (message: string) => {
          this.localBenchmarkMessage = message
          this.notify()
        }, this.shouldStripLeadingAssistantSeparator())
      if (result !== undefined && !this.localBenchmarkCanceled) {
        measured = true
        this.localBenchmarkResult = result
        this.localBenchmarkMessage = ''
        await this.localBenchmark.save(context, { id: `run_${result.completedAt}`, modelId, modelName, revision, result })
      }
    } catch (_) {
      if (!this.localBenchmarkCanceled) {
        this.localBenchmarkMessage = measured ? '测速结果未能保存' : '测速未完成，请重试'
      }
    } finally {
      if (this.localBenchmarkCanceled) this.localBenchmarkMessage = '测速已停止'
      this.localBenchmarkRunning = false
      this.busy = false
      this.notify()
    }
  }

  stopLocalBenchmark(): void {
    if (!this.localBenchmarkRunning || this.localBenchmarkCanceled) return
    this.localBenchmarkCanceled = true
    this.localBenchmarkMessage = '正在停止测速'
    this.nativeService.stopGeneration()
    this.notify()
  }

  canReleaseLoadedModels(): boolean {
    const owner = ModelExecutionService.current()
    return !this.busy && !this.modelLoading && !this.rerankLoading && !this.reranker.busy &&
      this.decisionRuntimeState !== 'loading' && this.decisionRuntimeState !== 'running' &&
      this.decisionRuntimeState !== 'releasing' && (owner === undefined || owner === 'title')
  }

  async releaseLoadedModel(type: ModelTaskOwner): Promise<void> {
    if (!this.canReleaseLoadedModels()) {
      this.toastCallback('请等待当前模型任务结束')
      return
    }
    if (type === 'chat') await this.unloadModel()
    else if (type === 'decision') await this.releaseDecisionModel()
    else if (type === 'rerank') await this.releaseRerankModel()
    else if (type === 'embedding') await this.releaseEmbeddingModel()
  }

  recentModelLoadText(modelId: string = this.selectedModelId, _renderVersion: number = 0): string {
    if (this.lastModelLoadIssue?.modelId === modelId) {
      return this.lastModelLoadIssue.outcome === 'interrupted' ? '上次加载中断' : '上次加载失败'
    }
    const record = this.modelLifecycleService.recentLoad(modelId)
    if (record === undefined) return '此模型暂无加载记录'
    const date = new Date(record.loadedAt)
    const day = `${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`
    if (this.modelLifecycleService.modelFilesChanged(modelId)) return '模型文件已变化，之前的加载记录仅供参考'
    if (record.outcome === 'failed') return `上次加载失败（${day}）`
    return `上次加载成功（${day}），用时 ${(record.loadDurationMs / 1000).toFixed(1)} 秒`
  }

  loadModel(): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    const model = this.currentModel()
    const isCurrent = this.beginChatLoadCheck()
    this.ensureCurrentModelInstalled(isCurrent).then((installed: boolean) => {
      if (!isCurrent() || !installed) {
        return
      }
      this.startModelLoad()
    }).catch((err: Error) => {
      if (isCurrent()) this.reportChatModelCheckFailure(model, err, true)
    })
  }

  applyRuntimeConfigAndLoad(): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.apiServerStarting || this.reranker.busy || this.decisionRuntimeState === 'running' ||
      this.decisionRuntimeState === 'loading' || this.decisionRuntimeState === 'releasing') {
      return
    }
    this.busy = true
    this.notify()
    const model = this.currentModel()
    const isCurrent = this.beginChatLoadCheck()
    this.ensureCurrentModelInstalled(isCurrent).then((installed: boolean) => {
      if (!isCurrent() || !installed) {
        this.busy = false
        this.notify()
        return
      }
      if (this.loaded) {
        const restartApiServer = this.apiServerRunning
        this.stopApiServerForModelChange(restartApiServer)
        this.modelLifecycleService.reset()
        this.loaded = false
      }
      this.busy = false
      this.startModelLoad(true, false)
    }).catch((err: Error) => {
      this.busy = false
      if (!isCurrent()) {
        this.notify()
        return
      }
      this.reportChatModelCheckFailure(model, err, true)
    })
  }

  async startModelLoad(showProgressDialog: boolean = true, announceReady: boolean = true): Promise<void> {
    if (this.rejectWhileModelScanning()) {
      return
    }
    const catalogItem = this.modelCatalogService.findInstallItem(this.currentModel().catalogItemId ??
      this.currentModel().downloadId)
    if (catalogItem !== undefined && this.rejectIncompatibleCatalogItem(catalogItem)) {
      return
    }
    if (this.busy || this.modelLoading) {
      return
    }
    if (this.showBuiltinModelInstallDialog) {
      return
    }
    this.chatLoadCheckSerial++
    this.busy = true
    this.modelLoading = true
    this.modelLoadTarget = 'chat'
    this.threadNum = this.threadsForModelLoad(this.threadNum)
    const model = this.currentModel()
    const configPath = this.modelPath
    const threads = this.threadNum
    this.beginLoadDiagnostics(model, configPath === `${this.filesDir}/${model.directoryName}/config.json` &&
      model.source !== 'imported')
    this.showModelLoadDialog = showProgressDialog
    this.setStatus(`正在加载 ${this.currentModel().shortName}...`, 'neutral')
    this.modelLoadMessage = '正在加载模型权重，请保持应用在前台。'
    this.startModelLoadTimer()
    this.notify()

    await this.modelLifecycleService.loadModel(
      this.filesDir,
      model,
      configPath,
      threads,
      this.maxNewTokens,
      this.currentGenerationSettings(),
      (stage) => { this.modelLoadDiagnostics.markStage(stage) }
    ).then((loaded: boolean) => {
      if (!loaded) {
        throw new Error('模型加载未完成。')
      }
      this.modelLoadDiagnostics.finish()
      this.loaded = loaded
      this.loadedModelThreads = threads
      this.loadedModelPath = configPath
      this.refreshThinkingMode()
      this.runtimeConfigDirty = this.modelPath !== configPath || this.threadNum !== threads
      this.setStatus(`${this.currentModel().shortName} 已加载`, 'success')
      this.modelLoadMessage = `${this.currentModel().shortName} 加载完成，可以开始聊天。`
      if (showProgressDialog && !announceReady && !this.runtimeConfigDirty) this.toastCallback('运行配置已应用')
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = Math.floor((Date.now() - this.modelLoadStartedAt) / 1000)
      this.updateChatModelNotice(model.shortName + ' 加载完成，现在可以开始提问。', announceReady)
      this.busy = false
      this.modelLoading = false
      this.refreshStats()
      if (announceReady) {
        this.notifyAndScroll()
      } else {
        this.notify()
      }
      this.startPendingApiServerIfReady()
      if (showProgressDialog) {
        setTimeout(() => {
          if (this.modelLoadTarget === 'chat' && this.modelLoadDialogComplete()) {
            this.showModelLoadDialog = false
            this.notifyAndScroll()
          }
        }, 450)
      }
    }).catch((err: Error) => {
      this.apiServerStartAfterModelLoad = false
      this.loaded = false
      const reason = formatError(err as Object)
      this.showModelLoadFailure(reason)
      this.setStatus(`${model.shortName} 加载失败`, 'error')
      this.stopModelLoadTimer()
      this.modelLoadElapsedSeconds = 0
      this.busy = false
      this.modelLoading = false
      this.refreshStats()
      if (showProgressDialog) {
        this.notifyAndScroll()
      } else {
        this.notify()
      }
    })
  }

  closeBuiltinModelInstallDialog(): void {
    this.showBuiltinModelInstallDialog = false
    if (this.modelDownloadTaskActive) {
      this.disableDownloadAutoLoad()
    } else {
      this.clearModelDownloadTask()
    }
    this.notify()
  }

  disableDownloadAutoLoad(): void {
    this.apiServerStartAfterModelLoad = false
    this.autoLoadAfterInstall = false
  }

  openModelDownloadTask(): void {
    if (!this.modelDownloadTaskActive) return
    this.showModelLoadDialog = false
    this.showBuiltinModelInstallDialog = true
    this.notify()
  }

  async discardModelDownloadTask(): Promise<void> {
    const spec = this.modelDownloadSpec
    if (this.builtinModelInstalling || this.modelDownloadDiscarding || spec === undefined) return
    this.modelDownloadDiscarding = true
    this.notify()
    try {
      await this.builtinModelInstallService.clearPartialDownload(this.filesDir, spec)
      await this.saveModelDownloadTask('')
      this.showBuiltinModelInstallDialog = false
      this.clearModelDownloadTask()
      this.toastCallback('已取消下载')
    } catch (_) {
      this.builtinModelInstallError = '未能清除下载进度，请重试。'
    } finally {
      this.modelDownloadDiscarding = false
      this.notify()
    }
  }

  private restoreModelDownloadTask(context: common.UIAbilityContext): void {
    if (this.modelDownloadTaskActive || this.showBuiltinModelInstallDialog) return
    try {
      const store = preferences.getPreferencesSync(context, { name: 'model-download' })
      const id = store.getSync('active-id', '')
      if (typeof id !== 'string' || id.length === 0) return
      const source = store.getSync('active-source', '')
      const spec = this.modelCatalogService.findDownloadItem(id, typeof source === 'string' ? source : '')
      if (spec === undefined) return
      this.pendingInstallCatalogItemId = id
      this.modelDownloadSpec = spec
      this.modelDownloadTaskActive = true
      this.builtinModelInstallCanceled = true
      this.builtinModelInstallTotalBytes = spec.totalBytes
      this.builtinModelInstallModelName = spec.displayName
      this.setDownloadSources(spec)
      this.builtinModelInstallMessage = '上次下载未完成，可以继续。'
      this.syncBuiltinModelInstallPartialProgress(spec)
      this.notify()
    } catch (error) {
      console.warn(`Read model download task failed: ${formatError(error as Object)}`)
    }
  }

  private async saveModelDownloadTask(id: string, source: string = ''): Promise<void> {
    if (this.context === undefined) return
    try {
      const store = preferences.getPreferencesSync(this.context, { name: 'model-download' })
      await store.put('active-id', id)
      await store.put('active-source', source)
      await store.flush()
    } catch (error) {
      console.warn(`Save model download task failed: ${formatError(error as Object)}`)
    }
  }

  get modelDownloadCompleted(): boolean {
    return this.modelDownloadCompletionCategory !== undefined
  }

  openCompletedModelDownload(): boolean {
    const category = this.modelDownloadCompletionCategory
    if (category === undefined) return false
    this.clearModelDownloadCompletion()
    this.updateModelPageCategory(category)
    return true
  }

  private presentModelDownloadCompletion(completion: ModelDownloadCompletion): void {
    if (completion.autoLoadModelId.length > 0 && this.currentModel().id === completion.autoLoadModelId &&
      !this.busy && !this.modelLoading) {
      this.apiServerStartAfterModelLoad = completion.startApi
      this.startModelLoad()
      return
    }

    if (completion.category !== undefined) this.showModelDownloadCompletion(completion.category)
    this.notify()
    this.toastCallback(`${completion.modelName} 下载完成`)
  }

  private showModelDownloadFailure(): void {
    if (!this.showBuiltinModelInstallDialog) {
      this.toastCallback(`${this.builtinModelInstallModelName} 安装未完成，请打开下载任务重试`)
    }
  }

  private showModelDownloadCompletion(category: CatalogModelType): void {
    this.modelDownloadCompletionCategory = category
    this.modelDownloadCompletionTimer = setTimeout(() => {
      this.clearModelDownloadCompletion()
      this.notify()
    }, 4000)
  }

  private clearModelDownloadCompletion(): void {
    clearTimeout(this.modelDownloadCompletionTimer)
    this.modelDownloadCompletionTimer = -1
    this.modelDownloadCompletionCategory = undefined
  }

  private setDownloadSources(spec: BuiltinModelDownloadSpec): void {
    const sources = this.modelCatalogService.downloadSources(spec.id)
    this.builtinModelInstallSources = sources.some((source: ModelDownloadSource) => source.url === spec.sourceUrl) ?
      sources : [...sources, { name: spec.sourceName, url: spec.sourceUrl }]
    this.builtinModelInstallSelectedSource = spec.sourceUrl
    this.builtinModelInstallSourceName = spec.sourceName
  }

  selectDownloadSource(source: ModelDownloadSource): void {
    if (this.builtinModelInstalling || this.modelDownloadDiscarding) return
    if (this.modelDownloadTaskActive && this.downloadSourceChanged() && this.modelDownloadSpec?.sourceUrl === source.url &&
      this.builtinModelInstallError.length > 0) {
      this.builtinModelInstallMessage = '下载已暂停，可以继续。'
      this.setStatus(`${this.modelDownloadSpec.displayName} 下载已暂停`, 'warning')
    }
    this.builtinModelInstallSelectedSource = source.url
    this.builtinModelInstallSourceName = source.name
    this.builtinModelInstallError = ''
    this.notify()
  }

  downloadSourceChanged(): boolean {
    return this.modelDownloadSpec !== undefined && this.builtinModelInstallSelectedSource !== '' &&
      this.modelDownloadSpec.sourceUrl !== this.builtinModelInstallSelectedSource
  }

  private clearModelDownloadTask(): void {
    this.apiServerStartAfterModelLoad = false
    this.pendingInstallCatalogItemId = ''
    this.autoLoadAfterInstall = false
    this.builtinModelInstallCanceled = false
    this.modelDownloadTaskActive = false
    this.modelDownloadSpec = undefined
    this.builtinModelInstallSources = []
    this.builtinModelInstallSelectedSource = ''
  }

  startBuiltinModelInstall(): void {
    if (this.rejectWhileModelScanning()) {
      return
    }
    if (this.busy || this.modelLoading || this.modelImporting || this.builtinModelInstalling ||
      this.modelDownloadDiscarding || this.context === undefined) {
      return
    }
    const current = this.currentBuiltinModelInstallSpec()
    if (current === undefined) {
      this.showBuiltinModelInstallDialog = false
      this.loadModel()
      return
    }
    const spec = this.downloadSourceChanged() ?
      this.modelCatalogService.findDownloadItem(current.id, this.builtinModelInstallSelectedSource) : current
    if (spec === undefined) {
      this.builtinModelInstallError = '所选下载源已不可用，请选择其他来源。'
      this.notify()
      return
    }
    this.prepareAndStartBuiltinModelInstall(this.context, spec)
  }

  private async prepareAndStartBuiltinModelInstall(
    context: common.UIAbilityContext,
    spec: BuiltinModelDownloadSpec
  ): Promise<void> {
    if (this.rejectIncompatibleCatalogItem(spec)) {
      return
    }
    this.clearModelDownloadCompletion()
    this.pendingModelDownloadFailure = false
    this.busy = true
    const previousSource = this.modelDownloadTaskActive && this.modelDownloadSpec?.sourceUrl !== spec.sourceUrl ?
      this.modelDownloadSpec : undefined
    if (this.modelDownloadSpec?.sourceUrl !== spec.sourceUrl) {
      this.builtinModelInstallDownloadedBytes = 0
      this.builtinModelInstallProgress = 0
      this.builtinModelInstallFileName = ''
    }
    this.modelDownloadTaskActive = true
    this.modelDownloadSpec = spec
    this.builtinModelInstalling = true
    this.builtinModelInstallCancelRequested = false
    this.builtinModelInstallCanceled = false
    this.showBuiltinModelInstallDialog = true
    this.builtinModelInstallError = ''
    this.builtinModelInstallTotalBytes = spec.totalBytes
    this.builtinModelInstallModelName = spec.displayName
    this.builtinModelInstallSourceName = spec.sourceName
    let resolvingFiles = !isPinnedModelDownload(spec)
    let sourceCommitted = previousSource === undefined
    const install = async (): Promise<void> => {
      if (sourceCommitted) await this.saveModelDownloadTask(spec.id, spec.sourceUrl)
      if (resolvingFiles) {
        this.builtinModelInstallMessage = '正在读取模型文件信息...'
        this.notify()
        spec = await this.modelCatalogService.resolveInstallItem(this.filesDir, spec.id, spec.sourceUrl)
        this.modelDownloadSpec = spec
        resolvingFiles = false
        this.builtinModelInstallTotalBytes = spec.totalBytes
      }
      if (this.builtinModelInstallCancelRequested) throw new Error('下载已取消')
      if (previousSource !== undefined) {
        await this.builtinModelInstallService.clearPartialDownload(this.filesDir, previousSource)
        await this.saveModelDownloadTask(spec.id, spec.sourceUrl)
        sourceCommitted = true
      }
      let existingBytes = 0
      try {
        existingBytes = await this.builtinModelInstallService.existingPartialDownloadBytes(this.filesDir, spec)
      } catch (_err) {
        existingBytes = 0
      }
      this.builtinModelInstallDownloadedBytes = existingBytes
      this.builtinModelInstallProgress = calculateDownloadProgress(existingBytes, spec.totalBytes)
      if (this.builtinModelInstallCancelRequested) throw new Error('下载已取消')
      const remainingBytes = Math.max(0, spec.totalBytes - existingBytes)
      if (remainingBytes > 0 && await statvfs.getFreeSize(this.filesDir) < remainingBytes) {
        throw new Error('设备可用存储空间不足')
      }
      this.builtinModelInstallMessage = existingBytes > 0 ?
        `正在继续下载 ${spec.displayName}。请保持 App 在前台。` :
        `正在从 ${spec.sourceName} 下载 ${spec.displayName}。请保持 App 在前台。`
      this.setStatus(`正在安装 ${spec.displayName}...`, 'neutral')
      this.notify()

      if (this.builtinModelInstallCancelRequested) throw new Error('下载已取消')
      const supportsImage = this.modelCatalogService.findDownloadItem(spec.id, spec.sourceUrl)?.supportsImage ??
        this.modelCatalogService.findInstallItem(spec.id)?.supportsImage ?? false
      await this.modelLifecycleService.installCatalogItem(context, spec, supportsImage, (progress: BuiltinModelInstallProgress) => {
        if (this.builtinModelInstallCancelRequested) {
          return
        }
        if (progress.downloadedBytes < this.builtinModelInstallDownloadedBytes) {
          return
        }
        this.builtinModelInstallProgress = progress.progress
        this.builtinModelInstallDownloadedBytes = progress.downloadedBytes
        this.builtinModelInstallTotalBytes = progress.totalBytes
        this.builtinModelInstallFileName = progress.fileName
        this.builtinModelInstallMessage = `${progress.message}：${progress.fileName}`
        this.setStatus(`正在安装 ${progress.modelName}...`, 'neutral')
        this.notify()
      })
    }
    install().then(async () => {
      const installedItem = this.modelCatalogService.findDownloadItem(spec.id, spec.sourceUrl)
      if (installedItem !== undefined) {
        await this.modelCatalogService.recordInstalled(this.filesDir, installedItem)
        this.modelManager.updateCatalogProfiles(this.modelCatalogService.profiles(), this.filesDir)
        if (installedItem.modelType === 'embedding') {
          this.embeddingProfiles = await this.embeddingImport.registerCatalogModel(this.filesDir, installedItem)
          this.embeddingSelectedId = this.embeddingProfiles.find((profile: ModelProfile) => profile.catalogItemId === installedItem.id)?.id ?? this.embeddingSelectedId
          this.saveEmbeddingSelection()
          this.embeddingMessage = ''
        }
        if (installedItem.modelType === 'rerank') {
          const profiles = await this.rerankImport.registerCatalogModel(this.filesDir, installedItem)
          this.rerankProfiles = profiles
          this.rerankSelectedId = profiles.find((profile: ModelProfile) => profile.catalogItemId === installedItem.id)?.id ?? this.rerankSelectedId
          this.rerankMessage = ''
        }
        if (installedItem.modelType === 'decision') {
          this.decisionProfiles = await this.decisionImport.registerCatalogModel(this.filesDir, installedItem)
          this.decisionSelectedId = this.decisionProfiles.find((profile: ModelProfile) =>
            profile.directoryName === installedItem.directoryName)?.id ?? this.decisionSelectedId
          this.decisionMessage = ''
        }
        if (installedItem.modelType === 'decision') this.refreshDecisionReady()
      }
      await this.saveModelDownloadTask('')
      const autoLoad = this.autoLoadAfterInstall && this.showBuiltinModelInstallDialog &&
        this.currentModel().id === spec.modelId
      const completion: ModelDownloadCompletion = {
        modelName: spec.displayName,
        category: this.showBuiltinModelInstallDialog ? undefined : (spec.modelType ?? 'chat'),
        autoLoadModelId: autoLoad ? spec.modelId : '',
        startApi: this.apiServerStartAfterModelLoad
      }
      this.builtinModelInstalling = false
      this.busy = false
      this.builtinModelInstallProgress = 100
      this.setStatus(`${spec.displayName} 安装完成`, 'success')
      if ((spec.modelType ?? 'chat') === 'chat' && this.selectedModelId === spec.modelId) {
        this.refreshThinkingMode()
      }
      this.showBuiltinModelInstallDialog = false
      this.clearModelDownloadTask()
      this.refreshModelMarketInstallStates()
      if (this.appForeground) {
        this.presentModelDownloadCompletion(completion)
      } else {
        this.pendingModelDownloadCompletion = completion
        this.notify()
      }
    }).catch(async (err: Error) => {
      const canceled = this.builtinModelInstallCancelRequested
      if (!sourceCommitted && previousSource !== undefined) {
        this.modelDownloadSpec = previousSource
        this.builtinModelInstallTotalBytes = previousSource.totalBytes
        if (canceled) this.setDownloadSources(previousSource)
      }
      if (canceled || !sourceCommitted) {
        try {
          const retainedSpec = this.modelDownloadSpec ?? spec
          const retained = await this.builtinModelInstallService.existingPartialDownloadBytes(this.filesDir, retainedSpec)
          this.builtinModelInstallDownloadedBytes = retained
          this.builtinModelInstallProgress = calculateDownloadProgress(retained, retainedSpec.totalBytes)
        } catch (_) {
          this.builtinModelInstallDownloadedBytes = 0
          this.builtinModelInstallProgress = 0
        }
      }
      this.builtinModelInstalling = false
      this.busy = false
      this.builtinModelInstallCancelRequested = false
      if (canceled) {
        this.builtinModelInstallError = ''
        this.builtinModelInstallCanceled = true
        this.builtinModelInstallMessage = '下载已暂停，稍后可以继续。'
        this.setStatus(`${spec.displayName} 下载已暂停`, 'warning')
      } else {
        this.builtinModelInstallCanceled = false
        console.error(`Model installation failed: ${formatError(err as Object)}`)
        const stage = resolvingFiles ? '无法获取模型信息' : '安装未完成'
        this.builtinModelInstallError = (this.builtinModelInstallSources?.length ?? 0) > 1 && /HTTP 404/i.test(formatError(err as Object)) ?
          '所选来源找不到模型文件，请尝试其他下载源。' : `${stage}。${formatDownloadError(err as Object)}`
        this.builtinModelInstallMessage = `${spec.displayName} 未安装完成，可以重试。`
        this.setStatus(this.builtinModelInstallError, 'neutral')
        if (this.appForeground) this.showModelDownloadFailure()
        else this.pendingModelDownloadFailure = true
      }
      this.notify()
    })
  }

  cancelBuiltinModelInstall(): void {
    if (!this.builtinModelInstalling) {
      return
    }
    this.builtinModelInstallCancelRequested = true
    this.builtinModelInstallMessage = '正在暂停下载，请稍候...'
    this.setStatus('正在停止模型下载...', 'neutral')
    this.builtinModelInstallService.cancelInstall()
    this.notify()
  }

  private syncBuiltinModelInstallPartialProgress(spec: BuiltinModelDownloadSpec): void {
    this.builtinModelInstallService.existingPartialDownloadBytes(this.filesDir, spec).then((downloadedBytes: number) => {
      if (this.builtinModelInstalling || this.modelDownloadSpec !== spec) {
        return
      }
      this.builtinModelInstallDownloadedBytes = downloadedBytes
      this.builtinModelInstallProgress = calculateDownloadProgress(downloadedBytes, spec.totalBytes)
      if (downloadedBytes > 0 && this.builtinModelInstallFileName.length <= 0) {
        this.builtinModelInstallMessage = '上次下载未完成，可以继续。'
      }
      this.notify()
    }).catch((_err: Error) => undefined)
  }

  private currentBuiltinModelInstallSpec(): BuiltinModelDownloadSpec | undefined {
    if (this.modelDownloadSpec !== undefined) return this.modelDownloadSpec
    if (this.pendingInstallCatalogItemId.length > 0) {
      return this.modelCatalogService.findMarketItem(this.pendingInstallCatalogItemId)
    }
    return this.builtinModelInstallService.getDownloadSpec(this.currentModel())
  }

  chooseImage(): void {
    if (!this.currentModel().supportsImage) {
      this.setStatus(`${this.currentModel().shortName} 不支持图片输入。`, 'warning')
      this.notify()
      return
    }
    if (!this.context) {
      this.setStatus('选择图片失败：上下文不可用', 'error')
      this.notify()
      return
    }

    const conversationId = this.activeConversationId
    this.imageService.pickImages(50).then((uris: string[]) => {
      if (uris.length > 0 && this.activeConversationId === conversationId) {
        this.selectedImageUris = this.selectedImageUris.concat(uris)
        this.notify()
      }
    }).catch((err: Error) => {
      this.setStatus(`选择图片失败：${formatError(err as Object)}`, 'error')
      this.notify()
    })
  }

  async sendMessage(): Promise<void> {
    const draft = this.inputText
    const revision = this.inputRevision
    const accepted = await this.generateChatMessage(draft.trim(), this.selectedImageUris, 0, true)
    if (!accepted && revision === this.inputRevision && !this.inputText && draft) {
      this.inputText = draft
      this.notify()
    }
  }

  private async generateChatMessage(text: string, attachedImages: string[], replacingQuestionId: number,
    consumeInput: boolean, editQuestion: boolean = false): Promise<boolean> {
    if (!this.historyReady || this.historyBusy) return false
    if (this.rejectWhileModelScanning()) {
      return false
    }
    if (!this.loaded || this.busy || this.generating || this.modelLoading || this.apiServerStarting ||
      this.speechRecognitionStarting || this.speechRecognizing || text.length === 0) {
      return false
    }
    const question = editQuestion ? this.session.messages.find((message: ChatMessage) =>
      message.id === replacingQuestionId && message.role === 'user' && message.kind !== 'notice') : this.session.lastQuestion()
    if (replacingQuestionId > 0 && question?.id !== replacingQuestionId) return false
    if (attachedImages.length > 0 && !this.currentModel().supportsImage) {
      this.setStatus(`${this.currentModel().shortName} 不支持图片，请切换模型或移除图片`, 'warning')
      this.notify()
      return false
    }

    const requestedAt = Date.now()
    const clientTtftStartedAt = monotonicNowMs()
    const requestSerial = ++this.chatRequestSerial
    const requestModel = this.currentModel()
    const requestRuntime = this.nativeService.modelThreadInfo()
    const requestThreads = requestRuntime.chat
    const settings = this.currentGenerationSettings()
    const maxNewTokens = this.maxNewTokens
    const selection = this.session.composeContext(requestModel.systemPrompt, text,
      undefined, replacingQuestionId)
    setChatImages(selection.turns[selection.turns.length - 1], attachedImages)
    const hasImages = selection.turns.some((turn: ChatTurn) => chatImageUris(turn).length > 0)
    if (hasImages && !requestModel.supportsImage) {
      this.toastCallback('当前对话包含图片，请切换到支持图片的模型')
      return false
    }
    if (consumeInput) this.inputText = ''
    this.busy = true
    this.generating = true
    this.generationStopping = false
    this.setStatus('正在准备对话...', 'neutral')
    this.notify()
    let prepared: PreparedChatContext
    let execution: ChatRequestExecution | undefined
    let imagePayload: ImagePayload[] | undefined = undefined
    try {
      execution = await this.nativeService.beginChatRequest()
      if (hasImages) imagePayload = await fitConversationImages(selection, this.session.messages,
        (uri: string) => this.imageService.buildImagePayload(uri),
        () => this.generationStopping || requestSerial !== this.chatRequestSerial)
      const imageInput = (imagePayload?.length ?? 0) > 0
      prepared = await prepareChatContext(selection, this.session.messages, maxNewTokens, imageInput,
        (turns: ChatTurn[]) => this.nativeService.prepareChatInput(turns, settings,
          imageInput, imagePayload, execution), deviceInfo.deviceType === 'phone',
        (turns: ChatTurn[]) => this.nativeService.prepareChatInput(turns, settings, false, undefined, execution),
        () => this.generationStopping || requestSerial !== this.chatRequestSerial)
      if (requestSerial !== this.chatRequestSerial) { execution?.release(); return false }
      if (this.generationStopping || prepared.exceedsContext) {
        this.busy = false
        this.generating = false
        this.generationStopping = false
        const message = prepared.exceedsContext ?
          '本次输入和预留输出超过可用上下文，请缩短问题或降低最大输出' : '已取消准备'
        this.setStatus(message, 'warning')
        if (prepared.exceedsContext) this.toastCallback(message)
        this.notify()
        execution?.release()
        return false
      }
    } catch (error) {
      if (requestSerial !== this.chatRequestSerial) { execution?.release(); return false }
      const stopped = this.generationStopping
      if (!stopped) console.error(`Chat preparation failed: ${formatError(error as Object)}`)
      this.busy = false
      this.generating = false
      this.generationStopping = false
      this.setStatus(stopped ? '已取消准备' : '准备对话失败，请重试', stopped ? 'neutral' : 'error')
      if (!stopped && (error as Error).name === 'InvalidImageError') this.toastCallback((error as Error).message)
      this.notify()
      execution?.release()
      return false
    }
    const previousAnswer = replacingQuestionId > 0 && !editQuestion ? this.session.lastAnswer() : undefined
    if (replacingQuestionId > 0) this.session.removeFromQuestion(replacingQuestionId)
    const chatTurns = prepared.selection.turns
    const effectiveImage = chatTurns.find((turn: ChatTurn) => (turn.imageUri ?? '').length > 0)?.imageUri ?? ''
    this.session.prepareModel(this.currentModel().id, this.currentModel().shortName)
    if (replacingQuestionId > 0 && !consumeInput && question !== undefined) {
      if (editQuestion) question.content = text
      this.session.messages = [...this.session.messages, question]
    } else {
      this.session.appendMessage('user', text, attachedImages)
    }
    let assistantId: number
    if (previousAnswer !== undefined) {
      this.session.messages = [...this.session.messages, previousAnswer]
      this.session.startAnswerVersion(previousAnswer.id)
      assistantId = previousAnswer.id
    } else {
      assistantId = this.session.appendMessage('assistant', '', '')
    }
    if (consumeInput) this.selectedImageUris = this.selectedImageUris.slice(attachedImages.length)
    this.syncMessages()
    this.lastContext = {
      conversationId: this.activeConversationId, modelName: requestModel.name, requestedOutputTokens: maxNewTokens,
      imageInput: effectiveImage.length > 0, contextTokens: prepared.contextTokens,
      inputTokens: prepared.input.inputTokens >= 0 ? prepared.input.inputTokens : undefined,
      formattedPrompt: prepared.input.prompt,
      questionText: text,
      turns: chatTurns,
      omitted: prepared.selection.omitted, historyMessageIds: prepared.selection.historyMessageIds
    }
    this.resumeChatAutoScroll()
    this.busy = true
    this.generating = true
    this.generationStopping = false
    this.stopStreamDisplay()
    this.streamDisplayMessageId = assistantId
    this.streamingChars = 0
    this.latestPerfMetrics = undefined
    this.setStatus('等待首个输出片段...', 'neutral')
    this.refreshStats()
    this.notifyAndScroll()

    settings.kvCacheScope = effectiveImage.length === 0 ? this.chatKvScope : undefined
    const assistantOutputPrefix = this.expectedAssistantOutputPrefixForCurrentModel()
    const generation = this.generationWorkflow.run({
      execution,
      environment: { appVersion: this.appVersion, appVersionCode: this.appVersionCode,
        deviceModel: deviceInfo.productModel, osVersion: deviceInfo.displayVersion },
      modelIdentity: { id: requestModel.id, name: requestModel.name,
        runtimeLibrarySha256: requestRuntime.runtimeLibrarySha256,
        sourceRepository: this.modelLifecycleService.sourceRepository(),
        sourceRevision: this.modelLifecycleService.sourceRevision(),
        configurationSha256: this.modelLifecycleService.configurationSha256(),
        fileManifestSha256: this.modelLifecycleService.fileManifestSha256(),
        requestedThreads: requestThreads.requested, actualThreads: requestThreads.actual },
      turns: chatTurns,
      imageUri: effectiveImage,
      imagePayload,
      maxNewTokens,
      settings,
      assistantOutputPrefix,
      stripLeadingAssistantSeparator: this.shouldStripLeadingAssistantSeparator(),
      preparedPrompt: effectiveImage.length === 0 ? prepared.input.prompt : undefined,
      requestedAt,
      clientTtftStartedAt
    }, {
      onStatus: (status: string) => {
        this.setStatus(status, 'neutral')
        this.notify()
      },
      onStream: (update: GenerationStreamUpdate) => {
        this.handleStreamUpdate(assistantId, update)
      },
      isStopRequested: () => this.generationStopping
    })

    generation.then((outcome: GenerationWorkflowResult) => {
      execution?.release()
      if (this.lastContext !== undefined && outcome.result.inputTokens !== undefined) {
        this.lastContext.inputTokens = outcome.result.inputTokens
      }
      this.stopStreamDisplay()
      this.latestPerfMetrics = outcome.perfMetrics
      this.streamingChars = outcome.answer.length
      this.session.updateMessage(
        assistantId,
        outcome.answer,
        outcome.includeInContext,
        outcome.perfMetrics
      )
      this.session.markGeneration(assistantId, outcome.result.stopReason === 'user_stop' ? 'stopped' :
        (outcome.result.stopReason === 'timeout' || outcome.result.stopReason === 'internal_error' ? 'failed' : 'complete'),
        outcome.result.stopReason)
      this.syncMessages()
      const failed = outcome.result.stopReason === 'timeout' || outcome.result.stopReason === 'internal_error'
      this.setStatus(outcome.status, failed ? 'error' : outcome.result.stopReason === 'eos' ? 'success' : 'warning')
      this.busy = false
      this.generating = false
      this.generationStopping = false
      this.refreshStats()
      this.notifyAndMaybeScroll()
    }).catch((err: Error) => {
      execution?.release()
      this.stopStreamDisplay()
      console.error(`Chat generation failed: ${formatError(err as Object)}`)
      const partialAnswer = this.session.messages.find((item: ChatMessage) => item.id === assistantId)?.content ?? ''
      const message = partialAnswer.trim().length > 0 ? '生成失败，已保留生成内容，请重试' : '生成失败，请重试'
      this.session.updateMessage(assistantId, partialAnswer, false)
      this.session.markGeneration(assistantId, 'failed', 'internal_error')
      this.syncMessages()
      this.setStatus(message, 'error')
      this.latestPerfMetrics = undefined
      this.busy = false
      this.generating = false
      this.generationStopping = false
      this.refreshStats()
      this.notifyAndScroll()
    })
    return true
  }

  stopGeneration(): void {
    if (!this.generating || this.generationStopping) {
      return
    }
    this.generationStopping = true
    this.setStatus('正在停止生成...', 'neutral')
    this.generationWorkflow.stop()
    this.notify()
  }

  scrollToBottom(smooth: boolean = false): void {
    this.autoScrollSmooth = this.autoScrollPending ? this.autoScrollSmooth && smooth : smooth
    if (this.autoScrollPending) {
      return
    }
    this.autoScrollPending = true
    setTimeout(() => {
      this.autoScrollPending = false
      const smoothFollow = this.autoScrollSmooth && this.chatScrollTargetId === 0
      if (smoothFollow && !this.chatAutoScrollEnabled) return
      const lastIndex = this.chatScrollTargetId > 0 ?
        this.messages.findIndex((message: ChatMessage) => message.id === this.chatScrollTargetId) : this.messages.length - 1
      if (lastIndex < 0) {
        return
      }
      try {
        if (smoothFollow) {
          const rect = this.chatScroller.getItemRect(lastIndex)
          const end = this.chatScroller.currentOffset().yOffset + rect.y + rect.height
          if (Math.abs(end - this.streamScrollEnd) < 0.5) return
          this.streamScrollEnd = end
        } else {
          this.streamScrollEnd = -1
        }
        this.chatScroller.scrollToIndex(lastIndex, smoothFollow, this.chatScrollTargetId > 0 ? ScrollAlign.START : ScrollAlign.END)
      } catch (err) {
        try {
          this.chatScroller.scrollEdge(Edge.Bottom)
        } catch (_) {
        }
      }
    }, 30)
  }

  pauseChatAutoScroll(): void {
    this.chatAutoScrollEnabled = false
    this.streamScrollEnd = -1
    this.chatScrollTargetId = 0
    if (this.highlightedMessageId > 0) {
      this.highlightedMessageId = 0
      this.notify()
    }
  }

  resumeChatAutoScroll(): void {
    this.chatAutoScrollEnabled = true
    this.chatScrollTargetId = 0
    this.highlightedMessageId = 0
  }

  private focusChatMessage(messageId: number): void {
    if (!this.messages.some((message: ChatMessage) => message.id === messageId)) return
    this.pauseChatAutoScroll()
    this.chatScrollTargetId = messageId
    this.highlightedMessageId = messageId
    this.notifyAndScroll()
  }

  private resetLoadedModel(status: string): void {
    this.chatLoadCheckSerial++
    this.session.resetForModelSwitch(this.currentModel().shortName)
    this.syncMessages()
    this.refreshThinkingMode()
    this.stopApiServerForModelChange(false)
    if (this.loaded) {
      this.modelLifecycleService.reset()
    }
    this.loaded = false
    this.setStatus(status, 'neutral')
    this.modelLoadElapsedSeconds = 0
    this.modelLoadMessage = status
  }

  private stopApiServerForModelChange(restartAfterLoad: boolean): void {
    this.apiServerStartAfterModelLoad = !this.apiServerRunning && restartAfterLoad
  }

  private startPendingApiServerIfReady(): void {
    if (!this.apiServerStartAfterModelLoad || !this.loaded || this.busy || this.modelLoading ||
      this.apiServerStarting || this.apiServerRunning) {
      return
    }
    this.apiServerStartAfterModelLoad = false
    this.setApiServerEnabled(true)
  }

  private beginChatLoadCheck(): () => boolean {
    const serial = ++this.chatLoadCheckSerial
    const id = this.selectedModelId
    const path = this.modelPath
    const threads = this.threadNum
    return () => serial === this.chatLoadCheckSerial && this.selectedModelId === id &&
      this.modelPath === path && this.threadNum === threads
  }

  private ensureCurrentModelInstalled(isCurrent: () => boolean): Promise<boolean> {
    const catalogItem = this.modelCatalogService.findInstallItem(this.currentModel().catalogItemId ??
      this.currentModel().downloadId)
    if (catalogItem !== undefined && this.rejectIncompatibleCatalogItem(catalogItem)) {
      return Promise.resolve(false)
    }
    const model = this.currentModel()
    const spec = this.builtinModelInstallService.getDownloadSpec(model)
    if (spec === undefined) {
      return Promise.resolve(true)
    }
    const defaultConfigPath = `${this.filesDir}/${model.directoryName}/config.json`
    if (this.modelPath !== defaultConfigPath) {
      return Promise.resolve(true)
    }
    return this.modelLifecycleService.isInstalled(this.filesDir, model, this.modelPath).then((installed: boolean) => {
      if (!isCurrent()) return false
      if (installed) {
        return true
      }
      if (this.modelDownloadTaskActive) {
        this.showModelLoadDialog = false
        this.openModelDownloadTask()
        return false
      }
      this.pendingInstallCatalogItemId = spec.id
      this.autoLoadAfterInstall = true
      this.openBuiltinModelInstallDialog(spec, true)
      return false
    })
  }

  private openBuiltinModelInstallDialog(spec: BuiltinModelDownloadSpec, autoLoadAfterInstall: boolean = false): void {
    this.modelDownloadSpec = spec
    this.showModelLoadDialog = false
    this.stopModelLoadTimer()
    this.modelLoadElapsedSeconds = 0
    this.showBuiltinModelInstallDialog = true
    this.builtinModelInstalling = false
    this.builtinModelInstallCanceled = false
    this.builtinModelInstallProgress = 0
    this.builtinModelInstallDownloadedBytes = 0
    this.builtinModelInstallTotalBytes = spec.totalBytes
    this.builtinModelInstallFileName = ''
    this.builtinModelInstallModelName = spec.displayName
    this.setDownloadSources(spec)
    this.builtinModelInstallError = ''
    this.builtinModelInstallMessage = autoLoadAfterInstall ?
      `${spec.displayName} 模型目录缺失或不完整，请先下载模型文件。` :
      `准备从 ${spec.sourceName} 安装 ${spec.displayName}。`
    this.setStatus(`${spec.displayName} 未安装`, 'neutral')
    this.notify()
    this.syncBuiltinModelInstallPartialProgress(spec)
  }

  private apiServerModel(): ApiServerModel {
    const model = this.currentModel()
    return { id: model.id, name: model.name }
  }

  private appendApiServerLog(level: string, message: string): void {
    const now = new Date()
    const time = `${now.getHours().toString().padStart(2, '0')}:` +
      `${now.getMinutes().toString().padStart(2, '0')}:` +
      now.getSeconds().toString().padStart(2, '0')
    const entry: ApiServerLogEntry = {
      id: this.nextApiServerLogId++,
      time,
      level,
      message
    }
    const logs = this.apiServerLogs.concat(entry)
    this.apiServerLogs = logs.length > this.apiServerLogLimit ?
      logs.slice(logs.length - this.apiServerLogLimit) : logs
    this.notify()
  }

  private async generateApiInput(request: ApiGenerationRequest,
    onChunk: (chunk: string, dispatchDelayMs?: number) => void): Promise<GenerationResult> {
    const execution = await this.nativeService.beginChatRequest()
    try {
      const images: string[] = request.turns.flatMap((turn: ChatTurn) => chatImageUris(turn))
      if (images.length === 0) {
        return await this.nativeService.generateText(request.turns, request.maxNewTokens, request.settings, onChunk, execution)
      }
      if (!this.currentModel().supportsImage) throw invalidImageError('当前模型不支持图片输入。')
      const payload = await this.imageService.buildChatImages(images,
        (uri: string): Promise<string> => /^https?:\/\//i.test(uri) ?
          downloadApiImage(uri, () => this.generationStopping) : Promise.resolve(uri),
        () => this.generationStopping)
      if (this.generationStopping) return { text: '', generatedTokens: 0, stopReason: 'user_stop' }
      const prepared = await this.nativeService.prepareChatInput(request.turns, request.settings, true, payload, execution)
      const capacity = declaredContextTokens(prepared.modelConfig)
      if (capacity > 0 && prepared.inputTokens + request.maxNewTokens > capacity) {
        throw invalidImageError('图片、问题和预留输出超过模型的上下文长度，请缩短输入或降低最大输出。')
      }
      if (this.generationStopping) return { text: '', generatedTokens: 0, stopReason: 'user_stop' }
      return await this.nativeService.generateImage(request.turns, payload, request.maxNewTokens, request.settings, onChunk, execution)
    } finally { execution.release() }
  }

  private runApiGeneration(
    request: ApiGenerationRequest,
    onChunk: (chunk: string, dispatchDelayMs?: number) => void
  ): Promise<GenerationResult> {
    if (this.modelScanning) {
      return Promise.reject(new Error('正在扫描模型目录，请稍候'))
    }
    if (!this.loaded || this.busy || this.modelLoading) {
      return Promise.reject(new Error('模型未就绪或当前已有任务。'))
    }
    const startedAt = Date.now()
    const model = this.currentModel()
    const runtime = this.nativeService.modelThreadInfo()
    const configuration = captureGenerationConfiguration(request.maxNewTokens, request.settings,
      { id: model.id, name: model.name, requestedThreads: runtime.chat.requested, actualThreads: runtime.chat.actual,
        sourceRepository: this.modelLifecycleService.sourceRepository(),
        sourceRevision: this.modelLifecycleService.sourceRevision(),
        configurationSha256: this.modelLifecycleService.configurationSha256(),
        fileManifestSha256: this.modelLifecycleService.fileManifestSha256(), runtimeLibrarySha256: runtime.runtimeLibrarySha256 },
      { appVersion: this.appVersion, appVersionCode: this.appVersionCode,
        deviceModel: deviceInfo.productModel, osVersion: deviceInfo.displayVersion }, startedAt)
    const capturedRequest: ApiGenerationRequest = {
      turns: request.turns, maxNewTokens: configuration.maxNewTokens, settings: configuration.settings
    }
    this.lastApiGeneration = undefined
    const clientTtftStartedAt = monotonicNowMs()
    const firstModelOutput = new FirstModelOutput()
    let firstChunkAt = 0
    const outputTiming = new GenerationOutputTiming(clientTtftStartedAt, capturedRequest.settings.performanceTrace)
    this.busy = true
    this.generating = true
    this.generationStopping = false
    this.streamingChars = 0
    this.latestPerfMetrics = undefined
    this.setStatus('等待 API 首个输出片段...', 'neutral')
    this.refreshStats()
    this.notify()
    let streamedChars = 0
    let completed = false
    return this.generateApiInput(capturedRequest,
      (chunk: string, dispatchDelayMs?: number) => {
        if (completed) return
        const receivedAt = monotonicNowMs()
        if (firstChunkAt === 0) firstChunkAt = receivedAt
        firstModelOutput.observe(chunk, this.shouldStripLeadingAssistantSeparator(), receivedAt)
        outputTiming.observe(chunk, receivedAt, dispatchDelayMs)
        streamedChars += chunk.length
        onChunk(chunk)
        if (this.appForeground) {
          this.streamingChars = streamedChars
          this.setStatus(`正在处理 API 请求... ${streamedChars} 字符`, 'neutral')
          this.notify()
        }
      }
    ).then((result: GenerationResult) => {
      const finishedAt = Date.now()
      const finishedMonotonicAt = monotonicNowMs()
      const metrics = calculatePerfMetrics(firstChunkAt, finishedMonotonicAt,
        result.generatedTokens, result.generatedTokensEstimated ?? false, firstModelOutput.elapsed(clientTtftStartedAt))
      outputTiming.apply(metrics, result, finishedMonotonicAt)
      if (metrics.outputTiming && request.streamTiming) {
        metrics.outputTiming.responseId = request.streamTiming.responseId
        metrics.outputTiming.serverChunkTimesMs = request.streamTiming.chunkTimesMs
      }
      configuration.finishedAt = finishedAt
      metrics.configuration = configuration
      metrics.inputTokens = result.inputTokens
      metrics.reusedInputTokens = result.reusedInputTokens
      metrics.nativeTiming = result.nativeTiming
      this.lastApiGeneration = { stopReason: result.stopReason, perfMetrics: metrics }
      completed = true
      this.streamingChars = result.text.length
      this.busy = false
      this.generating = false
      this.generationStopping = false
      const statuses: Record<string, string> = {
        'eos': 'API 生成完成', 'max_tokens': 'API 输出已达到上限',
        'user_stop': 'API 生成已停止', 'timeout': 'API 生成超时'
      }
      const tone = result.stopReason === 'eos' ? 'success' :
        result.stopReason === 'max_tokens' || result.stopReason === 'user_stop' ? 'warning' : 'error'
      this.setStatus(`${statuses[result.stopReason] ?? 'API 生成失败'}（${result.generatedTokensEstimated ? '约 ' : ''}${result.generatedTokens} tokens）`, tone)
      this.refreshStats()
      this.notify()
      return result
    }).catch((err: Error) => {
      completed = true
      this.busy = false
      this.generating = false
      this.generationStopping = false
      this.setStatus('API 生成失败，请查看服务日志', 'error')
      this.refreshStats()
      this.notify()
      throw err
    })
  }

  private syncMessages(): void {
    this.messages = this.session.messages
    this.scheduleHistorySave()
  }

  private shouldStripLeadingAssistantSeparator(): boolean {
    return false
  }

  private expectedAssistantOutputPrefixForCurrentModel(): string {
    return ''
  }

  private loadThinkingSettings(): void {
    if (this.context === undefined) return
    preferences.getPreferences(this.context, 'model-thinking').then((store: preferences.Preferences) =>
      store.get('models', '{}')).then((value: preferences.ValueType) => {
      const parsed = JSON.parse(typeof value === 'string' ? value : '{}') as Record<string, boolean>
      for (const id of Object.keys(parsed)) {
        if (typeof parsed[id] === 'boolean') this.thinkingOverrides[id] = parsed[id]
      }
    }).catch(() => {}).finally(() => {
      this.thinkingSettingsReady = true
      this.refreshThinkingMode()
    })
  }

  private refreshModelUsage(profile: ModelProfile, configPath?: string): void {
    if (this.filesDir.length === 0) return
    this.modelLifecycleService.refreshUsageIdentity(profile, configPath).then(() => this.notify())
      .catch(() => {})
  }

  private refreshThinkingMode(): void {
    if (this.context === undefined || !this.thinkingSettingsReady) return
    const serial = ++this.thinkingReadSerial
    const id = this.selectedModelId
    const path = this.modelPath
    const model = this.currentModel()
    this.refreshModelUsage(model, path)
    this.thinkingSupported = false
    this.contextWindowTokens = 0
    this.contextWindowStatus = 'reading'
    const root = path.substring(0, path.lastIndexOf('/'))
    fs.readText(path).then(async (config: string): Promise<void> => {
      const parsed = JSON.parse(config) as Object | null
      if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
        throw new Error('Invalid model configuration')
      }
      const metadata = await fs.readText(`${root}/${modelMetadataFilename(config)}`).catch(() => '')
      if (serial !== this.thinkingReadSerial || id !== this.selectedModelId || path !== this.modelPath) return
      const declared = declaredContextTokens(config, metadata)
      this.contextWindowTokens = chatContextWindowTokens(declared)
      this.contextWindowStatus = declared === 0 ? 'default' : 'declared'
      const support = modelThinkingSupport(config, metadata)
      this.thinkingSupported = support.supported
      this.thinkingDefaultEnabled = support.defaultEnabled
      this.thinkingEnabled = this.thinkingOverrides[id] ?? support.defaultEnabled
      this.notify()
    }).catch(async () => {
      if (serial !== this.thinkingReadSerial || id !== this.selectedModelId || path !== this.modelPath) return
      if (this.contextWindowStatus === 'reading') {
        const managedPath = path === `${this.filesDir}/${model.directoryName}/config.json` &&
          this.builtinModelInstallService.getDownloadSpec(model) !== undefined
        const fileNotFound = 13900002
        const directoryMissing = managedPath && await fs.stat(root).then(() => false)
          .catch((err: BusinessError) => err.code === fileNotFound)
        if (serial !== this.thinkingReadSerial || id !== this.selectedModelId || path !== this.modelPath) return
        this.contextWindowStatus = directoryMissing ? 'notInstalled' : 'unavailable'
      }
      this.thinkingSupported = false
      this.notify()
    })
  }

  setThinkingEnabled(enabled: boolean): void {
    if (!this.thinkingSupported || enabled === this.thinkingEnabled || this.busy || this.modelLoading ||
      this.modelImporting || this.builtinModelInstalling) return
    this.thinkingOverrides[this.selectedModelId] = enabled
    this.thinkingEnabled = enabled
    this.saveThinkingSettings()
    this.settingFeedback('下次生成使用此思考设置')
  }

  resetThinkingMode(): void {
    if (!this.thinkingSupported) return
    this.thinkingOverrides[this.selectedModelId] = undefined
    this.thinkingEnabled = this.thinkingDefaultEnabled
    this.saveThinkingSettings()
    this.notify()
  }

  private saveThinkingSettings(): void {
    if (this.context === undefined) return
    preferences.getPreferences(this.context, 'model-thinking').then(async (store: preferences.Preferences) => {
      await store.put('models', JSON.stringify(this.thinkingOverrides))
      await store.flush()
    }).catch(() => { this.toastCallback('思考模式设置未能保存，请重试') })
  }

  private currentGenerationSettings(): GenerationSettings {
    return {
      thinkingEnabled: this.thinkingSupported ? this.thinkingOverrides[this.selectedModelId] : undefined,
      temperature: this.temperature,
      topP: this.topP,
      topK: this.topK,
      repetitionPenalty: this.repetitionPenalty,
      frequencyPenalty: this.frequencyPenalty,
      presencePenalty: this.presencePenalty,
      penaltyWindow: this.penaltyWindow
    }
  }

  private findProfile(modelId: string): ModelProfile | undefined {
    const profiles = this.modelProfiles()
    for (let index = 0; index < profiles.length; index++) {
      if (profiles[index].id === modelId) {
        return profiles[index]
      }
    }
    return undefined
  }

  private loadModelOrder(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.modelOrderPreferenceName).then((store: preferences.Preferences) => {
      return store.get(this.modelOrderPreferenceKey, '')
    }).then((value: preferences.ValueType) => {
      if (typeof value !== 'string' || value.length <= 0) {
        return
      }
      const order = JSON.parse(value.replace(/^\uFEFF/, '')) as string[]
      this.modelManager.setModelOrder(order)
      this.notify()
    }).catch((_err: Error) => {
    })
  }

  private loadChatActionSettings(): void {
    if (this.context === undefined) return
    preferences.getPreferences(this.context, 'chat-actions').then((store: preferences.Preferences) => {
      return store.get('skip-edit-confirmation', false)
    }).then((value: preferences.ValueType) => {
      this.skipEditConfirmation = value === true
      this.notify()
    }).catch(() => {})
  }

  private rememberEditConfirmationChoice(): void {
    this.skipEditConfirmation = true
    if (this.context === undefined) return
    preferences.getPreferences(this.context, 'chat-actions').then((store: preferences.Preferences) => {
      return store.put('skip-edit-confirmation', true).then(() => store.flush())
    }).catch(() => {})
  }

  private loadStartupModelSettings(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.modelOrderPreferenceName).then(async (store: preferences.Preferences) => {
      const enabled = await store.get(this.startupAutoLoadPreferenceKey, false)
      const modelId = await store.get(this.startupModelPreferenceKey, '')
      this.startupAutoLoadEnabled = typeof enabled === 'boolean' ? enabled : false
      this.startupModelId = typeof modelId === 'string' ? modelId : ''
      this.startupSettingsReady = true
      this.tryStartStartupModelLoad()
      this.notify()
    }).catch((_err: Error) => {
      this.startupSettingsReady = true
    })
  }

  private saveStartupModelSettings(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.modelOrderPreferenceName).then((store: preferences.Preferences) => {
      return store.put(this.startupAutoLoadPreferenceKey, this.startupAutoLoadEnabled)
        .then(() => store.put(this.startupModelPreferenceKey, this.startupModelId))
        .then(() => store.flush())
    }).catch((_err: Error) => {
    })
  }

  private tryStartStartupModelLoad(): void {
    if (!this.startupSettingsReady || !this.startupCatalogReady || !this.startupAutoLoadEnabled || this.startupLoadStarted ||
      this.startupModelId.length <= 0) {
      return
    }
    const profile = this.modelManager.profiles().find((item: ModelProfile) => item.id === this.startupModelId)
    if (profile === undefined) {
      return
    }
    this.startupLoadStarted = true
    if (this.lastModelLoadIssue?.outcome === 'interrupted' &&
      this.lastModelLoadIssue.modelType === 'chat' && this.lastModelLoadIssue.modelId === profile.id) {
      this.setStatus(`${profile.shortName} 上次加载中断，可在模型页重试`, 'warning')
      this.notify()
      return
    }
    if (this.selectedModelId !== profile.id) {
      this.modelManager.switchModel(profile.id, this.filesDir)
      this.prepareImportedModelEditor(profile.id)
      this.resetGenerationSettings(false)
      this.runtimeConfigDirty = false
    }
    const isCurrent = this.beginChatLoadCheck()
    this.modelLifecycleService.isInstalled(this.filesDir, profile, this.modelPath).then((installed: boolean) => {
      if (!isCurrent()) return
      if (!installed) {
        this.setStatus(`${profile.shortName} 未安装，已跳过启动加载`, 'warning')
        this.notify()
        return
      }
      this.startModelLoad(false, false)
    }).catch((err: Error) => {
      if (isCurrent()) this.reportChatModelCheckFailure(profile, err, false)
    })
  }

  private async restoreCliControl(): Promise<void> {
    if (this.context === undefined) return
    const store = await preferences.getPreferences(this.context, 'cli-control')
    const enabled = await store.get('enabled', false)
    const key = await store.get('key', '')
    if (enabled === true && typeof key === 'string' && /^[0-9a-f]{64}$/.test(key)) {
      await this.cliServer.start({ port: CLI_CONTROL_PORT, requireApiKey: true, apiKey: key, localOnly: true })
      this.cliControlKey = key
      this.cliControlEnabled = true
    }
  }

  async setCliControlEnabled(enabled: boolean): Promise<void> {
    if (this.cliControlChanging || enabled === this.cliControlEnabled || this.context === undefined) return
    this.cliControlChanging = true
    this.notify()
    try {
      const store = await preferences.getPreferences(this.context, 'cli-control')
      if (enabled) {
        const key = await this.createCliControlKey()
        await this.cliServer.start({ port: CLI_CONTROL_PORT, requireApiKey: true, apiKey: key, localOnly: true })
        this.cliControlKey = key
        this.cliControlEnabled = true
      } else {
        await this.cliServer.stop()
        this.cliControlEnabled = false
        this.cliControlKey = ''
      }
      await store.put('key', this.cliControlKey)
      await store.put('enabled', this.cliControlEnabled)
      await store.flush()
    } catch (_) {
      await this.cliServer.stop()
      this.cliControlEnabled = false
      this.cliControlKey = ''
      this.toastCallback('命令行控制设置失败，请重试')
    } finally {
      this.cliControlChanging = false
      this.notify()
    }
  }

  private async createCliControlKey(): Promise<string> {
    const bytes = (await cryptoFramework.createRandom().generateRandom(32)).data
    let key = ''
    for (let i = 0; i < bytes.length; i++) key += bytes[i].toString(16).padStart(2, '0')
    return key
  }

  async regenerateCliControlKey(): Promise<void> {
    if (this.context === undefined || !this.cliControlEnabled || this.cliControlChanging) return
    this.cliControlChanging = true
    this.notify()
    try {
      const store = await preferences.getPreferences(this.context, 'cli-control')
      const key = await this.createCliControlKey()
      await store.put('key', key)
      await store.flush()
      this.cliServer.updateControlKey(key)
      this.cliControlKey = key
      this.toastCallback('控制密钥已更新，旧密钥已失效')
    } catch (_) {
      this.toastCallback('控制密钥更新失败，请重试')
    } finally {
      this.cliControlChanging = false
      this.notify()
    }
  }

  private cliFeatures(): string[] {
    return ['models', 'model_import_chat', 'model_import_decision', 'model_import_embedding', 'model_import_rerank', 'api', 'chat', 'decision', 'embedding', 'rerank']
  }

  private cliApiState(): CliApiState {
    return { running: this.apiServerRunning, starting: this.apiServerStarting, port: this.apiServerPort(),
      localOnly: this.apiServerLocalOnly, requiresKey: this.apiServerRequireKey, message: this.apiServerStatus }
  }

  private cliProfiles(type: CliModelType): ModelProfile[] {
    if (type === 'chat') return this.modelProfiles()
    if (type === 'decision') return this.decisionModels()
    return type === 'embedding' ? this.embeddingProfiles : this.rerankProfiles
  }

  private cliLoaded(type: CliModelType): ApiServerModel | undefined {
    if (type === 'chat') return this.loaded ? this.apiServerModel() : undefined
    if (type === 'decision') return this.loadedDecision()
    return type === 'embedding' ? this.loadedEmbedding() : this.loadedReranker()
  }

  private cliModelState(type: CliModelType): CliModelState {
    const threads = this.nativeService.modelThreadInfo()
    const loaded = this.cliLoaded(type)
    const requested = type === 'chat' ? threads.chat.requested : type === 'rerank' ? threads.rerank.requested :
      type === 'embedding' ? this.embedder.requestedThreads : this.decisionLoadedThreads
    const actual = type === 'chat' ? threads.chat.actual : type === 'rerank' ? threads.rerank.actual :
      type === 'embedding' ? this.embedder.threads : this.cliDecisionActualThreads
    return { type, loaded: loaded !== undefined, id: loaded?.id ?? '', name: loaded?.name ?? '',
      requestedThreads: loaded ? requested : 0, actualThreads: loaded ? actual : 0 }
  }

  private async cliListModels(type?: CliModelType): Promise<CliModel[]> {
    const types: CliModelType[] = type === undefined ? ['chat', 'decision', 'embedding', 'rerank'] : [type]
    const models: CliModel[] = []
    for (const category of types) {
      const loadedId = this.cliLoaded(category)?.id
      for (const profile of this.cliProfiles(category)) {
        const path = profile.configPath ?? `${this.filesDir}/${profile.directoryName}/config.json`
        const installed = category === 'chat' ? await this.modelLifecycleService.isInstalled(this.filesDir, profile, path) :
          category === 'decision' ? isDecisionReady(this.filesDir, profile) : await this.cliFileExists(path)
        models.push({ type: category, id: profile.id, name: profile.shortName, directory: profile.directoryName,
          installed, loaded: profile.id === loadedId })
      }
    }
    return models
  }

  private async cliFileExists(path: string): Promise<boolean> {
    try {
      return await fs.access(path)
    } catch (_) {
      return false
    }
  }

  private cliRequireIdle(): void {
    if (!this.canReleaseLoadedModels() || this.modelScanning || this.modelImporting || this.decisionImporting ||
      this.embeddingImporting || this.rerankImporting || this.builtinModelInstalling || this.apiServerStarting) {
      throw new CliControlError(409, 'model_busy', '请等待当前任务结束。')
    }
  }

  private async cliUnloadModel(type: CliModelType): Promise<void> {
    if (this.cliLoaded(type) === undefined) return
    if (type === 'chat') await this.unloadModel(false)
    else await this.releaseLoadedModel(type)
    if (this.cliLoaded(type) !== undefined) {
      throw new CliControlError(409, 'model_unload_failed', '模型未能释放。')
    }
  }

  private async cliLoadModel(command: CliCommand): Promise<Object> {
    const type = command.type ?? 'chat'
    if (command.threads !== undefined && command.threads > this.threadMax) {
      throw new CliControlError(400, 'invalid_threads', `线程数不能超过当前设备的 ${this.threadMax} 线程。`)
    }
    const active = this.cliLoaded(type)
    const id = command.model ?? (command.action === 'model.reload' ? active?.id : undefined)
    if (typeof id !== 'string' || id.length === 0) throw new CliControlError(400, 'model_required', '请提供模型 ID。')
    const model = this.cliProfiles(type).find((profile: ModelProfile) => profile.id === id)
    if (model === undefined) throw new CliControlError(404, 'model_not_found', '设备上没有该模型。')
    if (command.action === 'model.load' && active !== undefined) {
      if (active.id === id && command.threads === undefined) return this.cliModelState(type)
      throw new CliControlError(409, 'model_already_loaded', '请用 model reload 更换模型或应用新的线程配置。')
    }
    const candidates = await this.cliListModels(type)
    if (!candidates.some((item: CliModel) => item.id === id && item.installed)) {
      throw new CliControlError(404, 'model_not_installed', '该模型尚未安装或文件不完整。')
    }
    this.cliRequireIdle()
    await this.cliUnloadModel(type)
    if (type === 'chat') {
      this.switchModel(id)
      if (command.threads !== undefined) this.threadNum = command.threads
      await this.startModelLoad(false, false)
    } else if (type === 'decision') {
      this.selectDecisionModel(id)
      if (command.threads !== undefined) this.decisionThreads = command.threads
      await this.loadDecisionModel(model)
    } else if (type === 'embedding') {
      this.selectEmbeddingModel(id)
      if (command.threads !== undefined) this.embeddingThreads = command.threads
      await this.loadEmbeddingModel(model)
    } else {
      this.selectReranker(id)
      if (command.threads !== undefined) this.rerankThreads = command.threads
      await this.loadRerankModel(model)
    }
    if (this.cliLoaded(type)?.id !== id) {
      throw new CliControlError(422, 'model_load_failed', '模型未能加载。请检查模型文件和设备上的加载提示。')
    }
    return this.cliModelState(type)
  }

  private async handleCliCommand(body: string): Promise<Object> {
    const command = parseCliCommand(body)
    if (command.action === 'status') {
      return { protocol: 1, version: this.appVersion, features: this.cliFeatures(), maxThreads: this.threadMax,
        ready: this.cliCatalogReady, busy: this.busy || this.cliMutating, api: this.cliApiState(),
        models: [this.cliModelState('chat'), this.cliModelState('decision'),
          this.cliModelState('embedding'), this.cliModelState('rerank')] } as CliStatus
    }
    if (command.action === 'api.status') return this.cliApiState()
    if (!this.cliCatalogReady) throw new CliControlError(503, 'app_starting', '应用正在读取模型目录。')
    if (command.action === 'model.list') return { models: await this.cliListModels(command.type) } as CliModelList
    if (this.cliMutating) throw new CliControlError(409, 'control_busy', '已有命令正在执行。')
    this.cliMutating = true
    try {
      return await this.executeCliCommand(command)
    } finally {
      this.cliMutating = false
    }
  }

  private async executeCliCommand(command: CliCommand): Promise<Object> {
    const type = command.type ?? 'chat'
    const importer = type === 'chat' ? this.modelImportService : type === 'decision' ? this.decisionImport :
      type === 'embedding' ? this.embeddingImport : this.rerankImport
    if (command.action === 'model.prepare') {
      if (command.directory === undefined) throw new CliControlError(400, 'invalid_directory', '缺少模型目录名。')
      this.cliRequireIdle()
      if (!await importer.preparePushedModelDirectory(this.filesDir, command.directory)) {
        throw new CliControlError(409, 'directory_exists', '同名目录已存在，请先扫描现有目录或改用其他目录名。')
      }
      const destination = command.transfer ? await importer.beginTransfer(this.filesDir, command.transfer) : importer.importRoot(this.filesDir)
      return { ready: true, directory: destination } as CliReady
    }
    if (command.action === 'model.discard' && command.transfer) {
      await importer.discardTransfer(this.filesDir, command.transfer)
      return { ready: true } as CliReady
    }
    if (command.action === 'model.scan') {
      this.cliRequireIdle()
      this.modelScanning = true
      this.notify()
      try {
        const result = command.transfer && command.directory ?
          await importer.finishTransfer(this.filesDir, this.cliProfiles(type), command.directory, command.transfer,
            command.fileCount ?? 0, command.totalBytes ?? 0) :
          await importer.scanPushedModelDirectories(this.filesDir, this.cliProfiles(type), command.directory)
        if (result.addedProfiles.length > 0) {
          if (type === 'chat') this.modelManager.updateImportedProfiles(result.profiles, this.filesDir)
          else if (type === 'embedding') {
            this.embeddingProfiles = result.profiles
            if (!this.embeddingSelectedId) this.embeddingSelectedId = result.addedProfiles[0].id
          } else if (type === 'rerank') {
            this.rerankProfiles = result.profiles
            if (!this.rerankSelectedId) this.rerankSelectedId = result.addedProfiles[0].id
          }
          else {
            this.decisionProfiles = result.profiles
            this.refreshDecisionReady()
          }
        }
        const models = result.profiles.filter((item: ModelProfile) => command.directory === undefined ?
          result.addedProfiles.some((added: ModelProfile) => item.id === added.id) : item.directoryName === command.directory)
        const imported = models.map((item: ModelProfile): CliImportedModel => ({ id: item.id, name: item.shortName }))
        return { models: imported, errors: result.errors } as CliScanResult
      } catch (error) {
        throw new CliControlError(422, 'import_rejected', formatError(error as Object))
      } finally {
        this.modelScanning = false
        this.notify()
      }
    }
    if (command.action === 'model.load' || command.action === 'model.reload') {
      this.cliRequireIdle()
      return this.cliLoadModel(command)
    }
    if (command.action === 'model.unload') {
      this.cliRequireIdle()
      const type = command.type ?? 'chat'
      await this.cliUnloadModel(type)
      return this.cliModelState(type)
    }
    if (command.action === 'api.start' || command.action === 'api.stop') {
      this.cliRequireIdle()
      const enabled = command.action === 'api.start'
      if (enabled && this.apiServerRunning && !this.apiServerLocalOnly) {
        throw new CliControlError(409, 'api_already_running', '局域网 API 已运行，如需切换请先停止服务。')
      }
      await this.setApiServerEnabled(enabled, true)
      if (this.apiServerRunning !== enabled) throw new CliControlError(409, 'api_state_failed', this.apiServerStatus)
      return this.cliApiState()
    }
    throw new CliControlError(404, 'unsupported_command', '设备不支持此命令。')
  }

  private validApiPort(port: number): boolean {
    return port >= 1024 && port <= 65535
  }

  private apiServerPort(): number {
    const parsed = Number.parseInt(this.apiServerPortInput, 10)
    return Number.isFinite(parsed) ? parsed : 8080
  }

  private loadApiServerSettings(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.apiServerPreferenceName).then(async (store: preferences.Preferences) => {
      const portValue = await store.get(this.apiServerPortPreferenceKey, 8080)
      const requireKeyValue = await store.get(this.apiServerRequireKeyPreferenceKey, true)
      const keyValue = await store.get(this.apiServerKeyPreferenceKey, '')
      if (typeof portValue === 'number') {
        this.apiServerPortInput = `${Math.round(portValue)}`
      }
      if (typeof requireKeyValue === 'boolean') {
        this.apiServerRequireKey = requireKeyValue
      }
      if (typeof keyValue === 'string') {
        this.apiServerKey = keyValue
      }
      if (this.apiServerKey.length <= 0) {
        this.createApiServerKey(false)
      }
      this.apiServerAddress = `http://设备局域网 IP:${this.apiServerPortInput}`
      this.notify()
    }).catch((_err: Error) => {
      if (this.apiServerKey.length <= 0) {
        this.createApiServerKey(false)
      }
    })
  }

  private saveApiServerSettings(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.apiServerPreferenceName).then((store: preferences.Preferences) => {
      return store.put(this.apiServerPortPreferenceKey, this.apiServerPort())
        .then(() => store.put(this.apiServerRequireKeyPreferenceKey, this.apiServerRequireKey))
        .then(() => store.put(this.apiServerKeyPreferenceKey, this.apiServerKey))
        .then(() => store.flush())
    }).catch((_err: Error) => {
    })
  }

  private createApiServerKey(showResult: boolean): void {
    cryptoFramework.createRandom().generateRandom(16).then((blob: cryptoFramework.DataBlob) => {
      let key = ''
      for (let index = 0; index < blob.data.length; index++) {
        key += blob.data[index].toString(16).padStart(2, '0')
      }
      this.apiServerKey = key
      this.saveApiServerSettings()
      if (showResult) {
        this.toastCallback('已重新生成 API Key，下次启动服务时使用')
      }
      this.notify()
    }).catch((err: Error) => {
      this.apiServerStatus = `生成 API Key 失败：${formatError(err as Object)}`
      this.notify()
    })
  }

  private saveModelOrder(): void {
    if (this.context === undefined) {
      return
    }
    preferences.getPreferences(this.context, this.modelOrderPreferenceName).then((store: preferences.Preferences) => {
      return store.put(this.modelOrderPreferenceKey, JSON.stringify(this.modelManager.modelOrderIds()))
        .then(() => store.flush())
    }).catch((_err: Error) => {
    })
  }

  private handleStreamUpdate(assistantId: number, update: GenerationStreamUpdate): void {
    this.session.updateMessage(assistantId, update.text)
    this.scheduleHistorySave()
    if (this.streamDisplayMessageId !== assistantId || this.streamDisplayFramePending) return
    this.streamDisplayUpdatedAt = Date.now()
    this.streamDisplayFramePending = true
    const serial = this.streamDisplaySerial
    const frame = (): void => {
      if (serial !== this.streamDisplaySerial || this.streamDisplayMessageId !== assistantId) return
      const received = this.session.messages.find((message: ChatMessage) =>
        message.id === this.streamDisplayMessageId)?.content ?? ''
      const now = Date.now()
      const previous = this.streamDisplay.text
      const next = this.streamDisplay.advance(received, now - this.streamDisplayUpdatedAt)
      this.streamDisplayUpdatedAt = now
      if (next !== previous) {
        this.streamingChars = received.length
        if (!this.generationStopping) this.setStatus(`正在生成... ${received.length} 字符`, 'neutral')
        this.messages = this.session.messages
        this.notify()
        if (this.chatAutoScrollEnabled) this.scrollToBottom(true)
      }
      this.postStreamFrame(frame)
    }
    this.postStreamFrame(frame)
  }

  messageContentForDisplay(message: ChatMessage): string {
    return message.role === 'assistant' && message.generationState === 'generating' &&
      message.id === this.streamDisplayMessageId ? this.streamDisplay.text : message.content
  }

  private stopStreamDisplay(): void {
    this.streamDisplaySerial++
    this.streamDisplayFramePending = false
    this.streamDisplayMessageId = 0
    this.streamDisplay.reset()
    this.streamScrollEnd = -1
  }

  private startModelLoadTimer(): void {
    this.stopModelLoadTimer()
    this.modelLoadStartedAt = Date.now()
    this.modelLoadElapsedSeconds = 0
    this.modelLoadTimer = setInterval(() => {
      this.modelLoadElapsedSeconds = Math.floor((Date.now() - this.modelLoadStartedAt) / 1000)
      this.notify()
    }, 1000)
  }

  private stopModelLoadTimer(): void {
    if (this.modelLoadTimer >= 0) {
      clearInterval(this.modelLoadTimer)
      this.modelLoadTimer = -1
    }
  }

  private notifyAndScroll(): void {
    this.notify()
    this.scrollToBottom()
  }

  private notifyAndMaybeScroll(): void {
    this.notify()
    if (this.chatAutoScrollEnabled) {
      this.scrollToBottom()
    }
  }

  private resetSpeechRecognitionState(): void {
    this.speechRecognitionStarting = false
    this.speechRecognizing = false
    this.speechRecognitionStopping = false
    this.speechDetected = false
  }

  private notify(): void {
    const origin = this.activeConversation?.origin
    this.branchSourceAnchorId = 0
    if (origin !== undefined) {
      for (const message of this.messages) {
        if (message.id <= origin.messageId) this.branchSourceAnchorId = message.id
      }
      if (this.branchSourceAnchorId === 0) this.branchSourceAnchorId = this.messages[0]?.id ?? 0
    }
    this.backgroundTasks.setComputeActive(this.apiServerRunning ||
      (this.busy && !this.builtinModelInstalling) || this.reranker.busy)
    this.backgroundTasks.setPerformanceState(this.appForeground,
      this.apiServerRunning || (this.busy && !this.builtinModelInstalling) || this.reranker.busy)
    this.backgroundTasks.setDownloadActive(this.builtinModelInstalling,
      this.builtinModelInstallProgress, this.builtinModelInstallModelName)
    this.titleService.resume()
    this.notifyCallback()
  }
}
