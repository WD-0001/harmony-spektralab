/**
 * 色彩平衡的色相/饱和度圆盘。
 *
 * 照桌面版 `desktop/src/panels/RightRail.tsx` 的 `HueWheel` 一比一搬过来：
 *
 *  - 36 个 10° 的扇区，色相取扇区中点，HSL(×, 55%, 50%)；
 *  - 圆心盖一层径向渐隐，颜色就是面板底色 `#2d2d2c`，于是圆心"退"成背景，
 *    只剩一圈饱和的环 —— 这就是为什么截图里圆盘中间是暗的而不是白的；
 *  - 白圈手柄的位置 = 饱和度 × 半径，角度 = 色相；
 *  - 按下和拖动都直接取值：离圆心多远就是饱和度（封顶 1），方位角就是色相。
 *
 * 两个约定必须和桌面版完全一致，否则手柄会落在**颜色不对**的扇区上：
 *
 *  1. 色相在屏幕上**逆时针**增长（桌面版 `atan2(-dy, dx)`）；
 *  2. 0° 指向正右方。
 *
 * Canvas 的角度是顺时针增长、y 轴朝下，所以要取负号（见 `draw`），
 * 手柄取 `cy - sat·R·sin(h)`。这两处一旦写成同号，拖动时手柄和颜色会差
 * 一个镜像。
 *
 * 为什么画在 Canvas 上而不是贴张图：色轮不随任何参数变化，画一次就够；
 * 手柄用 ArkUI 的 Circle 单独叠着，拖动时只有那一个小圆在动，不用整盘重绘。
 */

import { NumCell } from './ParamRow';

/** 面板底色，和页面里的 `T.card` 一致（圆心的渐隐终点）。 */
const CARD: string = '#2d2d2c';
/** 手柄描边色，同 `T.text`。 */
const KNOB: string = '#f9f7f3';

const DEG: number = Math.PI / 180;
/** 手柄直径（vp）。 */
const KNOB_D: number = 12;

/** HSL → `rgb(...)`：Canvas 的 fillStyle 只认 rgb/rgba/#hex，不认 `hsl()` 写法。 */
function hue2rgb(p: number, q: number, t0: number): number {
  let t: number = t0;
  if (t < 0) {
    t += 1;
  }
  if (t > 1) {
    t -= 1;
  }
  if (t < 1 / 6) {
    return p + (q - p) * 6 * t;
  }
  if (t < 1 / 2) {
    return q;
  }
  if (t < 2 / 3) {
    return p + (q - p) * (2 / 3 - t) * 6;
  }
  return p;
}

function hslToRgb(hueDeg: number, s: number, l: number): string {
  const h: number = (((hueDeg % 360) + 360) % 360) / 360;
  const q: number = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p: number = 2 * l - q;
  const r: number = Math.round(hue2rgb(p, q, h + 1 / 3) * 255);
  const g: number = Math.round(hue2rgb(p, q, h) * 255);
  const b: number = Math.round(hue2rgb(p, q, h - 1 / 3) * 255);
  return `rgb(${r}, ${g}, ${b})`;
}

/**
 * 点阵色相盘（参考图那种）：一个圆角方形里铺满彩色小圆点。
 *
 * 颜色和取值用同一套映射 —— 方位角给色相、离圆心距离给饱和度，
 * 所以手柄停在哪，底下那个点就是什么色。中心的点离圆心近、饱和度低，
 * 自然淡成灰，和参考图中心那一片暗点对得上。
 *
 * 抽成独立函数是因为大色轮和左边三档的小预览画的是同一样东西，
 * 抄两遍迟早分叉。
 */
function hueGridPaint(c: CanvasRenderingContext2D, s: number, border: boolean = false): void {
  c.clearRect(0, 0, s, s);
  const rr: number = s * 0.13;
  c.beginPath();
  c.moveTo(rr, 0);
  c.lineTo(s - rr, 0);
  c.arcTo(s, 0, s, rr, rr);
  c.lineTo(s, s - rr);
  c.arcTo(s, s, s - rr, s, rr);
  c.lineTo(rr, s);
  c.arcTo(0, s, 0, s - rr, rr);
  c.lineTo(0, rr);
  c.arcTo(0, 0, rr, 0, rr);
  c.closePath();
  // 实测 e06：盘底比面板亮（≈#383837，和工具卡同色），不是更暗
  c.fillStyle = '#383837';
  c.fill();

  // 实测 e06：点径/间距 ≈ 0.29（半径 0.14），内边距 ≈ 0.085s；
  // 颜色边缘 S≈0.47/L≈0.54、中心 S≈0.10/L≈0.48 —— 整体偏灰偏亮，
  // 之前 0.15+0.6s / 0.30+0.28s 那组太艳太暗。
  const pad: number = s * 0.085;
  const n: number = Math.max(5, Math.round(s / 14));
  const step: number = (s - 2 * pad) / (n - 1);
  const dot: number = Math.max(0.9, step * 0.14);
  const cx: number = s / 2;
  for (let i = 0; i < n; i++) {
    for (let j = 0; j < n; j++) {
      const x: number = pad + i * step;
      const y: number = pad + j * step;
      const dx: number = x - cx;
      const dy: number = y - cx;
      const dist: number = Math.sqrt(dx * dx + dy * dy);
      let hue: number = Math.atan2(-dy, dx) / DEG;
      if (hue < 0) {
        hue += 360;
      }
      const sat: number = Math.min(1, dist / (s / 2 - 3));
      c.fillStyle = hslToRgb(hue, 0.10 + 0.37 * sat, 0.47 + 0.07 * sat);
      c.beginPath();
      c.arc(x, y, dot, 0, Math.PI * 2, false);
      c.fill();
    }
  }

  // 大色轮带一圈 1.5vp 白描边（e06 实测 ≈1.3pt）；小预览不带，
  // 选中态的白边由外层卡片的 border 负责，画在这里会所有小图都带边。
  if (border) {
    const inset: number = 0.75;
    const s2: number = s - 2 * inset;
    const r2: number = rr - inset;
    c.beginPath();
    c.moveTo(inset + r2, inset);
    c.lineTo(inset + s2 - r2, inset);
    c.arcTo(inset + s2, inset, inset + s2, inset + r2, r2);
    c.lineTo(inset + s2, inset + s2 - r2);
    c.arcTo(inset + s2, inset + s2, inset + s2 - r2, inset + s2, r2);
    c.lineTo(inset + r2, inset + s2);
    c.arcTo(inset, inset + s2, inset, inset + s2 - r2, r2);
    c.lineTo(inset, inset + r2);
    c.arcTo(inset, inset, inset + r2, inset, r2);
    c.closePath();
    c.strokeStyle = KNOB;
    c.lineWidth = 1.5;
    c.stroke();
  }
}

