import { image } from '@kit.ImageKit';

/**
 * 相框（2026-11-23）。
 *
 * 一套几何 + 一套画法，**预览和导出共用**：
 *   - 预览：`BorderOverlay` 是盖在照片上面的一块透明画布，只画相框、中间留洞，
 *     照片本身还是原来那个 Image（所以对照、按住看原片、缩放都照常工作）；
 *   - 导出：`OffscreenCanvas`（物理像素）先画照片、再用同一个 `paintBorder` 画相框，
 *     取出 PixelMap 交给编码器。
 * 两边调的是同一个函数、按同一个比例算，预览看到的就是导出的样子。
 *
 * 所有尺寸都按照片**短边**的比例算（`g.m`），导出 3000 像素和 6000 像素看起来一样。
 * 相框只加在照片外面，不改照片本身（即显那种方形画面也只是在相框里居中取方）。
 */

/**
 * 相框种类，与界面上的顺序一致。0 = 无。
 * 7 起是第二批（2026-11-23）：都取自暗房 / 胶片里真有的东西。
 */
export const BORDER_NAMES: string[] = ['无', '相纸', '锉边', '135 片边', '即显', '卡纸', '冲印记录',
  '120 片边', '电影片', '幻灯片', '剥离片', '选片', '试条', '压纸尺', '底片袋', '打样', '相册'];
/** 缩略图图标（ToolIcon 的 kind）。 */
export const BORDER_ICONS: string[] = ['b_none', 'b_paper', 'b_filed', 'b_strip', 'b_instant', 'b_mat', 'b_record',
  'b_120', 'b_cine', 'b_slide', 'b_peel', 'b_contact', 'b_test', 'b_easel', 'b_sleeve', 'b_proof', 'b_album'];
/** 每种相框的边宽档位（空 = 固定尺寸，不给选）。 */
export const BORDER_SIZES: string[][] = [[], ['窄', '中', '宽'], ['窄', '中', '宽'], [], [], ['中', '宽'], ['窄', '中'],
  [], [], [], ['窄', '中'], [], [], [], [], [], ['中', '宽']];
/** 每种相框的颜色档位（空 = 不给选）。 */
export const BORDER_TONES: string[][] = [
  [], ['米白', '纯白', '黑'], ['米白', '纯白'], [], ['米白', '纯白', '黑'], ['米白', '纯白', '黑'], ['白底', '黑底'],
  [], [], ['白', '灰', '黑'], [], ['红笔', '黄笔', '白笔'], ['米白', '纯白'], ['黑', '银'], ['半透', '白'],
  ['纯白', '米白'], ['黑页', '牛皮', '灰页']
];
/** 颜色那一行的名字。 */
export const BORDER_TONE_LABEL: string[] = ['', '纸色', '外圈', '', '纸色', '卡纸', '底色',
  '', '', '框色', '', '笔色', '纸色', '尺色', '袋色', '纸色', '页面'];
/** 文字开关的名字（空 = 这种相框没有可开关的文字）。 */
export const BORDER_TEXT: string[] = ['', '', '', '片边字', '底边文字', '说明文字', '',
  '片边字', '片边字', '框上文字', '', '片边字', '刻度字', '刻度数字', '标签', '打样信息', '白笔注释'];

/** 换到某种相框时默认的边宽档位。 */
export function borderDefaultSize(kind: number): number {
  return kind === 5 || kind === 16 ? 0 : 1;
}

export interface BorderSpec {
  kind: number;
  size: number;
  tone: number;
  text: boolean;
}

/** 相框上要写的字。全部来自这张照片自己的设置，换卷就跟着换。 */
export interface BorderInfo {
  /** 胶片全名，如 Kodak Portra 400。 */
  film: string;
  /** 胶片型号，如 Portra 400。 */
  filmShort: string;
  /** 相纸简称，如 Endura。 */
  paperShort: string;
  /** 画幅名，如 135。 */
  frameName: string;
  /** 日期，如 2026.11.23。 */
  date: string;
  /** 第几张（片边上的格号）。 */
  frameNo: number;
  /** 片基是黑灰（黑白片 / 正片）还是橙褐（彩负）。 */
  darkBase: boolean;
  /** 锉边毛刺的随机种子：按照片算，同一张照片每次导出形状一样。 */
  seed: number;
}

/** 相框几何：外框 W×H，照片落在 (ix, iy, iw, ih)。单位随调用方（vp 或 px）。 */
export interface BorderGeom {
  W: number;
  H: number;
  ix: number;
  iy: number;
  iw: number;
  ih: number;
  /** 照片短边（所有尺寸的基准）。 */
  m: number;
  /** 横幅（135 片边按它决定齿孔走哪个方向）。 */
  land: boolean;
  /** 照片在相框里要居中裁方（即显）。 */
  crop: boolean;
}

/** BorderOverlay 收的那一包：照片显示尺寸 + 相框设置 + 要写的字。 */
export interface BorderSig {
  pw: number;
  ph: number;
  spec: BorderSpec;
  info: BorderInfo;
}

function pick(list: number[], i: number): number {
  return list[Math.max(0, Math.min(list.length - 1, i))];
}

