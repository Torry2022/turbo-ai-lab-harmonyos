import { ActionButtonStyle, CompactActionStyle } from './ButtonStyles'
import { ChatViewModel } from '../state/ChatViewModel'
import { ModelDownloadSource, formatBytes } from '../models/BuiltinModelDownloadTypes'

import { dialogFade, dialogScale } from './DialogMotion'
import { DOWNLOAD_TASK_PANEL_ID } from './DownloadTaskMotion'

@Component
export struct BuiltinModelInstallDialog {
  @ObjectLink viewModel: ChatViewModel
  @Prop availableWidth: number = 360
  @Prop availableHeight: number = 640
  @Prop panelHidden: boolean = false
  onDismiss: () => void = () => {}

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .focusable(false)
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.download_task_scrim'))
        .opacity(this.panelHidden ? 0 : 1)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .transition(dialogFade())
        .onClick(() => this.onDismiss())

      Stack() {
        Column({ space: 14 }) {
          Row({ space: 10 }) {
            Image($r('app.media.app_icon'))
              .width(42)
              .height(42)
              .borderRadius(12)
            Column({ space: 2 }) {
              Text('安装模型')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_title'))
              Text(this.viewModel.builtinModelInstallModelName)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontSize(12)
                .fontColor($r('app.color.dialog_subtitle'))
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button(this.viewModel.modelDownloadTaskActive ? '收起' : '关闭', { type: ButtonType.Normal })
              .attributeModifier(new CompactActionStyle())
              .onClick(() => this.onDismiss())
          }
          .width('100%')

          Scroll() {
            Column({ space: 14 }) {
              Row({ space: 6 }) {
                Text('下载源').fontSize(13).fontColor($r('app.color.text_secondary'))
                if (this.viewModel.builtinModelInstallSources.length > 1) {
                  ForEach(this.viewModel.builtinModelInstallSources, (source: ModelDownloadSource) => {
                    Button(source.name, { type: ButtonType.Normal })
                      .fontSize(12).height(32).padding({ left: 8, right: 8 })
                      .borderRadius($r('app.float.button_radius'))
                      .fontColor(this.viewModel.builtinModelInstallSelectedSource === source.url ?
                        $r('app.color.link') : $r('app.color.text_body'))
                      .backgroundColor(this.viewModel.builtinModelInstallSelectedSource === source.url ?
                        $r('app.color.selected_background') : $r('app.color.button_secondary_background'))
                      .enabled(!this.viewModel.builtinModelInstalling && !this.viewModel.modelDownloadDiscarding)
                      .accessibilitySelected(this.viewModel.builtinModelInstallSelectedSource === source.url)
                      .onClick(() => this.viewModel.selectDownloadSource(source))
                  }, (source: ModelDownloadSource) => source.url)
                } else {
                  Text(this.viewModel.builtinModelInstallSourceName)
                    .fontSize(13).fontColor($r('app.color.text_body'))
                }
              }.width('100%')

              Text(this.viewModel.downloadSourceChanged() ? (this.viewModel.modelDownloadTaskActive ?
                '切换下载源后将从头下载。' : '可以开始下载。') :
                this.viewModel.builtinModelInstallMessage)
                .fontSize(14)
                .lineHeight(21)
                .constraintSize({ minHeight: 42 })
                .fontColor($r('app.color.text_secondary'))
                .width('100%')

              if (this.viewModel.builtinModelInstallError.length > 0) {
                Text(this.viewModel.builtinModelInstallError)
                  .fontSize(13)
                  .lineHeight(20)
                  .fontColor($r('app.color.status_error'))
                  .width('100%')
              }

              if (this.viewModel.downloadSourceChanged() || this.viewModel.builtinModelInstallProgress <= 0) {
                Row()
                  .width('100%')
                  .height(8)
                  .backgroundColor($r('app.color.control_track'))
                  .borderRadius(4)
              } else {
                Progress({ value: this.viewModel.builtinModelInstallProgress, total: 100, type: ProgressType.Linear })
                  .width('100%')
                  .height(8)
                  .color($r('app.color.status_good'))
                  .style({ strokeWidth: 8, strokeRadius: 4, enableScanEffect: this.viewModel.builtinModelInstalling })
              }

              Row() {
                Text(this.viewModel.downloadSourceChanged() ? '0%' : `${Math.round(this.viewModel.builtinModelInstallProgress)}%`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
                  .layoutWeight(1)
                Text(this.viewModel.downloadSourceChanged() || this.viewModel.builtinModelInstallTotalBytes <= 0 ?
                  '文件大小待确认' :
                  `${formatBytes(this.viewModel.builtinModelInstallDownloadedBytes)} / ${formatBytes(this.viewModel.builtinModelInstallTotalBytes)}`)
                  .fontSize(12)
                  .fontColor($r('app.color.text_muted'))
              }
              .width('100%')

            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ maxHeight: Math.max(40, this.availableHeight - 220) })
          .scrollBar(BarState.Auto)

          Row({ space: 10 }) {
            Button(this.viewModel.builtinModelInstalling ? '暂停下载' : (this.viewModel.modelDownloadTaskActive ? '取消下载' : '稍后'))
              .attributeModifier(new ActionButtonStyle($r('app.color.button_secondary_background'), $r('app.color.button_secondary_text')))
              .layoutWeight(1)
              .onClick(() => {
                if (this.viewModel.builtinModelInstalling) {
                  this.viewModel.cancelBuiltinModelInstall()
                  return
                }
                if (this.viewModel.modelDownloadTaskActive) {
                  this.viewModel.discardModelDownloadTask()
                } else {
                  this.onDismiss()
                }
              })
              .enabled(!this.viewModel.modelDownloadDiscarding)

            Button(this.viewModel.builtinModelInstalling ? '下载中...' : this.viewModel.downloadSourceChanged() &&
              this.viewModel.modelDownloadTaskActive ? '从新来源下载' : ((this.viewModel.builtinModelInstallCanceled || this.viewModel.builtinModelInstallError.length > 0 || this.viewModel.builtinModelInstallDownloadedBytes > 0) ? '继续下载' : '下载并安装'))
              .attributeModifier(new ActionButtonStyle($r('app.color.button_primary_background'), $r('app.color.button_primary_text')))
              .layoutWeight(1)
              .enabled(!this.viewModel.builtinModelInstalling && !this.viewModel.modelDownloadDiscarding)
              .onClick(() => {
                this.viewModel.startBuiltinModelInstall()
              })
          }
          .width('100%')
        }
        .width(Math.max(1, Math.min(560, this.availableWidth - 32)))
        .constraintSize({ maxHeight: Math.max(1, this.availableHeight - 32) })
        .padding(18)
        .backgroundColor($r('app.color.dialog'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius($r('app.float.dialog_radius'))
        .clip(true)
        .id(DOWNLOAD_TASK_PANEL_ID)
      }
      .opacity(this.panelHidden ? 0 : 1)
      .transition(dialogScale().combine(dialogFade()))
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.IDENTITY)
  }
}
