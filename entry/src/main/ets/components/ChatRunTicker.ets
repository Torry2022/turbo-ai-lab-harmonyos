import { ChatViewModel } from '../state/ChatViewModel'
import { EMPTY_RUNTIME_STATS, RuntimeStats } from '../models/RuntimeStats'
import { RuntimeStatsService } from '../services/RuntimeStatsService'
import { colorForAppCpu, colorForMemoryUsage, colorForTemperature } from '../utils/runtimeStatColors'

@Component
export struct ChatRunTicker {
  @ObjectLink viewModel: ChatViewModel
  @Prop topSpacing: number = 6
  @Prop compact: boolean = false
  @Prop @Watch('onActiveChanged') active: boolean = true
  @State private stats: RuntimeStats = EMPTY_RUNTIME_STATS
  private statsTimer: number = -1
  private statsReading: boolean = false
  private statsGeneration: number = 0
  private statsService: RuntimeStatsService = new RuntimeStatsService()

  aboutToAppear(): void {
    this.onActiveChanged()
  }

  private onActiveChanged(): void {
    if (this.active) {
      this.refreshStats()
      this.startTimer()
    } else {
      this.stopTimer()
    }
  }

  aboutToDisappear(): void {
    this.stopTimer()
  }

  private refreshStats(): void {
    if (this.statsReading) return
    this.statsReading = true
    const generation = this.statsGeneration
    this.statsService.readStatsAsync().then((stats: RuntimeStats) => {
      if (this.active && generation === this.statsGeneration) this.stats = stats
    }).finally(() => { this.statsReading = false })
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

  build() {
    Row() {
      Text('应用 CPU ')
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
        .maxLines(1)
      Text(this.stats.appCpu)
        .fontSize(11)
        .fontColor(colorForAppCpu(this.stats.appCpu))
        .maxLines(1)
      Text('应用内存 ')
        .margin({ left: 10 })
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
        .maxLines(1)
      Text(this.stats.appRss)
        .fontSize(11)
        .fontColor(colorForMemoryUsage(this.stats.appRss))
        .maxLines(1)
      Text('电池温度 ')
        .margin({ left: 10 })
        .fontSize(11)
        .fontColor($r('app.color.text_muted'))
        .maxLines(1)
      Text(this.stats.socTemp)
        .fontSize(11)
        .fontColor(colorForTemperature(this.stats.socTemp))
        .maxLines(1)
    }
    .width('100%')
    .height(20)
    .padding({ left: 8, right: 8 })
    .margin({ top: this.topSpacing })
    .backgroundColor(this.compact ? $r('app.color.ticker_compact') : $r('app.color.ticker_background'))
    .justifyContent(FlexAlign.Center)
  }
}
