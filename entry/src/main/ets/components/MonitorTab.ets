import { ChatViewModel, MonitorModelState } from '../state/ChatViewModel'
import { EMPTY_RUNTIME_STATS, EMPTY_STORAGE_STATS, RuntimeStats, StorageStats } from '../models/RuntimeStats'
import { RuntimeStatsService } from '../services/RuntimeStatsService'
import {
  colorForAppCpu,
  colorForAvailableMemory,
  colorForMemoryUsage,
  colorForSystemCpu,
  colorForTemperature
} from '../utils/runtimeStatColors'

@Component
struct MonitorStatItem {
  @Prop label: string
  @Prop value: string
  @Prop valueLines: number = 1
  @Prop itemWeight: number = 1
  @Prop valueColor: ResourceColor = $r('app.color.text_body')

  build() {
    Column({ space: 3 }) {
      Text(this.value)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.valueColor)
        .maxLines(this.valueLines)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.label)
        .fontSize(11)
        .fontColor($r('app.color.text_stat_label'))
    }
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .backgroundColor($r('app.color.inset'))
    .borderRadius($r('app.float.card_radius'))
    .width(this.itemWeight === 0 ? '100%' : undefined)
    .layoutWeight(this.itemWeight)
  }
}

@Component
export struct MonitorTab {
  private scroller: Scroller = new Scroller()
  onContentScroll: (yOffset: number) => void = (_yOffset: number) => {}
  @Prop extendBottom: boolean = false
  @Prop bottomOverlayInset: number = 0
  @Prop renderVersion: number = 0
  @ObjectLink viewModel: ChatViewModel
  @Prop @Watch('onActiveChanged') active: boolean = false
  @State stats: RuntimeStats = EMPTY_RUNTIME_STATS
  @State storageStats: StorageStats = EMPTY_STORAGE_STATS
  @State viewportHeight: number = 0
  @Prop contentWidth: number = 0
  private statsTimer: number = -1
  private runtimeStatsReading: boolean = false
  private statsGeneration: number = 0
  private storageStatsReading: boolean = false
  private statsService: RuntimeStatsService = new RuntimeStatsService()

  aboutToAppear(): void {
    this.onActiveChanged()
  }

  private onActiveChanged(): void {
    if (!this.active) {
      this.stopTimer()
      return
    }
    this.storageStats = this.viewModel.storageStatsForCurrentModel()
    this.refreshStats()
    this.startTimer()
  }

  aboutToDisappear(): void {
    this.stopTimer()
  }

  private refreshStats(): void {
    if (!this.runtimeStatsReading) {
      this.runtimeStatsReading = true
      const generation = this.statsGeneration
      this.statsService.readStatsAsync().then((stats: RuntimeStats) => {
        if (this.active && generation === this.statsGeneration) this.stats = stats
      }).finally(() => { this.runtimeStatsReading = false })
    }
    if (this.storageStatsReading) {
      return
    }
    this.storageStatsReading = true
    const modelConfig = this.viewModel.modelPath
    this.viewModel.readStorageStatsForCurrentModel().then((storageStats: StorageStats) => {
      this.viewModel.cacheStorageStats(modelConfig, storageStats)
      if (modelConfig === this.viewModel.modelPath) {
        this.storageStats = storageStats
      }
    }).catch((_err: Error) => {
      this.storageStats = this.viewModel.storageStatsForCurrentModel()
    }).finally(() => {
      this.storageStatsReading = false
    })
  }

  private startTimer(): void {
    if (this.statsTimer >= 0) {
      return
    }
    this.statsTimer = setInterval(() => {
      this.refreshStats()
    }, 2000)
  }

  private stopTimer(): void {
    this.statsGeneration++
    if (this.statsTimer < 0) {
      return
    }
    clearInterval(this.statsTimer)
    this.statsTimer = -1
  }

  private cardWidth(): number {
    return this.contentWidth >= 720 ? (this.contentWidth - 16) / 2 : this.contentWidth
  }

  @Builder
  private ModelStatusItems(entry: MonitorModelState, weight: number) {
    MonitorStatItem({
      label: entry.label,
      value: entry.name,
      valueLines: 2,
      itemWeight: weight
    })
    MonitorStatItem({
      label: '状态',
      value: entry.status,
      itemWeight: weight,
      valueColor: entry.status === '就绪' ? $r('app.color.status_good') :
        entry.status === '未加载' ? $r('app.color.text_muted') :
        entry.status === '加载中' ? $r('app.color.status_loading') : $r('app.color.status_warning')
    })
  }

  @Builder
  private SectionTitle(title: string) {
    Text(title)
      .fontSize(16)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.text_title'))
      .width('100%')
  }