/** 照片 pw×ph（任意单位）套上相框之后的几何。 */
export function borderGeom(pw: number, ph: number, s: BorderSpec): BorderGeom {
  const m: number = Math.max(1, Math.min(pw, ph));
  const land: boolean = pw >= ph;
  const g: BorderGeom = { W: pw, H: ph, ix: 0, iy: 0, iw: pw, ih: ph, m: m, land: land, crop: false };
  const k: number = s.kind;
  if (k === 1) {
    const b: number = m * pick([0.03, 0.06, 0.10], s.size);
    g.W = pw + 2 * b;
    g.H = ph + 2 * b;
    g.ix = b;
    g.iy = b;
  } else if (k === 2) {
    // 外圈相纸 + 一圈底片夹的黑边
    const t: number = m * pick([0.05, 0.08, 0.12], s.size) + m * 0.035;
    g.W = pw + 2 * t;
    g.H = ph + 2 * t;
    g.ix = t;
    g.iy = t;
  } else if (k === 3) {
    // 135：真实比例是 24 mm 画面在 35 mm 宽的片基上，两侧各 5.5 mm（短边的 0.229）。
    // 2026-11-23 按用户要求整体收细到 0.7 倍（STRIP_K）：齿孔、片边字跟着一起缩，
    // 比例关系不变，看起来还是 135，只是边窄了。走片方向两头也一起收。
    const side: number = m * 0.229 * STRIP_K;
    const end: number = m * 0.07;
    if (land) {
      g.W = pw + 2 * end;
      g.H = ph + 2 * side;
      g.ix = end;
      g.iy = side;
    } else {
      g.W = pw + 2 * side;
      g.H = ph + 2 * end;
      g.ix = side;
      g.iy = end;
    }
  } else if (k === 4) {
    // 即显：方形画面，下边厚
    const sq: number = m;
    const e: number = sq * 0.06;
    g.iw = sq;
    g.ih = sq;
    g.W = sq + 2 * e;
    g.H = sq + e + sq * 0.30;
    g.ix = e;
    g.iy = e;
    g.crop = true;
  } else if (k === 5) {
    // 卡纸：下边距比上边大一点，视觉上才居中（装裱的惯例）
    const side: number = m * pick([0.14, 0.22], s.size);
    g.W = pw + 2 * side;
    g.H = ph + side + side * 1.25;
    g.ix = side;
    g.iy = side;
  } else if (k === 6) {
    const side: number = m * pick([0.025, 0.045], s.size);
    const bar: number = Math.max(m * 0.10, side * 2);
    g.W = pw + 2 * side;
    g.H = ph + side + bar;
    g.ix = side;
    g.iy = side;
  } else if (k === 7) {
    // 120：56 mm 画面在 61.5 mm 宽的片子上，边很窄；没有齿孔
    landMargins(g, pw, ph, m * 0.06, m * 0.075);
  } else if (k === 8) {
    // 电影负片：片子竖着走，齿孔在画面左右两侧，左边还有一道声带。
    // 2026-11-23 按用户要求整体收细到 0.7 倍（CINE_K），和 135 片边一样
    landMargins(g, pw, ph, Math.max(pw, ph) * 0.20 * CINE_K, m * 0.14 * CINE_K);
  } else if (k === 9) {
    // 幻灯片框：50 mm 见方的框，36 mm 的窗
    const S: number = Math.max(pw, ph) * 1.39;
    g.W = S;
    g.H = S;
    g.ix = (S - pw) / 2;
    g.iy = (S - ph) / 2;
  } else if (k === 10) {
    // 剥离片：一圈黑边，下端多一截药膜
    const t: number = m * pick([0.06, 0.09], s.size);
    g.W = pw + 2 * t;
    g.H = ph + 2 * t + m * 0.09;
    g.ix = t;
    g.iy = t;
  } else if (k === 11) {
    // 选片：印样纸上的一格 135（外面一圈相纸）
    const p: number = m * 0.07;
    landMargins(g, pw, ph, m * 0.12 + p, m * 0.229 + p);
  } else if (k === 12) {
    // 试条：相纸白边，下面一条六档曝光
    const e: number = m * 0.05;
    g.W = pw + 2 * e;
    g.H = ph + e + m * 0.04 + m * 0.11 + m * 0.10;
    g.ix = e;
    g.iy = e;
  } else if (k === 13) {
    // 压纸尺：一圈带刻度的压条，压条和照片之间露一点相纸
    const t: number = m * (0.025 + 0.11);
    g.W = pw + 2 * t;
    g.H = ph + 2 * t;
    g.ix = t;
    g.iy = t;
  } else if (k === 14) {
    // 底片袋：上面是写字的标签
    const e: number = m * 0.05;
    g.W = pw + 2 * e;
    g.ix = e;
    g.iy = m * 0.20 + e * 0.6;
    g.H = g.iy + ph + e;
  } else if (k === 15) {
    // 打样：四周留白放裁切线和套准标，下面多一截放色条
    const e: number = m * 0.13;
    g.W = pw + 2 * e;
    g.H = ph + e + m * 0.22;
    g.ix = e;
    g.iy = e;
  } else if (k === 16) {
    // 相册：照片贴在页面上，下面留出写字的地方
    const e: number = m * pick([0.12, 0.18], s.size);
    g.W = pw + 2 * e;
    g.H = ph + e + e * 1.9;
    g.ix = e;
    g.iy = e;
  }
  return g;
}

/**
 * 按「横幅坐标」给边距：左右各 lr、上下各 tb；竖幅照片整体转 90°
 * （和 135 片边同一个规矩：片子永远顺着照片的长边走）。
 */
function landMargins(g: BorderGeom, pw: number, ph: number, lr: number, tb: number): void {
  if (g.land) {
    g.W = pw + 2 * lr;
    g.H = ph + 2 * tb;
    g.ix = lr;
    g.iy = tb;
  } else {
    g.W = pw + 2 * tb;
    g.H = ph + 2 * lr;
    g.ix = tb;
    g.iy = lr;
  }
}

// ------------------------------------------------------------------ 颜色

const PAPER: string[] = ['#efeae0', '#fbfbf9', '#121211'];
const INSTANT: string[] = ['#f6f4ef', '#fbfbf9', '#141413'];
const MAT: string[] = ['#f3f0e9', '#fbfbf9', '#161615'];
const RECORD: string[] = ['#fbfbf9', '#111111'];
const CARRIER: string = '#0e0e0e';
const BASE_COLOR_NEG: string = '#2a160b';
const BASE_DARK: string = '#141414';
const HOLE: string = '#e8dcc8';
const EDGE_TEXT_NEG: string = '#f0a24a';
const EDGE_TEXT_DARK: string = '#c9c7c2';
const ACCENT: string = '#f0b96e';

function toneIx(s: BorderSpec, n: number): number {
  return Math.max(0, Math.min(n - 1, s.tone));
}

// ------------------------------------------------------------------ 小工具

/** 在 (ox,oy,ow,oh) 这一块里、洞 (x,y,w,h) 的四周铺满一种颜色。 */
function fillRing(c: CanvasRenderer, ox: number, oy: number, ow: number, oh: number,
                  x: number, y: number, w: number, h: number, color: string): void {
  c.fillStyle = color;
  c.fillRect(ox, oy, ow, Math.max(0, y - oy));
  c.fillRect(ox, y + h, ow, Math.max(0, oy + oh - y - h));
  c.fillRect(ox, y - 0.5, Math.max(0, x - ox), h + 1);
  c.fillRect(x + w, y - 0.5, Math.max(0, ox + ow - x - w), h + 1);
}

/** 横幅坐标下的外框和照片位置（beginLand 给的）。 */
interface LandBox {
  W: number;
  H: number;
  ix: number;
  iy: number;
  iw: number;
  ih: number;
}

/**
 * 进入「横幅坐标」：竖幅照片把画布转 90°，之后一律按横幅画。
 * 调用方画完必须 `c.restore()`。
 */
function beginLand(c: CanvasRenderer, g: BorderGeom): LandBox {
  c.save();
  if (g.land) {
    return { W: g.W, H: g.H, ix: g.ix, iy: g.iy, iw: g.iw, ih: g.ih };
  }
  // 屏幕上的 (X, Y) = (W - y', x')
  c.translate(g.W, 0);
  c.rotate(Math.PI / 2);
  return { W: g.H, H: g.W, ix: g.iy, iy: g.W - g.ix - g.iw, iw: g.ih, ih: g.iw };
}

