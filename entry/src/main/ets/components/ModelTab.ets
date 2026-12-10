import { CatalogModelType } from '../models/BuiltinModelDownloadTypes'
import { ModelLoadRecordLine } from './ModelLoadRecordLine'
import { CLIENT_TTFT_METHOD } from '../utils/clientTtft'
import { colorForAvailableMemory } from '../utils/runtimeStatColors'
import { EmbeddingModels } from './EmbeddingModels'
import { EMPTY_RUNTIME_STATS, RuntimeStats } from '../models/RuntimeStats'
import { RuntimeStatsService } from '../services/RuntimeStatsService'
import {
  benchmarkDate, benchmarkMemory, benchmarkRate, benchmarkTime,
  LOCAL_BENCHMARK_OUTPUT_LIMIT, LOCAL_BENCHMARK_RUNS, LocalBenchmarkResult
} from '../services/LocalModelBenchmark'
import { LAYA_MODEL_ID } from '../models/LayaModelConfig'
import { RerankerModels } from './RerankerModels'
import { InputFieldStyle, ParameterSliderStyle } from './ControlStyles'
import { ActionButtonStyle, CompactActionStyle } from './ButtonStyles'
import {
  DEFAULT_FREQUENCY_PENALTY,
  DEFAULT_MAX_NEW_TOKENS,
  DEFAULT_PENALTY_WINDOW,
  DEFAULT_PRESENCE_PENALTY,
  DEFAULT_REPETITION_PENALTY,
  DEFAULT_TEMPERATURE,
  DEFAULT_TOP_K,
  DEFAULT_TOP_P,
  ModelProfile
} from '../models/ModelProfile'
import { ChatViewModel, LoadedModelEntry } from '../state/ChatViewModel'
import { ModelDragFrame, resolveModelDragPreview } from '../utils/modelDrag'
import { MODEL_TYPE_ORDER, ModelType, ModelTypeSelector } from './ModelTypeSelector'
import { SortableModelList } from './SortableModelList'
import { DOWNLOAD_TASK_BUTTON_MARGIN, DOWNLOAD_TASK_BUTTON_SIZE } from './DownloadTaskButton'

const WIDE_MODEL_PAGE_WIDTH: number = 800

@Component
export struct ModelTab {
  private scroller: Scroller = new Scroller()
  private revealConfigField: boolean = false
  @Prop @Watch('updateResourceSampling') active: boolean = false
  @State private resourceStats: RuntimeStats = EMPTY_RUNTIME_STATS
  private resourceTimer: number = -1
  private resourceReading: boolean = false
  private resourceGeneration: number = 0
  private resourceStatsService: RuntimeStatsService = new RuntimeStatsService()
  onContentScroll: (yOffset: number) => void = (_yOffset: number) => {}
  @Prop extendBottom: boolean = false
  @Prop bottomOverlayInset: number = 0
  @Prop downloadOverlayInset: number = 0
  @StorageProp('darkAppearance') private darkAppearance: boolean = true
  @ObjectLink viewModel: ChatViewModel
  @Prop @Watch('onRenderVersionChange') renderVersion: number = 0
  @Prop decisionReady: boolean = false
  @Prop decisionStatus: string = '未安装'
  onDecisionTrial: () => void = () => {}
  onTrialHistory: () => void = () => {}
  onDragStateChange: (dragging: boolean) => void = (_dragging: boolean) => {}
  @State sliderMaxNewTokens: number = DEFAULT_MAX_NEW_TOKENS
  @State sliderTemperature: number = DEFAULT_TEMPERATURE
  @State sliderTopP: number = DEFAULT_TOP_P
  @State sliderTopK: number = DEFAULT_TOP_K
  @State sliderRepetitionPenalty: number = DEFAULT_REPETITION_PENALTY
  @State sliderFrequencyPenalty: number = DEFAULT_FREQUENCY_PENALTY
  @State sliderPresencePenalty: number = DEFAULT_PRESENCE_PENALTY
  @State sliderPenaltyWindow: number = DEFAULT_PENALTY_WINDOW
  @Link generationExpanded: boolean
  @Link chatRuntimeOverride: boolean | undefined
  @Link decisionRuntimeOverride: boolean | undefined
  @Link embeddingRuntimeOverride: boolean | undefined
  @Link rerankRuntimeOverride: boolean | undefined
  @State importedConfigExpanded: boolean = false
  @State visibleModelProfiles: ModelProfile[] = []
  @State draggingModelId: string = ''
  @State private specializedDragging: boolean = false
  @State dragOffsetY: number = 0
  @State dragTargetIndex: number = -1
  @State private contentWidth: number = 0
  @State private usesWideLayout: boolean = false
  private dragFrames: ModelDragFrame[] = []
  private readonly modelCardGap: number = 8
  private dragStartIndex: number = -1
  private modelCardFrames: Map<string, ModelDragFrame> = new Map()

  aboutToAppear(): void {
    this.syncGenerationSlidersFromViewModel()
    this.onRenderVersionChange()
  }

  private onRenderVersionChange(): void {
    this.syncGenerationSlidersFromViewModel()
    this.refreshModelProfiles()
    this.updateResourceSampling()
  }

  aboutToDisappear(): void {
    this.stopResourceSampling()
  }

  private updateResourceSampling(): void {
    if (!this.active || this.viewModel.loadedModelEntries().length === 0) {
      this.stopResourceSampling()
      return
    }
    if (this.resourceTimer >= 0) return
    this.refreshResourceStats()
    this.resourceTimer = setInterval(() => { this.refreshResourceStats() }, 2000)
  }

  private refreshResourceStats(): void {
    if (this.resourceReading) return
    this.resourceReading = true
    const generation = this.resourceGeneration
    this.resourceStatsService.readStatsAsync().then((stats: RuntimeStats) => {
      if (this.active && generation === this.resourceGeneration) this.resourceStats = stats
    }).finally(() => { this.resourceReading = false })
  }

  private stopResourceSampling(): void {
    this.resourceGeneration++
    if (this.resourceTimer < 0) return
    clearInterval(this.resourceTimer)
    this.resourceTimer = -1
  }

  private setSpecializedDragging(dragging: boolean): void {
    this.specializedDragging = dragging
    this.onDragStateChange(dragging)
  }

  private refreshModelProfiles(): void {
    this.visibleModelProfiles = this.viewModel.modelProfiles()
  }

