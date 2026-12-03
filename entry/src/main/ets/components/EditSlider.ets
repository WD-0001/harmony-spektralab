/**
 * 「编辑」页的调色滑杆。
 *
 * 和参数面板里那个 `Slider` 只差一处：**轨道可以是渐变的**
 * （色温蓝→黄、着色绿→品红、饱和度和鲜艳度是整条彩虹）。系统 Slider
 * 的 `trackColor` 只能给单色，所以要自己画：
 *
 *   轨道 —— 一根 3vp 的圆角条，有 `track` 时铺 `linearGradient`
 *   手柄 —— 一枚白色圆点，按数值百分比 `position` 过去
 *   手势 —— 直接把触点 x 换算成 0…1，不走 Slider 的内部逻辑
 *
 * 为什么手势挂在整列而不是轨道上：轨道只有 18vp 高，远低于 44vp 的
 * 触控下限（AGC 那一项要过）。挂整列就是 44vp，顺手也符合"点标签也能拖"。
 */
/** 强调色，和 Index.ets 的 T.accent 同一个值（组件不反向依赖页面）。 */
const ACCENT: string = '#f0b96e';
/** 竖条手柄宽度。 */
const KNOB_W: number = 4;
/** 刻度位置：0…10 共 11 道。 */
const TICKS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10];

@Component
export struct EditSlider {
  @Prop label: string = '';
  @Prop value: number = 0;
  @Prop lo: number = -100;
  @Prop hi: number = 100;
  /** 小数位。曝光要 2 位，其余都是 0 位。 */
  @Prop digits: number = 0;
  @Prop suffix: string = '';
  /**
   * 轨道渐变的色停靠点。**空数组 = 素色轨道**（亮度、对比度这些没有颜色含义的）。
   *
   * 2 个以上就是渐变，颜色的顺序就是从最左到最右。
   */
  @Prop track: string[] = [];
  /**
   * 拖动回调。`begin` 为 true 表示这一次是按下（页面借此压一次撤销栈），
   * 之后同一个手势里的移动/抬起都是 false。
   */
  onSlide: (v: number, begin: boolean) => void = (v: number, begin: boolean): void => {};
  /** 手指抬起 / 被取消。引擎参数滑杆靠它补一张清晰图；调色滑杆不用传。 */
  onEnd: () => void = (): void => {};

  @State private w: number = 0;

  /** 当前值在轨道上的位置，0…1。跨不出轨道。 */
  private frac(): number {
    const span: number = this.hi - this.lo;
    if (span <= 0) {
      return 0;
    }
    const f: number = (this.value - this.lo) / span;
    return f < 0 ? 0 : (f > 1 ? 1 : f);
  }

  private valueText(): string {
    // -0 会显示成「-0」，看着像有 bug；加 0 把符号抹掉
    const v: number = this.value === 0 ? 0 : this.value;
    return v.toFixed(this.digits) + this.suffix;
  }

  /** 把颜色数组摊成 `linearGradient` 要的形状（等距停靠）。 */
  private stops(): Array<[ResourceColor, number]> {
    const out: Array<[ResourceColor, number]> = [];
    const n: number = this.track.length;
    for (let i = 0; i < n; i++) {
      const c: ResourceColor = this.track[i];
      const p: [ResourceColor, number] = [c, n > 1 ? i / (n - 1) : 0];
      out.push(p);
    }
    return out;
  }

  /** 零点在轨道上的位置（双向滑杆是中点，单向的从最左起）。 */
  private zeroFrac(): number {
    const span: number = this.hi - this.lo;
    if (span <= 0 || this.lo >= 0) {
      return 0;
    }
    if (this.hi <= 0) {
      return 1;
    }
    return (0 - this.lo) / span;
  }

  private bipolar(): boolean {
    return this.lo < 0 && this.hi > 0;
  }

  /** 竖条手柄的 x（左边缘），夹在轨道里。 */
  private knobX(): number {
    const x: number = this.frac() * this.w - KNOB_W / 2;
    return Math.max(0, Math.min(Math.max(0, this.w - KNOB_W), x));
  }

