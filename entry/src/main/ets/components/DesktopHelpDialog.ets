import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { compactDialogWidth, dialogFade, dialogScale, largeDialogHeight } from './DialogMotion'

import { SettingsContent } from './SettingsContent'
import { ChatViewModel } from '../state/ChatViewModel'
import { NativeInferenceService } from '../services/NativeInferenceService'

export type HelpDialogPage = '' | 'settings' | 'shortcuts' | 'about' | 'licenses' | 'license'

@Component
export struct DesktopHelpDialog {
  @Link page: HelpDialogPage
  @ObjectLink viewModel: ChatViewModel
  @Prop version: string = ''
  @Prop availableWidth: number = 600
  @Prop availableHeight: number = 640
  @Prop showAboutInSettings: boolean = false
  @Prop returnToSettings: boolean = false
  @Prop contentOpacity: number = 1
  @Prop changingPage: boolean = false
  @State private isClosePressed: boolean = false
  @State private licenseTitle: string = ''
  @State private licenseBody: string = ''
  private readonly mnnVersion: string = NativeInferenceService.mnnRuntimeVersion()
  onClose: () => void = () => {}
  onBack: () => void = () => {}
  onNavigate: (page: HelpDialogPage) => void = (_page: HelpDialogPage) => {}
  onAbout: () => void = () => {}

