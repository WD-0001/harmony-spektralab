import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window, display } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      // 这个界面是固定深色的（Index.ets 里颜色全写死，不随主题切换），
      // 所以不能跟随系统：系统切到浅色后，状态栏和底部手势条会变成白底，
      // 在深色界面上就是上下两条白条。锁成深色，系统栏才会跟着变黑。
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
      this.enterImmersive(windowStage);
      this.fitDesktopWindow(windowStage);
    });
  }

  /**
   * 沉浸式：内容铺满整块屏幕，背景一直画到系统栏底下，但**两个系统栏都保留**。
   *
   * 原来的做法是把状态栏和底部手势条一起藏掉（setWindowSystemBarEnable([])），
   * 结果 AGC 的 UX 测试在「导航栏」一项上判不通过 —— 底部手势条是系统级交互，
   * 应用单方面藏掉，用户上滑回桌面的手势区就和界面底部控件重叠了。规范要的是
   * 「背景沉浸 + 内容避让」，不是「把栏干掉」。
   *
   * 所以现在：
   *   setWindowLayoutFullScreen(true)          —— 允许背景画到栏下方，导航条底下
   *                                               才是应用自己的底色（沉浸背景）；
   *   setWindowSystemBarEnable([...])          —— 状态栏和导航条都留着；
   *   避让交给页面自己做（Index.ets 的 syncSafeArea 量出高度后加 padding）。
   */
  private enterImmersive(windowStage: window.WindowStage): void {
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      win.setWindowLayoutFullScreen(true).catch((e: Error) => {
        hilog.warn(DOMAIN, 'testTag', '全屏设置失败: %{public}s', e.message);
      });
      // 显示系统栏之后**立刻**量一次安全区。
      //
      // 顺序很重要：页面 aboutToAppear 跑得比这里早，那时状态栏还是藏着的，
      // 量出来是 0 —— 于是顶栏压在状态栏底下、点不到（真机上就是这么发现的）。
      // 所以量的人必须是这里，量完把值塞进 AppStorage，页面用 @StorageLink 接。
      win.setWindowSystemBarEnable(['status', 'navigation']).then(() => {
        this.publishSafeArea(win);
      }).catch((e: Error) => {
        hilog.warn(DOMAIN, 'testTag', '显示系统栏失败: %{public}s', e.message);
        this.publishSafeArea(win);
      });
      // 旋转、手势导航切换、状态栏进出都会改变安全区，跟着更新
      win.on('avoidAreaChange', () => {
        this.publishSafeArea(win);
      });
      this.applyOrientation(win);
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '取主窗口失败: %{public}s', JSON.stringify(e));
    }
  }

  /**
   * 按设备类型定方向。
   *
   * 为什么不在 module.json5 里写死：`orientation` 是 ability 级配置，对全部
   * deviceTypes 一视同仁。平板要锁横屏、手机必须竖屏，一个字段满足不了两边。
   *
   *   手机    PORTRAIT —— 竖屏为主。手机版是相机优先的单栏布局，横屏取景
   *                        反而别扭；进全屏看图/对照时再临时放开（后续做）。
   *   平板    AUTO_ROTATION_LANDSCAPE —— 锁横屏但允许 180° 翻转。三栏布局
   *                        要 1150vp 以上才展开，竖屏下画布会被挤成一条。
   *   2in1    不设 —— 电脑是自由窗口，没有"横竖屏"这回事，调这个接口可能
   *                        反过来改掉窗口尺寸，而尺寸归 fitDesktopWindow() 管。
   */
  private applyOrientation(win: window.Window): void {
    const type: string = deviceInfo.deviceType;
    if (type === '2in1') {
      return;
    }
    const want: window.Orientation = type === 'phone'
      ? window.Orientation.PORTRAIT
      : window.Orientation.AUTO_ROTATION_LANDSCAPE;
    win.setPreferredOrientation(want)
      .catch((e: Error) => {
        // 设不上也不影响用：不写 orientation 时系统按传感器走，最坏是多转两下
        hilog.warn(DOMAIN, 'testTag', '设置屏幕方向失败: %{public}s', e.message);
      });
  }

  /**
   * 把状态栏 / 导航条 / 挖孔占掉的高度（vp）交给页面。
   *
   * vp = px / densityPixels，页面拿到就能直接当 padding 用。
   */
  private publishSafeArea(win: window.Window): void {
    try {
      const density: number = display.getDefaultDisplaySync().densityPixels;
      const area: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      let top: number = area.topRect.height;
      let bottom: number = area.bottomRect.height;
      // 手势导航时，底部那条指示条**不在** TYPE_SYSTEM 里：SYSTEM 的 bottomRect
      // 量出来是 0，真正的高度在这个单独的类型里。只读 SYSTEM 的话底部避让等于
      // 没做（导航条会盖住胶片条），所以两个都读、取大的那个。
      try {
        const ind: window.AvoidArea =
          win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
        bottom = Math.max(bottom, ind.bottomRect.height);
      } catch (e) {
        // 老版本没有这个类型，保持 SYSTEM 的结果
      }
      AppStorage.setOrCreate('safeTop', top / density);
      AppStorage.setOrCreate('safeBottom', bottom / density);
      hilog.info(DOMAIN, 'testTag', 'safe area: top=%{public}dpx bottom=%{public}dpx density=%{public}d',
        top, bottom, density);
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '安全区读取失败: %{public}s', JSON.stringify(e));
    }
  }

  /**
   * 华为电脑（2in1）上给窗口一个像样的开局尺寸。
   *
   * 平板和手机直接跳过：那边应用是全屏的，调 resize 会被系统忽略。
   * 电脑上则必须管 —— 系统给的是手机比例的小窗，而这个界面的三栏布局
   * 要 1150vp 以上才展开左栏；默认尺寸下用户看到的是收起的窄档，
   * 会误以为左栏/右栏那些功能没做。
   *
   * 两点容易踩：
   *   1. `resize()` 收的是 **px**，而布局写的是 vp，中间要乘屏幕密度；
   *   2. 先设下限再 resize —— 反过来会把 1500 钳到旧下限上，窗口不长个。
   */
  private fitDesktopWindow(windowStage: window.WindowStage): void {
    if (deviceInfo.deviceType !== '2in1') {
      return;
    }
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      const density: number = display.getDefaultDisplaySync().densityPixels;
      win.setWindowLimits({ minWidth: Math.round(900 * density), minHeight: Math.round(620 * density) })
        .then(() => win.resize(Math.round(1500 * density), Math.round(980 * density)))
        .catch((e: Error) => {
          hilog.warn(DOMAIN, 'testTag', '窗口尺寸设置失败: %{public}s', e.message);
        });
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '取主窗口失败: %{public}s', JSON.stringify(e));
    }
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}