/** 在洞的四周铺满一种颜色。四块之间互相压 0.5，避免缝；不往洞里压。 */
function fillAround(c: CanvasRenderer, W: number, H: number, x: number, y: number,
                    w: number, h: number, color: string): void {
  c.fillStyle = color;
  c.fillRect(0, 0, W, Math.max(0, y));
  c.fillRect(0, y + h, W, Math.max(0, H - y - h));
  c.fillRect(0, y - 0.5, Math.max(0, x), h + 1);
  c.fillRect(x + w, y - 0.5, Math.max(0, W - x - w), h + 1);
}

function roundRectPath(c: CanvasRenderer, x: number, y: number, w: number, h: number, r: number): void {
  const rr: number = Math.max(0, Math.min(r, w / 2, h / 2));
  c.moveTo(x + rr, y);
  c.lineTo(x + w - rr, y);
  c.arcTo(x + w, y, x + w, y + rr, rr);
  c.lineTo(x + w, y + h - rr);
  c.arcTo(x + w, y + h, x + w - rr, y + h, rr);
  c.lineTo(x + rr, y + h);
  c.arcTo(x, y + h, x, y + h - rr, rr);
  c.lineTo(x, y + rr);
  c.arcTo(x, y, x + rr, y, rr);
  c.closePath();
}

/** 小三角（片边格号旁边那颗）。dir：1 朝右，-1 朝左。 */
function tri(c: CanvasRenderer, cx: number, cy: number, r: number, dir: number): void {
  c.beginPath();
  c.moveTo(cx + dir * r, cy);
  c.lineTo(cx - dir * r * 0.7, cy - r * 0.85);
  c.lineTo(cx - dir * r * 0.7, cy + r * 0.85);
  c.closePath();
  c.fill();
}

/** 可复现的伪随机（mulberry32）：同一个种子每次出同一串数。 */
class Rng {
  private a: number;

  constructor(seed: number) {
    this.a = (seed >>> 0) || 1;
  }

  next(): number {
    this.a = (this.a + 0x6D2B79F5) >>> 0;
    let t: number = this.a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  }
}

/**
 * 沿矩形走一圈、带毛刺的闭合路径（锉边用）。
 *
 * inward = true：毛刺只往矩形里面长（黑边吃进照片一点，像锉过的底片夹）；
 * false：两边都有一点，幅度小（黑边外沿不那么直）。
 */
function jaggedRect(c: CanvasRenderer, x: number, y: number, w: number, h: number,
                    amp: number, seg: number, inward: boolean, rng: Rng): void {
  const pts: number[] = [];
  const edge = (x0: number, y0: number, x1: number, y1: number, nx: number, ny: number): void => {
    const len: number = Math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
    const n: number = Math.max(8, Math.round(len / Math.max(1e-3, seg)));
    const raw: number[] = [];
    for (let i = 0; i <= n + 1; i++) {
      let r: number = rng.next();
      if (rng.next() < 0.06) {
        r = r * 1.8;
      }
      raw.push(r);
    }
    for (let i = 0; i < n; i++) {
      const t: number = i / n;
      const sm: number = (raw[i] + 2 * raw[i + 1] + raw[i + 2]) / 4;
      const d: number = inward ? amp * sm : amp * (sm - 0.5) * 2;
      pts.push(x0 + (x1 - x0) * t + nx * d);
      pts.push(y0 + (y1 - y0) * t + ny * d);
    }
  };
  // 法线都朝矩形内部
  edge(x, y, x + w, y, 0, 1);
  edge(x + w, y, x + w, y + h, -1, 0);
  edge(x + w, y + h, x, y + h, 0, -1);
  edge(x, y + h, x, y, 1, 0);
  c.moveTo(pts[0], pts[1]);
  for (let i = 2; i + 1 < pts.length; i += 2) {
    c.lineTo(pts[i], pts[i + 1]);
  }
  c.closePath();
}

// ------------------------------------------------------------------ 画

/**
 * 画相框（不画照片）。照片那块留空：预览时下面是 Image，导出时照片已经先画好了。
 *
 * unit：字号单位，预览画布是 'vp'，导出的离屏画布是 'px'。
 * bleed：相框往照片里多压一点（预览用 0.5，盖住亚像素对不齐时露出的细缝；导出用 0）。
 */
