import { common, bundleManager } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';

/**
 * 「关于与开源许可」整页。
 *
 * 存在的理由不是"看起来专业"，是两条硬要求：
 *
 *   1. GPL-3.0 §6 —— 分发二进制时必须让接收者能拿到完整对应源代码。
 *      页面上要有可点的源码地址，并且许可证全文要能读到。
 *   2. spektrafilm 的 CC BY-SA 4.0 授权文本里**点名**了署名位置：
 *      "This applies whether the LUT is shipped inside a .cube header,
 *       an ICC profile field, an app's About screen, a paid plugin..."
 *      也就是说，"关于页里有署名"是这份授权的明示条件，不是礼貌。
 *
 * 许可证正文不打进 ArkTS，从 `rawfile/engine/Licenses/` 里按需读 ——
 * GPL 全文 35 KB，常驻一个字符串没必要，而且那些文件本来就是随包分发的原件，
 * 页面里显示的和磁盘上的必须是同一份。
 *
 * 配色抄自 Index.ets 的 `T`，不 import 那边：组件反向依赖页面会绕成环。
 * 改色时两处要一起改（值本来就是同一套）。
 */
const AB_BG: string = '#0f0e0e';
const AB_CARD: string = '#1c1c1b';
const AB_ROW: string = '#262625';
const AB_TEXT: string = '#f9f7f3';
const AB_DIM: string = '#b9b9b9';
const AB_ACCENT: string = '#f0b96e';
const AB_RULE: string = '#3a3b39';
const AB_WARN: string = '#e0a03a';

/**
 * 源码仓库地址（GPL-3.0 §6 要求的「对应源代码」入口）。
 *
 * 改这里时同步改根目录 `NOTICE.md` 第 5 节和 `README.md` 的链接。
 * 留空时页面会明确显示「尚未填写」—— 不伪装成已合规。
 */
const SOURCE_URL: string = 'https://github.com/WD-0001/harmony-spektralab';

// 随包分发的许可证原件（相对 rawfile 根）。
const DOC_GPL: string = 'engine/Licenses/GPL-3.0.txt';
const DOC_NOTICE_OHOS: string = 'engine/Licenses/NOTICE-HarmonyOS.md';
const DOC_NOTICE_UPSTREAM: string = 'engine/Licenses/NOTICE.md';
const DOC_CC: string = 'engine/Licenses/SPEKTRAFILM-CC-BY-SA-4.0.txt';
const DOC_VOLK: string = 'engine/Licenses/volk-MIT.txt';
const DOC_PRODUCT: string = 'engine/PRODUCT_PROFILES_NOTICE.md';

@Component
export struct AboutPage {
  /** 返回。由 Index 把 `aboutOpen` 置回 false。 */
  onClose: () => void = (): void => {};

  /** 系统栏避让。挂在页面根节点上，和 Index 里两个 shell 的做法一致。 */
  @Prop topInset: number = 0;
  @Prop bottomInset: number = 0;

  @State private docTitle: string = '';
  @State private docBody: string = '';
  @State private docBusy: boolean = false;
  @State private versionText: string = '';