  private async readLicense(title: string, file: string): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const bytes = await context.resourceManager.getRawFileContent(`open-source/${file}`)
      if (this.page !== 'licenses' || this.changingPage) return
      this.licenseBody = util.TextDecoder.create('utf-8').decodeToString(bytes)
      this.licenseTitle = title
      this.onNavigate('license')
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: '未能读取开源许可' })
    }
  }

  private isAbout(): boolean {
    return this.page !== 'shortcuts' && this.page !== 'settings'
  }

  private isReadingLicense(): boolean {
    return this.page === 'license'
  }

  private isLicensePanel(): boolean {
    return this.page === 'licenses' || this.isReadingLicense()
  }

  private panelHeight(): number {
    return largeDialogHeight(this.availableWidth, this.availableHeight)
  }

  private openWebLink(url: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    context.openLink(url).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: '未能打开链接' })
    })
  }

  @Builder
  private EntryRow(label: string, external: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(label).fontSize(14).fontColor($r('app.color.link')).layoutWeight(1)
        if (!external) {
          Image($r('app.media.icon_message_previous')).width(12).height(12).rotate({ angle: 180 })
        }
      }.width('100%')
    }
      .width('100%')
      .padding({ top: 6, bottom: 6, left: 0, right: 0 })
      .constraintSize({ minHeight: this.isLicensePanel() ? 44 : 36 })
      .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Auto)
      .accessibilityText(label)
      .accessibilityRole(external ? AccessibilityRoleType.HYPERLINK : AccessibilityRoleType.BUTTON)
      .onClick(action)
  }

  @Builder
  private AboutLink(label: string, url: string) {
    Button(label, { type: ButtonType.Normal })
      .fontSize(14).fontColor($r('app.color.link'))
      .backgroundColor(Color.Transparent).padding(0)
      .constraintSize({ minHeight: 36 }).hoverEffect(HoverEffect.Auto)
      .accessibilityRole(AccessibilityRoleType.HYPERLINK)
      .onClick(() => this.openWebLink(url))
  }

  @Builder
  private LicenseButton(label: string, file: string) {
    this.EntryRow(label, false, () => this.readLicense(label, file))
  }

  @Builder
  private Shortcut(label: string, keys: string[]) {
    Row({ space: 12 }) {
      Text(label).fontSize(14).fontColor($r('app.color.text_title')).layoutWeight(1)
      Row({ space: 6 }) {
        ForEach(keys, (key: string) => {
          Text(key).fontSize(12).fontColor($r('app.color.text_secondary'))
            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
            .backgroundColor($r('app.color.nav_idle'))
            .border({ width: 1, color: $r('app.color.border') }).borderRadius(4)
        })
      }
    }
    .width('100%').constraintSize({ minHeight: 44 })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%')
        .backgroundColor($r('app.color.scrim'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => this.onClose())
      Column({ space: this.page === 'settings' ? 18 : this.isAbout() ? 12 : 20 }) {
        Row() {
          Text(this.isReadingLicense() ? this.licenseTitle :
            this.page === 'licenses' ? '开源许可与声明' : this.page === 'settings' ? '设置' :
              this.isAbout() ? '关于' : '快捷键说明')
            .fontSize(20).fontWeight(FontWeight.Bold).maxLines(2)
            .fontColor($r('app.color.text_title')).layoutWeight(1)
          if (this.isLicensePanel() || (this.page === 'about' && this.returnToSettings)) {
            Button('返回', { type: ButtonType.Normal })
              .fontSize(14).fontColor($r('app.color.link'))
              .backgroundColor(Color.Transparent)
              .constraintSize({ minHeight: 36 }).hoverEffect(HoverEffect.Auto)
              .onClick(() => this.onBack())
          }
          Button({ type: ButtonType.Normal }) {
            Image(this.isClosePressed ? $r('app.media.model_market_close_icon_pressed') :
              $r('app.media.model_market_close_icon'))
              .width(24)
              .height(24)
          }
            .width(40)
            .height(40)
            .focusable(true)
            .accessibilityText(this.page === 'settings' ? '关闭设置' : this.isAbout() ? '关闭关于' : '关闭快捷键说明')
            .hoverEffect(HoverEffect.Auto)
            .backgroundColor(Color.Transparent)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.isClosePressed = true
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.isClosePressed = false
              }
            })
            .id('desktop-help-close').onClick(() => this.onClose())
        }.width('100%')
        ForEach([this.page], (_page: HelpDialogPage) => {
          if (this.page === 'settings') {
            SettingsContent({
              viewModel: this.viewModel,
              availableHeight: this.availableHeight,
              showAbout: this.showAboutInSettings,
              onAbout: () => this.onAbout()
            })
            .opacity(this.contentOpacity)
            .hitTestBehavior(this.changingPage ? HitTestMode.None : HitTestMode.Default)
          } else {
            Scroll() {
              Column({ space: this.isAbout() ? 10 : 16 }) {
                if (this.isAbout() && this.isReadingLicense()) {
                  Text(this.licenseBody).fontSize(13).lineHeight(21).width('100%')
                    .fontColor($r('app.color.text_body')).copyOption(CopyOptions.LocalDevice)
                } else if (this.isAbout() && this.isLicensePanel()) {
                  Column() {
                    Text('Turbo AI Lab').fontSize(13).fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary')).width('100%')
                    this.LicenseButton('Apache License 2.0', 'apache-2.0.txt')
                    this.LicenseButton('项目与第三方声明', 'notice.txt')
                    Divider().color($r('app.color.border')).margin({ top: 6, bottom: 12 })
                    Text('上游项目').fontSize(13).fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary')).width('100%')
                    Row({ space: 16 }) {
                      this.AboutLink('Turbo1123', 'https://github.com/Turbo1123')
                      this.AboutLink('Turbo AI Chat', 'https://github.com/Turbo1123/turbo-ai-chat-harmonyos')
                    }.width('100%')
                    Divider().color($r('app.color.border')).margin({ top: 6, bottom: 12 })
                    Text('第三方组件').fontSize(13).fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_secondary')).width('100%')
                    this.EntryRow('MNN Runtime 仓库', true, () => this.openWebLink('https://github.com/alibaba/MNN'))
                    this.LicenseButton('MNN Runtime 许可', 'apache-2.0.txt')
                    this.LicenseButton('utf8proc 与 Unicode 数据许可', 'utf8proc.txt')
                    this.LicenseButton('PrismJS 许可', 'prismjs.txt')
                    this.LicenseButton('MathJax 与数学字体许可', 'mathjax.txt')
                    Text('下载的模型适用各自发布页列出的条款。').fontSize(12).lineHeight(18)
                      .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 12 })
                  }.width('100%').alignItems(HorizontalAlign.Start)
                } else if (this.isAbout()) {
                  Row({ space: 12 }) {
                    Image($r('app.media.app_icon')).width(48).height(48).borderRadius(11)
                    Column({ space: 4 }) {
                      Text('Turbo AI Lab').fontSize(20).fontWeight(FontWeight.Bold)
                        .fontColor($r('app.color.text_title'))
                      Text('版本 ' + this.version).fontSize(13).fontColor($r('app.color.text_secondary'))
                      if (this.mnnVersion.length > 0) {
                        Text('MNN Runtime ' + this.mnnVersion).fontSize(13).fontColor($r('app.color.text_secondary'))
                      }
                    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  }.width('100%')
                  Divider().color($r('app.color.border'))
                  Column() {
                    Text('独立开发和维护').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
                    Row({ space: 16 }) {
                      this.AboutLink('Torry Ji', 'https://github.com/Torry2022')
                      this.AboutLink('项目仓库', 'https://github.com/Torry2022/turbo-ai-lab-harmonyos')
                    }.width('100%')
                  }.width('100%')
                  Divider().color($r('app.color.border'))
                  this.EntryRow('开源许可与声明', false, () => this.onNavigate('licenses'))
                } else {
                  Column() {
                    this.Shortcut('发送消息', ['Enter'])
                    this.Shortcut('输入换行', ['Shift', 'Enter'])
                    this.Shortcut('新对话（聊天页）', ['Ctrl', 'N'])
                    this.Shortcut('关闭弹窗或退出输入框编辑', ['Esc'])
                  }.width('100%')
                  Divider().color($r('app.color.border'))
                  Text('输入法选词期间，Enter 用于确认候选词，不会发送消息。')
                    .fontSize(12).lineHeight(20).fontColor($r('app.color.text_muted')).width('100%')
                }
              }.width('100%').alignItems(HorizontalAlign.Start)
            }.width('100%')
              .layoutWeight(this.isReadingLicense() ? 1 : 0)
              .constraintSize({ maxHeight: this.isReadingLicense() ? this.panelHeight() :
                this.isAbout() ? Math.max(40, Math.min(326, this.availableHeight * 0.68 - 88)) :
                  Math.max(40, this.availableHeight - 160) })
              .scrollBar(BarState.Auto)
              .opacity(this.contentOpacity)
            .hitTestBehavior(this.changingPage ? HitTestMode.None : HitTestMode.Default)
          }
        }, (page: HelpDialogPage) => page)
      }
      .padding(this.page === 'settings' ? 18 : this.isAbout() ? 16 : 24)
      .width(this.page === 'settings' || (this.isAbout() && !this.isReadingLicense()) ? compactDialogWidth(this.availableWidth) :
        Math.max(1, Math.min(this.isReadingLicense() ? 620 : 520, this.availableWidth - 32)))
      .constraintSize({
        minHeight: this.isReadingLicense() ? this.panelHeight() : 0,
        maxHeight: this.isReadingLicense() ? this.panelHeight() : Math.max(1, this.availableHeight - 32)
      })
      .backgroundColor($r('app.color.dialog'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius($r('app.float.dialog_radius'))
      .id('settings-help-panel')
      .transition(dialogScale())
    }.width('100%').height('100%').transition(dialogFade())
  }
}
