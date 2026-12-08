import { BuddyIcon } from './BuddyIcon'

@Component
export struct AppHeader {
  @Prop status: string = ''
  @Prop modelLoaded: boolean = false
  @Prop statusColor: ResourceColor = $r('app.color.text_muted')
  @Prop newChatEnabled: boolean = true
  @Prop showNewChat: boolean = true
  @Prop actionLabel: string = ''
  @Prop actionEnabled: boolean = true
  @Prop compact: boolean = false
  @Prop showAboutInAppMenu: boolean = false
  onSettings: () => void = () => {}
  onAbout: () => void = () => {}
  onNewChat: () => void = () => {}
  onAction: () => void = () => {}

  @Builder
  private AppMenuItem(label: string, icon: Resource, action: () => void) {
    MenuItem() {
      Row({ space: 10 }) {
        SymbolGlyph(icon)
          .fontSize(20)
          .fontColor([$r('app.color.text_secondary')])
        Text(label)
          .fontSize(14)
          .fontColor($r('app.color.text_title'))
      }
      .height(40)
      .width('100%')
      .padding({ left: 10, right: 10 })
    }
    .backgroundColor(Color.Transparent)
    .borderRadius(6)
    .stateStyles({
      normal: {
        .backgroundColor(Color.Transparent)
      },
      pressed: {
        .backgroundColor($r('app.color.selected_background'))
      },
      clicked: {
        .backgroundColor($r('app.color.selected_background'))
      }
    })
    .onClick(action)
  }

  @Builder
  private AppMenu() {
    Menu() {
      this.AppMenuItem('设置', $r('sys.symbol.gearshape'), () => this.onSettings())
      if (this.showAboutInAppMenu) {
        this.AppMenuItem('关于', $r('sys.symbol.info_circle'), () => this.onAbout())
      }
    }
    .width(156)
    .borderRadius($r('app.float.button_radius'))
    .backgroundColor($r('app.color.dialog'))
  }

  build() {
    Row({ space: 10 }) {
      if (this.compact) {
        Button({ type: ButtonType.Normal }) {
          BuddyIcon({ loaded: this.modelLoaded })
        }
        .width(38)
        .height(38)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText('打开应用菜单')
        .bindMenu(this.AppMenu, {
          backgroundColor: $r('app.color.dialog'),
          backgroundBlurStyle: BlurStyle.NONE,
          borderRadius: $r('app.float.button_radius'),
          outlineColor: $r('app.color.border'),
          outlineWidth: 1
        })
      } else {
        BuddyIcon({ loaded: this.modelLoaded })
      }
      Column({ space: 2 }) {
        Text('Turbo AI Lab')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_title'))
          .translate({ y: '3px' })
        Text(this.status)
          .fontSize(12)
          .fontColor(this.statusColor)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.MARQUEE })
          .marqueeOptions({ start: true, step: 1, loop: -1, delay: 1000, fadeout: true,
            marqueeUpdatePolicy: MarqueeUpdatePolicy.PRESERVE_POSITION })
          .id('app-header-status')
          .width('100%')
          .height(18)
          .translate({ y: '-3px' })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

        Button(this.showNewChat ? '新对话' : this.actionLabel)
          .visibility(this.showNewChat || this.actionLabel.length > 0 ? Visibility.Visible : Visibility.Hidden)
          .enabled(this.showNewChat ? this.newChatEnabled : this.actionEnabled)
          .height(40)
          .width(78)
          .fontSize(15)
          .fontWeight(FontWeight.Normal)
          .fontColor(this.showNewChat ? $r('app.color.button_secondary_text') : $r('app.color.tag_green_text'))
          .backgroundColor(this.showNewChat ? $r('app.color.button_secondary_background') : $r('app.color.gallery_entry_background'))
          .borderRadius(this.showNewChat ? $r('app.float.button_radius') : 8)
          .padding(0)
          .margin({ right: 4 })
          .onClick(() => {
            if (this.showNewChat) {
              this.onNewChat()
              return
            }
            this.onAction()
          })
    }
    .width('100%')
    .height(50)
  }
}