export function paintBorder(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                            unit: string, bleed: number): void {
  const k: number = s.kind;
  if (k === 0) {
    return;
  }
  const hx: number = g.ix + bleed;
  const hy: number = g.iy + bleed;
  const hw: number = g.iw - 2 * bleed;
  const hh: number = g.ih - 2 * bleed;
  const m: number = g.m;

  if (k === 1) {
    fillAround(c, g.W, g.H, hx, hy, hw, hh, PAPER[toneIx(s, 3)]);
  } else if (k === 2) {
    const carrierW: number = m * 0.035;
    const b: number = g.ix - carrierW;
    fillAround(c, g.W, g.H, b, b, g.W - 2 * b, g.H - 2 * b, PAPER[toneIx(s, 2)]);
    const rng: Rng = new Rng(info.seed);
    c.beginPath();
    jaggedRect(c, b, b, g.W - 2 * b, g.H - 2 * b, m * 0.004, m * 0.02, false, rng);
    jaggedRect(c, hx, hy, hw, hh, m * 0.012, m * 0.016, true, rng);
    c.fillStyle = CARRIER;
    c.fill('evenodd');
  } else if (k === 3) {
    paintStrip(c, g, s, info, unit, bleed);
  } else if (k === 4) {
    const t: number = toneIx(s, 3);
    fillAround(c, g.W, g.H, hx, hy, hw, hh, INSTANT[t]);
    if (s.text) {
      const fs: number = m * 0.045;
      const yc: number = g.iy + g.ih + (g.H - g.iy - g.ih) * 0.5;
      c.fillStyle = t === 2 ? '#cfcac0' : '#8a8478';
      c.font = `normal ${fs}${unit} monospace`;
      c.textBaseline = 'middle';
      c.textAlign = 'left';
      c.fillText(info.filmShort.toUpperCase(), g.ix + m * 0.01, yc);
      c.textAlign = 'right';
      c.fillText(info.date, g.ix + g.iw - m * 0.01, yc);
    }
  } else if (k === 5) {
    const t: number = toneIx(s, 3);
    const e: number = m * 0.012;
    // 卡纸，洞比照片大一圈（留给内圈那道斜边）
    fillAround(c, g.W, g.H, hx - e, hy - e, hw + 2 * e, hh + 2 * e, MAT[t]);
    // 斜边：照片外面一圈比卡纸亮一档的窄边，四块各画各的，不碰卡纸
    c.fillStyle = t === 2 ? '#2a2a28' : '#fbfaf6';
    c.fillRect(hx - e, hy - e, hw + 2 * e, e);
    c.fillRect(hx - e, hy + hh, hw + 2 * e, e);
    c.fillRect(hx - e, hy, e, hh);
    c.fillRect(hx + hw, hy, e, hh);
    c.strokeStyle = t === 2 ? '#3a3a38' : '#d8d2c4';
    c.lineWidth = Math.max(0.5, m * 0.002);
    c.strokeRect(hx - e, hy - e, hw + 2 * e, hh + 2 * e);
    if (s.text) {
      const fs: number = m * 0.028;
      c.fillStyle = t === 2 ? '#9a9893' : '#8d8679';
      c.font = `normal ${fs}${unit} monospace`;
      c.textBaseline = 'middle';
      c.textAlign = 'center';
      const yc: number = g.iy + g.ih + (g.H - g.iy - g.ih) * 0.5;
      c.fillText(`${info.film.toUpperCase()}  ·  ${info.paperShort.toUpperCase()}`, g.W / 2, yc);
    }
  } else if (k === 6) {
    const dark: boolean = toneIx(s, 2) === 1;
    fillAround(c, g.W, g.H, hx, hy, hw, hh, RECORD[dark ? 1 : 0]);
    const y0: number = g.iy + g.ih;
    const yc: number = y0 + (g.H - y0) * 0.5;
    const fs: number = m * 0.04;
    c.textBaseline = 'middle';
    let x: number = g.ix;
    c.textAlign = 'left';
    c.font = `bold ${fs}${unit} sans-serif`;
    c.fillStyle = dark ? '#eeeeee' : '#222222';
    const film: string = info.filmShort.toUpperCase();
    c.fillText(film, x, yc);
    x += c.measureText(film).width + fs * 0.6;
    c.font = `normal ${fs}${unit} sans-serif`;
    c.fillStyle = dark ? '#777777' : '#aaaaaa';
    c.fillText('→', x, yc);
    x += c.measureText('→').width + fs * 0.6;
    c.fillStyle = dark ? '#eeeeee' : '#222222';
    c.fillText(info.paperShort.toUpperCase(), x, yc);
    // 右边：画幅 · 日期，再一颗强调色圆点
    const r: number = fs * 0.28;
    const xr: number = g.ix + g.iw;
    c.fillStyle = ACCENT;
    c.beginPath();
    c.arc(xr - r, yc, r, 0, Math.PI * 2);
    c.fill();
    c.textAlign = 'right';
    c.fillStyle = dark ? '#999999' : '#777777';
    c.fillText(`${info.frameName}  ·  ${info.date}`, xr - r * 2 - fs * 0.5, yc);
  } else if (k === 7) {
    paint120(c, g, s, info, unit, bleed);
  } else if (k === 8) {
    paintCine(c, g, s, info, unit, bleed);
  } else if (k === 9) {
    paintSlide(c, g, s, info, unit, bleed);
  } else if (k === 10) {
    paintPeel(c, g, info, bleed);
  } else if (k === 11) {
    paintContact(c, g, s, info, unit, bleed);
  } else if (k === 12) {
    paintTest(c, g, s, info, unit, bleed);
  } else if (k === 13) {
    paintEasel(c, g, s, unit, bleed);
  } else if (k === 14) {
    paintSleeve(c, g, s, info, unit, bleed);
  } else if (k === 15) {
    paintProof(c, g, s, info, unit, bleed);
  } else if (k === 16) {
    paintAlbum(c, g, s, info, unit, bleed);
  }
}

/** 135 片边收细的倍数（1 = 真实比例）。几何和齿孔 / 片边字都乘它。 */
const STRIP_K: number = 0.7;

/** 135 片边。竖幅时整个坐标系转 90°，按横幅画（齿孔跟着片子走竖向）。 */
function paintStrip(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                    unit: string, bleed: number): void {
  const m: number = g.m;
  let W: number = g.W;
  let H: number = g.H;
  let ix: number = g.ix;
  let iy: number = g.iy;
  let iw: number = g.iw;
  let ih: number = g.ih;
  c.save();
  if (!g.land) {
    // 屏幕上的 (X, Y) = (W - y', x')
    c.translate(g.W, 0);
    c.rotate(Math.PI / 2);
    W = g.H;
    H = g.W;
    ix = g.iy;
    iy = g.W - g.ix - g.iw;
    iw = g.ih;
    ih = g.iw;
  }
  fillAround(c, W, H, ix + bleed, iy + bleed, iw - 2 * bleed, ih - 2 * bleed,
    info.darkBase ? BASE_DARK : BASE_COLOR_NEG);

  // 齿孔：KS 孔 2.8 × 1.98 mm、孔距 4.75 mm，按 24 mm 短边折算，再乘 STRIP_K
  const p: number = m * 0.198 * STRIP_K;
  const hl: number = m * 0.117 * STRIP_K;
  const ht: number = m * 0.0825 * STRIP_K;
  const eg: number = m * 0.035 * STRIP_K;
  const count: number = Math.max(1, Math.floor((W - hl) / p) + 1);
  const x0: number = (W - ((count - 1) * p + hl)) / 2;
  c.fillStyle = HOLE;
  c.beginPath();
  for (let i = 0; i < count; i++) {
    roundRectPath(c, x0 + i * p, eg, hl, ht, ht * 0.2);
    roundRectPath(c, x0 + i * p, H - eg - ht, hl, ht, ht * 0.2);
  }
  c.fill();

  if (s.text) {
    const fs: number = m * 0.05 * STRIP_K;
    const yt: number = (eg + ht + iy) / 2;
    const yb: number = (iy + ih + H - eg - ht) / 2;
    const xl: number = ix + m * 0.03;
    const xr: number = ix + iw - m * 0.03;
    c.fillStyle = info.darkBase ? EDGE_TEXT_DARK : EDGE_TEXT_NEG;
    c.font = `bold ${fs}${unit} monospace`;
    c.textBaseline = 'middle';
    c.textAlign = 'left';
    c.fillText(info.film.toUpperCase(), xl, yt);
    const num: string = `${info.frameNo}`;
    c.textAlign = 'right';
    c.fillText(num, xr, yt);
    tri(c, xr - c.measureText(num).width - fs * 0.55, yt, fs * 0.34, 1);
    tri(c, xl + fs * 0.3, yb, fs * 0.34, -1);
    c.textAlign = 'left';
    c.fillText(`${info.frameNo}A`, xl + fs * 0.75, yb);
    c.textAlign = 'right';
    c.fillText(info.filmShort.toUpperCase(), xr, yb);
  }
  c.restore();
}


// ------------------------------------------------------------------ 第二批（2026-11-23）

/** 片边字的颜色：彩负片基上是橙字，黑白 / 正片是灰白字。 */
function edgeInk(info: BorderInfo): string {
  return info.darkBase ? EDGE_TEXT_DARK : EDGE_TEXT_NEG;
}

