/**
 * 参数行（一根标签 + 一个数值 + 一根滑杆）。
 *
 * 为什么单独抽成组件而不是写在页面的 @Builder 里：
 *
 * 页面里这些行是包在 ForEach 里画出来的。以前 ForEach 的 key 写成
 * `g0-${k.key}-${k.value}` —— 值一变 key 就变，于是**每拖动一格，整行组件被销毁重建**，
 * Slider 的内部拖动状态随之丢失，手指还按着、滑杆已经"松手"了。
 * 表现就是：拖滑杆时只有第一下有效果，之后画面一动不动，松手才跳一格 ——
 * 这就是"拖动很不丝滑"的真正原因，跟渲染快慢没关系。
 *
 * 修法两半，缺一不可：
 *  1. ForEach 的 key 只留 key，值变了不重建 —— 拖动期间组件活着；
 *  2. 值从 @Observed 对象上取（@ObjectLink 订阅），改值只重画这一行的文字和滑杆位置，
 *     不需要靠"重建"来刷新。
 *
 * 顺带一个好处：数值只在这一个组件里读，页面上其它地方改值（撤销、套配方、换卷）
 * 同样会通知到这一行，不会出现"数值变了但标签还是旧的"。
 */

/** 主题色，和页面里的 T 一致（那边没导出，这里按同一份值抄一遍）。 */
const C_TEXT: string = '#f9f7f3';
const C_DIM: string = '#898989';
const C_RULE: string = '#3a3b39';
const C_ACCENT: string = '#e1a95f';

/** 一个可观察的数值。@ObjectLink 靠它把"改值"通知到行内。 */
@Observed
export class NumCell {
  v: number = 0;

  constructor(v: number) {
    this.v = v;
  }
}

/** 引擎滑杆（相机 / 胶片画幅 / 放大机 三组）的可观察状态。 */
@Observed
export class KnobCell {
  key: string = '';
  label: string = '';
  min: number = 0;
  max: number = 1;
  step: number = 0.01;
  value: number = 0;
  group: number = 0;
  /** 拍摄层参数每动一次要重跑整条显影，拖动时要降分辨率。 */
  shootLayer: boolean = false;
  /** 标签下面那行小字（「档」「→ 蓝」「×100」）。原版 `ValueSlider` 的 `sub`。 */
  sub: string = '';
  /** 正数要不要带「+」。原版的 Fmt.signed —— 让 0 两侧的增减一眼看得出方向。 */
  signed: boolean = false;
  /** 小数位；-1 = 按步长自动（≥1 取 0 位，其余 2 位）。 */
  digits: number = -1;
  /** 轨道两端的颜色（空 = 普通轨道）。原版黄/品红那两根是渐变轨道。 */
  tintLo: string = '';
  tintHi: string = '';
  /** 读数后面的单位（如「 EV」）。空串 = 不带单位，排版和原来一样。 */
  suffix: string = '';

  constructor(key: string, label: string, min: number, max: number, step: number,
              value: number, group: number, shootLayer: boolean,
              sub: string = '', signed: boolean = false, digits: number = -1,
              tintLo: string = '', tintHi: string = '', suffix: string = '') {
    this.key = key;
    this.label = label;
    this.min = min;
    this.max = max;
    this.step = step;
    this.value = value;
    this.group = group;
    this.shootLayer = shootLayer;
    this.sub = sub;
    this.signed = signed;
    this.digits = digits;
    this.tintLo = tintLo;
    this.tintHi = tintHi;
    this.suffix = suffix;
  }
}

/** 引擎滑杆的一行。 */
@Component
export struct KnobRow {
  @ObjectLink k: KnobCell;
  /**
   * 这一行属于印相阶段，而当前没有印相（正片按幻灯片直接扫描）。
   * 引擎那边整段跳过，拖了不会有任何反应 —— 所以整行变灰、滑杆禁用，
   * 让「没反应」在视觉上成立，而不是让人以为卡住了。
   */
  off: boolean = false;
  /** 值变化回调：mode 用 SliderChangeMode 的数值（0 按下 / 1 移动 / 2 抬起 / 3 点击）。 */
  onMove: (v: number, mode: number) => void = () => {
  };

  /** 轨道渐变（黄/品红那两根）。只有设了 `tintLo` 的行会画。 */
  private tintCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  /**
   * 读数。
   *
   * 三件事跟原版对齐：小数位可以单独指定（亮度是 2 位、档位口径 0.1 步长），
   * 正数带「+」（`Fmt.signed`），以及 0 附近不要显示成「-0.00」——
   * 步长 0.01 时 −0.001 四舍五入就是负零，屏幕上会很难看。
   */
  private shown(): string {
    const d: number = this.k.digits >= 0 ? this.k.digits : (this.k.step >= 1 ? 0 : 2);
    const eps: number = 0.5 * Math.pow(10, -d);
    const v: number = Math.abs(this.k.value) < eps ? 0 : this.k.value;
    const t: string = v.toFixed(d);
    return (this.k.signed && v > 0 ? '+' + t : t) + this.k.suffix;
  }