  private syncGenerationSlidersFromViewModel(): void {
    this.sliderMaxNewTokens = this.viewModel.maxNewTokens
    this.sliderTemperature = this.viewModel.temperature
    this.sliderTopP = this.viewModel.topP
    this.sliderTopK = this.viewModel.topK
    this.sliderRepetitionPenalty = this.viewModel.repetitionPenalty
    this.sliderFrequencyPenalty = this.viewModel.frequencyPenalty
    this.sliderPresencePenalty = this.viewModel.presencePenalty
    this.sliderPenaltyWindow = this.viewModel.penaltyWindow
  }

  private resetGenerationSliders(): void {
    this.viewModel.resetThinkingMode()
    this.viewModel.resetGenerationSettings(false)
    this.syncGenerationSlidersFromViewModel()
  }

  private controlsEnabled(): boolean {
    return !this.viewModel.busy &&
      !this.viewModel.modelLoading &&
      !this.viewModel.modelImporting && !this.viewModel.embeddingImporting &&
      !this.viewModel.decisionImporting && !this.viewModel.rerankImporting && !this.viewModel.modelScanning &&
      !this.viewModel.builtinModelInstalling &&
      !this.viewModel.apiServerStarting
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 1600, bottom: 80 })
    } catch (_) {
    }
  }

  private beginModelDrag(profile: ModelProfile): void {
    if (!this.controlsEnabled()) {
      return
    }
    const index = this.visibleModelProfiles.findIndex((item: ModelProfile) => item.id === profile.id)
    if (index < 0) {
      return
    }
    this.draggingModelId = profile.id
    this.dragFrames = this.currentModelCardFrames() ?? []
    this.dragStartIndex = index
    this.dragTargetIndex = index
    this.dragOffsetY = 0
    this.onDragStateChange(true)
  }

  private updateModelDrag(offsetY: number): void {
    if (this.draggingModelId.length <= 0 || this.dragStartIndex < 0) {
      return
    }
    const frames = this.dragFrames
    if (frames.length !== this.visibleModelProfiles.length) {
      this.dragOffsetY = offsetY
      return
    }
    const preview = resolveModelDragPreview(frames, this.dragStartIndex, offsetY)
    this.dragTargetIndex = preview.targetIndex
    this.dragOffsetY = preview.offsetY
  }

  private endModelDrag(): void {
    const modelId = this.draggingModelId
    const startIndex = this.dragStartIndex
    const targetIndex = this.dragTargetIndex
    this.cancelModelDrag()
    if (modelId.length > 0 && targetIndex >= 0 && targetIndex !== startIndex) {
      this.viewModel.moveModelToIndex(modelId, targetIndex)
    }
    this.refreshModelProfiles()
  }

  private cancelModelDrag(): void {
    if (this.draggingModelId.length > 0) {
      this.onDragStateChange(false)
    }
    this.draggingModelId = ''
    this.dragStartIndex = -1
    this.dragTargetIndex = -1
    this.dragOffsetY = 0
    this.dragFrames = []
  }

  private modelCardOffset(modelId: string): number {
    if (this.draggingModelId.length <= 0 || this.dragStartIndex < 0 || this.dragTargetIndex < 0) {
      return 0
    }
    if (modelId === this.draggingModelId) {
      return this.dragOffsetY
    }
    const index = this.visibleModelProfiles.findIndex((profile: ModelProfile) => profile.id === modelId)
    const draggedFrame = this.dragFrames[this.dragStartIndex]
    if (index < 0 || draggedFrame === undefined) {
      return 0
    }
    const placeholderOffset = draggedFrame.height + this.modelCardGap
    if (this.dragTargetIndex > this.dragStartIndex &&
      index > this.dragStartIndex && index <= this.dragTargetIndex) {
      return -placeholderOffset
    }
    if (this.dragTargetIndex < this.dragStartIndex &&
      index >= this.dragTargetIndex && index < this.dragStartIndex) {
      return placeholderOffset
    }
    return 0
  }

  private currentModelCardFrames(): ModelDragFrame[] | undefined {
    const frames: ModelDragFrame[] = []
    for (let index = 0; index < this.visibleModelProfiles.length; index++) {
      const frame = this.modelCardFrames.get(this.visibleModelProfiles[index].id)
      if (frame === undefined) {
        return undefined
      }
      frames.push(frame)
    }
    return frames
  }

  private lengthValue(value: Length | undefined): number {
    if (value === undefined) {
      return 0
    }
    const numericValue = typeof value === 'number' ? value : Number.parseFloat(`${value}`)
    return Number.isFinite(numericValue) ? numericValue : 0
  }

  private rememberModelCardFrame(modelId: string, area: Area): void {
    const top = this.lengthValue(area.position.y)
    const height = this.lengthValue(area.height)
    if (height > 0) {
      this.modelCardFrames.set(modelId, { top, height })
    }
  }

  @Builder
  private SectionTitle(title: string, subtitle: string = '', bottomMargin: number = 0) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_title'))
        .width('100%')
      if (subtitle.length > 0) {
        Text(subtitle)
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.text_muted'))
          .width('100%')
      }
    }
    .width('100%')
    .margin({ bottom: bottomMargin })
  }

  @Builder
  private CapabilityTag(text: string, color: ResourceColor, background: ResourceColor) {
    Text(text)
      .fontSize(11)
      .fontColor(color)
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
      .backgroundColor(background)
      .borderRadius(4)
  }

  @Builder
  private ModelOption(profile: ModelProfile) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(profile.name)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.viewModel.selectedModelId === profile.id ? $r('app.color.text_title') : $r('app.color.text_secondary'))
            .layoutWeight(1)
          if (this.viewModel.loaded && this.viewModel.selectedModelId === profile.id) {
            this.CapabilityTag('已加载', $r('app.color.tag_green_text'), $r('app.color.tag_green_background'))
          }
          if (profile.source === 'imported') {
            this.CapabilityTag('导入', $r('app.color.tag_import_text'), $r('app.color.tag_green_background'))
          }
          this.CapabilityTag(
            profile.supportsImage ? '图像理解' : '对话',
            profile.supportsImage ? $r('app.color.tag_green_text') : $r('app.color.tag_blue_text'),
            profile.supportsImage ? $r('app.color.tag_green_background') : $r('app.color.tag_blue_background')
          )
        }
        .width('100%')

        Text(profile.description.trimEnd().replace(/。$/, ''))
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.viewModel.selectedModelId === profile.id ? $r('app.color.text_note') : $r('app.color.text_caption'))
          .width('100%')
          .padding({ right: 22 })
      }
      .width('100%')

      Image($r('app.media.model_drag_handle_icon'))
        .width(18)
        .height(18)
        .colorFilter(this.darkAppearance ?
          [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0] :
          [0.35, 0, 0, 0, 0, 0, 0.35, 0, 0, 0, 0, 0, 0.35, 0, 0, 0, 0, 0, 1, 0])
        .opacity(this.draggingModelId === profile.id ? 0.9 : 0.5)
        .onGestureJudgeBegin((gesture: GestureInfo, event: BaseGestureEvent) => {
          return gesture.type === GestureControl.GestureType.PAN_GESTURE &&
            event.source !== SourceType.Mouse && this.draggingModelId !== profile.id ?
            GestureJudgeResult.REJECT : GestureJudgeResult.CONTINUE
        })
        .gesture(
          GestureGroup(GestureMode.Parallel,
            LongPressGesture({ duration: 350 })
              .onAction(() => {
                this.beginModelDrag(profile)
              })
              .onActionEnd(() => {
                this.endModelDrag()
              })
              .onActionCancel(() => {
                this.cancelModelDrag()
              }),
            PanGesture({ direction: PanDirection.Vertical, distance: 1 })
              .onActionStart((event: GestureEvent) => {
                if (event.source === SourceType.Mouse) {
                  this.beginModelDrag(profile)
                }
              })
              .onActionUpdate((event: GestureEvent) => {
                this.updateModelDrag(event.offsetY)
              })
              .onActionEnd(() => {
                this.endModelDrag()
              })
              .onActionCancel(() => {
                this.cancelModelDrag()
              })
          )
        )
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.viewModel.selectedModelId === profile.id ? $r('app.color.selected_background') : $r('app.color.list_background'))
    .borderRadius(8)
    .shadow(this.draggingModelId === profile.id ? {
      radius: 16,
      color: '#00000066',
      offsetX: 0,
      offsetY: 8
    } : {
      radius: 0,
      color: '#00000000',
      offsetX: 0,
      offsetY: 0
    })
    .scale(this.draggingModelId === profile.id ? { x: 1.02, y: 1.02 } : { x: 1, y: 1 })
    .translate({ x: 0, y: this.modelCardOffset(profile.id) })
    .zIndex(this.draggingModelId === profile.id ? 10 : 0)
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      this.rememberModelCardFrame(profile.id, newValue)
    })
    .onClick(() => {
      if (!this.controlsEnabled() || this.draggingModelId.length > 0) {
        return
      }
      this.viewModel.switchModel(profile.id)
      this.syncGenerationSlidersFromViewModel()
      this.importedConfigExpanded = profile.source === 'imported'
    })
  }

  private selectModelCategory(type: CatalogModelType): void {
    this.cancelModelDrag()
    this.viewModel.updateModelPageCategory(type)
  }

  private swipeModelCategory(event: GestureEvent): void {
    const distance = Math.abs(event.offsetX)
    if (event.source === SourceType.Mouse || this.draggingModelId.length > 0 || this.specializedDragging ||
      distance < 48 || distance < Math.abs(event.offsetY) * 1.35) {
      return
    }
    const index = MODEL_TYPE_ORDER.indexOf(this.viewModel.modelPageCategory)
    const next = index + (event.offsetX < 0 ? 1 : -1)
    if (next >= 0 && next < MODEL_TYPE_ORDER.length) {
      this.selectModelCategory(MODEL_TYPE_ORDER[next])
    }
  }

  @Builder
  private ModelListCard() {
    Column({ space: 10 }) {
      Column({ space: 8 }) {
        Row() {
          Text('模型列表').fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          if (this.viewModel.modelPageCategory === 'chat') {
            Button('测速记录', { type: ButtonType.Normal })
              .fontSize(13).fontColor($r('app.color.link')).backgroundColor(Color.Transparent)
              .height(28).padding({ left: 8, right: 8 }).hoverEffect(HoverEffect.Auto)
              .onClick(() => this.onTrialHistory())
              .id('open-model-trial-history')
          }
        }.width('100%').height(28)
        ModelTypeSelector({
          selected: this.viewModel.modelPageCategory,
          showReranker: true,
          onChange: (type: ModelType): void => this.selectModelCategory(type)
        })
        .width('100%')
        Text(this.viewModel.modelPageCategory === 'decision' ?
          '加载后可点“进入决策”试用。在“API 服务”页开启服务后，可按调用说明从其他应用发起决策请求' :
          this.viewModel.modelPageCategory === 'embedding' ?
            '将文本转换为向量。在“API 服务”页开启服务后，可按调用说明从其他应用提交文本' :
          this.viewModel.modelPageCategory === 'rerank' ?
            '加载模型后，在“API 服务”页开启服务，并按调用说明提交查询和待排序文本' :
            '各类模型独立加载，切换分类不影响已加载模型')
          .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%')
      }.width('100%')
      if (this.viewModel.modelPageCategory === 'decision') {
        this.DecisionModelCard()
      } else if (this.viewModel.modelPageCategory === 'embedding') {
        EmbeddingModels({ viewModel: this.viewModel, renderVersion: this.renderVersion,
          onDragStateChange: (dragging: boolean) => this.setSpecializedDragging(dragging) })
      } else if (this.viewModel.modelPageCategory === 'rerank') {
        RerankerModels({ viewModel: this.viewModel, renderVersion: this.renderVersion,
          onDragStateChange: (dragging: boolean) => this.setSpecializedDragging(dragging) })
      } else {
        Column({ space: 8 }) {
          ForEach(this.visibleModelProfiles, (profile: ModelProfile) => {
            this.ModelOption(profile)
          }, (profile: ModelProfile) =>
            `${profile.id}-${profile.name}-${profile.shortName}-${profile.description}`)
        }
        .width('100%')
        .zIndex(this.draggingModelId.length > 0 ? 10 : 0)
        Divider()
          .color($r('app.color.divider'))
          .opacity(0.6)
        if (this.viewModel.thinkingSupported) {
          Row({ space: 12 }) {
            Text('深度思考')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.viewModel.thinkingEnabled })
              .height(22).margin(0).selectedColor($r('app.color.status_good'))
              .enabled(this.controlsEnabled())
              .onChange((enabled: boolean) => this.viewModel.setThinkingEnabled(enabled))
              .id('model-thinking-switch')
          }.width('100%')
        }
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text('启动应用时加载当前模型')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
              .width('100%')
            Text(this.viewModel.startupAutoLoadEnabled ?
              `当前自动加载模型：${this.viewModel.startupModelName()}` : '当前未设置自动加载模型')
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
          }
          .layoutWeight(1)
          Toggle({
            type: ToggleType.Switch,
            isOn: this.viewModel.startupAutoLoadEnabled &&
              this.viewModel.startupModelId === this.viewModel.selectedModelId
          })
            .height(22)
            .margin(0)
            .selectedColor($r('app.color.status_good'))
            .enabled(this.controlsEnabled())
            .onChange((enabled: boolean) => {
              this.viewModel.setStartupAutoLoad(enabled)
            })
        }
        .alignItems(VerticalAlign.Center)
        .width('100%')
        .margin({ bottom: 4 })
        ModelLoadRecordLine({ viewModel: this.viewModel, modelId: this.viewModel.selectedModelId, renderVersion: this.renderVersion })
        Button(this.viewModel.loaded ? '释放当前模型' :
          this.viewModel.contextWindowStatus === 'notInstalled' ? '下载模型' : '加载当前模型')
          .attributeModifier(new ActionButtonStyle(this.viewModel.loaded ? $r('app.color.button_secondary_background') : $r('app.color.button_primary_background'), this.viewModel.loaded ? $r('app.color.button_secondary_text') : $r('app.color.button_primary_text')))
          .enabled(this.controlsEnabled())
          .width('100%')
          .onClick(() => {
            if (this.viewModel.loaded) {
              this.viewModel.unloadModel()
              return
            }
              this.viewModel.loadModel()
            })
        if (this.viewModel.canDeleteModel(this.viewModel.selectedModelId)) {
          Button('删除当前模型')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_danger_background'), $r('app.color.button_danger_text')))
            .enabled(this.controlsEnabled())
            .width('100%')
            .onClick(() => {
              this.viewModel.requestDeleteModel(this.viewModel.selectedModelId)
            })
        }
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.card'))
    .borderRadius($r('app.float.card_radius'))
    .zIndex(this.draggingModelId.length > 0 ? 10 : 0)
    .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 16 })
      .onActionEnd((event: GestureEvent) => this.swipeModelCategory(event)))
  }

  @Builder
  private DecisionModelCard() {
    Column({ space: 10 }) {
      if (this.viewModel.decisionModels().length === 0) {
        Column({ space: 12 }) {
          Image($r('app.media.model_search_empty')).width(36).height(36)
            .fillColor($r('app.color.text_muted')).opacity(0.65).accessibilityLevel('no')
          Text('尚未安装决策模型').fontSize(13).fontColor($r('app.color.text_muted'))
          Button('前往模型广场')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
            .onClick(() => this.viewModel.openModelMarketDialog())
        }.width('100%').height(156).justifyContent(FlexAlign.Center)
      } else {
        SortableModelList({
          profiles: this.viewModel.decisionModels(), selectedId: this.viewModel.decisionSelectedId,
          loadedId: this.viewModel.loadedDecision()?.id ?? '', interactionEnabled: this.controlsEnabled(),
          onSelect: (id: string) => this.viewModel.selectDecisionModel(id),
          onMove: (id: string, index: number) => this.viewModel.moveSpecializedModel('decision', id, index),
          onDragStateChange: (dragging: boolean) => this.setSpecializedDragging(dragging)
        })
        ModelLoadRecordLine({ viewModel: this.viewModel, modelId: this.viewModel.decisionSelectedId, renderVersion: this.renderVersion })
        if (this.decisionReady || this.viewModel.loadedDecision()) {
          Button(this.viewModel.loadedDecision() ? '释放当前模型' : this.decisionStatus === '正在加载决策模型' ? '加载中…' : '加载当前模型')
            .attributeModifier(new ActionButtonStyle(this.viewModel.loadedDecision() ? $r('app.color.button_secondary_background') : $r('app.color.button_primary_background'),
              this.viewModel.loadedDecision() ? $r('app.color.button_secondary_text') : $r('app.color.button_primary_text')))
            .enabled(this.controlsEnabled())
            .width('100%')
            .onClick(() => {
              if (this.viewModel.loadedDecision()) this.viewModel.releaseDecisionModel()
              else this.viewModel.loadDecisionModel()
            })
        }
        if (this.viewModel.decisionSelectedId !== LAYA_MODEL_ID) {
          Button('删除当前模型')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_danger_background'), $r('app.color.button_danger_text')))
            .width('100%').enabled(this.controlsEnabled() && !this.viewModel.decisionImporting)
            .onClick(() => this.viewModel.requestDeleteDecisionModel())
        }
        Button(this.decisionReady ? '进入决策' : '下载模型')
          .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
          .width('100%')
          .onClick(() => {
            if (this.decisionReady) this.onDecisionTrial()
            else this.viewModel.openModelMarketDialog()
          })
      }
      if (this.viewModel.decisionMessage.length > 0) {
        Text(this.viewModel.decisionMessage).fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
      }
    }.width('100%')
  }

  @Builder
  private DecisionRuntimeCard() {
    Column({ space: 10 }) {
      Row() {
        Text('运行配置').fontSize(16).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title')).layoutWeight(1)
        Text((this.decisionRuntimeOverride ?? this.usesWideLayout) ? '收起 ▲' : '展开 ▼')
          .fontSize(12).fontColor($r('app.color.button_action_text'))
      }.width('100%').onClick(() => {
        this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
          this.decisionRuntimeOverride = !(this.decisionRuntimeOverride ?? this.usesWideLayout)
        })
      })
      if (!(this.decisionRuntimeOverride ?? this.usesWideLayout)) {
        Text(`设置模型判断时使用的线程数${this.viewModel.decisionRuntimeChanged() ? '，重新加载后生效' : ''}`)
          .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
      } else {
        Column({ space: 10 }) {
          Text(`推理线程：${this.viewModel.decisionThreads}`)
            .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          if (this.viewModel.threadMax > 1) {
            Slider({ value: this.viewModel.decisionThreads, min: 1, max: this.viewModel.threadMax, step: 1 })
              .attributeModifier(new ParameterSliderStyle())
              .enabled(this.controlsEnabled() && this.viewModel.decisionRuntimeState !== 'running' && this.viewModel.decisionRuntimeState !== 'loading' && this.viewModel.decisionRuntimeState !== 'releasing')
              .onChange((value: number) => { this.viewModel.decisionThreads = this.viewModel.clampInferenceThreads(value) })
          }
          if (this.viewModel.decisionRuntimeHint().length > 0) {
            Text(this.viewModel.decisionRuntimeHint())
              .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
          }
          if (this.viewModel.decisionRuntimeChanged()) {
            Button('重新加载')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
              .width('100%').enabled(this.controlsEnabled())
              .onClick(() => this.viewModel.reloadDecisionModel())
          }
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }.width('100%').padding(12).backgroundColor($r('app.color.inset')).borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private DecisionGuideCard() {
    Column({ space: 10 }) {
      this.SectionTitle('使用方式')
      Text('选择：从给定选项中选出一项')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Text('评分：按给定等级评估输入')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Text('是非判断：回答一个是或否的问题')
        .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Text('先加载决策模型，再进入决策界面填写输入和任务说明，或通过 API 调用。使用完毕可释放模型')
        .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(12)
    .backgroundColor($r('app.color.card')).borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private GenerationSliders() {
    Column({ space: 4 }) {
      Row() {
        Text('最大输出')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderMaxNewTokens} tokens`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderMaxNewTokens, min: 128, max: this.viewModel.maxGenerationTokens, step: 128 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderMaxNewTokens = Math.round(value)
          this.viewModel.updateMaxNewTokens(this.sliderMaxNewTokens, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('温度')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderTemperature}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderTemperature, min: 0, max: 2, step: 0.05 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderTemperature = Math.round(value * 100) / 100
          this.viewModel.updateTemperature(this.sliderTemperature, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('Top-P')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderTopP}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderTopP, min: 0.05, max: 1, step: 0.05 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderTopP = Math.round(value * 100) / 100
          this.viewModel.updateTopP(this.sliderTopP, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('Top K')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderTopK}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderTopK, min: 1, max: 128, step: 1 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderTopK = Math.round(value)
          this.viewModel.updateTopK(this.sliderTopK, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('重复惩罚')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderRepetitionPenalty}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderRepetitionPenalty, min: 1, max: 1.5, step: 0.05 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderRepetitionPenalty = Math.round(value * 100) / 100
          this.viewModel.updateRepetitionPenalty(this.sliderRepetitionPenalty, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('频率惩罚')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderFrequencyPenalty}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderFrequencyPenalty, min: 0, max: 1, step: 0.05 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderFrequencyPenalty = Math.round(value * 100) / 100
          this.viewModel.updateFrequencyPenalty(this.sliderFrequencyPenalty, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('存在惩罚')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(`${this.sliderPresencePenalty}`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderPresencePenalty, min: 0, max: 1, step: 0.05 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderPresencePenalty = Math.round(value * 100) / 100
          this.viewModel.updatePresencePenalty(this.sliderPresencePenalty, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')

    Column({ space: 4 }) {
      Row() {
        Text('惩罚窗口')
          .fontSize(12)
          .fontColor($r('app.color.text_muted'))
          .layoutWeight(1)
        Text(this.sliderPenaltyWindow === 0 ? '全部已记录 token' : `${this.sliderPenaltyWindow} tokens`)
          .fontSize(12)
          .fontColor($r('app.color.text_body'))
      }
      .width('100%')
      Slider({ value: this.sliderPenaltyWindow, min: 0, max: 2048, step: 64 })
        .attributeModifier(new ParameterSliderStyle())
        .enabled(this.controlsEnabled())
        .onChange((value: number, mode: SliderChangeMode) => {
          this.sliderPenaltyWindow = Math.round(value)
          this.viewModel.updatePenaltyWindow(this.sliderPenaltyWindow, false)
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.viewModel.settingFeedback('下次生成使用当前参数')
          }
        })
    }
    .width('100%')
  }

  @Builder
  private GenerationSettingsCard() {
    Column({ space: 10 }) {
      Row() {
        Text('生成参数')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
        Row({ space: 4 }) {
          Text(this.generationExpanded ? '收起 ▲' : '展开 ▼')
            .fontSize(12)
            .fontColor($r('app.color.button_action_text'))
        }
      }
      .width('100%')
      .onClick(() => {
        this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
          this.generationExpanded = !this.generationExpanded
        })
      })
      if (!this.generationExpanded) {
        Text() {
          Span('当前参数：Temp ')
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span(`${this.sliderTemperature}`)
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span('  |  Top-P ')
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span(`${this.sliderTopP}`)
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span('  |  Top-K ')
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span(`${this.sliderTopK}`)
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span('  |  RepPen ')
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
          Span(`${this.sliderRepetitionPenalty}`)
            .fontSize(11)
            .fontColor($r('app.color.text_model_hint'))
        }
        .width('100%')
      }
      if (this.generationExpanded) {
        Column({ space: 10 }) {
          Text('参数调整后用于下一次生成，无需重新加载模型').fontSize(11)
            .fontColor($r('app.color.text_model_hint')).width('100%')
          this.GenerationSliders()
          Button('恢复默认')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
            .enabled(this.controlsEnabled())
            .width('100%')
            .onClick(() => {
              this.resetGenerationSliders()
              this.viewModel.settingFeedback('已恢复默认参数，下次生成生效')
            })
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.inset'))
    .borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private RuntimeSettingsCard() {
    Column({ space: 10 }) {
      Row() {
        Text('运行配置')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
        Row({ space: 4 }) {
          Text((this.chatRuntimeOverride ?? this.usesWideLayout) ? '收起 ▲' : '展开 ▼')
            .fontSize(12)
            .fontColor($r('app.color.button_action_text'))
        }
      }
      .width('100%')
      .onClick(() => {
        this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
          this.chatRuntimeOverride = !(this.chatRuntimeOverride ?? this.usesWideLayout)
        })
      })
      if (!(this.chatRuntimeOverride ?? this.usesWideLayout)) {
        Text(`指定模型配置文件和推理线程数${this.viewModel.loaded && this.viewModel.runtimeConfigDirty ? '，重新加载后生效' : ''}`)
          .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
      } else {
        Column({ space: 10 }) {
          Column({ space: 4 }) {
            Text('配置文件路径')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.viewModel.modelPath, placeholder: '输入 config.json 的完整路径' })
              .attributeModifier(new InputFieldStyle())
              .onChange((value: string) => {
                this.viewModel.updateModelPath(value)
              })
              .enabled(this.controlsEnabled())
              .height(42)
              .fontSize(12)
              .width('100%')
          }
          .width('100%').id('chat-runtime-config-path')
          .onAreaChange(() => {
            if (!this.revealConfigField) return
            this.revealConfigField = false
            this.scrollToChatConfig()
          })
          Column({ space: 4 }) {
            Row() {
              Text('推理线程')
                .fontSize(12)
                .fontColor($r('app.color.text_muted'))
                .layoutWeight(1)
              Text(`${this.viewModel.threadNum}`)
                .fontSize(12)
                .fontColor($r('app.color.text_body'))
            }
            .width('100%')
            if (this.viewModel.threadMax > 1) {
              Slider({ value: this.viewModel.threadNum, min: 1, max: this.viewModel.threadMax, step: 1 })
                .attributeModifier(new ParameterSliderStyle())
                .enabled(this.controlsEnabled())
                .onChange((value: number) => this.viewModel.updateThreadNum(value))
            }
          }
          .width('100%')
          if (!this.viewModel.loaded || this.viewModel.runtimeConfigDirty) {
            Text(this.viewModel.threadConfigHint())
              .fontSize(11).fontColor($r('app.color.text_model_hint')).width('100%')
          }
          if (this.viewModel.loaded && this.viewModel.runtimeConfigDirty) {
            Button('重新加载')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
              .enabled(this.controlsEnabled())
              .width('100%')
              .onClick(() => {
                this.viewModel.applyRuntimeConfigAndLoad()
              })
          }
        }.width('100%').transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.inset'))
    .borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private ImportedModelConfigCard() {
    if (this.viewModel.currentModel().source === 'imported') {
      Column({ space: 10 }) {
        Row() {
          Text('导入模型配置')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title'))
            .layoutWeight(1)
          Row({ space: 4 }) {
            Text(this.importedConfigExpanded ? '收起 ▲' : '展开 ▼')
              .fontSize(12)
              .fontColor($r('app.color.button_action_text'))
          }
        }
        .width('100%')
        .onClick(() => {
          this.importedConfigExpanded = !this.importedConfigExpanded
        })
        Text('可修改已导入模型的名称、描述和系统提示词')
          .fontSize(11)
          .fontColor($r('app.color.text_model_hint'))
          .width('100%')
        if (this.importedConfigExpanded) {
          Column({ space: 4 }) {
            Text('模型名称')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.viewModel.importedModelNameInput, placeholder: '模型名称' })
              .attributeModifier(new InputFieldStyle())
              .onChange((value: string) => {
                this.viewModel.updateImportedModelName(value)
              })
              .enabled(this.controlsEnabled())
              .height(40)
              .fontSize(12)
              .width('100%')
          }
          .width('100%')

          Column({ space: 4 }) {
            Text('短名称')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.viewModel.importedModelShortNameInput, placeholder: '短名称' })
              .attributeModifier(new InputFieldStyle())
              .onChange((value: string) => {
                this.viewModel.updateImportedModelShortName(value)
              })
              .enabled(this.controlsEnabled())
              .height(40)
              .fontSize(12)
              .width('100%')
          }
          .width('100%')

          Column({ space: 4 }) {
            Text('模型描述')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.viewModel.importedModelDescriptionInput, placeholder: '模型描述' })
              .attributeModifier(new InputFieldStyle())
              .onChange((value: string) => {
                this.viewModel.updateImportedModelDescription(value)
              })
              .enabled(this.controlsEnabled())
              .height(40)
              .fontSize(12)
              .width('100%')
          }
          .width('100%')

          Column({ space: 4 }) {
            Text('系统提示词')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
              .width('100%')
            TextInput({ text: this.viewModel.importedModelSystemPromptInput, placeholder: '系统提示词' })
              .attributeModifier(new InputFieldStyle())
              .onChange((value: string) => {
                this.viewModel.updateImportedModelSystemPrompt(value)
              })
              .enabled(this.controlsEnabled())
              .height(44)
              .fontSize(12)
              .width('100%')
          }
          .width('100%')

          Button('保存配置')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
            .enabled(this.controlsEnabled())
            .width('100%')
            .onClick(() => {
              this.viewModel.saveImportedModelProfile().then((saved: boolean) => {
                if (saved) {
                  this.refreshModelProfiles()
                  this.showToast('模型配置已保存')
                }
              })
            })
        }
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.inset'))
      .borderRadius($r('app.float.card_radius'))
    }
  }

  private importFormatHint(): string {
    switch (this.viewModel.modelPageCategory) {
      case 'decision': return '支持 Laya FP16 模型包，以及符合 H2O-Lightning v1.4.2 决策格式的 MNN 包'
      case 'embedding': return '支持带 MNN 配置和配套分词器的文本编码器包，如模型广场中的 BGE 和 GTE'
      case 'rerank': return '仅支持已适配的 MNN 官方 Qwen3-Reranker 模型包（0.6B、4B、8B）'
      default: return '支持含对话配置、分词器和权重的 MNN 对话模型包，多模态模型还需配套视觉文件'
    }
  }

  private importMessage(): string {
    const vm = this.viewModel
    if (vm.modelPageCategory === 'embedding') return vm.embeddingMessage
    if (vm.modelPageCategory === 'decision') return vm.decisionMessage
    if (vm.modelPageCategory === 'rerank') return vm.rerankMessage
    return vm.modelImportMessage
  }

  @Builder
  private ModelManagementCard() {
    Column({ space: 8 }) {
      Column({ space: 2 }) {
        this.SectionTitle('模型管理')
        Text(this.importFormatHint())
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.text_muted'))
          .width('100%')
      }.width('100%').margin({ bottom: 2 })
      Button('选择文件夹导入')
        .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
        .enabled(this.controlsEnabled())
        .width('100%')
        .onClick(() => {
          this.viewModel.importSelectedCategory(true)
        })
      Button(this.viewModel.modelImporting ? '正在导入' : '选择压缩包导入')
        .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
        .enabled(this.controlsEnabled())
        .width('100%')
        .onClick(() => {
          this.viewModel.importSelectedCategory(false)
        })
      Button(this.viewModel.modelScanning ? '正在扫描...' : '扫描已推送目录')
        .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
        .enabled(this.controlsEnabled() && !this.viewModel.modelScanning)
        .width('100%')
        .onClick(() => {
          this.viewModel.importSelectedCategory(false, true)
        })
      if (this.importMessage().length > 0) {
        Text(this.importMessage())
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.importMessage().indexOf('失败') >= 0 ? $r('app.color.button_danger_text') : $r('app.color.text_muted'))
          .width('100%')
      }
      Text('导入会复制文件到 App，不修改原文件。电脑推送的目录仍可扫描注册')
        .fontSize(11)
        .lineHeight(16)
        .fontColor($r('app.color.text_model_hint'))
        .width('100%')
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.inset'))
    .borderRadius($r('app.float.card_radius'))
  }

  private scrollToChatConfig(): void {
    const context = this.getUIContext()
    const components = context.getComponentUtils()
    const field = components.getRectangleById('chat-runtime-config-path')
    const viewport = components.getRectangleById('models-scroll')
    const offset = this.scroller.currentOffset().yOffset
    this.scroller.scrollTo({
      xOffset: 0,
      yOffset: Math.max(0, offset + context.px2vp(field.windowOffset.y - viewport.windowOffset.y) - 12),
      animation: { duration: 200, curve: Curve.EaseOut }
    })
  }

  private checkChatConfig(): void {
    if (this.chatRuntimeOverride ?? this.usesWideLayout) {
      this.scrollToChatConfig()
      return
    }
    this.revealConfigField = true
    this.chatRuntimeOverride = true
  }

  @Builder
  private ContextCard() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        Text('上下文窗口')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .layoutWeight(1)
        if (this.viewModel.contextWindowTokens > 0) {
          Text() {
            Span(this.viewModel.contextWindowTokens.toLocaleString('en-US'))
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_title'))
            Span(' Token')
              .fontSize(12)
              .fontColor($r('app.color.text_muted'))
          }.id('model-context-window-value')
        } else {
          Text(this.viewModel.contextWindowStatus === 'reading' ? '读取中' :
            this.viewModel.contextWindowStatus === 'notInstalled' ? '未安装' : '无法读取配置')
            .fontSize(12).fontColor($r('app.color.text_muted')).id('model-context-window-status')
        }
      }.width('100%').height(28)
      Text('输入与预留输出均计入窗口长度')
        .id('model-context-window-hint')
        .fontSize(11).lineHeight(17).fontColor($r('app.color.text_model_hint')).width('100%')
      if (this.viewModel.contextWindowStatus === 'default' || this.viewModel.contextWindowStatus === 'notInstalled') {
        Text(this.viewModel.contextWindowStatus === 'default' ? '模型未声明窗口长度，当前采用应用默认上限' :
          '安装模型后显示窗口长度')
          .id('model-context-window-detail')
          .fontSize(11).lineHeight(17).fontColor($r('app.color.text_model_hint')).width('100%')
      } else if (this.viewModel.contextWindowStatus === 'unavailable') {
        Text() {
          Span('请核对')
          Span('配置文件路径')
            .fontColor($r('app.color.link_markdown'))
            .decoration({ type: TextDecorationType.Underline })
            .onClick(() => this.checkChatConfig())
          Span('是否正确，并确认文件存在')
        }.id('model-context-window-detail')
          .fontSize(11).lineHeight(17).fontColor($r('app.color.text_model_hint')).width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor($r('app.color.inset'))
    .borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private ModelSummaryMetric(label: string, value: string, color: ResourceColor) {
    Column({ space: 3 }) {
      Text(label).fontSize(11).fontColor($r('app.color.text_stat_label')).width('100%')
      Text(value).fontSize(16).fontWeight(FontWeight.Medium).fontColor(color)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }

  @Builder
  private LocalBenchmarkResults(result: LocalBenchmarkResult) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('上次测速').fontSize(12).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(benchmarkDate(result.completedAt)).fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
        this.CapabilityTag(`${result.threads} 线程`, $r('app.color.text_secondary'), $r('app.color.control_track'))
      }.width('100%')
      Row({ space: 12 }) {
        this.ModelSummaryMetric('首字时延', result.ttftMethod === CLIENT_TTFT_METHOD ?
          benchmarkTime(result.runs.map(run => run.firstOutputMs)) : '—',
          $r('app.color.text_title'))
        this.ModelSummaryMetric('解码速度', benchmarkRate(result), $r('app.color.text_title'))
        this.ModelSummaryMetric('应用内存峰值', benchmarkMemory(result), $r('app.color.text_title'))
      }.width('100%').alignItems(VerticalAlign.Top)
    }.width('100%')
  }

  @Builder
  private LocalBenchmarkSection() {
    Column({ space: 10 }) {
      Divider().color($r('app.color.divider')).opacity(0.6)
      Row({ space: 12 }) {
        Column({ space: 3 }) {
          Text(this.viewModel.localBenchmarkMessage ||
            `固定提示词，预热 1 次，测速 ${LOCAL_BENCHMARK_RUNS} 次`)
            .fontSize(11).lineHeight(15).height(15).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.viewModel.localBenchmarkMessage.length > 0 ?
              $r('app.color.text_secondary') : $r('app.color.text_muted')).width('100%')
            .id('model-trial-status')
          Text(`每次最多生成 ${LOCAL_BENCHMARK_OUTPUT_LIMIT} 个 Token`)
            .fontSize(11).lineHeight(15).height(15).maxLines(1)
            .fontColor($r('app.color.text_muted')).width('100%')
        }.layoutWeight(1)
        if (this.viewModel.localBenchmarkRunning) {
          Button('停止测速', { type: ButtonType.Normal }).attributeModifier(new CompactActionStyle())
            .onClick(() => this.viewModel.stopLocalBenchmark())
        } else {
          Button(this.viewModel.localBenchmarkResult === undefined ? '开始测速' : '再次测速', { type: ButtonType.Normal })
            .attributeModifier(new CompactActionStyle())
            .enabled(this.viewModel.canReleaseLoadedModels())
            .onClick(() => { this.viewModel.startLocalBenchmark() })
        }
      }.width('100%')
      if (this.viewModel.localBenchmarkResult !== undefined &&
        this.viewModel.localBenchmarkResult.runs.length === LOCAL_BENCHMARK_RUNS) {
        ForEach([this.viewModel.localBenchmarkResult], (result: LocalBenchmarkResult) => {
          this.LocalBenchmarkResults(result)
        }, (result: LocalBenchmarkResult) => String(result.completedAt))
      }
    }
    .width('100%')
    .clip(true)
    .transition(TransitionEffect.OPACITY.animation({ duration: 220, curve: Curve.EaseInOut }))
  }

  @Builder
  private LoadedModelsCard() {
    Column({ space: 12 }) {
      this.SectionTitle('当前已加载')
      ForEach(this.viewModel.loadedModelEntries(), (entry: LoadedModelEntry, index: number) => {
        Column({ space: 10 }) {
          if (index > 0) Divider().color($r('app.color.divider')).opacity(0.6)
          Row({ space: 10 }) {
            Column({ space: 4 }) {
              Text(entry.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_body'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE }).width('100%')
              this.CapabilityTag(entry.category, $r('app.color.tag_blue_text'), $r('app.color.tag_blue_background'))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (entry.type === 'chat' && this.viewModel.modelPageCategory === 'chat') {
              Button(this.viewModel.showLocalBenchmark() ? '收起测速' : '推理测速', { type: ButtonType.Normal })
                .attributeModifier(new CompactActionStyle())
                .enabled(!this.viewModel.localBenchmarkRunning)
                .onClick(() => {
                  this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
                    this.viewModel.toggleLocalBenchmark()
                  })
                })
            }
            Button('释放模型', { type: ButtonType.Normal })
              .attributeModifier(new CompactActionStyle())
              .enabled(this.viewModel.canReleaseLoadedModels())
              .onClick(() => { this.viewModel.releaseLoadedModel(entry.type) })
          }.width('100%')
          if (entry.type === 'chat' && this.viewModel.showLocalBenchmark()) {
            this.LocalBenchmarkSection()
          }
        }.width('100%').clip(true)
      }, (entry: LoadedModelEntry) => `${entry.type}-${entry.name}`)
      Divider().color($r('app.color.divider')).opacity(0.6)
      Row({ space: 12 }) {
        Column({ space: 3 }) {
          Text('应用内存').fontSize(11).fontColor($r('app.color.text_stat_label')).width('100%')
          Text(this.resourceStats.appRss).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Column({ space: 3 }) {
          Text('系统可用内存').fontSize(11).fontColor($r('app.color.text_stat_label')).width('100%')
          Text(this.resourceStats.systemMemAvailable.split(' 可用')[0]).fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor(colorForAvailableMemory(this.resourceStats.systemMemAvailable, $r('app.color.text_title')))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%')
    }.width('100%').padding(12).backgroundColor($r('app.color.card')).borderRadius($r('app.float.card_radius'))
  }

  build() {
    Scroll(this.scroller) {
      Flex({ direction: this.usesWideLayout ? FlexDirection.Row : FlexDirection.Column }) {
        Column({ space: 12 }) {
          this.ModelListCard()
        }
        .width(this.usesWideLayout ? Math.max(320, Math.min(420, this.contentWidth * 0.4)) : this.contentWidth)
        .flexShrink(0)
        .zIndex(this.draggingModelId.length > 0 ? 10 : 0)
        .margin({ right: this.usesWideLayout ? 16 : 0, bottom: this.usesWideLayout ? 0 : 12 })
        Column({ space: 12 }) {
          if (this.viewModel.loadedModelEntries().length > 0) { this.LoadedModelsCard() }
          if (this.viewModel.modelPageCategory === 'chat') {
            this.ContextCard()
            this.GenerationSettingsCard()
            this.RuntimeSettingsCard()
            this.ImportedModelConfigCard()
          } else if (this.viewModel.modelPageCategory === 'embedding') {
            Column() {
              EmbeddingModels({
                viewModel: this.viewModel, renderVersion: this.renderVersion, settings: true,
                runtimeExpanded: this.embeddingRuntimeOverride ?? (this.usesWideLayout || this.viewModel.embeddingProfiles.length > 0),
                onRuntimeExpandedChange: (expanded: boolean): void => { this.embeddingRuntimeOverride = expanded }
              })
            }.width('100%').padding(12).backgroundColor($r('app.color.inset')).borderRadius($r('app.float.card_radius'))
          } else if (this.viewModel.modelPageCategory === 'rerank') {
            Column() {
              RerankerModels({
                viewModel: this.viewModel, renderVersion: this.renderVersion, settings: true,
                runtimeExpanded: this.rerankRuntimeOverride ?? (this.usesWideLayout || this.viewModel.rerankProfiles.length > 0),
                onRuntimeExpandedChange: (expanded: boolean): void => { this.rerankRuntimeOverride = expanded }
              })
            }.width('100%').padding(12).backgroundColor($r('app.color.inset')).borderRadius($r('app.float.card_radius'))
          } else {
            this.DecisionRuntimeCard()
            this.DecisionGuideCard()
          }
          this.ModelManagementCard()
        }
        .width(this.usesWideLayout ?
          this.contentWidth - Math.max(320, Math.min(420, this.contentWidth * 0.4)) - 16 : this.contentWidth)
        .flexShrink(0)
      }
      .width('100%')
      .padding({ bottom: $r('app.float.page_scroll_bottom_padding') })
      .margin({ bottom: this.viewModel.modelDownloadTaskActive || this.viewModel.modelDownloadCompleted ?
        Math.max(this.bottomOverlayInset, this.downloadOverlayInset + DOWNLOAD_TASK_BUTTON_SIZE +
          DOWNLOAD_TASK_BUTTON_MARGIN) : this.bottomOverlayInset })
    }
    .width('100%')
    .height('100%')
    .id('models-scroll')
    .onAreaChange((oldArea: Area, newArea: Area) => {
      if (oldArea.width !== newArea.width || oldArea.height !== newArea.height) {
        this.cancelModelDrag()
      }
      this.contentWidth = Number(newArea.width)
      this.usesWideLayout = this.contentWidth >= WIDE_MODEL_PAGE_WIDTH
    })
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .onWillScroll((_xOffset: number, yOffset: number, _scrollState: ScrollState, source: ScrollSource) => {
      if (source !== ScrollSource.EDGE_EFFECT) this.onContentScroll(yOffset)
    })
    .edgeEffect(EdgeEffect.Spring)
    .enableScrollInteraction(this.draggingModelId.length <= 0 && !this.specializedDragging)
    .expandSafeArea([SafeAreaType.SYSTEM], this.extendBottom ? [SafeAreaEdge.BOTTOM] : [])
  }
}