/** 120 片边：窄边、没有齿孔；上边胶片名 + 格号，下边一串定位短线 + 格号。 */
function paint120(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                  unit: string, bleed: number): void {
  const m: number = g.m;
  const L: LandBox = beginLand(c, g);
  fillRing(c, 0, 0, L.W, L.H, L.ix + bleed, L.iy + bleed, L.iw - 2 * bleed, L.ih - 2 * bleed,
    info.darkBase ? BASE_DARK : BASE_COLOR_NEG);
  if (s.text) {
    const fs: number = m * 0.04;
    const yt: number = L.iy / 2;
    const yb: number = L.iy + L.ih + (L.H - L.iy - L.ih) / 2;
    c.fillStyle = edgeInk(info);
    c.font = `bold ${fs}${unit} monospace`;
    c.textBaseline = 'middle';
    c.textAlign = 'left';
    c.fillText(info.film.toUpperCase(), L.ix, yt);
    c.textAlign = 'right';
    c.fillText(`${info.frameNo}`, L.ix + L.iw, yt);
    const dash: number = fs * 0.9;
    for (let x = L.ix; x < L.ix + L.iw * 0.45; x += dash) {
      c.fillRect(x, yb - fs * 0.12, dash * 0.5, fs * 0.24);
    }
    const num: string = `${info.frameNo}`;
    c.fillText(num, L.ix + L.iw, yb);
    tri(c, L.ix + L.iw - c.measureText(num).width - fs * 0.6, yb, fs * 0.34, 1);
  }
  c.restore();
}

/** 电影片收细的倍数（1 = 原来的样子）。 */
const CINE_K: number = 0.7;

/** 电影负片：片子竖着走，左右两排小齿孔，左边一道光学声带，片边字竖着印。 */
function paintCine(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                   unit: string, bleed: number): void {
  const m: number = g.m;
  const L: LandBox = beginLand(c, g);
  fillRing(c, 0, 0, L.W, L.H, L.ix + bleed, L.iy + bleed, L.iw - 2 * bleed, L.ih - 2 * bleed,
    info.darkBase ? BASE_DARK : BASE_COLOR_NEG);
  const side: number = L.ix;
  // 齿孔、孔距、片边字都乘 CINE_K；离片边的距离和声带两侧的空隙按短边算，
  // 不再按 side 的比例 —— 边收窄之后按比例算会把声带挤没
  const hw: number = m * 0.115 * CINE_K;
  const hh: number = m * 0.08 * CINE_K;
  const pitch: number = m * 0.198 * CINE_K;
  const count: number = Math.max(1, Math.floor((L.H - hh) / pitch) + 1);
  const y0: number = (L.H - ((count - 1) * pitch + hh)) / 2;
  const xl: number = m * 0.016;
  const xr: number = L.W - xl - hw;
  c.fillStyle = HOLE;
  c.beginPath();
  for (let i = 0; i < count; i++) {
    roundRectPath(c, xl, y0 + i * pitch, hw, hh, hh * 0.25);
    roundRectPath(c, xr, y0 + i * pitch, hw, hh, hh * 0.25);
  }
  c.fill();
  // 声带：双边变面积，按照片固定
  const bx0: number = xl + hw + m * 0.012;
  const bx1: number = side - m * 0.012;
  const bw: number = bx1 - bx0;
  if (bw > m * 0.01) {
    const cx: number = (bx0 + bx1) / 2;
    const rng: Rng = new Rng(info.seed ^ 0x5bd1e995);
    c.fillStyle = '#050608';
    c.fillRect(bx0, 0, bw, L.H);
    const step: number = Math.max(0.5, m * 0.006);
    const half: number[] = [];
    let v: number = 0.5;
    for (let y = 0; y <= L.H; y += step) {
      v = v * 0.6 + rng.next() * 0.4;
      half.push((0.15 + 0.85 * v) * bw / 2);
    }
    c.fillStyle = info.darkBase ? '#cfcfcf' : '#e3c9a0';
    c.beginPath();
    c.moveTo(cx - half[0], 0);
    for (let i = 1; i < half.length; i++) {
      c.lineTo(cx - half[i], i * step);
    }
    for (let i = half.length - 1; i >= 0; i--) {
      c.lineTo(cx + half[i], i * step);
    }
    c.closePath();
    c.fill();
  }
  if (s.text) {
    // 片边收窄后 0.028 太小看不清；0.034 仍然放得进画面和齿孔之间那条缝
    const fs: number = m * 0.034;
    c.save();
    c.translate(L.ix + L.iw + (xr - L.ix - L.iw) / 2, L.H / 2);
    c.rotate(-Math.PI / 2);
    c.fillStyle = edgeInk(info);
    c.font = `bold ${fs}${unit} monospace`;
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.fillText(`${info.film.toUpperCase()}    ${info.frameNo}`, 0, 0);
    c.restore();
  }
  c.restore();
}

/** 幻灯片框：正方形的框，圆角窗，窗外压一圈；框上印胶片名和格号。 */
function paintSlide(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                    unit: string, bleed: number): void {
  const m: number = g.m;
  const t: number = toneIx(s, 3);
  const mounts: string[] = ['#f1efe9', '#8e8a82', '#1b1b1a'];
  const r: number = m * 0.03;
  c.beginPath();
  c.rect(0, 0, g.W, g.H);
  roundRectPath(c, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed, r);
  c.fillStyle = mounts[t];
  c.fill('evenodd');
  c.strokeStyle = t === 2 ? '#333331' : (t === 1 ? '#7a766f' : '#d9d6ce');
  c.lineWidth = Math.max(0.5, m * 0.008);
  c.beginPath();
  roundRectPath(c, g.ix - m * 0.03, g.iy - m * 0.03, g.iw + m * 0.06, g.ih + m * 0.06, r * 2);
  c.stroke();
  if (s.text) {
    const fs: number = m * 0.05;
    c.fillStyle = t === 2 ? '#b9b7b1' : (t === 1 ? '#2a2927' : '#6b6760');
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.font = `bold ${fs}${unit} sans-serif`;
    c.fillText(info.film.toUpperCase(), g.W / 2, g.iy / 2);
    c.font = `normal ${fs * 0.85}${unit} monospace`;
    c.fillText(`${info.frameNo}  ·  ${info.date}`, g.W / 2, g.iy + g.ih + (g.H - g.iy - g.ih) / 2);
  }
}