  private drawTint(): void {
    const c: CanvasRenderingContext2D = this.tintCtx;
    const w: number = c.width;
    const g: CanvasGradient = c.createLinearGradient(0, 0, w, 0);
    g.addColorStop(0, this.k.tintLo);
    g.addColorStop(1, this.k.tintHi);
    c.clearRect(0, 0, w, 4);
    c.fillStyle = g;
    c.fillRect(0, 0, w, 4);
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(this.k.label)
            .fontSize(10)
            .fontColor(C_DIM)
          if (this.k.sub.length > 0) {
            Text(this.k.sub)
              .fontSize(8.5)
              .fontColor(C_DIM)
              .opacity(0.7)
              .margin({ top: 1 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.shown())
          .fontSize(10)
          .fontColor(C_TEXT)
          // 带单位的读数（「+0.5 EV」）放宽一点，免得被截；不带单位的仍是 44
          .width(this.k.suffix.length > 0 ? 58 : 44)
          .textAlign(TextAlign.End)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Stack({ alignContent: Alignment.Center }) {
        if (this.k.tintLo.length > 0) {
          Canvas(this.tintCtx)
            .width('100%')
            .height(4)
            .borderRadius(2)
            .margin({ left: 9, right: 9 })
            .onReady(() => { this.drawTint(); })
        }
        Slider({
          value: this.k.value,
          min: this.k.min,
          max: this.k.max,
          step: this.k.step,
          style: SliderStyle.OutSet
        })
          .width('100%')
          // 有渐变轨道时把自己那根轨道让出来，只留滑块 —— 颜色交给下面的 Canvas
          .selectedColor(this.k.tintLo.length > 0 ? Color.Transparent : C_ACCENT)
          .trackColor(this.k.tintLo.length > 0 ? Color.Transparent : C_RULE)
          .trackThickness(2)
          .height(20)
          .enabled(!this.off)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onMove(value, mode as number);
          })
      }
      .width('100%')
      .height(20)
    }
    .width('100%')
    .padding({ left: 8, right: 8, bottom: 2 })
    .opacity(this.off ? 0.45 : 1)
  }
}

/** 调色滑杆的一行（白平衡 / 曝光 / 暗角 / 色彩平衡都用它）。 */
@Component
export struct NumRow {
  @ObjectLink cell: NumCell;
  label: string = '';
  min: number = -1;
  max: number = 1;
  step: number = 0.01;
  digits: number = 2;
  suffix: string = '';
  /**
   * 色相专用：轨道画成彩虹条。
   *
   * 桌面版 `ScrubSlider` 给色相那条传了 `gradient`，轨道本身就是色相环的一条切片；
   * 这里用 Canvas 铺在滑杆底下，再把滑杆自己的轨道设成透明 —— 只用它的手指和
   * 拖拽手感，不用它的颜色。六个停靠色跟桌面版同一份值。
   */
  hueTrack: boolean = false;
  /**
   * 任意渐变轨道（空 = 普通单色轨道）。
   *
   * 白平衡那两根是原版就带渐变的：色温从蓝经灰到黄、色调从绿经灰到洋红 ——
   * 轨道本身就是这张图的说明书，比一个数字更能说明往哪边拉会得到什么。
   * 颜色取自桌面版 `WhiteBalanceSection` 的 `gradient`。
   */
  grad: string[] = [];
  /**
   * 读数放在整行正中（手机用）。
   *
   * 默认是「标签 72 + 读数 44」紧挨着排，平板右栏只有 272 宽，读数看着就在右边；
   * 手机满宽之后读数落在左边三分之一处，跟滑杆的零点对不上。打开后读数居中，
   * 正好压在双向滑杆的零点上方。平板不传，排版和原来一模一样。
   */
  centerValue: boolean = false;
  onMove: (v: number, mode: number) => void = () => {
  };

  private trackCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private drawHueTrack(): void {
    const c: CanvasRenderingContext2D = this.trackCtx;
    const w: number = c.width;
    // 色相没有传 grad 时用它自己那条彩虹；传了就按传的来。
    const stops: string[] = this.grad.length > 0
      ? this.grad
      : ['#e8524e', '#e8c04e', '#62c462', '#4ec0e8', '#5d7de8', '#d05bd0', '#e8524e'];
    const g: CanvasGradient = c.createLinearGradient(0, 0, w, 0);
    for (let i = 0; i < stops.length; i++) {
      g.addColorStop(i / (stops.length - 1), stops[i]);
    }
    c.clearRect(0, 0, w, 4);
    c.fillStyle = g;
    c.fillRect(0, 0, w, 4);
  }

  build() {
    Column() {
      if (this.centerValue) {
        Stack({ alignContent: Alignment.Center }) {
          Text(this.label)
            .fontSize(10)
            .fontColor(C_DIM)
            .width('100%')
            .textAlign(TextAlign.Start)
          Text(this.cell.v.toFixed(this.digits) + this.suffix)
            .fontSize(10)
            .fontColor(C_TEXT)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
      } else {
        Row() {
          Text(this.label)
            .fontSize(10)
            .fontColor(C_DIM)
            .width(72)
          Text(this.cell.v.toFixed(this.digits) + this.suffix)
            .fontSize(10)
            .fontColor(C_TEXT)
            .width(44)
            .textAlign(TextAlign.End)
        }
        .width('100%')
      }

      Stack({ alignContent: Alignment.Center }) {
        if (this.hueTrack || this.grad.length > 0) {
          Canvas(this.trackCtx)
            .width('100%')
            .height(4)
            .borderRadius(2)
            .margin({ left: 9, right: 9 })
            .onReady(() => { this.drawHueTrack(); })
        }
        Slider({
          value: this.cell.v,
          min: this.min,
          max: this.max,
          step: this.step,
          style: SliderStyle.OutSet
        })
          .width('100%')
          .selectedColor(this.hueTrack || this.grad.length > 0 ? Color.Transparent : C_ACCENT)
          .trackColor(this.hueTrack || this.grad.length > 0 ? Color.Transparent : C_RULE)
          .trackThickness(2)
          .height(20)
          .onChange((value: number, mode: SliderChangeMode) => {
            this.onMove(value, mode as number);
          })
      }
      .width('100%')
      .height(20)
    }
    .width('100%')
    .padding({ left: 8, right: 8, bottom: 2 })
  }
}
