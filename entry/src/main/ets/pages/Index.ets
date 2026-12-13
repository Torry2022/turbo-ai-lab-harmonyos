import { MathRenderHost } from '../components/MathRenderHost'
import { usesLaya } from '../models/LayaModelConfig'
// Derived from Turbo1123/turbo-ai-chat-harmonyos and subsequently modified.
// See README.md and Git history for provenance and change details.

import { common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { KeyCode } from '@kit.InputKit'
import { curves, FrameCallback, KeyboardAvoidMode, window } from '@kit.ArkUI'
import { AppHeader } from '../components/AppHeader'
import { DesktopTitleBar } from '../components/DesktopTitleBar'
import { DesktopHelpDialog, HelpDialogPage } from '../components/DesktopHelpDialog'
import { ApiServerTab } from '../components/ApiServerTab'
import { ApiUsageDialog } from '../components/ApiUsageDialog'
import { DecisionDialog } from '../components/DecisionDialog'
import { PhoneTabs } from '../components/PhoneTabs'
import { BottomTabs } from '../components/BottomTabs'
import { BuiltinModelInstallDialog } from '../components/BuiltinModelInstallDialog'
import {
  DownloadTaskButton, DownloadTaskPoint, DOWNLOAD_TASK_BUTTON_SIZE, clampDownloadTaskTop, downloadTaskDockX
} from '../components/DownloadTaskButton'
import { DOWNLOAD_TASK_PANEL_ID, DownloadPanelSnapshot, DownloadTaskFrame, DownloadTaskMotion }
  from '../components/DownloadTaskMotion'
import { ChatTab } from '../components/ChatTab'
import { ChatContextDialog } from '../components/ChatContextDialog'
import { ChatContextSnapshot } from '../models/ChatTypes'
import { ChatShareDialog } from '../components/ChatShareDialog'
import { ChatShareTurn, collectChatShareTurns } from '../utils/chatShare'
import { CHAT_TABLE_SCROLL_PREFIX } from '../utils/markdownTable'
import { ChatHistoryPanel } from '../components/ChatHistoryPanel'
import { ChatRunTicker } from '../components/ChatRunTicker'
import { DeleteModelDialog } from '../components/DeleteImportedModelDialog'
import { LaunchScreen } from '../components/LaunchScreen'
import { ModelLoadDialog } from '../components/ModelLoadDialog'
import { ModelTrialHistoryDialog } from '../components/ModelTrialHistoryDialog'
import { ModelMarketDialog } from '../components/ModelMarketDialog'
import { ModelTab } from '../components/ModelTab'
import { MonitorTab } from '../components/MonitorTab'
import { DIALOG_MOTION_DURATION } from '../components/DialogMotion'
import { PHONE_LAYOUT_FULL_SCREEN, themeService } from '../services/ThemeService'
import { ChatViewModel } from '../state/ChatViewModel'

interface DownloadTaskMotionState {
  snapshot: DownloadPanelSnapshot
  dock: DownloadTaskPoint
  open: boolean
}

@Entry
@Component
struct Index {
  @StorageLink('mathRendererNeeded') private mathRendererNeeded: boolean = false
  @State private showTrialHistory: boolean = false
  @State @Watch('onSettingsChanged') private shareReplyId: number = 0
  private shareTurns: ChatShareTurn[] = []
  @State private viewModel: ChatViewModel = new ChatViewModel()
  @State private showLaunch: boolean = true
  @StorageLink('appInForeground') @Watch('onAppForegroundChanged') private appInForeground: boolean = true
  @State private launchOpacity: number = 1
  private launchExiting: boolean = false
  @State private activeTab: number = 0
  @State private transitionTab: number = 0
  @State private visibleTabs: number = 1
  private tabTransitionSerial: number = 0
  @State @Watch('onSettingsChanged') private helpDialog: HelpDialogPage = ''
  @State private helpOpenedFromSettings: boolean = false
  @State private helpContentOpacity: number = 1
  @State private helpPageChanging: boolean = false
  @State @Watch('onSettingsChanged') private showDecision: boolean = false
  @State @Watch('onSettingsChanged') private apiUsageMode: string = ''
  @State @Watch('onSettingsChanged') private shownContext: ChatContextSnapshot | undefined = undefined
  @State private apiUsageExample: string = ''
  @State private dialogExitBlocking: boolean = false
  @State private stateVersion: number = 0
  @State private modelCardDragging: boolean = false
  @State private generationExpanded: boolean = false
  @State private chatRuntimeOverride: boolean | undefined = undefined
  @State private decisionRuntimeOverride: boolean | undefined = undefined
  @State private embeddingRuntimeOverride: boolean | undefined = undefined
  @State private rerankRuntimeOverride: boolean | undefined = undefined
  @State private downloadDockRight: boolean = true
  @State private downloadDockTop: number = -1
  @State private downloadTaskMotion: DownloadTaskMotionState | undefined = undefined
  @State private downloadTaskMotionActive: boolean = false
  @State private windowWidth: number = 0
  @State private windowHeight: number = 0
  private lastBackTime: number = 0
  private newChatKeyHeld: boolean = false
  private focusScope: string = ''
  private focusTimer: number = -1
  private abilityContext?: common.UIAbilityContext
  private mainWindow?: window.Window
  @State private desktopTitleVisible: boolean = false
  @State private desktopTitleHeight: number = 37
  @State private desktopControlsWidth: number = 148
  private readonly onTitleButtonRectChange = (rect: window.TitleButtonRect): void => {
    this.desktopControlsWidth = rect.width + rect.right
  }
  @State private topInset: number = 0
  @State private bottomInset: number = 0
  @State private keyboardVisible: boolean = false
  @State private shareKeyboardTop: number = -1
  @State private decisionKeyboardTop: number = -1
  @State private chatInputExpanded: boolean = false
  @State private chatComposerHeight: number = 64
  @State private phoneHistoryOpen: boolean = false
  @State private phoneTabBarHidden: boolean = false
  private phoneTabBarScrollDelta: number = 0
  private readonly onKeyboardWillShow = (info: window.KeyboardInfo): void => {
    this.updateKeyboardVisibility(true, info)
  }
  private readonly onKeyboardWillHide = (info: window.KeyboardInfo): void => {
    this.updateKeyboardVisibility(false, info)
  }

  private updateKeyboardVisibility(visible: boolean, info: window.KeyboardInfo): void {
    const sharing = this.shareReplyId > 0
    const decision = this.focusScope === 'decision-dialog'
    const keyboardTop = (sharing || decision) && visible && info.endRect.height > 0 ?
      this.getUIContext().px2vp(info.endRect.top - (this.mainWindow?.getWindowProperties().windowRect.top ?? 0)) : -1
    if (sharing ? this.shareKeyboardTop === keyboardTop :
      this.keyboardVisible === visible && (!decision || this.decisionKeyboardTop === keyboardTop)) return
    const update = (): void => {
      if (sharing) this.shareKeyboardTop = keyboardTop
      else {
        this.keyboardVisible = visible
        if (decision) this.decisionKeyboardTop = keyboardTop
      }
    }
    const config = info.config
    if (!info.animated || config === undefined) {
      update()
      return
    }
    const options: AnimateParam = { duration: config.duration ?? 0, curve: Curve.Linear }
    const parameters = config.param
    if (parameters !== undefined && parameters.length >= 4) {
      if (config.curve === window.WindowAnimationCurve.CUBIC_BEZIER) {
        options.curve = curves.cubicBezierCurve(parameters[0], parameters[1], parameters[2], parameters[3])
      } else if (config.curve === window.WindowAnimationCurve.INTERPOLATION_SPRING) {
        options.curve = curves.interpolatingSpring(parameters[0], parameters[1], parameters[2], parameters[3])
      }
    }
    // Restore the tab-bar space in the same animation as the system's RESIZE avoidance.
    this.getUIContext().animateTo(options, update)
  }
  private readonly onAvoidAreaChange = (event: window.AvoidAreaOptions): void => {
    if (event.type === window.AvoidAreaType.TYPE_SYSTEM) {
      this.topInset = this.getUIContext().px2vp(event.area.topRect.height)
    }
    if (event.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
      this.bottomInset = this.getUIContext().px2vp(event.area.bottomRect.height)
    }
  }

  onBackPress(): boolean {
    if (this.dialogExitBlocking || this.downloadTaskMotionActive) return true
    if (this.keyboardVisible && (this.focusScope === 'market-dialog' || this.focusScope === 'decision-dialog')) {
      this.getUIContext().getFocusController().clearFocus()
      return true
    }
    if (this.shownContext !== undefined) {
      this.shownContext = undefined
      return true
    }
    if (this.apiUsageMode.length > 0) {
      this.apiUsageMode = ''
      return true
    }
    if (this.dismissDecisionDialog()) return true
    if (this.helpDialog.length > 0) {
      this.backHelpDialog()
      return true
    }
    if (this.shareReplyId > 0 && this.shareKeyboardTop >= 0) {
      this.getUIContext().getFocusController().clearFocus()
      return true
    }
    if (this.dismissShareDialog() || this.dismissModelDialog()) {
      return true
    }
    if (this.chatInputExpanded) {
      if (this.keyboardVisible) {
        this.getUIContext().getFocusController().clearFocus()
      } else {
        this.chatInputExpanded = false
      }
      return true
    }
    if (this.viewModel.closeHistoryDrawer()) return true
    const now: number = Date.now()
    if (now - this.lastBackTime < 2000) {
      this.abilityContext?.terminateSelf().catch((_err: Error) => {
        this.showToast('退出失败', 1500)
      })
      return true
    }
    this.lastBackTime = now
    this.showToast('再按一次退出', 2000)
    return true
  }

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    this.viewModel.bindNotify(() => {
      this.stateVersion++
      this.updateModalFocus()
    }, (callback: () => void) => {
      this.getUIContext().postFrameCallback(new StreamingDisplayFrame(callback))
    })
    this.viewModel.bindToast((message: string) => {
      this.showToast(message, 1800)
    })
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.abilityContext = context
    window.getLastWindow(context).then((mainWindow: window.Window) => {
      this.mainWindow = mainWindow
      if (deviceInfo.deviceType === '2in1') {
        this.desktopTitleHeight = mainWindow.getWindowDecorHeight()
        this.onTitleButtonRectChange(mainWindow.getTitleButtonRect())
        mainWindow.on('windowTitleButtonRectChange', this.onTitleButtonRectChange)
        mainWindow.setWindowDecorVisible(false)
        this.desktopTitleVisible = true
      }
      this.topInset = this.getUIContext().px2vp(mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height)
      this.bottomInset = this.getUIContext().px2vp(
        mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect.height)
      mainWindow.on('avoidAreaChange', this.onAvoidAreaChange)
      mainWindow.on('keyboardWillShow', this.onKeyboardWillShow)
      mainWindow.on('keyboardWillHide', this.onKeyboardWillHide)
    }).catch(() => {})
    this.viewModel.initialize(context)
  }

  private finishLaunch(): void {
    if (this.launchExiting) return
    this.launchExiting = true
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut,
      onFinish: () => {
        this.showLaunch = false
        themeService.finishLaunch()
        this.updateModalFocus(true)
      }
    }, () => {
      this.launchOpacity = 0
    })
  }

  onPageShow(): void {
    this.viewModel.setConversationTitleActive(true)
  }

  private onAppForegroundChanged(): void {
    this.viewModel.setAppForeground(this.appInForeground)
  }

  onPageHide(): void {
    this.viewModel.setConversationTitleActive(false)
  }

  aboutToDisappear(): void {
    if (this.desktopTitleVisible) {
      this.mainWindow?.off('windowTitleButtonRectChange', this.onTitleButtonRectChange)
    }
    this.mainWindow?.off('avoidAreaChange', this.onAvoidAreaChange)
    this.mainWindow?.off('keyboardWillShow', this.onKeyboardWillShow)
    this.mainWindow?.off('keyboardWillHide', this.onKeyboardWillHide)
    clearTimeout(this.focusTimer)
    this.downloadTaskMotion?.snapshot.image.release().catch(() => {})
    this.viewModel.dispose()
  }

  private modalFocusId(): string {
    if (this.shownContext !== undefined) return 'chat-context-dialog'
    if (this.apiUsageMode.length > 0) return 'api-usage-dialog'
    if (this.showDecision) return this.viewModel.showModelLoadDialog ? 'load-dialog' : 'decision-dialog'
    if (this.helpDialog.length > 0) return 'desktop-help-dialog'
    if (this.viewModel.showDeleteModelDialog) return 'delete-dialog'
    if (this.viewModel.showModelMarketDialog) return 'market-dialog'
    if (this.viewModel.showBuiltinModelInstallDialog) return 'install-dialog'
    if (this.viewModel.showModelLoadDialog) return 'load-dialog'
    if (this.showTrialHistory) return 'trial-history-dialog'
    if (this.shareReplyId > 0) return 'chat-share-dialog'
    return 'app-content'
  }

  private openChatShare(replyId: number): void {
    const turns = collectChatShareTurns(this.viewModel.messages)
    if (!turns.some((turn: ChatShareTurn) => turn.id === replyId)) return
    this.shareTurns = turns
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE)
    this.keyboardVisible = false
    this.shareReplyId = replyId
  }

  private dismissShareDialog(): boolean {
    if (this.shareReplyId === 0) return false
    if (this.shareKeyboardTop >= 0) this.getUIContext().getFocusController().clearFocus()
    this.shareReplyId = 0
    this.shareKeyboardTop = -1
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    this.shareTurns = []
    return true
  }

  private dismissDecisionDialog(): boolean {
    if (!this.showDecision) return false
    if (this.viewModel.showModelLoadDialog) return this.viewModel.dismissTopDialogIfIdle()
    this.showDecision = false
    return true
  }

  private dismissModelDialog(): boolean {
    if (this.showTrialHistory) {
      this.showTrialHistory = false
      return true
    }
    if (this.viewModel.showBuiltinModelInstallDialog) {
      this.switchDownloadTaskSurface(false)
      return true
    }
    return this.viewModel.dismissTopDialogIfIdle()
  }

  private switchDownloadTaskSurface(open: boolean): void {
    if (this.downloadTaskMotionActive || !open && !this.viewModel.showBuiltinModelInstallDialog) return
    if (open && this.viewModel.openCompletedModelDownload()) {
      this.changeTab(1)
      return
    }
    if (!this.viewModel.modelDownloadTaskActive) {
      if (!open) this.viewModel.closeBuiltinModelInstallDialog()
      return
    }
    if (open) {
      this.downloadTaskMotionActive = true
      this.viewModel.openModelDownloadTask()
      const context = this.getUIContext()
      context.postFrameCallback(new DownloadTaskFrame(() => {
        context.postFrameCallback(new DownloadTaskFrame(() => { this.captureDownloadTaskMotion(true) }))
      }))
    } else {
      this.viewModel.disableDownloadAutoLoad()
      this.captureDownloadTaskMotion(false)
    }
  }

  private captureDownloadTaskMotion(open: boolean): void {
    if (!this.viewModel.showBuiltinModelInstallDialog) {
      this.downloadTaskMotionActive = false
      return
    }
    const context = this.getUIContext()
    try {
      const rect = context.getComponentUtils().getRectangleById(DOWNLOAD_TASK_PANEL_ID)
      const root = context.getComponentUtils().getRectangleById('model-download-motion-root')
      if (rect.size.width <= 0 || rect.size.height <= 0) throw new Error('下载窗口尚未完成布局')
      const size = DOWNLOAD_TASK_BUTTON_SIZE / 2
      const dock: DownloadTaskPoint = {
        x: context.vp2px(downloadTaskDockX(this.windowWidth, this.downloadDockRight, this.sideNavigationWidth()) + size),
        y: context.vp2px(clampDownloadTaskTop(this.downloadDockTop >= 0 ? this.downloadDockTop : this.windowHeight,
          this.windowHeight, this.topInset, this.downloadTaskDockBottomInset()) + size)
      }
      const snapshot: DownloadPanelSnapshot = {
        image: context.getComponentSnapshot().getSync(DOWNLOAD_TASK_PANEL_ID, { scale: 0.72 }),
        x: rect.windowOffset.x - root.windowOffset.x, y: rect.windowOffset.y - root.windowOffset.y,
        width: rect.size.width, height: rect.size.height
      }
      this.downloadTaskMotion = { snapshot, dock, open }
      this.downloadTaskMotionActive = true
    } catch (_) {
      this.downloadTaskMotionActive = false
      if (open) this.updateModalFocus(true)
      else this.viewModel.closeBuiltinModelInstallDialog()
    }
  }

  private finishDownloadTaskMotion(): void {
    const motion = this.downloadTaskMotion
    if (motion === undefined) return
    if (!motion.open && this.viewModel.showBuiltinModelInstallDialog) this.viewModel.closeBuiltinModelInstallDialog()
    this.downloadTaskMotion = undefined
    this.downloadTaskMotionActive = false
    motion.snapshot.image.release().catch(() => {})
    this.updateModalFocus(true)
  }

  private updateModalFocus(force: boolean = false): void {
    const id = this.modalFocusId()
    if (!force && this.focusScope === id) return
    if (this.focusScope === 'decision-dialog' && id !== 'decision-dialog') this.decisionKeyboardTop = -1
    const inputDialog = id === 'market-dialog' || id === 'decision-dialog'
    const previousInputDialog = this.focusScope === 'market-dialog' || this.focusScope === 'decision-dialog'
    if (inputDialog !== previousInputDialog && this.shareReplyId === 0) {
      this.getUIContext().setKeyboardAvoidMode(inputDialog ? KeyboardAvoidMode.OFFSET : KeyboardAvoidMode.RESIZE)
    }
    if (id === 'app-content' && this.focusScope.length > 0 && this.focusScope !== id &&
      !this.downloadTaskMotionActive) {
      this.dialogExitBlocking = true
    } else if (id !== 'app-content') {
      this.dialogExitBlocking = false
    }
    this.focusScope = id
    clearTimeout(this.focusTimer)
    this.focusTimer = setTimeout(() => {
      this.dialogExitBlocking = false
      if (this.showLaunch) return
      try {
        const controller = this.getUIContext().getFocusController()
        const target = this.modalFocusId()
        if (target === 'app-content') controller.clearFocus()
        else controller.requestFocus(target)
      } catch (_) {
      }
    }, this.dialogExitBlocking ? DIALOG_MOTION_DURATION + 20 : 0)
  }

  private onSettingsChanged(): void {
    this.updateModalFocus(true)
  }

  private changeTab(index: number): void {
    if (index === this.activeTab) {
      return
    }
    this.chatInputExpanded = false
    this.phoneTabBarHidden = false
    this.phoneTabBarScrollDelta = 0
    if (index !== 0) {
      if (this.viewModel.speechRecognitionStarting) {
        this.viewModel.cancelSpeechRecognition()
      } else {
        this.viewModel.stopSpeechRecognition()
      }
    }
    const serial = ++this.tabTransitionSerial
    this.visibleTabs |= 1 << index
    this.activeTab = index
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseOut,
      onFinish: () => {
        if (serial === this.tabTransitionSerial) {
          this.visibleTabs = 1 << this.activeTab
        }
      }
    }, () => {
      this.transitionTab = index
    })
    if (index === 2) {
      this.viewModel.refreshApiServerAddress()
    }
  }

  private newChat(): void {
    this.chatInputExpanded = false
    this.viewModel.closeHistoryDrawer()
    this.viewModel.newChat()
    this.changeTab(0)
  }

  private showMenuInfo(about: boolean): void {
    if (this.helpPageChanging) return
    this.helpOpenedFromSettings = about && this.helpDialog === 'settings'
    if (this.helpOpenedFromSettings) {
      this.switchHelpPage('about')
    } else {
      this.helpDialog = about ? 'about' : 'shortcuts'
    }
  }

  private switchHelpPage(page: HelpDialogPage): void {
    if (this.helpPageChanging || this.helpDialog === page) return
    this.helpPageChanging = true
    const ui = this.getUIContext()
    ui.animateTo({
      duration: 80,
      curve: Curve.EaseIn,
      onFinish: () => {
        this.helpDialog = page
        // Lay out the next page before fading its content in.
        ui.postFrameCallback(new StreamingDisplayFrame(() => {
          ui.animateTo({
            duration: 150,
            curve: Curve.EaseOut,
            onFinish: () => { this.helpPageChanging = false }
          }, () => { this.helpContentOpacity = 1 })
        }))
      }
    }, () => { this.helpContentOpacity = 0.1 })
  }

  private closeHelpDialog(): void {
    if (this.helpPageChanging) return
    const returnToSettings = this.helpOpenedFromSettings && this.helpDialog !== 'settings'
    this.helpOpenedFromSettings = false
    if (returnToSettings) {
      this.switchHelpPage('settings')
    } else {
      this.helpDialog = ''
    }
  }

  private backHelpDialog(): void {
    if (this.helpDialog === 'license') {
      this.switchHelpPage('licenses')
    } else if (this.helpDialog === 'licenses') {
      this.switchHelpPage('about')
    } else {
      this.closeHelpDialog()
    }
  }

  private handleKey(event: KeyEvent): boolean {
    if (this.dialogExitBlocking || this.downloadTaskMotionActive) return true
    if (event.keyCode === KeyCode.KEYCODE_ESCAPE && event.type === KeyType.Down) {
      if (this.shownContext !== undefined) {
        this.shownContext = undefined
        return true
      }
      if (this.apiUsageMode.length > 0) {
        this.apiUsageMode = ''
        return true
      }
      if (this.dismissDecisionDialog()) return true
      if (this.helpDialog.length > 0) {
        this.backHelpDialog()
        return true
      }
      if (this.dismissShareDialog() || this.dismissModelDialog()) return true
      return this.viewModel.closeHistoryDrawer()
    }
    if (event.keyCode !== KeyCode.KEYCODE_N) {
      return false
    }
    if (event.type === KeyType.Up) {
      this.newChatKeyHeld = false
      return false
    }
    if (this.shownContext !== undefined || this.apiUsageMode.length > 0 || this.showDecision || this.helpDialog.length > 0 || this.activeTab !== 0 || !event.getModifierKeyState?.(['ctrl']) ||
      this.viewModel.showModelLoadDialog || this.viewModel.showBuiltinModelInstallDialog ||
      this.viewModel.showModelMarketDialog || this.viewModel.showDeleteModelDialog) {
      return false
    }
    if (!this.newChatKeyHeld && !this.viewModel.busy && !this.viewModel.generating) {
      this.newChat()
    }
    this.newChatKeyHeld = true
    return true
  }

  private usePhoneTabs(): boolean {
    return this.windowWidth < 600 && PHONE_LAYOUT_FULL_SCREEN
  }

  private mobileNavigationHeight(): number {
    return this.usePhoneTabs() ? 84 : 52
  }

  private downloadTaskBottomInset(): number {
    return this.windowWidth < 600 ? Math.max(this.bottomInset, this.mobileNavigationHeight()) : 0
  }

  private wideNavigationInset(): number {
    return PHONE_LAYOUT_FULL_SCREEN && this.windowWidth >= 600 && !this.keyboardVisible ? this.bottomInset : 0
  }

  private downloadTaskDockBottomInset(): number {
    return this.wideNavigationInset() + this.downloadTaskBottomInset() + (this.activeTab === 0 ? this.chatComposerHeight + 16 : 0)
  }

  private handleLongPageScroll(yOffset: number): void {
    if (!this.usePhoneTabs() || Math.abs(yOffset) < 0.2) return
    if (this.phoneTabBarScrollDelta === 0 || this.phoneTabBarScrollDelta * yOffset > 0) {
      this.phoneTabBarScrollDelta += yOffset
    } else {
      this.phoneTabBarScrollDelta = yOffset
    }
    if (Math.abs(this.phoneTabBarScrollDelta) < 8) return
    this.phoneTabBarHidden = this.phoneTabBarScrollDelta > 0
    this.phoneTabBarScrollDelta = 0
  }

  private setPhoneHistoryOpen(open: boolean): void {
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
      this.phoneHistoryOpen = open
    })
  }

  private finishHistorySwipe(event: GestureEvent): void {
    if (this.usePhoneTabs() && this.activeTab === 0 && !this.phoneHistoryOpen && !this.chatInputExpanded && event.offsetX >= 48) {
      this.setPhoneHistoryOpen(true)
    }
  }

  private sideNavigationWidth(): number {
    return this.windowWidth >= 840 ? 160 : this.windowWidth >= 600 ? 88 : 0
  }

  private pageContentWidth(): number {
    return Math.max(1, Math.min(1280, this.windowWidth - this.sideNavigationWidth() - 2 * this.pagePadding()))
  }

  private pagePadding(): number {
    return this.windowWidth >= 840 ? 24 : this.windowWidth >= 600 ? 20 : 14
  }

  private showToast(message: string, duration: number): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message, duration, bottom: 80 })
    } catch (_) {
    }
  }

  @Builder
  private HeaderShadow() {
    Column() {}
      .height(3)
      .width('100%')
      .opacity(this.windowWidth >= 600 ? 1 : 0)
      .linearGradient({ direction: GradientDirection.Bottom,
        colors: [[$r('app.color.header_shadow'), 0], [Color.Transparent, 1]] })
      .translate({ y: 3 })
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private ChatPage() {
    Column({ space: this.windowWidth < 600 ? 4 : 8 }) {
      if (!this.usePhoneTabs()) {
        ChatRunTicker({
          viewModel: this.viewModel,
          active: this.activeTab === 0,
          compact: this.windowWidth < 600,
          topSpacing: this.windowWidth >= 600 ? 4 : 0
        })
      }
      ChatTab({
        availableHeight: this.windowHeight > 0 ? this.windowHeight : 560,
        onShareImage: (replyId: number): void => { this.openChatShare(replyId) },
        previewTopInset: this.topInset + (this.desktopTitleVisible ? this.desktopTitleHeight : 0),
        previewBottomInset: this.bottomInset,
        compactTicker: this.usePhoneTabs(),
        compactPage: this.windowWidth < 600,
        keyboardVisible: this.keyboardVisible,
        inputExpanded: this.chatInputExpanded,
        onInputExpandedChange: (expanded: boolean): void => { this.chatInputExpanded = expanded },
        onComposerHeightChange: (height: number): void => { this.chatComposerHeight = height },
        contentInset: this.usePhoneTabs() ? this.pagePadding() : 0,
        contentBottomInset: this.usePhoneTabs() && !this.keyboardVisible ? (this.mobileNavigationHeight() + 8) : 0,
        compactHistoryManaged: this.usePhoneTabs(),
        compactHistoryOpen: this.phoneHistoryOpen,
        onCompactHistoryChange: (open: boolean): void => { this.setPhoneHistoryOpen(open) },
        leadingInset: this.windowWidth >= 840 ? this.pagePadding() : 0,
        onRequestModel: () => {
          this.viewModel.updateModelPageCategory('chat')
          this.changeTab(1)
          if (!this.viewModel.loaded) this.showToast('请先加载模型', 1800)
        },
        onViewContext: () => { this.shownContext = this.viewModel.contextForCurrentConversation() },
        viewModel: this.viewModel,
        renderVersion: this.stateVersion,
        active: this.activeTab === 0,
        dialogVisible: this.shareReplyId > 0 || this.shownContext !== undefined || this.apiUsageMode.length > 0 || this.showDecision || this.helpDialog.length > 0 || this.dialogExitBlocking || this.viewModel.showModelLoadDialog || this.viewModel.showBuiltinModelInstallDialog ||
          this.viewModel.showModelMarketDialog || this.viewModel.showDeleteModelDialog
      })
      .padding({ left: this.usePhoneTabs() || this.windowWidth >= 840 ? 0 : this.pagePadding(), right: this.usePhoneTabs() ? 0 : this.pagePadding() })
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    // The window handles system navigation avoidance; the chat page adds only a visual gap.
    .padding({ bottom: this.windowWidth >= 600 ? $r('app.float.wide_bottom_spacing') :
      (this.usePhoneTabs() || this.keyboardVisible ? 0 : this.mobileNavigationHeight() + 8) })
    .opacity(this.usePhoneTabs() || this.transitionTab === 0 ? 1 : 0)
    .visibility(this.usePhoneTabs() || (this.visibleTabs & 1) !== 0 ? Visibility.Visible : Visibility.Hidden)
    .hitTestBehavior(this.activeTab === 0 ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.activeTab === 0 ? 'auto' : 'no-hide-descendants')
    .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 12 })
      .tag('open-phone-chat-history')
      .onActionEnd((event: GestureEvent) => this.finishHistorySwipe(event)))
    .onGestureRecognizerJudgeBegin((_event: BaseGestureEvent, current: GestureRecognizer, others: GestureRecognizer[]) => {
      if (current.getTag() === 'open-phone-chat-history' && others.some((recognizer: GestureRecognizer) =>
        recognizer.getEventTargetInfo()?.getId().startsWith(CHAT_TABLE_SCROLL_PREFIX))) {
        return GestureJudgeResult.REJECT
      }
      return GestureJudgeResult.CONTINUE
    })
  }

  @Builder
  private ModelsPage() {
    ModelTab({
      generationExpanded: this.$generationExpanded,
      chatRuntimeOverride: this.$chatRuntimeOverride,
      decisionRuntimeOverride: this.$decisionRuntimeOverride,
      embeddingRuntimeOverride: this.$embeddingRuntimeOverride,
      rerankRuntimeOverride: this.$rerankRuntimeOverride,
      active: this.appInForeground && this.activeTab === 1,
      onContentScroll: (yOffset: number): void => {
        this.handleLongPageScroll(yOffset)
      },
      decisionReady: this.viewModel.decisionReady,
      decisionStatus: this.viewModel.decisionStatusText(),
      onDecisionTrial: () => { this.showDecision = true },
      onTrialHistory: () => {
        this.showTrialHistory = true
        this.viewModel.refreshModelTrialHistory()
      },
      extendBottom: this.windowWidth >= 600 && !PHONE_LAYOUT_FULL_SCREEN,
      bottomOverlayInset: this.windowWidth < 600 && !this.keyboardVisible && !this.usePhoneTabs() ?
        this.mobileNavigationHeight() : 0,
      downloadOverlayInset: this.downloadTaskBottomInset(),
      viewModel: this.viewModel,
      renderVersion: this.stateVersion,
      onDragStateChange: (dragging: boolean) => {
        this.modelCardDragging = dragging
      }
    })
    .padding({ left: this.pagePadding(), right: this.pagePadding(), top: this.windowWidth < 600 ? 8 : 0 })
    .width(Math.max(1, Math.min(1280 + 2 * this.pagePadding(), this.windowWidth -
      (this.windowWidth >= 840 ? 160 : this.windowWidth >= 600 ? 88 : 0))))
    .height('100%')
    .opacity(this.usePhoneTabs() || this.transitionTab === 1 ? 1 : 0)
    .visibility(this.usePhoneTabs() || (this.visibleTabs & 2) !== 0 ? Visibility.Visible : Visibility.Hidden)
    .hitTestBehavior(this.activeTab === 1 ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.activeTab === 1 ? 'auto' : 'no-hide-descendants')
  }

  @Builder
  private ServicePage() {
    ApiServerTab({
      contentWidth: this.pageContentWidth(),
      onContentScroll: (yOffset: number): void => {
        this.handleLongPageScroll(yOffset)
      },
      decisionStatus: this.viewModel.decisionStatusText(),
      onApiHelp: (mode: 'log' | 'rerank' | 'chat' | 'decision' | 'embedding', example: string) => {
        this.apiUsageMode = mode
        this.apiUsageExample = example
      },
      extendBottom: this.windowWidth >= 600 && !PHONE_LAYOUT_FULL_SCREEN,
      bottomOverlayInset: this.windowWidth < 600 && !this.keyboardVisible && !this.usePhoneTabs() ?
        this.mobileNavigationHeight() : 0,
      viewModel: this.viewModel,
      renderVersion: this.stateVersion,
      loaded: this.viewModel.loaded,
      busy: this.viewModel.busy,
      currentModelName: this.viewModel.currentModel().name,
      apiServerRunning: this.viewModel.apiServerRunning,
      apiServerStarting: this.viewModel.apiServerStarting,
      apiServerPortInput: this.viewModel.apiServerPortInput,
      apiServerRequireKey: this.viewModel.apiServerRequireKey,
      apiServerKey: this.viewModel.apiServerKey,
      apiServerAddress: this.viewModel.apiServerAddress,
      apiServerStatus: this.viewModel.apiServerStatus,
      apiRequestKind: this.viewModel.apiRequestKind,
      apiServerRequestCount: this.viewModel.apiServerRequestCount,
      apiServerLogs: this.viewModel.apiServerLogs
    })
    .padding({ left: this.pagePadding(), right: this.pagePadding(), top: this.windowWidth < 600 ? 8 : 0 })
    .width(Math.max(1, Math.min(1280 + 2 * this.pagePadding(), this.windowWidth -
      (this.windowWidth >= 840 ? 160 : this.windowWidth >= 600 ? 88 : 0))))
    .height('100%')
    .opacity(this.usePhoneTabs() || this.transitionTab === 2 ? 1 : 0)
    .visibility(this.usePhoneTabs() || (this.visibleTabs & 4) !== 0 ? Visibility.Visible : Visibility.Hidden)
    .hitTestBehavior(this.activeTab === 2 ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.activeTab === 2 ? 'auto' : 'no-hide-descendants')
  }

  @Builder
  private MonitorPage() {
    MonitorTab({
      renderVersion: this.stateVersion,
      contentWidth: this.pageContentWidth(),
      onContentScroll: (yOffset: number): void => {
        this.handleLongPageScroll(yOffset)
      },
      extendBottom: this.windowWidth >= 600 && !PHONE_LAYOUT_FULL_SCREEN,
      bottomOverlayInset: this.windowWidth < 600 && !this.keyboardVisible ?
        (this.usePhoneTabs() && this.phoneTabBarHidden ? this.bottomInset : this.mobileNavigationHeight()) : 0,
      viewModel: this.viewModel,
      active: this.activeTab === 3
    })
    .padding({ left: this.pagePadding(), right: this.pagePadding(), top: this.windowWidth < 600 ? 8 : 0 })
    .width(Math.max(1, Math.min(1280 + 2 * this.pagePadding(), this.windowWidth -
      (this.windowWidth >= 840 ? 160 : this.windowWidth >= 600 ? 88 : 0))))
    .height('100%')
    .opacity(this.usePhoneTabs() || this.transitionTab === 3 ? 1 : 0)
    .visibility(this.usePhoneTabs() || (this.visibleTabs & 8) !== 0 ? Visibility.Visible : Visibility.Hidden)
    .hitTestBehavior(this.activeTab === 3 ? HitTestMode.Default : HitTestMode.None)
    .accessibilityLevel(this.activeTab === 3 ? 'auto' : 'no-hide-descendants')
  }

  @Builder
  private PhonePage(index: number) {
    if (index === 0) {
      this.ChatPage()
    }
    else if (index === 1) {
      this.ModelsPage()
    }
    else if (index === 2) {
      this.ServicePage()
    }
    else if (index === 3) {
      this.MonitorPage()
    }
  }

  @Builder
  private MainScreen() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.windowWidth >= 600) {
        Column()
          .width(this.sideNavigationWidth())
          .height('100%')
          .backgroundColor($r('app.color.sidebar_background'))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
      }
      Column()
        .width('100%')
        .height(58)
        .backgroundColor($r('app.color.header_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
      Column({ space: this.windowWidth < 600 ? 0 : 8 }) {
        Column({ space: 0 }) {
          AppHeader({
            compact: this.windowWidth < 600,
            showAboutInAppMenu: deviceInfo.deviceType === 'phone',
            onSettings: () => { this.helpDialog = 'settings' },
            onAbout: () => this.showMenuInfo(true),
            status: this.viewModel.headerStatus(),
            modelLoaded: this.viewModel.loaded,
            statusColor: this.viewModel.headerColor(),
            newChatEnabled: this.viewModel.canManageConversations(),
            showNewChat: this.activeTab === 0,
            actionEnabled: this.activeTab === 2 || !this.viewModel.busy,
            actionLabel: this.activeTab === 1 ? '模型广场' : this.activeTab === 2 ? '接口文档' : '',
            onNewChat: () => {
              this.newChat()
            },
            onAction: () => {
              if (this.activeTab === 1) {
                this.viewModel.openModelMarketDialog()
              } else if (this.activeTab === 2) {
                this.apiUsageExample = ''
                this.apiUsageMode = 'overview'
              }
            }
          })
          .padding({ left: this.pagePadding(), right: this.pagePadding() })
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
        .backgroundColor($r('app.color.header_background'))
        .overlay(this.HeaderShadow(), { align: Alignment.Bottom })
        .zIndex(1)
        if (this.usePhoneTabs()) {
          PhoneTabs({
            activeTab: this.activeTab, keyboardVisible: this.keyboardVisible,
            barHidden: this.phoneTabBarHidden,
            pageContent: (index: number): void => { this.PhonePage(index) },
            onTabChange: (index: number): void => { this.changeTab(index) }
          }).width('100%').layoutWeight(1)
        } else {
        Flex({ direction: this.windowWidth >= 600 ? FlexDirection.RowReverse : FlexDirection.Column }) {
          Stack() {
            this.ChatPage()
            this.ModelsPage()
            this.ServicePage()
            this.MonitorPage()
          }
          .layoutWeight(1)
          .width(this.windowWidth >= 600 ? 0 : '100%')
          .height(this.windowWidth >= 600 ? '100%' : 0)
          .margin({ bottom: this.windowWidth < 600 && !this.keyboardVisible ? -this.mobileNavigationHeight() : 0 })
          .zIndex(this.modelCardDragging ? 10 : 0)
          BottomTabs({
            bottomInset: this.keyboardVisible ? 0 : this.bottomInset,
            onSettings: () => { this.helpDialog = 'settings' },
            activeTab: this.activeTab,
            windowWidth: this.windowWidth,
            onTabChange: (index: number) => {
              this.changeTab(index)
            }
          })
          .width(this.windowWidth >= 600 ? this.sideNavigationWidth() : '100%')
          .height(this.windowWidth >= 600 ? '100%' : this.mobileNavigationHeight())
          .zIndex(this.windowWidth < 600 ? 11 : 0)
          .flexShrink(0)
          .visibility(this.windowWidth < 600 && this.keyboardVisible ? Visibility.None : Visibility.Visible)
        }
        .width('100%')
        .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Start)
      .padding({ top: PHONE_LAYOUT_FULL_SCREEN ? this.topInset : 0,
        bottom: this.windowWidth < 600 && this.keyboardVisible ? 8 : this.wideNavigationInset() })
      .id('app-content')
      .focusable(!this.showLaunch && !this.dialogExitBlocking && this.modalFocusId() === 'app-content')

      if (this.usePhoneTabs() && this.phoneHistoryOpen) {
        Column()
          .width('100%').height('100%').backgroundColor('#66000000')
          .hitTestBehavior(HitTestMode.Block)
          .onClick(() => { this.setPhoneHistoryOpen(false) })
          .transition(TransitionEffect.OPACITY.animation({ duration: 220, curve: Curve.EaseInOut }))
        Column() {
          ChatHistoryPanel({
            viewModel: this.viewModel,
            renderVersion: this.stateVersion,
            closeOnSelection: true,
            onClose: () => { this.setPhoneHistoryOpen(false) }
          })
        }
        .width(Math.max(1, Math.min(280, this.windowWidth - 40)))
        .height('100%')
        .padding({ top: this.topInset, bottom: this.bottomInset })
        .backgroundColor($r('app.color.history_background'))
        .border({ width: { right: 0.5 }, color: $r('app.color.divider') })
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 12 })
          .onActionEnd((event: GestureEvent) => {
            if (event.offsetX <= -48) this.setPhoneHistoryOpen(false)
          }))
        .transition(TransitionEffect.move(TransitionEdge.START).combine(TransitionEffect.OPACITY)
          .animation({ duration: 220, curve: Curve.EaseInOut }))
      }

      if (this.shareReplyId > 0) {
        ChatShareDialog({
          turns: this.shareTurns,
          initialId: this.shareReplyId,
          keyboardTop: this.shareKeyboardTop,
          topInset: this.topInset + (this.desktopTitleVisible ? this.desktopTitleHeight : 0),
          bottomInset: this.bottomInset,
          onClose: () => { this.dismissShareDialog() }
        }).id('chat-share-dialog').focusable(this.modalFocusId() === 'chat-share-dialog')
          .onAppear(() => this.updateModalFocus(true))
      }

      if (this.showTrialHistory) {
        ModelTrialHistoryDialog({
          viewModel: this.viewModel,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          onClose: () => { this.showTrialHistory = false }
        })
        .id('trial-history-dialog')
        .focusable(this.modalFocusId() === 'trial-history-dialog')
        .onAppear(() => this.updateModalFocus(true))
      }
      if (this.viewModel.showModelLoadDialog) {
        ModelLoadDialog({
          viewModel: this.viewModel,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight
        })
        .id('load-dialog')
        .zIndex(this.showDecision ? 1 : 0)
        .focusable(this.modalFocusId() === 'load-dialog')
        .onAppear(() => this.updateModalFocus(true))
      }
      if ((this.viewModel.modelDownloadTaskActive || this.viewModel.modelDownloadCompleted) &&
        !this.downloadTaskMotionActive &&
        this.modalFocusId() === 'app-content' &&
        (this.activeTab !== 0 || (!this.keyboardVisible && !this.chatInputExpanded && !this.phoneHistoryOpen))) {
        DownloadTaskButton({
          viewModel: this.viewModel,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          leftInset: this.sideNavigationWidth(),
          topInset: this.topInset,
          bottomInset: this.downloadTaskDockBottomInset(),
          dockRight: this.$downloadDockRight,
          dockTop: this.$downloadDockTop,
          onOpen: () => { this.switchDownloadTaskSurface(true) }
        })
        .id('download-task-button-host')
      }
      if (this.viewModel.showBuiltinModelInstallDialog) {
        BuiltinModelInstallDialog({
          viewModel: this.viewModel,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          panelHidden: this.downloadTaskMotionActive,
          onDismiss: () => { this.switchDownloadTaskSurface(false) }
        })
        .id('install-dialog')
        .focusable(!this.downloadTaskMotionActive && this.modalFocusId() === 'install-dialog')
        .onAppear(() => this.updateModalFocus(true))
      }
      if (this.viewModel.showModelMarketDialog) {
        ModelMarketDialog({
          viewModel: this.viewModel,
          renderVersion: this.stateVersion,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight
        })
        .id('market-dialog')
        .focusable(this.modalFocusId() === 'market-dialog')
        .onAppear(() => this.updateModalFocus(true))
        .onDisAppear(() => this.updateModalFocus())
      }
      if (this.viewModel.showDeleteModelDialog) {
        DeleteModelDialog({
          viewModel: this.viewModel,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight
        })
        .id('delete-dialog')
        .focusable(this.modalFocusId() === 'delete-dialog')
        .onAppear(() => this.updateModalFocus(true))
      }
      if (this.apiUsageMode.length > 0) {
        ApiUsageDialog({
          mode: this.apiUsageMode,
          example: this.apiUsageExample,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          onClose: () => { this.apiUsageMode = '' }
        })
        .id('api-usage-dialog')
        .focusable(true)
        .onAppear(() => this.updateModalFocus(true))
      }
      if (this.showDecision) {
        DecisionDialog({
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          keyboardTop: this.decisionKeyboardTop,

          modelId: this.viewModel.selectedDecisionModel().id,
          maxOptions: usesLaya(this.viewModel.selectedDecisionModel()) ? 20 : 255,
          modelName: this.viewModel.selectedDecisionModel().shortName,
          supportsImage: this.viewModel.selectedDecisionModel().supportsImage,
          installed: this.viewModel.decisionReady,
          loaded: this.viewModel.loadedDecision()?.id === this.viewModel.decisionSelectedId,
          canLoad: this.viewModel.canLoadDecisionForTrial(),
          switchingModel: this.viewModel.loadedDecision() !== undefined,
          onLoad: () => {
            this.getUIContext().getFocusController().clearFocus()
            this.viewModel.loadDecisionForTrial()
          },
          onDecision: (state: string, type: string, instruction: string, options: string[], labels: string[], imageUri: string) =>
            this.viewModel.runDecision(state, type, instruction, options, labels, [], imageUri),
          onClose: () => {
            this.showDecision = false
            this.viewModel.refreshDecisionReady()
          }
        })
        .id('decision-dialog')
        .focusable(this.modalFocusId() === 'decision-dialog')
        .onAppear(() => this.updateModalFocus(true))
        .onDisAppear(() => this.updateModalFocus())
      }
      if (this.helpDialog.length > 0) {
        DesktopHelpDialog({
          page: this.$helpDialog,
          viewModel: this.viewModel,
          version: this.viewModel.appVersion,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          showAboutInSettings: deviceInfo.deviceType !== 'phone' && !this.desktopTitleVisible,
          returnToSettings: this.helpOpenedFromSettings,
          contentOpacity: this.helpContentOpacity,
          changingPage: this.helpPageChanging,
          onClose: () => this.closeHelpDialog(),
          onBack: () => this.backHelpDialog(),
          onNavigate: (page: HelpDialogPage) => this.switchHelpPage(page),
          onAbout: () => this.showMenuInfo(true)
        })
        .id('desktop-help-dialog')
        .focusable(true)
        .onAppear(() => this.updateModalFocus(true))
      }
      if (this.shownContext !== undefined) {
        ChatContextDialog({
          snapshot: this.shownContext,
          availableWidth: this.windowWidth,
          availableHeight: this.windowHeight,
          onClose: () => { this.shownContext = undefined }
        })
          .id('chat-context-dialog')
          .focusable(true)
          .onAppear(() => this.updateModalFocus(true))
      }
      if (this.dialogExitBlocking) {
        Column()
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.Block)
          .onClick(() => {})
      }
      if (this.downloadTaskMotionActive) {
        Column().width('100%').height('100%').hitTestBehavior(HitTestMode.Block).onClick(() => {}).zIndex(14)
      }
      if (this.downloadTaskMotion !== undefined) {
        DownloadTaskMotion({
          snapshot: this.downloadTaskMotion.snapshot,
          dock: this.downloadTaskMotion.dock,
          widthPx: this.getUIContext().vp2px(this.windowWidth),
          heightPx: this.getUIContext().vp2px(this.windowHeight),
          targetSizePx: this.getUIContext().vp2px(DOWNLOAD_TASK_BUTTON_SIZE * 0.76),
          opening: this.downloadTaskMotion.open,
          onComplete: () => { this.finishDownloadTaskMotion() }
        })
      }
    }
    .width('100%')
    .height('100%')
    .id('model-download-motion-root')
    .backgroundColor(this.windowWidth < 600 ? $r('app.color.page_compact') : $r('app.color.page'))
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      this.windowWidth = Number(newArea.width)
      this.windowHeight = Number(newArea.height)
    })
  }

  build() {
    Stack() {
      if (this.mathRendererNeeded) { MathRenderHost() }
      Column() {
        if (this.desktopTitleVisible) {
          DesktopTitleBar({
            mainWindow: this.mainWindow,
            barHeight: this.desktopTitleHeight,
            controlsWidth: this.desktopControlsWidth,
            busy: this.viewModel.busy,
            onNewChat: () => this.newChat(),
            onSettings: () => { this.helpDialog = 'settings' },
            onShortcuts: () => this.showMenuInfo(false),
            onAbout: () => this.showMenuInfo(true)
          })
          .enabled(!this.showLaunch && !this.dialogExitBlocking && this.modalFocusId() === 'app-content')
        }
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(this.windowWidth < 600 ? $r('app.color.page_compact') : $r('app.color.page'))
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          this.MainScreen()
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.windowWidth < 600 ? $r('app.color.page_compact') : $r('app.color.page'))
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      if (this.showLaunch) {
        LaunchScreen({
          onReadyToExit: () => this.finishLaunch()
        })
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.Block)
          .opacity(this.launchOpacity)
          .zIndex(100)
      }
    }
    .width('100%')
    .height('100%')
    .onKeyEvent((event: KeyEvent): boolean => this.handleKey(event))
  }
}

class StreamingDisplayFrame extends FrameCallback {
  private callback: () => void

  constructor(callback: () => void) {
    super()
    this.callback = callback
  }

  onFrame(_frameTimeInNano: number): void {
    this.callback()
  }
}