/** 只看不点的点阵小图（色轮左边三档的预览）。 */
@Component
export struct HueGridTile {
  side: number = 30;
  private ctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  build() {
    Canvas(this.ctx)
      .width(this.side)
      .height(this.side)
      .onReady(() => { hueGridPaint(this.ctx, this.side); })
  }
}

@Component
export struct HueWheel {
  /** 当前分区的色相（0…360）与饱和度（0…1）。@ObjectLink 让手柄跟着值走。 */
  @ObjectLink hue: NumCell;
  @ObjectLink sat: NumCell;
  /** 外框边长（vp），圆盘直径 = side - 6。名字不能用 `size` —— 那是 CustomComponent 的内置属性。 */
  side: number = 116;
  /** true = 画成参考图的点阵方盘；false = 原来的渐变圆盘（平板右栏沿用）。 */
  grid: boolean = false;
  onChange: (h: number, s: number) => void = () => {
  };

  private ctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private cx(): number {
    return this.side / 2;
  }

  private radius(): number {
    return this.side / 2 - 3;
  }

  /** 点阵盘的手柄是实心白点，比渐变盘的空心圈大一号（参考图就这样）。 */
  private knobD(): number {
    return this.grid ? 17 : KNOB_D;
  }

  private knobX(): number {
    return this.cx() + this.sat.v * this.radius() * Math.cos(this.hue.v * DEG) - this.knobD() / 2;
  }

  private knobY(): number {
    return this.cx() - this.sat.v * this.radius() * Math.sin(this.hue.v * DEG) - this.knobD() / 2;
  }

  private draw(): void {
    const c: CanvasRenderingContext2D = this.ctx;
    const s: number = this.side;
    if (this.grid) {
      hueGridPaint(c, s, true);
      return;
    }
    const cx: number = this.cx();
    const r: number = this.radius();
    c.clearRect(0, 0, s, s);
    for (let i = 0; i < 36; i++) {
      // 屏幕上是逆时针增长，Canvas 是顺时针 —— 起止角都取负，着色才和取值对得上
      const a0: number = -(i + 1) * 10 * DEG;
      const a1: number = -i * 10 * DEG;
      c.beginPath();
      c.moveTo(cx, cx);
      c.arc(cx, cx, r, a0, a1, false);
      c.closePath();
      c.fillStyle = hslToRgb(i * 10 + 5, 0.55, 0.50);
      c.fill();
    }
    const fade: CanvasGradient = c.createRadialGradient(cx, cx, 0, cx, cx, r);
    fade.addColorStop(0, CARD);
    fade.addColorStop(1, 'rgba(45, 45, 44, 0)');
    c.fillStyle = fade;
    c.beginPath();
    c.arc(cx, cx, r, 0, Math.PI * 2, false);
    c.fill();
  }

  /** 一处触点 → 一组 (色相, 饱和度)。圆外也算，饱和封顶 1。 */
  private pick(x: number, y: number): void {
    const cx: number = this.cx();
    const dx: number = x - cx;
    const dy: number = y - cx;
    const dist: number = Math.sqrt(dx * dx + dy * dy);
    const sat: number = Math.min(1, dist / this.radius());
    let hue: number = Math.atan2(-dy, dx) / DEG;
    if (hue < 0) {
      hue += 360;
    }
    this.onChange(hue, sat);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Canvas(this.ctx)
        .width(this.side)
        .height(this.side)
        .onReady(() => { this.draw(); })
      Circle({ width: this.knobD(), height: this.knobD() })
        .fill(this.grid ? KNOB : Color.Transparent)
        .stroke(KNOB)
        .strokeWidth(this.grid ? 0 : 1.5)
        .position({ x: this.knobX(), y: this.knobY() })
    }
    .width(this.side)
    .height(this.side)
    // 同曲线画布：右栏是 Scroll，不先用 PanGesture 认领，拖动会被父级滚动抢走
    .gesture(
      PanGesture({ fingers: 1, distance: 1 })
        .onActionStart(() => {})
        .onActionUpdate(() => {})
        .onActionEnd(() => {})
    )
    .onTouch((e: TouchEvent) => {
      if (e.touches.length === 0) {
        return;
      }
      const t: TouchObject = e.touches[0];
      this.pick(t.x, t.y);
    })
  }
}