/** 剥离片：不规则的黑边，上沿一排片夹压出的梳齿，下端几团药膜痕迹（按照片固定）。 */
function paintPeel(c: CanvasRenderer, g: BorderGeom, info: BorderInfo, bleed: number): void {
  const m: number = g.m;
  const rng: Rng = new Rng(info.seed ^ 0x27d4eb2f);
  c.beginPath();
  c.rect(0, 0, g.W, g.H);
  jaggedRect(c, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed, m * 0.028, m * 0.012, true, rng);
  c.fillStyle = '#0b0b0b';
  c.fill('evenodd');
  const tooth: number = m * 0.045;
  for (let x = g.ix + tooth * 0.5; x < g.ix + g.iw - tooth * 0.5; x += tooth) {
    c.fillRect(x, g.iy - 1, tooth * 0.38, m * (0.01 + rng.next() * 0.025));
  }
  const y0: number = g.iy + g.ih + (g.H - g.iy - g.ih) * 0.35;
  for (let i = 0; i < 9; i++) {
    const cx: number = g.ix + rng.next() * g.iw;
    const cy: number = y0 + rng.next() * (g.H - y0) * 0.6;
    c.globalAlpha = 0.35 + rng.next() * 0.4;
    c.fillStyle = rng.next() < 0.5 ? '#2c2b29' : '#3a3632';
    c.beginPath();
    c.ellipse(cx, cy, m * (0.02 + rng.next() * 0.06), m * (0.006 + rng.next() * 0.014), 0, 0, Math.PI * 2);
    c.fill();
  }
  c.globalAlpha = 1;
}

/**
 * 选片：印样纸上的一格 135。印出来的片边是黑的、片边字反成白字，
 * 再用蜡笔把这一格圈出来（笔迹按照片固定）。
 */
function paintContact(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                      unit: string, bleed: number): void {
  const m: number = g.m;
  const L: LandBox = beginLand(c, g);
  const p: number = m * 0.07;
  const sw: number = L.W - 2 * p;
  const sh: number = L.H - 2 * p;
  fillRing(c, 0, 0, L.W, L.H, p, p, sw, sh, '#f4f2ec');
  fillRing(c, p, p, sw, sh, L.ix + bleed, L.iy + bleed, L.iw - 2 * bleed, L.ih - 2 * bleed, '#0d0d0d');
  const pitch: number = m * 0.198;
  const hl: number = m * 0.117;
  const ht: number = m * 0.0825;
  const eg: number = m * 0.035;
  const count: number = Math.max(1, Math.floor((sw - hl) / pitch) + 1);
  const x0: number = p + (sw - ((count - 1) * pitch + hl)) / 2;
  c.fillStyle = '#3a3a39';
  c.beginPath();
  for (let i = 0; i < count; i++) {
    roundRectPath(c, x0 + i * pitch, p + eg, hl, ht, ht * 0.2);
    roundRectPath(c, x0 + i * pitch, p + sh - eg - ht, hl, ht, ht * 0.2);
  }
  c.fill();
  if (s.text) {
    const fs: number = m * 0.045;
    const yt: number = (p + eg + ht + L.iy) / 2 - m * 0.012;
    const yb: number = (L.iy + L.ih + p + sh - eg - ht) / 2 + m * 0.012;
    const xl: number = L.ix + m * 0.03;
    const xr: number = L.ix + L.iw - m * 0.03;
    c.fillStyle = '#e6e3dc';
    c.font = `bold ${fs}${unit} monospace`;
    c.textBaseline = 'middle';
    c.textAlign = 'left';
    c.fillText(info.film.toUpperCase(), xl, yt);
    const num: string = `${info.frameNo}`;
    c.textAlign = 'right';
    c.fillText(num, xr, yt);
    tri(c, xr - c.measureText(num).width - fs * 0.55, yt, fs * 0.34, 1);
    tri(c, xl + fs * 0.3, yb, fs * 0.34, -1);
    c.textAlign = 'left';
    c.fillText(`${info.frameNo}A`, xl + fs * 0.75, yb);
  }
  const inks: string[] = ['#d8382f', '#f2c230', '#f4f1ea'];
  const o: number = m * 0.022;
  const j: number = m * 0.008;
  const rng: Rng = new Rng(info.seed ^ 0x1b873593);
  const bx0: number = L.ix - o;
  const by0: number = L.iy - o;
  const bx1: number = L.ix + L.iw + o;
  const by1: number = L.iy + L.ih + o;
  const pts: number[] = [bx0, by0, bx1, by0, bx1, by1, bx0, by1, bx0, by0 + m * 0.03];
  c.strokeStyle = inks[toneIx(s, 3)];
  c.lineWidth = m * 0.014;
  c.lineCap = 'round';
  c.lineJoin = 'round';
  for (let pass = 0; pass < 2; pass++) {
    c.globalAlpha = pass === 0 ? 0.9 : 0.5;
    c.beginPath();
    c.moveTo(pts[0] + (rng.next() - 0.5) * j * 2, pts[1] + (rng.next() - 0.5) * j * 2);
    for (let i = 1; i < 5; i++) {
      const ax: number = pts[(i - 1) * 2];
      const ay: number = pts[(i - 1) * 2 + 1];
      const bx: number = pts[i * 2];
      const by: number = pts[i * 2 + 1];
      for (let q = 1; q <= 3; q++) {
        const t: number = q / 3;
        c.lineTo(ax + (bx - ax) * t + (rng.next() - 0.5) * j * 2, ay + (by - ay) * t + (rng.next() - 0.5) * j * 2);
      }
    }
    c.stroke();
  }
  c.globalAlpha = 1;
  c.restore();
}

/** 试条：相纸白边，下面一条 2 秒到 64 秒的六档曝光，选中那档用蜡笔圈出来（装饰）。 */
function paintTest(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                   unit: string, bleed: number): void {
  const m: number = g.m;
  fillRing(c, 0, 0, g.W, g.H, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed,
    PAPER[toneIx(s, 2)]);
  const sx: number = g.ix;
  const sy: number = g.iy + g.ih + m * 0.04;
  const sw: number = g.iw;
  const sh: number = m * 0.11;
  const steps: string[] = ['#dcd8d0', '#b9b4ab', '#918c84', '#68645e', '#423f3b', '#232220'];
  const labels: string[] = ['2s', '4s', '8s', '16s', '32s', '64s'];
  const bw: number = sw / steps.length;
  for (let i = 0; i < steps.length; i++) {
    c.fillStyle = steps[i];
    c.fillRect(sx + i * bw, sy, bw + 0.5, sh);
  }
  if (s.text) {
    const fs: number = m * 0.035;
    c.font = `normal ${fs}${unit} monospace`;
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    for (let i = 0; i < labels.length; i++) {
      c.fillStyle = i < 3 ? '#3a3836' : '#e4e1da';
      c.fillText(labels[i], sx + (i + 0.5) * bw, sy + sh / 2);
    }
    c.strokeStyle = '#c0392b';
    c.lineWidth = Math.max(0.5, m * 0.007);
    c.beginPath();
    c.ellipse(sx + 3.5 * bw, sy + sh / 2, bw * 0.44, sh * 0.44, -0.08, 0, Math.PI * 2);
    c.stroke();
    const yb: number = sy + sh + (g.H - sy - sh) / 2;
    c.fillStyle = '#8a8478';
    c.font = `normal ${fs * 0.9}${unit} monospace`;
    c.textAlign = 'left';
    c.fillText(`${info.filmShort.toUpperCase()} → ${info.paperShort.toUpperCase()}`, sx, yb);
    c.textAlign = 'right';
    c.fillText(info.date, sx + sw, yb);
  }
}

