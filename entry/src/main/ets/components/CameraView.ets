import { camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const CAM_PERM: Permissions = 'ohos.permission.CAMERA';
// 和 Index.ets 里 T.accent 同一个值。取景器是黑底，这个暖橙在上面最清楚；
// 不 import 那边是为了不让组件反过来依赖页面。
const ACCENT: string = '#f0b96e';
/** 四个取景角：0 左上 / 1 右上 / 2 左下 / 3 右下。 */
const CORNERS: number[] = [0, 1, 2, 3];

/**
 * 手机版取景器。
 *
 * 只干三件事：起预览流、按下快门时抓一张 JPEG 落到缓存目录、把文件路径
 * 交给外面。显影、配方、导出全部留在 Index 里 —— 这里不碰引擎。
 *
 * 为什么拍照结果走"文件"而不是 PixelMap：
 *   Index 已有的导入链路（`importUris`）收的就是 uri/路径，走文件能直接接上，
 *   一行都不用改。而且拍完那张图本来也要进相册候选，落盘是迟早的事。
 *
 * 快门的按钮长在外面（参考图里快门在配方条下面），所以用 `shootTick` 计数
 * 触发：外面点一下 +1，这里 @Watch 到就拍。ArkTS 里跨组件调方法只有这一种
 * 干净写法。
 *
 * 预览不套滤镜 —— 这是既定方案，取景器里看到的就是实景，配方只在按下快门
 * 后由引擎套上去。好处是预览流完全不进引擎，没有逐帧处理的开销。
 */
@Component
export struct CameraView {
  /** 拍完把文件路径交出去。 */
  onShot: (uri: string) => void = (): void => {};

  /** 外面点快门就 +1，这里监听到就拍。 */
  @Prop @Watch('onShootTick') shootTick: number = 0;
  /** 外面点「翻转镜头」就 +1（按钮在快门右边，不在取景器里）。 */
  @Prop @Watch('onFlipTick') flipTick: number = 0;
  /** 取景器左下角那行片边字，如「KODAK PORTRA 400 ▸ 24」。空串就不画。 */
  @Prop edgeText: string = '';

  @State hint: string = '正在启动相机…';
  @State failed: boolean = false;
  @State busy: boolean = false;
  @State front: boolean = false;
  /**
   * 三分法网格。
   *
   * 按钮挪到了外面的顶栏（取景器里不再放控件），所以状态由外面持有，
   * 这里只负责画。
   */
  @Link grid: boolean;
  /** 闪光灯开着没有。外面的按钮翻它，这里 @Watch 到就下发给相机。 */
  @Link @Watch('onFlashChange') flashOn: boolean;
  /**
   * 这颗镜头有没有闪光灯。
   *
   * 平板的前置、多数设备的前摄都没有闪光灯。没有的时候按钮要置灰且按不动，
   * 而不是按下去什么都不发生 —— 那看起来就像应用坏了。
   * 由这里探测、写回外面，外面的按钮据此置灰。
   */
  @Link flashReady: boolean;
  /** 相机会话起好了没有。外面的快门据此置灰（没起好时按了也拍不到）。 */
  @Link ready: boolean;
  /** 按下快门时盖一层白再淡出，告诉人"拍到了"。 */
  @State veil: number = 0;

  private xc: XComponentController = new XComponentController();
  private surfaceId: string = '';
  /**
   * 会话必须是 `PhotoSession`，不能是 `CaptureSession`。
   *
   * 之前用 `createCaptureSession()`（它已废弃），那个接口只返回 `CaptureSession`，
   * 上面既没有 `setFlashMode` 也没有 `setZoomRatio` —— 闪光灯和变焦全挂不上，
   * 当时还以为"SDK 不支持"，其实是用错了入口。
   * 正确的写法是泛型版 `createSession<T>(SceneMode)`：
   *   `PhotoSession extends Session, Flash, AutoExposure, WhiteBalance, Focus, Zoom, ...`
   * 闪光和变焦都在里面。
   */
  private session: camera.PhotoSession | undefined = undefined;
  private photoOut: camera.PhotoOutput | undefined = undefined;
  private camInput: camera.CameraInput | undefined = undefined;
  private opening: boolean = false;
  /** 取景器的实际尺寸（vp），用来挑最合适的预览档位。 */
  private surfW: number = 0;
  private surfH: number = 0;

  aboutToDisappear(): void {
    this.closeCamera();
  }

  /** 外面点快门时进来。没起好相机就什么都不做，别让按钮点了像没反应。 */
  private onShootTick(): void {
    if (this.shootTick > 0) {
      this.capture();
    }
  }

  private onFlipTick(): void {
    if (this.flipTick > 0) {
      this.switchCamera();
    }
  }

  /** 外面翻了闪光灯开关。没有闪光灯的镜头 applyFlash 自己会直接返回。 */
  private onFlashChange(): void {
    this.applyFlash();
    hilog.info(DOMAIN, 'testTag', '闪光灯 %{public}s', this.flashOn ? '开' : '关');
  }

  /** 片边字的位置：贴左下。 */
  private edgePos(): Edges {
    return { left: 18, bottom: 20 };
  }

  /** 第 k 个取景角贴哪两条边（Edges 写法，右/下两侧不用自己算宽度）。 */
  private cornerEdge(k: number): Edges {
    if (k === 0) {
      return { left: 14, top: 14 };
    } else if (k === 1) {
      return { right: 14, top: 14 };
    } else if (k === 2) {
      return { left: 14, bottom: 14 };
    }
    return { right: 14, bottom: 14 };
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 预览画面。XComponent 只有拿到 surfaceId 才能把相机流接上去，
      // 所以真正的打开相机在 onLoad 里做，不能在 aboutToAppear。
      XComponent({
        id: 'spk-camera',
        type: XComponentType.SURFACE,
        controller: this.xc
      })
        .width('100%')
        .height('100%')
        // 取景器真实尺寸要记下来：挑预览档位靠它（见 pickPreview）
        .onAreaChange((_o: Area, n: Area) => {
          this.surfW = Number(n.width);
          this.surfH = Number(n.height);
        })
        .onLoad(() => {
          this.surfaceId = this.xc.getXComponentSurfaceId();
          this.openCamera();
        })

      // 三分法网格。用 position 按百分比放在 1/3、2/3 处，
      // 线宽 0.5 且只有 66% 白 —— 实景很亮时也看得见，暗时又不抢眼。
      if (this.grid) {
        ForEach([33.33, 66.66], (p: number) => {
          Row()
            .width('100%')
            .height(0.5)
            .backgroundColor('#A6FFFFFF')
            .position({ x: 0, y: `${p}%` })
        }, (p: number) => `grid-h-${p}`)
        ForEach([33.33, 66.66], (p: number) => {
          Row()
            .width(0.5)
            .height('100%')
            .backgroundColor('#A6FFFFFF')
            .position({ x: `${p}%`, y: 0 })
        }, (p: number) => `grid-v-${p}`)
      }

      // 取景角：四个 L 形角标。取景器里不再放任何按钮（闪光灯、网格挪到顶栏，
      // 翻转挪到快门右边），只留这四个角和片边字 —— 画面是给人看景的，
      // 不是放控件的地方。
      ForEach(CORNERS, (k: number) => {
        Row()
          .width(22)
          .height(22)
          .border({
            width: {
              left: k % 2 === 0 ? 1.5 : 0,
              right: k % 2 === 1 ? 1.5 : 0,
              top: k < 2 ? 1.5 : 0,
              bottom: k >= 2 ? 1.5 : 0
            },
            color: '#D9FFFFFF'
          })
          .position(this.cornerEdge(k))
      }, (k: number) => `corner-${k}`)

      // 片边字：当前胶片，像胶片片边上印的那行字
      if (this.edgeText.length > 0 && !this.failed) {
        Text(this.edgeText)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(ACCENT)
          .letterSpacing(2)
          .fontFamily('monospace')
          .textShadow({ radius: 2, color: '#99000000', offsetX: 0, offsetY: 1 })
          .position(this.edgePos())
      }

      // 快门白闪
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.White)
        .opacity(this.veil)
        .hitTestBehavior(HitTestMode.None)

      // 失败/无权限时盖一层说明，别留一片黑
      if (this.failed) {
        Column({ space: 10 }) {
          Text(this.hint)
            .fontSize(13)
            .fontColor('#e0e0e0')
            .textAlign(TextAlign.Center)
          Text('可以先从相册导入照片')
            .fontSize(12)
            .fontColor('#9a9a9a')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#000000CC')
      } else if (this.hint.length > 0) {
        Text(this.hint)
          .fontSize(12)
          .fontColor('#cccccc')
          .margin({ bottom: 80 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }

  // ---------------------------------------------------------------- 相机

  /**
   * 申请相机权限。
   *
   * 只在用户真正进到相机页时才调 —— AGC 对敏感权限的要求是"使用到才申请"，
   * 启动就弹会被判违规。拒绝后不反复弹，直接把 failed 置起来给降级界面，
   * 用户还能从相册导入。
   */
  private async ensurePermission(): Promise<boolean> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const at: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      // 不写显式类型：PermissionRequestResult 不是 abilityAccessCtrl 命名空间下的
      // 导出成员，让它推断成 requestPermissionsFromUser 的返回类型即可。
      const res = await at.requestPermissionsFromUser(ctx, [CAM_PERM]);
      return res.authResults.length > 0 && res.authResults[0] === 0;
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '申请相机权限失败: %{public}s', JSON.stringify(e));
      return false;
    }
  }

  /**
   * 从一档输出能力里挑面积最大的。
   *
   * 不能直接用 `[0]`。平板真机上量到 `previewProfiles[0]` 是 480×480 ——
   * 分辨率列表是按从小到大排的，第一项往往是最小那一档，取景器只有巴掌大
   * 一块方画面（日志原话：`相机就绪 480x480，后置`）。同一个道理，
   * `photoProfiles[0]` 拿到的也是最糊的一档，拍出来还不如屏幕截图。
   */
  private largestProfile(list: Array<camera.Profile>): camera.Profile {
    let best: camera.Profile = list[0];
    let bestArea: number = 0;
    for (let i = 0; i < list.length; i++) {
      const area: number = list[i].size.width * list[i].size.height;
      if (area > bestArea) {
        bestArea = area;
        best = list[i];
      }
    }
    return best;
  }

  /**
   * 挑预览档位：长边最接近取景器实际像素数的那一档。
   *
   * 预览不能也「挑最大」。平板真机上最大一档是 2688×1512，而取景器本身
   * 也就一千多像素宽 —— 多出来的每一帧都要相机出、都占显存，白烧电。
   * 反过来 `[0]`（480×480）又太糊。按取景器的真实像素数就近取一档，
   * 手机和平板各自都能得到合适的那一个。
   */
  private pickPreview(list: Array<camera.Profile>): camera.Profile {
    // 取景器尺寸还没量到（极早期）时给个合理默认值，别退化成最小档
    const target: number = this.surfW > 0 && this.surfH > 0
      ? Math.max(this.surfW, this.surfH) * this.densityPixels()
      : 1280;
    let best: camera.Profile = list[0];
    let bestErr: number = -1;
    for (let i = 0; i < list.length; i++) {
      const long: number = Math.max(list[i].size.width, list[i].size.height);
      const err: number = Math.abs(long - target);
      if (bestErr < 0 || err < bestErr) {
        bestErr = err;
        best = list[i];
      }
    }
    return best;
  }

  private densityPixels(): number {
    try {
      return display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      return 3;
    }
  }

  private async openCamera(): Promise<void> {
    if (this.opening || this.surfaceId.length === 0) {
      return;
    }
    this.opening = true;
    try {
      const ok: boolean = await this.ensurePermission();
      if (!ok) {
        this.failed = true;
        this.hint = '需要相机权限才能拍照';
        return;
      }
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const mgr: camera.CameraManager = camera.getCameraManager(ctx);
      const cams: Array<camera.CameraDevice> = mgr.getSupportedCameras();
      if (cams.length === 0) {
        this.failed = true;
        this.hint = '这台设备没有可用的相机';
        return;
      }
      const want: camera.CameraPosition = this.front
        ? camera.CameraPosition.CAMERA_POSITION_FRONT
        : camera.CameraPosition.CAMERA_POSITION_BACK;
      let dev: camera.CameraDevice = cams[0];
      for (let i = 0; i < cams.length; i++) {
        if (cams[i].cameraPosition === want) {
          dev = cams[i];
          break;
        }
      }

      const input: camera.CameraInput = mgr.createCameraInput(dev);
      await input.open();
      this.camInput = input;

      const caps: camera.CameraOutputCapability =
        mgr.getSupportedOutputCapability(dev, camera.SceneMode.NORMAL_PHOTO);
      if (caps.previewProfiles.length === 0) {
        this.failed = true;
        this.hint = '相机不支持预览输出';
        return;
      }
      const prev: camera.Profile = this.pickPreview(caps.previewProfiles);
      const prevOut: camera.PreviewOutput = mgr.createPreviewOutput(prev, this.surfaceId);

      if (caps.photoProfiles.length === 0) {
        this.failed = true;
        this.hint = '相机不支持拍照输出';
        return;
      }
      const photoOut: camera.PhotoOutput =
        mgr.createPhotoOutput(this.largestProfile(caps.photoProfiles));
      this.photoOut = photoOut;
      photoOut.on('photoAvailable', (err: BusinessError, photo: camera.Photo) => {
        if (err) {
          hilog.warn(DOMAIN, 'testTag', '拍照回调出错: %{public}s', JSON.stringify(err));
          return;
        }
        this.savePhoto(photo);
      });

      // 用泛型版 createSession 要 PhotoSession，不是废弃的 createCaptureSession。
      // 只有 PhotoSession 才 implements Flash —— 闪光灯挂在它身上。
      const session: camera.PhotoSession =
        mgr.createSession<camera.PhotoSession>(camera.SceneMode.NORMAL_PHOTO);
      session.beginConfig();
      session.addInput(input);
      session.addOutput(prevOut);
      session.addOutput(photoOut);
      await session.commitConfig();
      await session.start();
      this.session = session;

      // 闪光灯只有在会话 commit + start 之后才查得到、设得上。
      // 早一步调 setFlashMode 会抛 7400103 Session not config。
      this.probeFlash(session);
      this.applyFlash();
      this.hint = '';
      this.ready = true;
      hilog.info(DOMAIN, 'testTag',
        '相机就绪 预览%{public}dx%{public}d 拍照%{public}dx%{public}d，%{public}s，闪光灯%{public}s',
        prev.size.width, prev.size.height,
        this.largestProfile(caps.photoProfiles).size.width,
        this.largestProfile(caps.photoProfiles).size.height,
        this.front ? '前置' : '后置',
        this.flashReady ? '可用' : '不可用');
    } catch (e) {
      this.failed = true;
      this.hint = '相机启动失败';
      hilog.error(DOMAIN, 'testTag', '起相机失败: %{public}s', JSON.stringify(e));
    } finally {
      this.opening = false;
    }
  }

  /**
   * 问这颗镜头有没有闪光灯。
   *
   * 前摄基本都没有，不少平板的后摄也没有独立闪光灯。没有的时候按钮要置灰，
   * 而不是按了什么都不发生。
   *
   * 一定要在 `start()` 之后调：会话没配置好时这些接口会抛 7400103。
   */
  private probeFlash(session: camera.PhotoSession): void {
    try {
      this.flashReady = session.isFlashModeSupported(camera.FlashMode.FLASH_MODE_OPEN);
    } catch (e) {
      this.flashReady = false;
      hilog.warn(DOMAIN, 'testTag', '查闪光灯能力失败: %{public}s', JSON.stringify(e));
    }
    // 换到一颗没有闪光灯的镜头后，别把「开」的状态留在界面上 ——
    // 那颗按钮已经置灰按不动了，界面上却还显示开着，人会以为已经生效。
    if (!this.flashReady) {
      this.flashOn = false;
    }
  }

  /** 把界面上的开关状态真的下发给相机。 */
  private applyFlash(): void {
    if (this.session === undefined || !this.flashReady) {
      return;
    }
    try {
      this.session.setFlashMode(this.flashOn
        ? camera.FlashMode.FLASH_MODE_OPEN
        : camera.FlashMode.FLASH_MODE_CLOSE);
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '设置闪光灯失败: %{public}s', JSON.stringify(e));
    }
  }

  private async closeCamera(): Promise<void> {
    try {
      if (this.session !== undefined) {
        await this.session.stop();
        await this.session.release();
      }
    } catch (e) {
      hilog.warn(DOMAIN, 'testTag', '释放会话失败: %{public}s', JSON.stringify(e));
    }
    try {
      if (this.camInput !== undefined) {
        await this.camInput.close();
      }
    } catch (e) {
    }
    this.session = undefined;
    this.camInput = undefined;
    this.photoOut = undefined;
    this.ready = false;
  }

  private async switchCamera(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.front = !this.front;
    await this.closeCamera();
    this.failed = false;
    this.hint = '正在切换镜头…';
    await this.openCamera();
    this.busy = false;
  }


  private async capture(): Promise<void> {
    if (this.photoOut === undefined || this.failed) {
      return;
    }
    // 白闪：先盖满再 180ms 淡出。和真正出图的时间无关，只是给手一个回应 ——
    // 出图要好几百毫秒，没有这一下会以为没按到。
    // 先让 0.85 真正画出来一帧，再开始淡出 —— 同一帧里设值又动画，
    // 动画的起点还是 0，白闪根本看不到（2026-11-23 修）
    this.veil = 0.85;
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.veil = 0;
      });
    }, 40);
    try {
      await this.photoOut.capture();
    } catch (e) {
      hilog.error(DOMAIN, 'testTag', '快门失败: %{public}s', JSON.stringify(e));
    }
  }

  /**
   * 把相机给的那张图落成 JPEG 文件。
   *
   * `photo.main` 是一张 `image.Image`，要哪一段用 getComponent 取 ——
   * JPEG 那段的 byteBuffer 就是原始文件内容，直接写盘，不用解码再编码。
   */
  private async savePhoto(photo: camera.Photo): Promise<void> {
    const name: string = `shot_${Date.now()}.jpg`;
    try {
      const comp: image.Component = await photo.main.getComponent(image.ComponentType.JPEG);
      const buf: ArrayBuffer = comp.byteBuffer;
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      // 落 filesDir/library，不要 cacheDir（2026-11-30 修）：cacheDir 系统随时清，
      // 照片放那儿重启一次就没了。目录名要和 Index.ets 的 LIBRARY_DIRNAME 一致。
      const dir: string = `${ctx.filesDir}/library`;
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir);
      }
      const path: string = `${dir}/${name}`;
      const f: fileIo.File = fileIo.openSync(path, fileIo.OpenMode.CREATE
        | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(f.fd, buf);
      fileIo.closeSync(f);
      this.onShot(path);
    } catch (e) {
      hilog.error(DOMAIN, 'testTag', '存照片失败: %{public}s', JSON.stringify(e));
    } finally {
      try {
        await photo.main.release();
      } catch (e) {
      }
    }
  }
}