  build() {
    Scroll(this.scroller) {
      Column({ space: 10 }) {
        // Intro
        Column({ space: 4 }) {
          Text('实时查看设备与模型运行状态，每两秒自动刷新')
            .width('100%')
            .lineHeight(18)
            .padding({ left: 7 })
            .fontSize(12)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        .padding({ left: 4, bottom: 4 })

        Flex({ wrap: FlexWrap.Wrap, alignContent: FlexAlign.Start }) {
          // Model state
          Column({ space: 6 }) {
            this.SectionTitle('模型状态')
            ForEach(this.viewModel.monitorModelStates(this.renderVersion), (entry: MonitorModelState) => {
              if (this.contentWidth >= 720 && this.viewModel.monitorModelStates(this.renderVersion).length === 1) {
                this.ModelStatusItems(entry, 0)
              } else {
                Row({ space: 8 }) {
                  this.ModelStatusItems(entry, 1)
                }.width('100%').alignItems(VerticalAlign.Top)
              }
            }, (entry: MonitorModelState) => JSON.stringify(entry))
          }
          .width(this.cardWidth())
          .margin({ right: this.contentWidth >= 720 ? 16 : 0, bottom: 10 })
          .padding(10)
          .backgroundColor($r('app.color.card'))
          .borderRadius($r('app.float.card_radius'))

          // CPU
          Column({ space: 6 }) {
            this.SectionTitle('CPU')
            Row({ space: 8 }) {
              MonitorStatItem({
                label: '应用 CPU',
                value: this.stats.appCpu,
                itemWeight: 1,
                valueColor: colorForAppCpu(this.stats.appCpu)
              })
              MonitorStatItem({
                label: '系统 CPU',
                value: this.stats.systemCpu,
                itemWeight: 1,
                valueColor: colorForSystemCpu(this.stats.systemCpu)
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            Row({ space: 8 }) {
              MonitorStatItem({ label: '线程数', value: this.stats.threadCount, itemWeight: 1 })
              MonitorStatItem({
                label: '电池温度',
                value: this.stats.socTemp,
                itemWeight: 1,
                valueColor: colorForTemperature(this.stats.socTemp)
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }
          .width(this.cardWidth())
          .margin({ bottom: 10 })
          .padding(10)
          .backgroundColor($r('app.color.card'))
          .borderRadius($r('app.float.card_radius'))

          // App memory
          Column({ space: 6 }) {
            this.SectionTitle('应用内存')
            Row({ space: 8 }) {
              MonitorStatItem({
                label: '常驻内存',
                value: this.stats.appRss,
                itemWeight: 1,
                valueColor: colorForMemoryUsage(this.stats.appRss)
              })
              MonitorStatItem({
                label: '原生堆占用',
                value: this.stats.nativeHeapAllocated,
                itemWeight: 1,
                valueColor: colorForMemoryUsage(this.stats.nativeHeapAllocated)
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }
          .width(this.cardWidth())
          .margin({ right: this.contentWidth >= 720 ? 16 : 0, bottom: 10 })
          .padding(10)
          .backgroundColor($r('app.color.card'))
          .borderRadius($r('app.float.card_radius'))

          // System memory
          Column({ space: 6 }) {
            this.SectionTitle('系统内存')
            Row({ space: 8 }) {
              MonitorStatItem({ label: '总内存', value: this.stats.systemMemTotal, itemWeight: 1 })
              MonitorStatItem({
                label: '可用',
                value: this.stats.systemMemAvailable,
                itemWeight: 1,
                valueColor: colorForAvailableMemory(this.stats.systemMemAvailable)
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }
          .width(this.cardWidth())
          .margin({ bottom: 10 })
          .padding(10)
          .backgroundColor($r('app.color.card'))
          .borderRadius($r('app.float.card_radius'))

          // App storage
          Column({ space: 6 }) {
            this.SectionTitle('存储占用')
            Row({ space: 8 }) {
              MonitorStatItem({ label: '应用总占用', value: this.storageStats.appFiles, itemWeight: 1 })
              MonitorStatItem({ label: '所选对话模型', value: this.storageStats.currentModel, itemWeight: 1 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }
          .width(this.cardWidth())
          .margin({ right: this.contentWidth >= 720 ? 16 : 0 })
          .padding(10)
          .backgroundColor($r('app.color.card'))
          .borderRadius($r('app.float.card_radius'))

        }
        .width('100%')
        .flexShrink(0)

        if (this.contentWidth >= 720) {
          Blank()
            .layoutWeight(1)
        }

        Text(this.viewModel.appVersion.length > 0 ? `Turbo AI Lab v${this.viewModel.appVersion}` : 'Turbo AI Lab')
          .width('100%')
          .textAlign(TextAlign.Center)
          .fontSize(11)
          .fontColor($r('app.color.text_version'))
      }
      .width('100%')
      .constraintSize({ minHeight: Math.max(1, this.viewportHeight) })
      .padding({ bottom: $r('app.float.page_scroll_bottom_padding') })
      .margin({ bottom: this.bottomOverlayInset })
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const height = Number(newArea.height)
      if (height > 0 && height !== this.viewportHeight) {
        this.viewportHeight = height
      }
    })
    .scrollBar(BarState.Off)
    .onWillScroll((_xOffset: number, yOffset: number, _scrollState: ScrollState, source: ScrollSource) => {
      if (source === ScrollSource.DRAG || source === ScrollSource.FLING || source === ScrollSource.OTHER_USER_INPUT) {
        this.onContentScroll(yOffset)
      }
    })
    .edgeEffect(EdgeEffect.Spring)
    .expandSafeArea([SafeAreaType.SYSTEM], this.extendBottom ? [SafeAreaEdge.BOTTOM] : [])
  }
}
