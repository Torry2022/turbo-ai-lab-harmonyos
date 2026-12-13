import { InputFieldStyle } from './ControlStyles'
import { ActionButtonStyle, CompactActionStyle } from './ButtonStyles'
import { ApiServerLogEntry, ChatViewModel } from '../state/ChatViewModel'
import { pasteboard } from '@kit.BasicServicesKit'

@Component
export struct ApiServerTab {
  private scroller: Scroller = new Scroller()
  onContentScroll: (yOffset: number) => void = (_yOffset: number) => {}
  @Prop extendBottom: boolean = false
  @Prop bottomOverlayInset: number = 0
  @ObjectLink viewModel: ChatViewModel
  @Prop renderVersion: number = 0
  @Prop loaded: boolean = false
  @Prop decisionStatus: string = '未安装'
  onApiHelp: (mode: 'log' | 'rerank' | 'chat' | 'decision' | 'embedding', example: string) => void = () => {}
  @Prop busy: boolean = false
  @Prop apiRequestKind: string = ''
  @Prop currentModelName: string = ''
  @Prop apiServerRunning: boolean = false
  @Prop apiServerStarting: boolean = false
  @Prop apiServerPortInput: string = '8080'
  @Prop apiServerRequireKey: boolean = true
  @Prop apiServerKey: string = ''
  @Prop apiServerAddress: string = ''
  @Prop apiServerStatus: string = ''
  @Prop apiServerRequestCount: number = 0
  @Prop apiServerLogs: ApiServerLogEntry[] = []
  @State apiKeyVisible: boolean = false
  @State cliKeyVisible: boolean = false
  @Prop contentWidth: number = 0
  private portInputController: TextInputController = new TextInputController()

  private wideLayout(): boolean {
    return this.contentWidth >= 800
  }

  aboutToAppear(): void {
    this.viewModel.refreshApiServerAddress()
  }

  @Builder
  private Label(text: string) {
    Text(text)
      .fontSize(12)
      .lineHeight(18)
      .fontColor($r('app.color.text_muted'))
      .width('100%')
  }

  @Builder
  private SectionTitle(text: string) {
    Text(text)
      .fontSize(16)
      .lineHeight(22)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.text_title'))
  }

  private logLevelColor(level: string): ResourceColor {
    if (level === 'ERROR') {
      return $r('app.color.status_error_alt')
    }
    if (level === 'RESP') {
      return $r('app.color.endpoint_post')
    }
    if (level === 'REQ') {
      return $r('app.color.link')
    }
    return $r('app.color.text_muted')
  }

  private serviceStatusText(): string {
    if (this.apiServerStarting) return this.apiServerRunning ? '正在停止 API 服务…' : '正在启动 API 服务…'
    return this.apiServerStatus
  }

  private serviceStatusColor(): ResourceColor {
    if (this.apiServerStarting) return $r('app.color.text_secondary')
    if (this.apiServerRunning && this.apiServerStatus === 'API 服务运行中，请保持应用在前台') {
      return $r('app.color.status_warning')
    }
    if (this.apiServerStatus !== 'API 服务运行中' && this.apiServerStatus !== 'API 服务未启动') {
      return $r('app.color.status_error_alt')
    }
    return this.apiServerRunning ? $r('app.color.status_good') : $r('app.color.text_secondary')
  }

  private logItems(): ApiServerLogEntry[] {
    const items = this.apiServerLogs.slice()
    items.reverse()
    return items
  }

