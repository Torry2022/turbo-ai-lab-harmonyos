import {
  benchmarkDate, benchmarkMedian, benchmarkMemory, benchmarkRate, benchmarkTime, benchmarkTokens, compareTrialMetric,
  LocalBenchmarkRecord, LocalBenchmarkResult, TrialComparison
} from '../services/LocalModelBenchmark'
import { ChatViewModel } from '../state/ChatViewModel'
import { CLIENT_TTFT_METHOD } from '../utils/clientTtft'
import { ActionButtonStyle } from './ButtonStyles'
import { dialogFade, dialogScale, largeDialogHeight } from './DialogMotion'

type TrialHistoryView = 'list' | 'select' | 'detail' | 'compare'

function sideColor(side: number): ResourceColor {
  return side === 2 ? $r('app.color.trial_side_b_text') : $r('app.color.tag_blue_text')
}

@Component
struct TrialSideTag {
  @Prop side: number = 0
  @Prop threads: number = 0

  build() {
    Row({ space: 5 }) {
      if (this.side > 0) {
        Text(this.side === 1 ? 'A' : 'B').fontSize(11).fontWeight(FontWeight.Bold).fontColor(sideColor(this.side))
      }
      if (this.threads > 0) {
        Text(`${this.threads} 线程`).fontSize(11).fontColor($r('app.color.text_secondary'))
      }
    }.padding({ left: 7, right: 7, top: 3, bottom: 3 }).borderRadius(4)
      .backgroundColor(this.side === 1 ? $r('app.color.tag_blue_background') :
        this.side === 2 ? $r('app.color.trial_side_b_background') : $r('app.color.thinking_background'))
  }
}


@Component
export struct ModelTrialHistoryDialog {
  @ObjectLink viewModel: ChatViewModel
  @Prop availableWidth: number = 360
  @Prop availableHeight: number = 640
  onClose: () => void = () => {}
  @State private view: TrialHistoryView = 'list'
  @State private modelFilterId: string = ''
  @State private inspectedRecord: LocalBenchmarkRecord | undefined = undefined
  @State private selection: (LocalBenchmarkRecord | undefined)[] = [undefined, undefined]
  private scroller: Scroller = new Scroller()

  private changeView(view: TrialHistoryView): void {
    if (this.view === 'detail' || this.view === 'compare' || view === 'detail' || view === 'compare') {
      this.scroller.scrollEdge(Edge.Top)
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => { this.view = view })
  }

  private returnToRecords(): void {
    this.changeView(this.view === 'compare' ? 'select' : 'list')
  }

  private selectedSide(id: string): number {
    return this.selection[0]?.id === id ? 1 : this.selection[1]?.id === id ? 2 : 0
  }

  private trialModels(records: LocalBenchmarkRecord[]): Map<string, string> {
    const models = new Map<string, string>()
    for (const record of records) {
      if (!models.has(record.modelId)) models.set(record.modelId, record.modelName ?? record.modelId)
    }
    return models
  }

  private modelFilterMenu(records: LocalBenchmarkRecord[]): MenuElement[] {
    const items: MenuElement[] = [{ value: '全部模型', action: () => this.filterByModel('') }]
    this.trialModels(records).forEach((name: string, id: string) => {
      items.push({ value: name, action: () => this.filterByModel(id) })
    })
    return items
  }

  private modelFilterLabel(records: LocalBenchmarkRecord[], modelId: string): string {
    return this.trialModels(records).get(modelId) ?? '全部模型'
  }

  private filterByModel(modelId: string): void {
    if (this.modelFilterId === modelId) return
    this.modelFilterId = modelId
    this.scroller.scrollEdge(Edge.Top)
  }

  private visibleRecords(records: LocalBenchmarkRecord[], modelId: string): LocalBenchmarkRecord[] {
    return modelId.length === 0 ? records : records.filter((record: LocalBenchmarkRecord) => record.modelId === modelId)
  }

