/**
 * 「编辑」页工具条的线性图标。
 *
 * 之前那排是字体符号（☼ ◐ ◍ ❖ ☰ ❉ ◈ ◠ ▮ ∿ ◎），有三个硬伤：
 *  - 字形由系统字库决定，同一个符号换个版本可能变样甚至缺字
 *    （「⌗」渲染成汉字「卅」、「◨」只剩一根竖条，都踩过）；
 *  - 粗细、风格对不齐 —— 参考图那排是一套统一的 1.6px 线性图标，
 *    字符号里「❖」是实心四菱、「◠」是一段弧，放在一起像凑出来的；
 *  - 有些图标根本找不到对应的符号（色轮在参考图里是 3×3 点阵）。
 *
 * 所以改成 Canvas 手画。坐标一律写在一个 **24×24 的网格**里，
 * 再用组件的 `scale` 放大到需要的大小 —— 不去手动乘系数，免得每根线都要换算。
 *
 * 重绘靠外层 `ForEach` 的 key：工具卡的 key 里带了选中态，选中变化时整张卡
 * 重建、图标跟着重建，`onReady` 重新画一次即可，这里不需要 @Watch。
 */

/** 线宽与端点：整套图标统一，和参考图一致。 */
const LW: number = 1.6;

@Component
export struct ToolIcon {
  /** 图标名，见 `drawIcon` 的分支。 */
  @Prop kind: string = '';
  /** 描边颜色（选中态纯白，未选中浅灰）。顶栏那三颗不走 ForEach 重建，
   *  颜色变化靠 @Watch 重画（工具卡那边 key 重建的机制照旧，互不影响）。 */
  @Prop @Watch('onColorChange') color: string = '#f9f7f3';
  /** 显示边长（vp）。内部永远按 24 画，再整体缩放。 */
  side: number = 26;

  private ctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private onColorChange(): void {
    this.drawIcon();
  }

