import { common } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { BuddyIcon } from './BuddyIcon'
import { PHONE_LAYOUT_FULL_SCREEN } from '../services/ThemeService'

@Component
export struct LaunchScreen {
  @State private canvasWidth: number = 0
  @State private canvasHeight: number = 0
  @State private artworkY: number = 0
  private mainWindow?: window.Window
  onReadyToExit: () => void = () => {}
  @State private artReady: boolean = false
  @State private artOpacity: number = 0.28
  private animationStarted: boolean = false
  private holdTimer: number = -1

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    window.getLastWindow(context).then((mainWindow: window.Window) => {
      this.mainWindow = mainWindow
      this.updateCanvasSize()
    }).catch(() => this.onReadyToExit())
  }

  private updateCanvasSize(): void {
    if (this.mainWindow === undefined) return
    const rect = this.mainWindow.getWindowProperties().windowRect
    this.canvasWidth = this.getUIContext().px2vp(rect.width)
    this.canvasHeight = this.getUIContext().px2vp(rect.height)
    this.artworkY = PHONE_LAYOUT_FULL_SCREEN ? 0 : -this.getUIContext().px2vp(
      this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height)
  }

  private landscape(): boolean {
    return this.canvasHeight > 0 && this.canvasWidth > this.canvasHeight
  }

  private startAnimation(): void {
    if (this.animationStarted) return
    this.animationStarted = true
    this.getUIContext().animateTo({
      duration: 450,
      curve: Curve.Linear,
      onFinish: () => {
        this.holdTimer = setTimeout(() => {
          this.holdTimer = -1
          this.onReadyToExit()
        }, 100)
      }
    }, () => {
      this.artOpacity = 1
    })
  }

  aboutToDisappear(): void {
    if (this.holdTimer !== -1) {
      clearTimeout(this.holdTimer)
      this.holdTimer = -1
    }
  }

  build() {
    Stack() {
      if (this.canvasWidth > 0 && this.canvasHeight > 0) {
        Stack() {
          Image(this.landscape() ? $r('app.media.buddy_launch_landscape_smooth') : $r('app.media.buddy_launch_smooth'))
            .width(this.canvasWidth)
            .height(this.canvasHeight)
            .position({ x: 0, y: this.artworkY })
            .objectFit(ImageFit.Cover)
            .opacity(this.artOpacity)
            .onComplete((event) => {
              if (event?.loadingStatus === 1) {
                this.artReady = true
                this.startAnimation()
              }
            })
            .onError(() => this.onReadyToExit())
          Column({ space: 12 }) {
            BuddyIcon({ edgeLength: 92, radius: 24, launch: true, start: this.artReady })
            Text('Turbo AI Lab')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.launch_text'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .translate({ y: '-2%' })
        }
        .width('100%')
        .height('100%')
        .opacity(this.artReady ? 1 : 0)
      }
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .backgroundColor('#08172D')
    .blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN)
    .onAreaChange(() => this.updateCanvasSize())
  }
}