  build() {
    Column({ space: 8 }) {
      // 标签在左、读数在右，自成一行：拖动时手指不会盖住数字。读数用等宽字，
      // 拖动时数字宽度不跳。
      Row() {
        Text(this.label)
          .fontSize(12)
          .fontColor('#cfcdc9')
          .layoutWeight(1)
        Text(this.valueText())
          .fontSize(12)
          .fontColor('#f9f7f3')
          .fontFamily('monospace')
      }
      .width('100%')
      .height(18)

      // 刻度尺：每 10% 一道短刻度，双向滑杆的零点一道长刻度；
      // 手柄是一根竖条，零点到手柄之间填强调色（只在素色轨道上填 ——
      // 渐变轨道本身就是说明书，再盖一层颜色反而看不清）。
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(TICKS, (k: number) => {
          Row()
            .width(1)
            .height(8)
            .backgroundColor('#4b4b49')
            .position({
              x: Math.max(0, Math.min(this.w - 1, this.w * k / 10 - 0.5)),
              y: 9
            })
        }, (k: number) => `tick-${k}`)
        // 零点长刻度：画在 0 真正的位置上。量程不对称时（通道混色 -100…200）
        // 0 不在正中，原来固定画在第 5 道会让人以为中点是 0。
        if (this.bipolar()) {
          Row()
            .width(1.5)
            .height(16)
            .backgroundColor('#8d8d8b')
            .position({
              x: Math.max(0, Math.min(this.w - 1.5, this.zeroFrac() * this.w - 0.75)),
              y: 5
            })
        }

        if (this.track.length >= 2) {
          Row()
            .width('100%')
            .height(3)
            .borderRadius(1.5)
            .linearGradient({ angle: 90, colors: this.stops() })
            .position({ x: 0, y: 11.5 })
        } else {
          Row()
            .width('100%')
            .height(2)
            .borderRadius(1)
            .backgroundColor('#3a3a39')
            .position({ x: 0, y: 12 })
          Row()
            .width(Math.abs(this.frac() - this.zeroFrac()) * this.w)
            .height(2)
            .backgroundColor(ACCENT)
            .position({ x: Math.min(this.frac(), this.zeroFrac()) * this.w, y: 12 })
        }
        Row()
          .width(KNOB_W)
          .height(22)
          .borderRadius(2)
          .backgroundColor('#ffffff')
          .border({ width: 1, color: '#99000000' })
          .position({ x: this.knobX(), y: 2 })
      }
      .width('100%')
      .height(26)
    }
    .width('100%')
    .height(56)
    .justifyContent(FlexAlign.Center)
    // 面板本身是个 Scroll，它内部的拖动识别器会跟这里的 onTouch 抢手势：
    // 手指稍微带点纵向位移，Scroll 就判成"在滚"，onTouch 立刻收到 Cancel，
    // 表现是滑杆拖到一半断掉、整栏跟着滚。挂一个空的 PanGesture 只为占位
    // 认领 —— 子组件的手势优先级高于父 Scroll，认领之后父级就不滚了。
    .gesture(
      PanGesture({ fingers: 1, distance: 1 })
        .onActionStart(() => {})
        .onActionUpdate(() => {})
        .onActionEnd(() => {})
    )
    .onAreaChange((_o: Area, n: Area) => {
      const v: number = Number(n.width);
      if (v > 0) {
        this.w = v;
      }
    })
    .onTouch((e: TouchEvent) => {
      if (e.touches.length === 0) {
        return;
      }
      const t: TouchObject = e.touches[0];
      const span: number = this.w > 0 ? this.w : 1;
      let f: number = t.x / span;
      if (f < 0) {
        f = 0;
      }
      if (f > 1) {
        f = 1;
      }
      this.onSlide(this.lo + f * (this.hi - this.lo), e.type === TouchType.Down);
      if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.onEnd();
      }
    })
  }
}