  private async copyText(text: string, label: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)
      await pasteboard.getSystemPasteboard().setData(data)
      this.showToast(`${label} 已复制`)
    } catch (_) {
      this.showToast('复制失败')
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration: 1500, bottom: 80 })
    } catch (_) {
    }
  }

  private decisionExample(): string {
    return `{
  "model": "${this.viewModel.loadedDecision()?.id ?? this.viewModel.selectedDecisionModel().id}",
  "input": "手机键盘弹出后底部标签也跟着上移。",
  "task": {
    "type": "choice",
    "instruction": "这段反馈主要描述哪一类问题？",
    "options": { "ui": "页面布局或交互", "other": "其他问题" }
  }
}`
  }


  private capabilityModel(mode: string): string {
    if (mode === 'chat') return this.loaded ? this.currentModelName : ''
    if (mode === 'decision') return this.viewModel.loadedDecision()?.name ?? ''
    if (mode === 'embedding') return this.viewModel.loadedEmbedding()?.name ?? ''
    if (mode === 'rerank') return this.viewModel.loadedReranker()?.name ?? ''
    return '本地资料'
  }

  private capabilityState(mode: string): string {
    if (this.apiRequestKind === mode) return '处理中'
    if (mode === 'chat') return this.viewModel.modelLoading ? '加载中' : this.loaded ? '已加载' : '未加载'
    if (mode === 'decision') {
      if (this.viewModel.decisionRuntimeState === 'loading') return '加载中'
      if (this.viewModel.decisionRuntimeState === 'releasing') return '释放中'
      if (this.viewModel.decisionRuntimeState === 'running') return '处理中'
      return this.viewModel.decisionRuntimeState === 'loaded' ? '已加载' : '未加载'
    }
    if (mode === 'embedding') {
      if (this.viewModel.embeddingLoading) return '加载中'
      return this.viewModel.loadedEmbedding() ? this.viewModel.embedder.busy ? '处理中' : '已加载' : '未加载'
    }
    if (mode === 'rerank') {
      if (this.viewModel.rerankLoading) return '加载中'
      if (this.viewModel.loadedReranker()) return this.viewModel.reranker.busy ? '处理中' : '已加载'
      return '未加载'
    }
    return ''
  }

  @Builder
  private CapabilityHeader(title: string, mode: 'chat' | 'decision' | 'rerank' | 'embedding', example: string = '') {
    Row({ space: 8 }) {
      Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_body')).width(52).flexShrink(0)
      Text(this.capabilityModel(mode)).fontSize(12).fontColor($r('app.color.text_muted')).layoutWeight(1)
        .height(18).maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE })
        .marqueeOptions({ start: true, step: 1, loop: -1, delay: 1000, fadeout: true,
          marqueeUpdatePolicy: MarqueeUpdatePolicy.PRESERVE_POSITION })
      if (this.capabilityState(mode).length > 0) {
        Text(this.capabilityState(mode)).fontSize(11).lineHeight(16).textAlign(TextAlign.Center)
          .fontColor(this.capabilityState(mode) === '已加载' ? $r('app.color.tag_green_text') :
            this.capabilityState(mode) === '未加载' ? $r('app.color.text_muted') : $r('app.color.tag_blue_text'))
          .backgroundColor(this.capabilityState(mode) === '已加载' ? $r('app.color.tag_green_background') :
            this.capabilityState(mode) === '未加载' ? $r('app.color.button_secondary_background') : $r('app.color.tag_blue_background'))
          .width(50).height(22).padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(4).maxLines(1).flexShrink(0)
      }
      Button('调用说明')
        .attributeModifier(new CompactActionStyle()).flexShrink(0)
        .onClick(() => this.onApiHelp(mode, example))
    }.width('100%')
  }

  @Builder
  private CapabilitiesCard() {
    Column({ space: 8 }) {
      this.SectionTitle('服务内容')
      this.CapabilityHeader('聊天', 'chat')
      Divider().color($r('app.color.divider')).opacity(0.6)
      this.CapabilityHeader('决策', 'decision', this.decisionExample())
      Divider().color($r('app.color.divider')).opacity(0.6)
      this.CapabilityHeader('向量', 'embedding', '{"input":["你好，世界","本地语义检索"],"encoding_format":"float"}')
      Divider().color($r('app.color.divider')).opacity(0.6)
      this.CapabilityHeader('重排', 'rerank',
        '{"query":"中国的首都是哪里？","documents":["北京是中国的首都。","上海位于长江入海口。"],"top_n":2}')
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(10)
    .backgroundColor($r('app.color.card')).borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private ServiceSettings() {
    Column({ space: 10 }) {
      Column({ space: 6 }) {
        Row() {
          this.SectionTitle('服务状态')
          Blank()
          Button({ type: ButtonType.Normal }) {
            Toggle({ type: ToggleType.Switch, isOn: this.apiServerRunning })
              .height(22)
              .margin(0)
              .selectedColor($r('app.color.status_good'))
              .focusable(false)
              .accessibilityLevel('no')
          }
            .height(22)
            .padding(0)
            .backgroundColor(Color.Transparent)
            .stateEffect(false)
            .hitTestBehavior(HitTestMode.Block)
            .accessibilityText('API 服务')
            .accessibilityDescription(this.apiServerRunning ? '已开启' : '已关闭')
            .enabled(!this.apiServerStarting && (!this.busy || this.apiServerRunning))
            .onClick(() => {
              this.viewModel.setApiServerEnabled(!this.apiServerRunning)
            })
        }
        .height(22)
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Text(this.serviceStatusText())
          .fontSize(13)
          .lineHeight(19)
          .fontColor(this.serviceStatusColor())
          .width('100%')
        Text(`推理调用 ${this.apiServerRequestCount} 次`)
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.text_hint'))
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(10)
      .backgroundColor($r('app.color.card'))
      .borderRadius($r('app.float.card_radius'))

      this.CapabilitiesCard()

      Column({ space: 6 }) {
        this.SectionTitle('连接设置')
        this.Label('服务停止时可修改端口，启动服务时生效。')
        Row({ space: 8 }) {
          Column({ space: 4 }) {
            this.Label('API 地址（点击下方复制）')
            Row() {
              Text(this.apiServerAddress)
                .fontSize(12)
                .fontColor($r('app.color.link'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .copyOption(CopyOptions.LocalDevice)
            }
            .height(38)
            .width('100%')
            .padding({ left: 10, right: 10 })
            .backgroundColor($r('app.color.input_background'))
            .borderRadius($r('app.float.button_radius'))
            .onClick(async () => {
              await this.copyText(this.apiServerAddress, 'API 地址')
            })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          Column({ space: 4 }) {
            this.Label('端口')
            TextInput({
              text: this.apiServerPortInput,
              placeholder: '8080',
              controller: this.portInputController
            })
              .attributeModifier(new InputFieldStyle())
              .height(38)
              .width('100%')
              .fontSize(13)
              .textAlign(TextAlign.Center)
              .inputFilter('[0-9]')
              .enabled(!this.apiServerRunning && !this.apiServerStarting)
              .onChange((value: string) => {
                this.viewModel.updateApiServerPort(value)
              })
              .onBlur(() => this.viewModel.confirmApiPort())
          }
          .width(82)
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(10)
      .backgroundColor($r('app.color.card'))
      .borderRadius($r('app.float.card_radius'))

      Column({ space: 6 }) {
        Row() {
          this.SectionTitle('API 认证')
          Blank()
          Toggle({ type: ToggleType.Switch, isOn: this.apiServerRequireKey })
            .height(22)
            .enabled(!this.apiServerRunning && !this.apiServerStarting)
            .selectedColor($r('app.color.status_good'))
            .onChange((enabled: boolean) => {
              this.viewModel.updateApiServerRequireKey(enabled)
            })
        }
        .height(22)
        .width('100%')
        .alignItems(VerticalAlign.Center)

        this.Label('开启后，调用 API 需携带有效的 API Key。鉴权设置和密钥在下次启动服务时生效。')

        if (this.apiServerRequireKey) {
          this.KeyField(false)

          Row({ space: 8 }) {
            Button(this.apiKeyVisible ? '隐藏 API Key' : '显示 API Key')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .layoutWeight(1)
              .onClick(() => {
                this.apiKeyVisible = !this.apiKeyVisible
              })
            Button('重新生成')
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .layoutWeight(1)
              .enabled(!this.apiServerRunning && !this.apiServerStarting)
              .onClick(() => {
                this.viewModel.regenerateApiServerKey()
              })
          }
          .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(10)
      .backgroundColor($r('app.color.card'))
      .borderRadius($r('app.float.card_radius'))
    }
    .width('100%')
  }

  @Builder
  private KeyField(control: boolean) {
    this.Label(control ? '控制密钥（点击下方复制）' : 'API Key（点击下方复制）')
    Row() {
      Text(control ? (this.cliKeyVisible ? this.viewModel.cliControlKey : '••••••••••••••••••••••••') :
        (this.apiKeyVisible ? this.apiServerKey : '••••••••••••••••••••••••'))
        .fontSize(12)
        .fontColor($r('app.color.text_body'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .height(38)
    .width('100%')
    .padding({ left: 12, right: 12 })
    .backgroundColor($r('app.color.inset'))
    .borderRadius(8)
    .id(control ? 'cli-control-copy-key' : 'api-copy-key')
    .accessibilityText(control ? '复制控制密钥' : '复制 API Key')
    .onClick(() => {
      this.copyText(control ? this.viewModel.cliControlKey : this.apiServerKey, control ? '控制密钥' : 'API Key')
    })
  }

  @Builder
  private CliControlSettings() {
    Column({ space: 8 }) {
      Row() {
        this.SectionTitle('命令行控制')
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.viewModel.cliControlEnabled })
          .selectedColor($r('app.color.status_good'))
          .enabled(!this.viewModel.cliControlChanging)
          .id('cli-control-switch')
          .onChange((enabled: boolean) => {
            this.cliKeyVisible = false
            this.viewModel.setCliControlEnabled(enabled)
          })
      }.width('100%')
      this.Label('通过 USB 或网络调试连接后，可在电脑上用 Turbo CLI 加载模型、启停 API 服务和发起推理。关闭命令行控制或重新生成密钥后，旧密钥会失效。')
      if (this.viewModel.cliControlEnabled) {
        this.KeyField(true)
        Row({ space: 8 }) {
          Button(this.cliKeyVisible ? '隐藏控制密钥' : '显示控制密钥')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.text_secondary')))
            .layoutWeight(1)
            .onClick(() => { this.cliKeyVisible = !this.cliKeyVisible })
          Button('重新生成')
            .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.text_secondary')))
            .layoutWeight(1)
            .enabled(!this.viewModel.cliControlChanging)
            .id('cli-control-regenerate')
            .onClick(() => {
              this.cliKeyVisible = false
              this.viewModel.regenerateCliControlKey()
            })
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(10)
      .backgroundColor($r('app.color.card')).borderRadius($r('app.float.card_radius'))
  }

  @Builder
  private ServiceActivity() {
    Column({ space: 10 }) {
      Column({ space: 6 }) {
        Row() {
          this.SectionTitle('API 日志')
          Blank()
          Button('清空')
            .attributeModifier(new CompactActionStyle())
            .width(64)
            .enabled(this.apiServerLogs.length > 0)
            .onClick(() => {
              this.viewModel.clearApiServerLogs()
            })
        }
        .height(22)
        .width('100%')
        .alignItems(VerticalAlign.Top)

        if (this.apiServerLogs.length <= 0) {
          Column({ space: 12 }) {
            Image($r('app.media.icon_api_log')).width(36).height(36)
              .fillColor($r('app.color.text_muted')).opacity(0.65).accessibilityLevel('no')
            Text('暂无 API 日志')
              .fontSize(13).fontColor($r('app.color.text_muted'))
          }
          .height(this.wideLayout() ? undefined : 120)
          .layoutWeight(this.wideLayout() ? 1 : 0)
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else {
          List({ space: 5 }) {
            ForEach(this.logItems(), (item: ApiServerLogEntry) => {
              ListItem() {
                Row({ space: 7 }) {
                  Text(item.time)
                    .width(50)
                    .fontSize(10)
                    .lineHeight(16)
                    .fontColor($r('app.color.text_log_time'))
                    .textAlign(TextAlign.Start)
                  Text(item.level)
                    .width(42)
                    .fontSize(10)
                    .lineHeight(16)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.logLevelColor(item.level))
                    .textAlign(TextAlign.Start)
                  Text(item.message)
                    .fontSize(10)
                    .lineHeight(16)
                    .fontColor($r('app.color.text_secondary'))
                    .layoutWeight(1)
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
                .onClick(() => this.onApiHelp('log', `${item.time}  ${item.level}\n\n${item.message}`))
                .accessibilityText(`${item.time} ${item.level} ${item.message}`)
                .accessibilityDescription('点击查看完整日志')
              }
            }, (item: ApiServerLogEntry) => `${item.id}`)
          }
          .width('100%')
          .height(this.wideLayout() ? undefined : 180)
          .layoutWeight(this.wideLayout() ? 1 : 0)
          .constraintSize({ minHeight: 0 })
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(10)
      .backgroundColor($r('app.color.card'))
      .borderRadius($r('app.float.card_radius'))
      .layoutWeight(this.wideLayout() ? 1 : 0)
      .constraintSize({ minHeight: 0 })

    }
    .width('100%')
    .height(this.wideLayout() ? '100%' : undefined)
  }

  build() {
    Column({ space: 10 }) {
      Text('让其他应用通过 API 调用本机模型')
        .width('100%').lineHeight(18).fontSize(12).fontColor($r('app.color.text_muted'))
        .padding({ left: 11, bottom: 4 })
      if (this.wideLayout()) {
        Row({ space: 16 }) {
          Scroll() {
            Column({ space: 10 }) {
              this.ServiceSettings()
              this.CliControlSettings()
            }.width('100%')
          }.layoutWeight(1).height('100%').scrollBar(BarState.Auto).align(Alignment.Top)
            .edgeEffect(EdgeEffect.Spring)
          Column() {
            this.ServiceActivity()
          }.layoutWeight(1).height('100%')
        }.width('100%').layoutWeight(1)
      } else {
        Scroll(this.scroller) {
          Column({ space: 10 }) {
            this.ServiceSettings()
            this.CliControlSettings()
            this.ServiceActivity()
          }.width('100%')
            .padding({ bottom: $r('app.float.page_scroll_bottom_padding') })
            .margin({ bottom: this.bottomOverlayInset })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
          .onWillScroll((_xOffset: number, yOffset: number, _scrollState: ScrollState, source: ScrollSource) => {
            if (source !== ScrollSource.EDGE_EFFECT) this.onContentScroll(yOffset)
          })
          .edgeEffect(EdgeEffect.Spring)
      }
    }.width('100%').height('100%')
      .padding({ bottom: this.wideLayout() ? 12 : 0 })
      .onClick(() => this.portInputController.stopEditing())
      .expandSafeArea([SafeAreaType.SYSTEM], this.extendBottom ? [SafeAreaEdge.BOTTOM] : [])
  }
}