/** 压纸尺：一圈金属压条，上沿和左沿印刻度（每 10 格一个数字），四角铆钉。 */
function paintEasel(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, unit: string, bleed: number): void {
  const m: number = g.m;
  const dark: boolean = toneIx(s, 2) === 0;
  const blade: number = m * 0.11;
  const metal: string = dark ? '#1d1d1c' : '#a9abad';
  const ink: string = dark ? '#e9e6df' : '#1f1f1f';
  fillRing(c, blade, blade, g.W - 2 * blade, g.H - 2 * blade,
    g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed, '#f4f2ec');
  fillRing(c, 0, 0, g.W, g.H, blade, blade, g.W - 2 * blade, g.H - 2 * blade, metal);
  const step: number = m * 0.02;
  const lw: number = Math.max(0.5, m * 0.0025);
  const fs: number = m * 0.028;
  c.fillStyle = ink;
  c.font = `normal ${fs}${unit} monospace`;
  c.textAlign = 'center';
  c.textBaseline = 'middle';
  let i: number = 0;
  for (let x = blade; x <= g.W - blade; x += step) {
    const len: number = i % 10 === 0 ? m * 0.045 : (i % 5 === 0 ? m * 0.03 : m * 0.016);
    c.fillRect(x - lw / 2, blade - len, lw, len);
    if (s.text && i % 10 === 0 && i > 0) {
      c.fillText(`${i / 10}`, x, blade - m * 0.072);
    }
    i++;
  }
  i = 0;
  for (let y = blade; y <= g.H - blade; y += step) {
    const len: number = i % 10 === 0 ? m * 0.045 : (i % 5 === 0 ? m * 0.03 : m * 0.016);
    c.fillRect(blade - len, y - lw / 2, len, lw);
    if (s.text && i % 10 === 0 && i > 0) {
      c.fillText(`${i / 10}`, blade - m * 0.072, y);
    }
    i++;
  }
  const rv: number = m * 0.014;
  const cs: number[] = [blade / 2, blade / 2, g.W - blade / 2, blade / 2,
    blade / 2, g.H - blade / 2, g.W - blade / 2, g.H - blade / 2];
  c.fillStyle = dark ? '#3a3a38' : '#7f8183';
  c.beginPath();
  for (let q = 0; q < 4; q++) {
    c.moveTo(cs[q * 2] + rv, cs[q * 2 + 1]);
    c.arc(cs[q * 2], cs[q * 2 + 1], rv, 0, Math.PI * 2);
  }
  c.fill();
}

/** 底片袋：半透明的纸袋，上面是标签（日期 / 胶片 / 格号 / 相纸），值像手写的。 */
function paintSleeve(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                     unit: string, bleed: number): void {
  const m: number = g.m;
  const clear: boolean = toneIx(s, 2) === 0;
  fillRing(c, 0, 0, g.W, g.H, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed,
    clear ? '#e7e2d4' : '#f6f5f1');
  const lw: number = Math.max(0.5, m * 0.0035);
  c.globalAlpha = 0.14;
  c.strokeStyle = '#000000';
  c.lineWidth = lw;
  c.strokeRect(g.ix - m * 0.01, g.iy - m * 0.01, g.iw + m * 0.02, g.ih + m * 0.02);
  c.globalAlpha = 0.2;
  c.beginPath();
  c.moveTo(0, m * 0.03);
  c.lineTo(g.W, m * 0.03);
  c.stroke();
  c.globalAlpha = 1;
  const fs: number = m * 0.034;
  const top: number = m * 0.055;
  const rowH: number = (g.iy - m * 0.03 - top) / 2;
  const colW: number = (g.W - 2 * g.ix) / 2;
  const labels: string[] = ['日期', '胶片', '格号', '相纸'];
  const values: string[] = [info.date, info.filmShort, `${info.frameNo}`, info.paperShort];
  c.textAlign = 'left';
  c.textBaseline = 'alphabetic';
  for (let i = 0; i < 4; i++) {
    const cx: number = g.ix + (i % 2) * colW;
    const cy: number = top + Math.floor(i / 2) * rowH + rowH * 0.66;
    const lx: number = cx + fs * 2.6;
    c.fillStyle = '#8a8478';
    c.font = `normal ${fs}${unit} sans-serif`;
    c.fillText(labels[i], cx, cy);
    c.globalAlpha = 0.3;
    c.strokeStyle = '#000000';
    c.beginPath();
    c.moveTo(lx, cy + fs * 0.28);
    c.lineTo(cx + colW - fs, cy + fs * 0.28);
    c.stroke();
    c.globalAlpha = 1;
    if (s.text) {
      c.fillStyle = '#2b3a67';
      c.font = `italic normal ${fs * 1.1}${unit} sans-serif`;
      c.fillText(values[i], lx + fs * 0.3, cy);
    }
  }
}