  aboutToAppear(): void {
    this.readVersion();
  }

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  private readVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionText = `${info.versionName}（${info.versionCode}）`;
    } catch (e) {
      this.versionText = '读取失败';
    }
  }

  private async openDoc(title: string, path: string): Promise<void> {
    this.docTitle = title;
    this.docBody = '';
    this.docBusy = true;
    try {
      const raw: Uint8Array = await this.ctx().resourceManager.getRawFileContent(path);
      this.docBody = util.TextDecoder.create('utf-8').decodeToString(raw);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      this.docBody = `读取失败：${err.message}\n\n路径：${path}`;
    }
    this.docBusy = false;
  }

  private closeDoc(): void {
    this.docTitle = '';
    this.docBody = '';
  }

  private copySource(): void {
    if (SOURCE_URL.length === 0) {
      return;
    }
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, SOURCE_URL);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.getUIContext().getPromptAction().showToast({ message: '源码地址已复制', duration: 1500 });
      }).catch((e: BusinessError) => {
        this.getUIContext().getPromptAction().showToast({ message: '复制失败', duration: 1500 });
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '复制失败', duration: 1500 });
    }
  }

  @Builder
  cardTitle(text: string) {
    Text(text)
      .fontSize(10.5)
      .letterSpacing(1.2)
      .fontColor(AB_ACCENT)
      .width('100%')
  }

  @Builder
  body(text: string) {
    Text(text)
      .fontSize(11.5)
      .lineHeight(18)
      .fontColor(AB_DIM)
      .width('100%')
  }

  /** 一行可点开的许可证。整行 44vp，够手指点。 */
  @Builder
  docLink(label: string, title: string, path: string) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontColor(AB_TEXT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text('›')
        .fontSize(15)
        .fontColor(AB_DIM)
    }
    .width('100%')
    .height(44)
    .padding({ left: 12, right: 12 })
    .backgroundColor(AB_ROW)
    .borderRadius(8)
    .onClick(() => { this.openDoc(title, path); })
  }

  @Builder
  headBar() {
    Row({ space: 6 }) {
      Row() {
        Text('‹ 返回')
          .fontSize(13)
          .fontColor(AB_ACCENT)
      }
      .height(44)
      .padding({ left: 10, right: 10 })
      .justifyContent(FlexAlign.Center)
      .onClick(() => { this.onClose(); })

      Text('关于与开源许可')
        .fontSize(13)
        .fontColor(AB_TEXT)
        .maxLines(1)
      Blank()
    }
    .width('100%')
    .height(52)
    .padding({ left: 2, right: 12 })
  }

  @Builder
  appCard() {
    Column({ space: 6 }) {
      this.cardTitle('应用')
      Text('SpektraDark')
        .fontSize(17)
        .fontColor(AB_TEXT)
        .width('100%')
      Row({ space: 8 }) {
        Text('版本')
          .fontSize(11.5)
          .fontColor(AB_DIM)
        Text(this.versionText)
          .fontSize(11.5)
          .fontColor(AB_TEXT)
      }
      .width('100%')
      this.body('com.spektradark.app')
      this.body('HarmonyOS NEXT · 全部运算在本机完成，照片不上传。')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  licenseCard() {
    Column({ space: 8 }) {
      this.cardTitle('开源许可')
      Text('GNU General Public License v3.0 或更高版本')
        .fontSize(13)
        .fontColor(AB_TEXT)
        .width('100%')
      this.body('本应用整体以 GPL-3.0-or-later 发布。你可以自由使用、修改、再分发，' +
        '前提是同样以 GPL-3.0 开放源代码，并且不额外附加限制。')
      this.docLink('GNU GPL v3.0 全文', 'GNU GPL v3.0 全文', DOC_GPL)
      this.docLink('本移植的修改声明（NOTICE）', '修改声明', DOC_NOTICE_OHOS)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  engineCard() {
    Column({ space: 8 }) {
      this.cardTitle('引擎来源')
      Text('SpektraLab 引擎派生自 spektrafilm')
        .fontSize(13)
        .fontColor(AB_TEXT)
        .width('100%')
      this.body('胶片模拟、光谱模型、打印与扫描模型，以及 28 个实测胶片/相纸 profile，' +
        '来自 Andrea Volpato 的 spektrafilm 项目。SpektraLab 是它的 C++ 实现，' +
        '本应用是 SpektraLab 的 HarmonyOS 移植。三个项目之间没有隶属或背书关系。')
      Column({ space: 2 }) {
        Text('Andrea Volpato')
          .fontSize(11.5)
          .fontColor(AB_TEXT)
          .width('100%')
        Text('https://github.com/andreavolpato/spektrafilm')
          .fontSize(11)
          .fontColor(AB_ACCENT)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
      }
      .width('100%')
      this.docLink('SpektraLab 的修改声明', 'SpektraLab 修改声明', DOC_NOTICE_UPSTREAM)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  dataCard() {
    Column({ space: 8 }) {
      this.cardTitle('胶片与相纸数据')
      Text('© Andrea Volpato · CC BY-SA 4.0')
        .fontSize(12.5)
        .fontColor(AB_TEXT)
        .width('100%')
      this.body('28 个 spektrafilm profile 未经修改地取自上游，由它们烘焙的打印 LUT 与' +
        '冲印机参数表是衍生品。这些文件按 CC BY-SA 4.0 提供，署名保留在应用内。')
      this.body('你拍摄、冲洗出的照片和导出的图片不受此约束，完全属于你。')
      this.docLink('CC BY-SA 4.0 全文', 'CC BY-SA 4.0 全文', DOC_CC)
      this.docLink('产品自有 profile 说明', '产品自有 profile 说明', DOC_PRODUCT)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  thirdPartyCard() {
    Column({ space: 8 }) {
      this.cardTitle('第三方组件')
      Column({ space: 3 }) {
        Text('volk')
          .fontSize(12.5)
          .fontColor(AB_TEXT)
          .width('100%')
        this.body('Vulkan 加载器 · MIT · © 2018-2026 Arseny Kapoulkine')
      }
      .width('100%')
      this.docLink('MIT 许可全文', 'volk — MIT', DOC_VOLK)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  sourceCard() {
    Column({ space: 8 }) {
      this.cardTitle('源代码')
      if (SOURCE_URL.length === 0) {
        Text('注意：源码地址尚未填写')
          .fontSize(12.5)
          .fontColor(AB_WARN)
          .width('100%')
        this.body('GPL-3.0 要求分发应用时提供完整的对应源代码。上架前必须补上仓库地址，' +
          '否则本应用不符合它所声明的许可证。')
      } else {
        this.body('完整对应源代码（GPL-3.0 §1）位于：')
        Row() {
          Text(SOURCE_URL)
            .fontSize(11.5)
            .fontColor(AB_ACCENT)
            .maxLines(2)
            .layoutWeight(1)
          Text('复制')
            .fontSize(11)
            .fontColor(AB_TEXT)
            .padding({ left: 10, right: 2 })
        }
        .width('100%')
        .padding({ top: 6, bottom: 6 })
        .onClick(() => { this.copySource(); })
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AB_CARD)
    .borderRadius(10)
  }

  @Builder
  docViewer() {
    Column() {
      Row({ space: 6 }) {
        Row() {
          Text('‹ 返回')
            .fontSize(13)
            .fontColor(AB_ACCENT)
        }
        .height(44)
        .padding({ left: 10, right: 10 })
        .justifyContent(FlexAlign.Center)
        .onClick(() => { this.closeDoc(); })

        Text(this.docTitle)
          .fontSize(12.5)
          .fontColor(AB_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(52)
      .padding({ left: 2, right: 12 })

      if (this.docBusy) {
        Row() {
          Text('读取中…')
            .fontSize(12)
            .fontColor(AB_DIM)
        }
        .layoutWeight(1)
        .width('100%')
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Text(this.docBody)
            .fontSize(11)
            .lineHeight(17)
            .fontColor(AB_DIM)
            .textAlign(TextAlign.Start)
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 28 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AB_BG)
  }

  build() {
    Stack() {
      Column() {
        this.headBar()
        Scroll() {
          Column({ space: 10 }) {
            this.appCard()
            this.licenseCard()
            this.engineCard()
            this.dataCard()
            this.thirdPartyCard()
            this.sourceCard()
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: 28 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.TopStart)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')

      if (this.docTitle.length > 0) {
        this.docViewer()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AB_BG)
    .padding({ top: this.topInset, bottom: this.bottomInset })
  }
}
