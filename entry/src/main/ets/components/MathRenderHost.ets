import { webview } from '@kit.ArkWeb'
import { common } from '@kit.AbilityKit'
import { mathRenderer } from '../services/MathRenderer'

// A single local typesetter, mounted only after the first formula is encountered.
@Component
export struct MathRenderHost {
  private controller: webview.WebviewController = new webview.WebviewController()

  aboutToAppear(): void {
    mathRenderer.attach(this.getUIContext().getHostContext() as common.UIAbilityContext, (script: string) => {
      this.controller.runJavaScript(script).catch(() => {})
    })
  }

  aboutToDisappear(): void { mathRenderer.detach() }

  build() {
    Web({ src: $rawfile('mathjax/index.html'), controller: this.controller })
      .javaScriptAccess(true).domStorageAccess(false).fileAccess(false).onlineImageAccess(false)
      .javaScriptProxy({ object: mathRenderer, name: 'nativeMath', methodList: ['ready', 'complete'],
        controller: this.controller })
      .width(1).height(1).opacity(0.01).hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
  }
}