/** 打样：四角裁切线、三边套准标，下面一条色条和打样信息。 */
function paintProof(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                    unit: string, bleed: number): void {
  const m: number = g.m;
  fillRing(c, 0, 0, g.W, g.H, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed,
    toneIx(s, 2) === 0 ? '#fbfbf9' : '#efeae0');
  const lw: number = Math.max(0.5, m * 0.003);
  const gap: number = m * 0.025;
  const len: number = m * 0.06;
  const x0: number = g.ix;
  const y0: number = g.iy;
  const x1: number = g.ix + g.iw;
  const y1: number = g.iy + g.ih;
  c.strokeStyle = '#1f1f1f';
  c.lineWidth = lw;
  c.beginPath();
  c.moveTo(x0 - gap - len, y0);
  c.lineTo(x0 - gap, y0);
  c.moveTo(x0, y0 - gap - len);
  c.lineTo(x0, y0 - gap);
  c.moveTo(x1 + gap, y0);
  c.lineTo(x1 + gap + len, y0);
  c.moveTo(x1, y0 - gap - len);
  c.lineTo(x1, y0 - gap);
  c.moveTo(x0 - gap - len, y1);
  c.lineTo(x0 - gap, y1);
  c.moveTo(x0, y1 + gap);
  c.lineTo(x0, y1 + gap + len);
  c.moveTo(x1 + gap, y1);
  c.lineTo(x1 + gap + len, y1);
  c.moveTo(x1, y1 + gap);
  c.lineTo(x1, y1 + gap + len);
  c.stroke();
  const rr: number = m * 0.022;
  const marks: number[] = [g.W / 2, y0 / 2, x0 / 2, (y0 + y1) / 2, g.W - (g.W - x1) / 2, (y0 + y1) / 2];
  for (let i = 0; i < 3; i++) {
    const cx: number = marks[i * 2];
    const cy: number = marks[i * 2 + 1];
    c.beginPath();
    c.arc(cx, cy, rr, 0, Math.PI * 2);
    c.moveTo(cx - rr * 1.8, cy);
    c.lineTo(cx + rr * 1.8, cy);
    c.moveTo(cx, cy - rr * 1.8);
    c.lineTo(cx, cy + rr * 1.8);
    c.stroke();
  }
  const by: number = y1 + gap + len + m * 0.02;
  const bh: number = m * 0.045;
  const patches: string[] = ['#00a0e0', '#e0007a', '#ffe100', '#1a1a1a', '#e53935', '#43a047',
    '#1e5bb8', '#ffffff', '#c8c8c8', '#969696', '#646464', '#323232'];
  const pw: number = g.iw / patches.length;
  for (let i = 0; i < patches.length; i++) {
    c.fillStyle = patches[i];
    c.fillRect(x0 + i * pw, by, pw + 0.5, bh);
  }
  c.strokeRect(x0, by, g.iw, bh);
  if (s.text) {
    const fs: number = m * 0.028;
    const yt: number = by + bh + m * 0.035;
    c.fillStyle = '#555555';
    c.font = `normal ${fs}${unit} monospace`;
    c.textBaseline = 'middle';
    c.textAlign = 'left';
    c.fillText(`${info.filmShort} → ${info.paperShort} · ${info.frameName}`.toUpperCase(), x0, yt);
    c.textAlign = 'right';
    c.fillText(`${info.date}  ·  ${info.frameNo}`, x1, yt);
  }
}

/** 相册：照片贴在相册页上，四个相角，下面白笔写胶片和日期。 */
function paintAlbum(c: CanvasRenderer, g: BorderGeom, s: BorderSpec, info: BorderInfo,
                    unit: string, bleed: number): void {
  const m: number = g.m;
  const t: number = toneIx(s, 3);
  const pages: string[] = ['#141413', '#b49670', '#6a6864'];
  fillRing(c, 0, 0, g.W, g.H, g.ix + bleed, g.iy + bleed, g.iw - 2 * bleed, g.ih - 2 * bleed, pages[t]);
  const sh: number = m * 0.012;
  c.globalAlpha = 0.35;
  c.fillStyle = '#000000';
  c.fillRect(g.ix + sh, g.iy + g.ih, g.iw, sh);
  c.fillRect(g.ix + g.iw, g.iy + sh, sh, g.ih);
  c.globalAlpha = 1;
  const cs: number = m * 0.11;
  const e: number = m * 0.012;
  const x0: number = g.ix - e;
  const y0: number = g.iy - e;
  const x1: number = g.ix + g.iw + e;
  const y1: number = g.iy + g.ih + e;
  c.fillStyle = t === 1 ? '#3a2c20' : '#262625';
  c.beginPath();
  c.moveTo(x0, y0);
  c.lineTo(x0 + cs, y0);
  c.lineTo(x0, y0 + cs);
  c.closePath();
  c.moveTo(x1, y0);
  c.lineTo(x1 - cs, y0);
  c.lineTo(x1, y0 + cs);
  c.closePath();
  c.moveTo(x0, y1);
  c.lineTo(x0 + cs, y1);
  c.lineTo(x0, y1 - cs);
  c.closePath();
  c.moveTo(x1, y1);
  c.lineTo(x1 - cs, y1);
  c.lineTo(x1, y1 - cs);
  c.closePath();
  c.fill();
  c.strokeStyle = t === 1 ? '#5a4632' : '#4a4a48';
  c.lineWidth = Math.max(0.5, m * 0.004);
  c.beginPath();
  c.moveTo(x0 + cs, y0);
  c.lineTo(x0, y0 + cs);
  c.moveTo(x1 - cs, y0);
  c.lineTo(x1, y0 + cs);
  c.moveTo(x0 + cs, y1);
  c.lineTo(x0, y1 - cs);
  c.moveTo(x1 - cs, y1);
  c.lineTo(x1, y1 - cs);
  c.stroke();
  if (s.text) {
    const fs: number = m * 0.055;
    c.fillStyle = t === 1 ? '#2e2318' : '#ecebe6';
    c.font = `italic normal ${fs}${unit} sans-serif`;
    c.textAlign = 'center';
    c.textBaseline = 'middle';
    c.fillText(`${info.filmShort} · ${info.date}`, g.W / 2, g.iy + g.ih + (g.H - g.iy - g.ih) * 0.55);
  }
}

/** 导出：把照片画进相框里的那个洞（即显按中心裁方）。 */
export function drawBorderedPhoto(c: CanvasRenderer, pm: image.PixelMap, pw: number, ph: number,
                                  g: BorderGeom): void {
  if (g.crop) {
    const sq: number = Math.min(pw, ph);
    c.drawImage(pm, (pw - sq) / 2, (ph - sq) / 2, sq, sq, g.ix, g.iy, g.iw, g.ih);
  } else {
    c.drawImage(pm, g.ix, g.iy, g.iw, g.ih);
  }
}

/** 字符串 → 种子（锉边毛刺按照片固定）。 */
export function borderSeed(key: string): number {
  let h: number = 2166136261;
  for (let i = 0; i < key.length; i++) {
    h = Math.imul(h ^ key.charCodeAt(i), 16777619) >>> 0;
  }
  return h >>> 0;
}

/**
 * 预览用：盖在照片上面的透明画布，只画相框，中间留洞。
 *
 * 全部参数打成一个 `sig` 字符串传进来 —— 只有一个 @Prop，变了就整张重画，
 * 不会出现"换了相框、某一项没跟着刷新"。大小由外面给（width/height 100%），
 * 尺寸一变 onAreaChange 也会重画。不接触摸：外面要设 hitTestBehavior(None)。
 */
@Component
export struct BorderOverlay {
  @Prop @Watch('redraw') sig: string = '';

  private ctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private redraw(): void {
    if (this.sig.length === 0) {
      return;
    }
    let d: BorderSig | undefined = undefined;
    try {
      d = JSON.parse(this.sig) as BorderSig;
    } catch (e) {
      return;
    }
    if (d === undefined) {
      return;
    }
    const g: BorderGeom = borderGeom(d.pw, d.ph, d.spec);
    this.ctx.clearRect(0, 0, g.W + 4, g.H + 4);
    paintBorder(this.ctx, g, d.spec, d.info, 'vp', 0.5);
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      // 不接触摸：下面照片上的按住看原片、分割线拖动都要穿过去
      .hitTestBehavior(HitTestMode.None)
      .onReady(() => { this.redraw(); })
      .onAreaChange(() => { this.redraw(); })
  }
}