  private line(x0: number, y0: number, x1: number, y1: number): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.beginPath();
    c.moveTo(x0, y0);
    c.lineTo(x1, y1);
    c.stroke();
  }

  private ring(x: number, y: number, r: number): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.beginPath();
    c.arc(x, y, r, 0, Math.PI * 2, false);
    c.stroke();
  }

  private dot(x: number, y: number, r: number): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.beginPath();
    c.arc(x, y, r, 0, Math.PI * 2, false);
    c.fill();
  }

  /** 圆角矩形描边（只用绝对坐标的 arcTo，真机上不吃相对命令）。 */
  private roundRect(x: number, y: number, w: number, h: number, r: number): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.beginPath();
    c.moveTo(x + r, y);
    c.lineTo(x + w - r, y);
    c.arcTo(x + w, y, x + w, y + r, r);
    c.lineTo(x + w, y + h - r);
    c.arcTo(x + w, y + h, x + w - r, y + h, r);
    c.lineTo(x + r, y + h);
    c.arcTo(x, y + h, x, y + h - r, r);
    c.lineTo(x, y + r);
    c.arcTo(x, y, x + r, y, r);
    c.closePath();
    c.stroke();
  }

  private drawIcon(): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.clearRect(0, 0, 24, 24);
    c.strokeStyle = this.color;
    c.fillStyle = this.color;
    c.lineWidth = LW;
    c.lineCap = 'round';
    c.lineJoin = 'round';

    if (this.kind === 'brightness') {
      // 太阳：一个圆 + 八根光芒
      this.ring(12, 12, 4.2);
      for (let i = 0; i < 8; i++) {
        const a: number = i * Math.PI / 4;
        const cs: number = Math.cos(a);
        const sn: number = Math.sin(a);
        this.line(12 + cs * 7.2, 12 + sn * 7.2, 12 + cs * 10.2, 12 + sn * 10.2);
      }
    } else if (this.kind === 'contrast') {
      // 半黑半白圆
      this.ring(12, 12, 9);
      c.beginPath();
      c.moveTo(12, 3);
      c.arc(12, 12, 9, -Math.PI / 2, Math.PI / 2, false);
      c.closePath();
      c.fill();
    } else if (this.kind === 'tone') {
      // 右半边排横线的圆：高光/阴影那一类"分区"的意思
      this.ring(12, 12, 9);
      c.save();
      c.beginPath();
      c.moveTo(12, 3);
      c.arc(12, 12, 9, -Math.PI / 2, Math.PI / 2, false);
      c.closePath();
      c.clip();
      for (let i = 0; i < 4; i++) {
        this.line(12, 6.6 + i * 3.4, 21, 6.6 + i * 3.4);
      }
      c.restore();
    } else if (this.kind === 'hsl') {
      // 调色盘：圆 + 四个颜料点
      this.ring(12, 12, 9);
      this.dot(8.4, 9.2, 1.25);
      this.dot(12.4, 7.2, 1.25);
      this.dot(16, 10.4, 1.25);
      this.dot(10.4, 14.4, 1.25);
    } else if (this.kind === 'channel') {
      // 三条通道
      this.line(4, 6.5, 20, 6.5);
      this.line(4, 12, 20, 12);
      this.line(4, 17.5, 20, 17.5);
    } else if (this.kind === 'wheel') {
      // 3×3 点阵（参考图里色轮那张卡就是九个点）
      for (let i = 0; i < 3; i++) {
        for (let j = 0; j < 3; j++) {
          this.dot(6 + i * 6, 6 + j * 6, 1.35);
        }
      }
    } else if (this.kind === 'vibrance') {
      // 水滴：只推还不够鲜艳的地方
      c.beginPath();
      c.moveTo(12, 3);
      c.bezierCurveTo(10.5, 6.5, 5, 11, 5, 15);
      c.bezierCurveTo(5, 18.9, 8.1, 21, 12, 21);
      c.bezierCurveTo(15.9, 21, 19, 18.9, 19, 15);
      c.bezierCurveTo(19, 11, 13.5, 6.5, 12, 3);
      c.closePath();
      c.stroke();
    } else if (this.kind === 'saturation') {
      // 三道同心半弧 = 彩虹。Canvas 的 0° 朝右、90° 朝下，
      // 所以从 π 顺时针转到 2π 走的是**上半圈**。
      for (let i = 0; i < 3; i++) {
        c.beginPath();
        c.arc(12, 15, 9 - i * 3, Math.PI, Math.PI * 2, false);
        c.stroke();
      }
    } else if (this.kind === 'temp') {
      // 温度计：球泡 + 一根管 + 两道刻度
      this.ring(12, 17, 3.2);
      this.line(12, 4, 12, 13.6);
      this.line(16.6, 6.4, 19.4, 6.4);
      this.line(16.6, 10.4, 19.4, 10.4);
    } else if (this.kind === 'curve') {
      // S 形曲线 + 两个控制点
      c.beginPath();
      c.moveTo(5, 5);
      c.bezierCurveTo(5, 12, 19, 12, 19, 19);
      c.stroke();
      this.ring(5, 5, 1.9);
      this.ring(19, 19, 1.9);
    } else if (this.kind === 'lens') {
      // 相机：机身 + 镜头 + 顶部取景鼓包 + 一颗小指示灯
      c.beginPath();
      c.moveTo(6, 8);
      c.lineTo(6.6, 8);
      c.arcTo(3.5, 8, 3.5, 10.5, 2.5);
      c.lineTo(3.5, 16.5);
      c.arcTo(3.5, 19, 6, 19, 2.5);
      c.lineTo(18, 19);
      c.arcTo(20.5, 19, 20.5, 16.5, 2.5);
      c.lineTo(20.5, 10.5);
      c.arcTo(20.5, 8, 18, 8, 2.5);
      c.lineTo(15, 8);
      c.closePath();
      c.stroke();
      this.ring(12, 13.5, 3.4);
      c.beginPath();
      c.moveTo(9, 7.6);
      c.lineTo(9, 5.6);
      c.lineTo(14, 5.6);
      c.lineTo(14, 7.6);
      c.stroke();
      this.dot(18, 11, 0.85);
    } else if (this.kind === 'compare') {
      // 照片堆叠（顶栏「对照」）：上面两道堆叠线 + 一张照片，
      // 照片里一颗太阳、底部实心山峦 —— 参考图就是相册/原片那个图标。
      this.line(8.5, 3, 15.5, 3);
      this.line(6.8, 5.4, 17.2, 5.4);
      c.beginPath();
      c.moveTo(6, 8);
      c.lineTo(18, 8);
      c.arcTo(20.5, 8, 20.5, 10.5, 2.5);
      c.lineTo(20.5, 18.5);
      c.arcTo(20.5, 21, 18, 21, 2.5);
      c.lineTo(6, 21);
      c.arcTo(3.5, 21, 3.5, 18.5, 2.5);
      c.lineTo(3.5, 10.5);
      c.arcTo(3.5, 8, 6, 8, 2.5);
      c.closePath();
      c.stroke();
      // 山峦是实心填充，clip 到相框里免得盖住圆角描边
      c.save();
      c.clip();
      this.dot(8.8, 12.3, 1.4);
      c.beginPath();
      c.moveTo(4.5, 20.2);
      c.lineTo(9.3, 14.6);
      c.lineTo(12.5, 17.8);
      c.lineTo(15.4, 14.2);
      c.lineTo(19.5, 20.2);
      c.closePath();
      c.fill();
      c.restore();
    } else if (this.kind === 'crop') {
      // 裁切：两根竖线两根横线，左上、右下各留出头的臂
      this.line(7, 2.5, 7, 17);
      this.line(2.5, 7, 17, 7);
      this.line(17, 7, 17, 21.5);
      this.line(7, 17, 21.5, 17);
    } else if (this.kind === 'flash') {
      // 闪电（手机相机页顶栏）。实心填充：开/关/不可用只靠颜色区分，
      // 线框闪电在 22vp 下太细，暗处看不清。
      c.beginPath();
      c.moveTo(13, 2);
      c.lineTo(5, 13.5);
      c.lineTo(10.5, 13.5);
      c.lineTo(9, 22);
      c.lineTo(18, 9.5);
      c.lineTo(12.4, 9.5);
      c.lineTo(15, 2);
      c.closePath();
      c.fill();
    } else if (this.kind === 'grid') {
      // 三分法网格：圆角方框 + 两横两竖
      this.roundRect(3.5, 3.5, 17, 17, 2.5);
      this.line(9.2, 3.5, 9.2, 20.5);
      this.line(14.8, 3.5, 14.8, 20.5);
      this.line(3.5, 9.2, 20.5, 9.2);
      this.line(3.5, 14.8, 20.5, 14.8);
    } else if (this.kind === 'flip') {
      // 翻转镜头：上下两段弧 + 各自的箭头
      c.beginPath();
      c.arc(12, 12, 8, Math.PI * 1.05, Math.PI * 1.72, false);
      c.stroke();
      c.beginPath();
      c.arc(12, 12, 8, Math.PI * 0.05, Math.PI * 0.72, false);
      c.stroke();
      this.line(18.8, 3.6, 18.8, 7.5);
      this.line(18.8, 7.5, 14.9, 7.5);
      this.line(5.2, 20.4, 5.2, 16.5);
      this.line(5.2, 16.5, 9.1, 16.5);
    } else if (this.kind === 'more') {
      // 横排三点（顶栏「⋯」菜单）
      this.dot(5, 12, 1.8);
      this.dot(12, 12, 1.8);
      this.dot(19, 12, 1.8);
    } else if (this.kind === 'gallery') {
      // 相册：相框 + 一颗太阳 + 山线（没有照片时快门左边那格）
      this.roundRect(3.5, 5, 17, 14, 2.5);
      c.beginPath();
      c.moveTo(5, 17.5);
      c.lineTo(9.5, 12.5);
      c.lineTo(12.5, 15.5);
      c.lineTo(15, 12.7);
      c.lineTo(19, 17.5);
      c.stroke();
      this.ring(9, 9.5, 1.3);
    } else if (this.kind === 'back') {
      // 返回箭头（手机图库顶栏「‹ 拍照」）
      c.beginPath();
      c.moveTo(15, 5);
      c.lineTo(8, 12);
      c.lineTo(15, 19);
      c.stroke();
    } else if (this.kind === 'plus') {
      // 加号（手机图库顶栏「导入」）
      this.line(12, 5, 12, 19);
      this.line(5, 12, 19, 12);

    // ---- 手机照片页（2026-11-22 重做）。不沿用参考图的图标，自己画一套
    } else if (this.kind === 'tone2') {
      // 色调：一条基线上起一座山 —— 高光在山顶，阴影在两脚
      this.line(3, 18, 21, 18);
      c.beginPath();
      c.moveTo(3, 18);
      c.bezierCurveTo(7, 18, 8, 6, 12, 6);
      c.bezierCurveTo(16, 6, 17, 18, 21, 18);
      c.stroke();
    } else if (this.kind === 'hsl2') {
      // HSL：一个圆被经纬线分成几块 = 按颜色分段
      this.ring(12, 12, 9);
      this.line(12, 3, 12, 21);
      this.line(3.6, 9, 20.4, 9);
      this.line(3.6, 15, 20.4, 15);
    } else if (this.kind === 'channel2') {
      // 通道：三原色三个圆互相叠
      this.ring(12, 8.5, 5);
      this.ring(8.5, 14.5, 5);
      this.ring(15.5, 14.5, 5);
    } else if (this.kind === 'wheel2') {
      // 色轮：圆 + 圆心 + 三根辐条（阴影 / 中间调 / 高光三档）
      this.ring(12, 12, 9);
      this.ring(12, 12, 2);
      this.line(12, 3, 12, 7);
      this.line(19.8, 16.5, 16.3, 14.5);
      this.line(4.2, 16.5, 7.7, 14.5);
    } else if (this.kind === 'vib2') {
      // 鲜艳度：外圈 + 实心内核（只推里面还不够浓的那部分）
      this.ring(12, 12, 9);
      this.dot(12, 12, 4.5);
    } else if (this.kind === 'sat2') {
      // 饱和度：两个圆交叠
      this.ring(9, 12, 6);
      this.ring(15, 12, 6);
    } else if (this.kind === 'vignette') {
      // 镜头：画框 + 一圈虚线椭圆 = 边缘压暗的范围
      this.roundRect(3.5, 5, 17, 14, 3);
      c.setLineDash([2, 2]);
      c.beginPath();
      c.ellipse(12, 12, 5.5, 4, 0, 0, Math.PI * 2);
      c.stroke();
      c.setLineDash([]);
    } else if (this.kind === 'develop') {
      // 冲印：一段胶片，上下两排齿孔
      this.roundRect(3, 6, 18, 12, 1.5);
      c.setLineDash([1.5, 2]);
      this.line(3, 9, 21, 9);
      this.line(3, 15, 21, 15);
      c.setLineDash([]);
    } else if (this.kind === 'decode') {
      // 解码：曝光表盘
      this.ring(12, 12, 8.5);
      this.line(12, 12, 17, 8);
      this.line(12, 3.5, 12, 5.5);
      this.line(20.5, 12, 18.5, 12);
      this.line(3.5, 12, 5.5, 12);
    } else if (this.kind === 'format') {
      // 格式：一张底片框里套着画面
      this.roundRect(4, 3.5, 16, 17, 1.5);
      this.roundRect(7, 7, 10, 7, 0.5);
    } else if (this.kind === 'effects') {
      // 效果：实圈 + 淡一层的外晕（光晕 / 散射）
      this.ring(12, 12, 5);
      c.save();
      c.globalAlpha = 0.45;
      this.ring(12, 12, 9);
      c.restore();
    } else if (this.kind === 'split') {
      // 分屏对照：画框中间一刀
      this.roundRect(3.5, 5, 17, 14, 2);
      this.line(12, 5, 12, 19);
    } else if (this.kind === 'undo') {
      // 撤销：往左折回的箭头
      this.line(9, 14, 4, 9);
      this.line(4, 9, 9, 4);
      c.beginPath();
      c.moveTo(4, 9);
      c.lineTo(14.5, 9);
      c.arc(14.5, 14, 5, -Math.PI / 2, Math.PI / 2, false);
      c.lineTo(11, 19);
      c.stroke();
    } else if (this.kind === 'redo') {
      // 重做：撤销的镜像
      this.line(15, 14, 20, 9);
      this.line(20, 9, 15, 4);
      c.beginPath();
      c.moveTo(20, 9);
      c.lineTo(9.5, 9);
      c.arc(9.5, 14, 5, -Math.PI / 2, Math.PI / 2, true);
      c.lineTo(13, 19);
      c.stroke();
    } else if (this.kind === 'trash') {
      // 删除：桶盖 + 提手 + 桶身两道竖纹
      this.line(4, 6.5, 20, 6.5);
      c.beginPath();
      c.moveTo(9.5, 6.5);
      c.lineTo(9.5, 4);
      c.lineTo(14.5, 4);
      c.lineTo(14.5, 6.5);
      c.stroke();
      c.beginPath();
      c.moveTo(6, 6.5);
      c.lineTo(7, 20);
      c.lineTo(17, 20);
      c.lineTo(18, 6.5);
      c.stroke();
      this.line(10, 10, 10, 17);
      this.line(14, 10, 14, 17);

    // ---- 相框缩略图标（2026-11-23）：外框 = 相框，里框 = 照片
    } else if (this.kind === 'b_none') {
      this.ring(12, 12, 8);
      this.line(6.4, 17.6, 17.6, 6.4);
    } else if (this.kind === 'b_paper') {
      this.roundRect(3, 5, 18, 14, 1.5);
      this.roundRect(6, 8, 12, 8, 0.5);
    } else if (this.kind === 'b_filed') {
      // 里框四边带锯齿：锉过的底片夹
      this.roundRect(3, 5, 18, 14, 1.5);
      c.beginPath();
      c.moveTo(6, 8);
      for (let i = 1; i <= 6; i++) {
        c.lineTo(6 + i * 2, i % 2 === 0 ? 8 : 8.9);
      }
      c.lineTo(18, 16);
      for (let i = 1; i <= 6; i++) {
        c.lineTo(18 - i * 2, i % 2 === 0 ? 16 : 15.1);
      }
      c.closePath();
      c.stroke();
    } else if (this.kind === 'b_strip') {
      // 一格 135：上下两排齿孔
      this.roundRect(2, 4, 20, 16, 1);
      this.roundRect(6, 8, 12, 8, 0.5);
      for (let i = 0; i < 5; i++) {
        c.fillRect(3.6 + i * 3.8, 5.3, 1.6, 1.3);
        c.fillRect(3.6 + i * 3.8, 17.4, 1.6, 1.3);
      }
    } else if (this.kind === 'b_instant') {
      this.roundRect(5, 3, 14, 18, 1.5);
      this.roundRect(7.5, 5.5, 9, 9, 0.5);
    } else if (this.kind === 'b_mat') {
      // 宽卡纸 + 下方一行说明
      this.roundRect(3, 3.5, 18, 17, 1);
      this.roundRect(7, 7, 10, 7, 0.5);
      this.line(9, 17, 15, 17);
    } else if (this.kind === 'b_record') {
      // 底部信息栏：一段文字 + 一颗圆点
      this.roundRect(3, 4, 18, 16, 1);
      this.roundRect(5, 6, 14, 9.5, 0.5);
      this.line(6, 18, 11.5, 18);
      this.dot(17, 18, 1.1);

    // ---- 第二批相框（2026-11-23）
    } else if (this.kind === 'b_120') {
      // 中画幅：窄边、没有齿孔，片边一串短线
      this.roundRect(2.5, 4.5, 19, 15, 1);
      this.roundRect(5, 7, 14, 10, 0.5);
      this.line(5, 18.2, 6.5, 18.2);
      this.line(8, 18.2, 9.5, 18.2);
      this.line(11, 18.2, 12.5, 18.2);
    } else if (this.kind === 'b_cine') {
      // 电影片：竖着走，左右小齿孔，左边一道声带
      this.roundRect(3, 2, 18, 20, 1);
      this.roundRect(9, 7, 9.5, 10, 0.5);
      for (let i = 0; i < 5; i++) {
        c.fillRect(4.2, 3.4 + i * 3.9, 1.6, 1.4);
        c.fillRect(18.2, 3.4 + i * 3.9, 1.6, 1.4);
      }
      c.setLineDash([1.2, 1]);
      this.line(7.3, 3.5, 7.3, 20.5);
      c.setLineDash([]);
    } else if (this.kind === 'b_slide') {
      // 幻灯片框：正方形的框，圆角窗
      this.roundRect(3, 3, 18, 18, 1.5);
      this.roundRect(6.5, 8, 11, 8, 1.6);
    } else if (this.kind === 'b_peel') {
      // 剥离片：锯齿很深的黑边 + 下端药膜
      this.roundRect(3, 3.5, 18, 17, 0.5);
      c.beginPath();
      c.moveTo(6, 6.5);
      for (let i = 1; i <= 6; i++) {
        c.lineTo(6 + i * 2, i % 2 === 0 ? 6.5 : 8);
      }
      c.lineTo(18, 15);
      c.lineTo(6, 15);
      c.closePath();
      c.stroke();
      this.line(6.5, 18, 10, 18);
      this.line(12, 18, 14.5, 18);
    } else if (this.kind === 'b_contact') {
      // 选片：一格片子，外面一圈蜡笔框
      this.roundRect(2, 5, 20, 14, 1);
      this.roundRect(7, 9, 10, 6, 0.5);
      c.setLineDash([1.6, 1.2]);
      this.roundRect(5.4, 7.4, 13.2, 9.2, 1.2);
      c.setLineDash([]);
    } else if (this.kind === 'b_test') {
      // 试条：照片 + 下面一排由浅到深的方块
      this.roundRect(3, 3, 18, 18, 1);
      this.roundRect(5.5, 5.5, 13, 8.5, 0.5);
      for (let i = 0; i < 4; i++) {
        c.globalAlpha = 0.25 + 0.25 * i;
        c.fillRect(5.5 + i * 3.25, 16, 3.25, 2.8);
      }
      c.globalAlpha = 1;
    } else if (this.kind === 'b_easel') {
      // 压纸尺：上、左两条带刻度的压条
      this.roundRect(3, 3, 18, 18, 1);
      this.roundRect(7.5, 7.5, 11, 11, 0.5);
      for (let i = 0; i < 5; i++) {
        this.line(8 + i * 2.5, 7.5, 8 + i * 2.5, i % 2 === 0 ? 5.4 : 6.3);
        this.line(7.5, 8 + i * 2.5, i % 2 === 0 ? 5.4 : 6.3, 8 + i * 2.5);
      }
    } else if (this.kind === 'b_sleeve') {
      // 底片袋：上面是标签栏
      this.roundRect(4, 2.5, 16, 19, 1);
      this.line(4, 8, 20, 8);
      this.line(6.5, 5.3, 11, 5.3);
      this.line(13, 5.3, 17.5, 5.3);
      this.roundRect(6.5, 10.5, 11, 8.5, 0.5);
    } else if (this.kind === 'b_proof') {
      // 打样：四角裁切线 + 下面一条色条
      this.roundRect(7, 5.5, 10, 8, 0.5);
      this.line(3, 5.5, 5.5, 5.5);
      this.line(7, 2, 7, 4);
      this.line(18.5, 5.5, 21, 5.5);
      this.line(17, 2, 17, 4);
      this.line(3, 13.5, 5.5, 13.5);
      this.line(18.5, 13.5, 21, 13.5);
      this.roundRect(7, 17, 10, 3, 0.3);
      this.line(10.3, 17, 10.3, 20);
      this.line(13.7, 17, 13.7, 20);
    } else if (this.kind === 'b_album') {
      // 相册：照片四角贴着相角，下面一行字
      this.roundRect(3, 3, 18, 18, 1);
      this.roundRect(6.5, 6, 11, 8.5, 0.3);
      c.beginPath();
      c.moveTo(6, 5.5);
      c.lineTo(9, 5.5);
      c.lineTo(6, 8.5);
      c.closePath();
      c.moveTo(18, 5.5);
      c.lineTo(15, 5.5);
      c.lineTo(18, 8.5);
      c.closePath();
      c.moveTo(6, 15);
      c.lineTo(9, 15);
      c.lineTo(6, 12);
      c.closePath();
      c.moveTo(18, 15);
      c.lineTo(15, 15);
      c.lineTo(18, 12);
      c.closePath();
      c.fill();
      this.line(9, 18, 15, 18);
    }
  }

  build() {
    Canvas(this.ctx)
      .width(24)
      .height(24)
      .scale({ x: this.side / 24, y: this.side / 24 })
      .onReady(() => { this.drawIcon(); })
  }
}
