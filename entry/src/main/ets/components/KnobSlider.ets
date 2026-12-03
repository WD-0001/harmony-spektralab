import { KnobCell } from './ParamRow';
import { EditSlider } from './EditSlider';

/**
 * 手机「冲洗 · 效果」面板里的一根引擎参数滑杆。
 *
 * 为什么要包一层，不直接在页面里写 `EditSlider({ value: k.value })`：
 * `KnobCell` 是 @Observed 对象，撤销、套配方、换卷都会直接写 `k.value`，
 * 页面本身看不见这种属性改动，滑杆就会停在旧位置。这里用 @ObjectLink 盯着
 * 那一个 cell —— 值一变只重建这一根，页面其余部分不动。
 *
 * 只给手机用。平板右栏还是 `ParamRow.ets` 里的 KnobRow。
 */
@Component
export struct KnobSlider {
  @ObjectLink k: KnobCell;
  /** 滑杆上显示的名字（「强度」「阈值」……），不用 KnobCell 自己那个 label。 */
  label: string = '';
  digits: number = 2;
  suffix: string = '';
  /** 这一项的开关关着时置灰、拖不动。 */
  @Prop off: boolean = false;
  /** mode：0 按下 / 1 移动 / 2 抬起，和 KnobRow 的回调同一套数值。 */
  onMove: (v: number, mode: number) => void = (): void => {};

  build() {
    Column() {
      EditSlider({
        label: this.label,
        value: this.k.value,
        lo: this.k.min,
        hi: this.k.max,
        digits: this.digits,
        suffix: this.suffix,
        onSlide: (v: number, begin: boolean): void => {
          if (this.off) {
            return;
          }
          // 按步长取整，和平板 Slider 的 step 行为一致（配方里存的值不会多出一串小数）
          const st: number = this.k.step > 0 ? this.k.step : 0.01;
          const snapped: number = Math.round(v / st) * st;
          const clamped: number = Math.max(this.k.min, Math.min(this.k.max, snapped));
          this.onMove(Number(clamped.toFixed(4)), begin ? 0 : 1);
        },
        onEnd: (): void => {
          if (!this.off) {
            this.onMove(this.k.value, 2);
          }
        }
      })
    }
    .width('100%')
    .opacity(this.off ? 0.38 : 1)
  }
}