  private chooseRecord(record: LocalBenchmarkRecord): void {
    if (this.view === 'list') {
      this.inspectedRecord = record
      this.changeView('detail')
      return
    }
    const side = this.selectedSide(record.id)
    if (side === 1) {
      this.selection = [undefined, this.selection[1]]
    } else if (side === 2) {
      this.selection = [this.selection[0], undefined]
    } else if (this.selection[0] === undefined) {
      this.selection = [record, this.selection[1]]
    } else if (this.selection[1] === undefined) {
      this.selection = [this.selection[0], record]
    }
  }

  @Builder
  private HistoryAction(title: string, action: () => void) {
    Button(title, { type: ButtonType.Normal }).fontSize(13).fontColor($r('app.color.link'))
      .height(36).padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent)
      .onClick(() => action())
  }

  @Builder
  private ModelFilter() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(this.modelFilterLabel(this.viewModel.modelTrialHistory, this.modelFilterId))
            .fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor($r('app.color.text_body')).constraintSize({ maxWidth: 210 })
          Text('▾').fontSize(12).fontColor($r('app.color.text_muted'))
        }
      }.height(32).padding({ left: 10, right: 10 }).borderRadius($r('app.float.button_radius'))
        .backgroundColor($r('app.color.button_secondary_background'))
        .accessibilityText(`按模型筛选，当前为${this.modelFilterLabel(this.viewModel.modelTrialHistory, this.modelFilterId)}`)
        .id('model-trial-filter')
        .bindMenu(this.modelFilterMenu(this.viewModel.modelTrialHistory))
    }.width('100%').padding({ left: 10 })
  }

  @Builder
  private HistoryRow(record: LocalBenchmarkRecord) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Column({ space: 4 }) {
          Text(record.modelName ?? record.modelId).fontSize(14).fontWeight(FontWeight.Medium)
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor($r('app.color.text_title'))
          Text(benchmarkDate(record.result.completedAt)).fontSize(12).width('100%')
            .fontColor($r('app.color.text_muted'))
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        TrialSideTag({ side: this.view === 'select' ? this.selectedSide(record.id) : 0, threads: record.result.threads })
        Stack({ alignContent: Alignment.Center }) {
          if (this.view === 'select') {
            Checkbox({ name: record.id }).select(this.selectedSide(record.id) > 0)
              .width(18).height(18).hitTestBehavior(HitTestMode.None).transition(dialogFade())
          } else {
            Text('›').fontSize(20).fontColor($r('app.color.text_muted'))
              .accessibilityLevel('no').transition(dialogFade())
          }
        }.width(18).height(24).hitTestBehavior(HitTestMode.None)
      }.width('100%')
    }.width('100%').borderRadius(8)
      .padding({ left: 10, right: 10, top: 11, bottom: 11 })
      .backgroundColor(Color.Transparent)
      .enabled(this.view !== 'select' || this.selectedSide(record.id) > 0 ||
        this.selection[0] === undefined || this.selection[1] === undefined)
      .accessibilityText(`${record.modelName ?? record.modelId} ${benchmarkDate(record.result.completedAt)}`)
      .id(record.id)
      .onClick(() => this.chooseRecord(record))
  }

  @Builder
  private RecordHeading(record: LocalBenchmarkRecord) {
    Column({ space: 4 }) {
      Text(record.modelName ?? record.modelId).fontSize(15).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title')).width('100%')
      Text(benchmarkDate(record.result.completedAt)).fontSize(11).fontColor($r('app.color.text_muted'))
      if (record.revision !== undefined) {
        Text(`版本 ${record.revision.slice(0, 12)}`).fontSize(11).fontColor($r('app.color.text_muted'))
          .accessibilityDescription(record.revision)
      }
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }

  @Builder
  private SummaryValue(label: string, value: string, size: number) {
    Column({ space: 4 }) {
      Text(label).fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
      Text(value).fontSize(size).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_title')).width('100%')
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  private longestDuration(result: LocalBenchmarkResult): number {
    return Math.max(1, ...result.runs.map(run => Math.max(
      result.ttftMethod === CLIENT_TTFT_METHOD ? run.firstOutputMs : 0, run.prefillMs, run.decodeMs, run.requestTotalMs ?? 0)))
  }

  @Builder
  private DurationBar(duration: number, scale: number, index: number) {
    Row({ space: 8 }) {
      Text(String(index + 1)).fontSize(11).fontColor($r('app.color.text_muted'))
        .width(14).accessibilityText(`第 ${index + 1} 轮`)
      Stack({ alignContent: Alignment.Start }) {
        Row().height(5).width('100%').backgroundColor($r('app.color.divider')).borderRadius(3)
        Row().height(5).width(`${duration * 100 / scale}%`)
          .backgroundColor($r('app.color.text_muted')).borderRadius(3)
      }.height(8).layoutWeight(1).accessibilityLevel('no')
      Text(duration.toFixed(0)).fontSize(12).fontColor($r('app.color.text_title'))
        .width(46).textAlign(TextAlign.End)
    }.width('100%').height(18)
  }

  @Builder
  private DurationGroup(label: string, durations: number[], scale: number) {
    Column({ space: 3 }) {
      Row() {
        Text(label).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_body')).layoutWeight(1)
        Text(`中位数 ${benchmarkMedian(durations).toFixed(0)}`).fontSize(11)
          .fontColor($r('app.color.text_muted'))
      }.width('100%').padding({ bottom: 2 })
      ForEach(durations, (duration: number, index: number) => {
        this.DurationBar(duration, scale, index)
      }, (_duration: number, index: number) => String(index))
    }.width('100%')
  }

  @Builder
  private SecondaryResult(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1)
      Text(value).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_title'))
    }.width('100%')
  }

  @Builder
  private SingleResult(record: LocalBenchmarkRecord, result: LocalBenchmarkResult) {
    Column({ space: 16 }) {
      Row() { this.RecordHeading(record) }.width('100%')
      Row({ space: 14 }) {
        this.SummaryValue('解码速度', benchmarkRate(result), 23)
        Divider().vertical(true).height(44).color($r('app.color.divider'))
        Column({ space: 9 }) {
          if (result.ttftMethod === CLIENT_TTFT_METHOD) {
            this.SecondaryResult('首字时延', benchmarkTime(result.runs.map(run => run.firstOutputMs)))
          }
          this.SecondaryResult('应用内存峰值', benchmarkMemory(result))
        }.layoutWeight(1.22)
      }.width('100%').padding(14).alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.list_background')).borderRadius($r('app.float.card_radius'))
      Column({ space: 10 }) {
        Row() {
          Text('三轮耗时').fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          Text('耗时单位为 ms').fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%')
        if (result.ttftMethod === CLIENT_TTFT_METHOD) {
          this.DurationGroup('首字时延', result.runs.map(run => run.firstOutputMs), this.longestDuration(result))
        }
        if (result.runs.every(run => run.requestTotalMs !== undefined)) {
          this.DurationGroup('请求总耗时', result.runs.map(run => run.requestTotalMs ?? 0), this.longestDuration(result))
        }
        this.DurationGroup('预填充耗时', result.runs.map(run => run.prefillMs), this.longestDuration(result))
        this.DurationGroup('解码耗时', result.runs.map(run => run.decodeMs), this.longestDuration(result))
      }.width('100%')
      Column({ space: 10 }) {
        Divider().color($r('app.color.divider'))
        Row({ space: 12 }) {
          this.SummaryValue('实际线程', `${result.threads}`, 14)
          this.SummaryValue('输入 Token', benchmarkTokens(result.runs.map(run => run.inputTokens)), 14)
          this.SummaryValue('输出 Token', benchmarkTokens(result.runs.map(run => run.outputTokens)), 14)
        }.width('100%').alignItems(VerticalAlign.Top)
      }.width('100%')
    }.width('100%').padding({ left: 10, right: 10, top: 10, bottom: 12 }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private CompareRecord(record: LocalBenchmarkRecord, side: number) {
    Column({ space: 7 }) {
      TrialSideTag({ side, threads: record.result.threads })
      Text(record.modelName ?? record.modelId).fontSize(14).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_title')).width('100%').maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(benchmarkDate(record.result.completedAt)).fontSize(11).fontColor($r('app.color.text_muted'))
      Text(record.revision === undefined ? '版本未记录' : `版本 ${record.revision.slice(0, 12)}`)
        .fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
        .accessibilityDescription(record.revision ?? '')
      Divider().color($r('app.color.divider'))
      Text(`输入 ${benchmarkTokens(record.result.runs.map(run => run.inputTokens))} Token`)
        .fontSize(11).fontColor($r('app.color.text_secondary'))
      Text(`输出 ${benchmarkTokens(record.result.runs.map(run => run.outputTokens))} Token`)
        .fontSize(11).fontColor($r('app.color.text_secondary'))
    }.padding(10).layoutWeight(1).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.list_background')).borderRadius($r('app.float.card_radius'))
  }

  private leadText(metric: TrialComparison, unit: string): string {
    return `${metric.leading === 1 ? 'A' : 'B'} ${metric.separated ? '' : '中位数'}${unit === 'tok/s' ? '快' : '少'} ` +
      `${metric.difference.toFixed(unit === 'tok/s' ? 1 : 0)} ${unit}`
  }

  @Builder
  private CompareBar(side: number, value: number | undefined, scale: number, unit: string, highlighted: boolean) {
    Row({ space: 8 }) {
      TrialSideTag({ side })
      Stack({ alignContent: Alignment.Start }) {
        Row().height(5).width('100%').backgroundColor($r('app.color.divider')).borderRadius(3)
        Row().height(5).width(`${(value ?? 0) * 100 / scale}%`)
          .backgroundColor(sideColor(side)).opacity(0.76).borderRadius(3)
      }.height(8).layoutWeight(1).accessibilityLevel('no')
      Text(value === undefined ? '未取得' : `${value.toFixed(unit === 'tok/s' ? 1 : 0)} ${unit}`)
        .fontSize(13).fontWeight(FontWeight.Medium).textAlign(TextAlign.End).width(82)
        .fontColor(highlighted ? $r('app.color.status_good') : $r('app.color.text_title'))
    }.width('100%')
  }

  @Builder
  private ComparisonMetric(label: string, unit: string, metric: TrialComparison) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(label).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_title')).layoutWeight(1)
        if (metric.leading > 0) {
          Text(this.leadText(metric, unit)).fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor(metric.separated ? $r('app.color.status_good') : $r('app.color.text_muted'))
        }
      }.width('100%').padding({ bottom: 2 })
      this.CompareBar(1, metric.first, Math.max(1, metric.first ?? 0, metric.second ?? 0), unit,
        metric.separated && metric.leading === 1)
      this.CompareBar(2, metric.second, Math.max(1, metric.first ?? 0, metric.second ?? 0), unit,
        metric.separated && metric.leading === 2)
    }.width('100%').padding({ left: 10, right: 10, top: 9, bottom: 9 })
      .border({ width: 1, color: $r('app.color.divider') }).borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private Comparison(first: LocalBenchmarkRecord, second: LocalBenchmarkRecord) {
    Column({ space: 9 }) {
      Row({ space: 8 }) {
        this.CompareRecord(first, 1)
        this.CompareRecord(second, 2)
      }.width('100%').alignItems(VerticalAlign.Top).padding({ bottom: 3 })
      if (first.result.ttftMethod === CLIENT_TTFT_METHOD && second.result.ttftMethod === CLIENT_TTFT_METHOD) {
        this.ComparisonMetric('首字时延', 'ms', compareTrialMetric(first, second, 'firstOutput'))
      }
      this.ComparisonMetric('解码速度', 'tok/s', compareTrialMetric(first, second, 'rate'))
      this.ComparisonMetric('应用内存峰值', 'MiB', compareTrialMetric(first, second, 'memory'))
      this.ComparisonMetric('预填充耗时', 'ms', compareTrialMetric(first, second, 'prefill'))
      this.ComparisonMetric('解码耗时', 'ms', compareTrialMetric(first, second, 'decode'))
    }.width('100%').padding({ left: 2, right: 2, bottom: 8 }).alignItems(HorizontalAlign.Start)
      .transition(dialogFade())
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%')
        .backgroundColor($r('app.color.scrim'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => this.onClose())
      Column({ space: 10 }) {
        Row({ space: 4 }) {
          Text(this.view === 'detail' ? '测速详情' : this.view === 'compare' ? '测速对照' : '测速记录')
            .fontSize(20).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          if (this.view === 'detail' || this.view === 'compare') {
            this.HistoryAction('返回记录', () => this.returnToRecords())
          } else if (this.view === 'select' || (this.viewModel.modelTrialHistory.length >= 2 &&
            !this.viewModel.modelTrialHistoryLoading && this.viewModel.modelTrialHistoryMessage.length === 0)) {
            Button(this.view === 'select' ? '取消对照' : '对照', { type: ButtonType.Normal })
              .width(72).height(36).padding(0).fontSize(13).fontColor($r('app.color.link'))
              .backgroundColor(Color.Transparent).id('toggle-trial-comparison')
              .onClick(() => this.changeView(this.view === 'select' ? 'list' : 'select'))
          }
          Button({ type: ButtonType.Normal }) {
            Image($r('app.media.model_market_close_icon')).width(24).height(24)
          }.width(40).height(40).backgroundColor(Color.Transparent)
            .accessibilityText('关闭测速记录').onClick(() => this.onClose())
        }.width('100%').height(40)
        if (this.viewModel.modelTrialHistoryLoading || this.viewModel.modelTrialHistoryMessage.length > 0 ||
          this.viewModel.modelTrialHistory.length === 0) {
          Column() {
            Text(this.viewModel.modelTrialHistoryLoading ? '正在读取记录' :
              (this.viewModel.modelTrialHistoryMessage || '完成一次测速后，可在这里查看结果。'))
              .fontSize(14).lineHeight(21).fontColor($r('app.color.text_muted')).textAlign(TextAlign.Center)
          }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
        } else {
          if ((this.view === 'list' || this.view === 'select') &&
            this.trialModels(this.viewModel.modelTrialHistory).size > 1) {
            this.ModelFilter()
          }
          Scroll(this.scroller) {
            Column({ space: 4 }) {
              if (this.view === 'detail' && this.inspectedRecord !== undefined) {
                this.SingleResult(this.inspectedRecord, this.inspectedRecord.result)
              } else if (this.view === 'compare') {
                this.Comparison(this.selection[0]!, this.selection[1]!)
              } else {
                ForEach(this.visibleRecords(this.viewModel.modelTrialHistory, this.modelFilterId), (record: LocalBenchmarkRecord) => {
                  this.HistoryRow(record)
                  Divider().color($r('app.color.divider'))
                }, (record: LocalBenchmarkRecord) => record.id)
              }
            }.width('100%')
          }.width('100%').layoutWeight(1).align(Alignment.Top)
        }
        if (this.view === 'select') {
          Column({ space: 10 }) {
            Divider().color($r('app.color.divider'))
            Row() {
              Button(this.modelFilterId.length > 0 && (this.selection[0] === undefined) !== (this.selection[1] === undefined)
                ? '查看对照（已选 1 条）' : '查看对照', { type: ButtonType.Normal })
                .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'),
                  $r('app.color.button_primary_text')))
                .width(this.availableWidth < 600 ? '100%' : 216)
                .enabled(this.selection[0] !== undefined && this.selection[1] !== undefined)
                .accessibilityDescription('选中两条记录后可查看对照')
                .onClick(() => this.changeView('compare')).id('show-trial-comparison')
            }.width('100%').justifyContent(FlexAlign.End)
          }.width('100%').transition(dialogFade())
        }
      }.width(Math.max(1, Math.min(600, this.availableWidth - 32)))
        .height(largeDialogHeight(this.availableWidth, this.availableHeight))
        .id('model-trial-history-panel')
        .padding(18).backgroundColor($r('app.color.dialog'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius($r('app.float.dialog_radius')).transition(dialogScale())
    }.width('100%').height('100%').transition(dialogFade())
  }
}
