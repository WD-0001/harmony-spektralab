import spk from 'libspektra.so';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { worker, MessageEvents } from '@kit.ArkTS';
import { preferences, unifiedDataChannel, uniformTypeDescriptor } from '@kit.ArkData';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { display, LengthMetricsUnit } from '@kit.ArkUI';
import { KnobCell, NumCell, KnobRow, NumRow } from '../components/ParamRow';
import { HueWheel, HueGridTile } from '../components/ColorWheel';
import { CameraView } from '../components/CameraView';
import { EditSlider } from '../components/EditSlider';
import { KnobSlider } from '../components/KnobSlider';
import { ToolIcon } from '../components/ToolIcon';
import { AboutPage } from '../components/AboutPage';
import {
  BorderOverlay, borderGeom, paintBorder, drawBorderedPhoto, borderSeed, borderDefaultSize,
  BorderSpec, BorderInfo, BorderGeom, BorderSig,
  BORDER_NAMES, BORDER_ICONS, BORDER_SIZES, BORDER_TONES, BORDER_TONE_LABEL, BORDER_TEXT
} from '../components/PhotoBorder';

/**
 * 配色取自上游 Theme.swift（经仓库里的 windows_UI/qml/Theme.qml 抄录）。
 * 这是 SpektraLab 的视觉身份，不是我自选的颜色。
 */
class T {
  // 对比度按 AGC UX 测试要求调整过（正文 ≥ 4.5:1，图标/标题 ≥ 3:1）。
  // 原值 ground #5f5f5f + dim #898989 只有 1.82:1，卡在这一项「不通过」。
  // 做法是两头各让一步：底色压暗一档、次级文字提亮一档，保住层级关系。
  static readonly ground: string = '#4a4a48';
  static readonly card: string = '#2d2d2c';
  static readonly well: string = '#4a4a48';
  static readonly rule: string = '#3a3b39';
  static readonly ruleRegion: string = '#1a1a19';
  static readonly text: string = '#f9f7f3';
  static readonly dim: string = '#b9b9b9';
  static readonly secondary: string = '#dad8d4';
  static readonly plot: string = '#1e1f1e';
  static readonly plotGrid: string = '#3a3b39';
  static readonly accent: string = '#f0b96e';
  static readonly selection: string = '#ffffff';
  static readonly onSelection: string = '#0f0e0e';
  static readonly navigatorWell: string = '#1a1a19';
  static readonly disabled: number = 0.38;
}

/**
 * 手机相机页（拍照页签）专用的三档黑。
 *
 * 只在 `phoneTab === 0` 时用：编辑页参考图是纯黑底，相机页跟它统一。
 * 不改 `T` —— 平板和手机其它页签都读 `T`，动它就动到平板了。
 */
const CAM_BG: string = '#0b0b0b';
const CAM_CARD: string = '#1c1c1b';
const CAM_CARD_ON: string = '#262625';

/**
 * 手机照片页（2026-11-22 重做）。
 *
 * 编辑页的 11 个工具分两组摆，一组一屏放下，不再横滑。下标就是 `EDIT_TOOLS`
 * 的下标，`adjustTool` 的含义不变（面板、撤销键、存档都不用跟着改）。
 */
const EDIT_GROUP_NAMES: string[] = ['光影', '色彩'];
// 相框原来是这里的第三组，2026-11-23 挪到冲洗页工具条（ADJUST_TOOLS 第 6 个）
const EDIT_GROUPS: number[][] = [[0, 1, 2, 9, 10], [8, 6, 7, 3, 4, 5]];
/** 手机照片页的工具图标，与 `EDIT_TOOLS` 同序。和参考图那套无关，自己画的。 */
const PHONE_EDIT_ICONS: string[] = [
  'brightness', 'contrast', 'tone2', 'hsl2', 'channel2', 'wheel2',
  'vib2', 'sat2', 'temp', 'curve', 'vignette'
];
/** 冲洗页五个工具的图标，与 `ADJUST_TOOLS` 同序。 */
// 第 6 个「相框」（2026-11-23 从编辑页挪过来）：不改显影，只加在照片外面
const ADJUST_ICONS: string[] = ['develop', 'decode', 'curve', 'format', 'effects', 'b_paper'];

/**
 * 手机「冲洗 · 效果」每一项下面挂哪几根引擎滑杆（与 `SWITCHES` 同序）。
 *
 * 全是引擎 `params.cpp` 里真有的浮点参数，量程直接取 `knobs` 里那个 cell
 * （和平板右栏同一份）。防光晕层在引擎里只有一个布尔值，没有强度可调，所以是空的。
 * `halation_headroom_ev` 没放：引擎注释写明有防光晕层的胶片都会忽略它。
 */
/** 手机照片页最大放大倍数。 */
const PH_ZOOM_MAX: number = 5;
/** 双击放大到几倍。 */
const PH_ZOOM_TAP: number = 2.5;

/** 手机「格式」里保留的引擎滑杆（其余效果强度只在「效果」里）。 */
const FORMAT_PHONE_KEYS: string[] = ['film_format_mm', 'density_curve_gamma'];
const EFFECT_KEYS: string[][] = [
  ['grain_amount'],
  ['halation_amount', 'halation_boost_ev', 'halation_scatter_amount'],
  ['dir_couplers_amount'],
  [],
  ['glare_amount']
];
const EFFECT_LABELS: string[][] = [['强度'], ['强度', '阈值', '散射'], ['强度'], [], ['强度']];
const EFFECT_DIGITS: number[][] = [[2], [2, 1, 2], [2], [], [1]];
const EFFECT_SUFFIX: string[][] = [[''], ['', ' EV', ''], [''], [], ['']];
/** 每项名字下面那行小字：这个效果在画面上是什么。 */
const EFFECT_NOTES: string[] = [
  '银盐颗粒的粗细与密度',
  '高光边缘的红色光晕',
  '层间抑制，影响色彩分离和锐度',
  '关掉后光晕会更强、更红（片基背面不再吸光）',
  '相纸表面的反光，压低暗部反差'
];


interface Stock {
  stock: string;
  name: string;
  stage: string;
  type: string;
  /** color / bw —— 黑白片必须配黑白相纸，否则印出来一片偏色。 */
  channelModel?: string;
  /** 该胶片原厂配方的相纸 stock id（没有则为空）。 */
  targetPrint?: string;
}

/**
 * 分段选择器（曲线通道、色彩平衡分区、导出格式/尺寸）的参数。
 *
 * 故意装进一个对象：@Builder 的**按值**参数变化不会触发 builder 重新执行，
 * 于是"选中的是第几个"这种状态变了，页签高亮却还停在老位置（曲线都变红了，
 * RGB 还亮着）。传对象就是按引用传递，状态变化才会刷新。
 */
interface SegArgs {
  labels: string[];
  selected: number;
  keys: string;
  onPick: (i: number) => void;
}

interface Preset {
  name: string;
  film: string;
  filmName: string;
  print: string;
  printName: string;
  keys: string[];
  values: number[];
}

/**
 * 快照里"参数名 → 值"那一部分。
 *
 * `k` 是滑杆的 key 列表，和 `v` 一一对应。老快照没有 `k`，只能按下标还原。
 */
interface SnapValues {
  k?: string[];
  v: number[];
}

/**
 * 导出方案（对应桌面版 `export/recipes.ts` 的 `ExportRecipe`）。
 *
 * 一个方案 = 格式 + 质量 + 长边 + 文件名怎么拼。桌面版还有位深/色彩空间/
 * 文件夹/重名策略；HarmonyOS 这边 ImagePacker 只有 JPEG/PNG（都是 8 位），
 * 文件落点由系统「另存为」或相册决定，所以这几项省掉，其余照抄。
 */
interface Recipe {
  id: string;
  name: string;
  /** MIME：image/jpeg 或 image/png。 */
  format: string;
  quality: number;
  /** 0 = 原始尺寸。 */
  longEdge: number;
  /** 文件名里放哪些片段，按这个顺序拼。 */
  tokens: string[];
  separator: string;
}

const NAME_TOKEN_LABEL: Map<string, string> = new Map<string, string>([
  ['name', '原文件名'],
  ['film', '胶片'],
  ['print', '相纸'],
  ['date', '日期']
]);

const DEFAULT_RECIPES: Recipe[] = [
  {
    id: 'jpeg-hq', name: 'JPEG — 高质量', format: 'image/jpeg', quality: 96, longEdge: 0,
    tokens: ['name', 'film', 'print'], separator: '_'
  },
  {
    id: 'jpeg-3000', name: 'JPEG — 长边 3000', format: 'image/jpeg', quality: 92, longEdge: 3000,
    tokens: ['name', 'film', 'date'], separator: '_'
  },
  {
    id: 'png', name: 'PNG — 无损', format: 'image/png', quality: 100, longEdge: 0,
    tokens: ['name', 'film', 'print'], separator: '_'
  }
];

/** 相机厂牌前缀去掉、空格换下划线——文件名里塞 "Kodak Professional" 太长。 */
function stockToken(name: string): string {
  return name.replace(/^(Kodak|Fujifilm|Fuji)\s+(Professional\s+)?/, '').replace(/\s+/g, '_');
}

/** 完整快照（撤销栈和按照片持久化共用同一份格式）。 */interface SnapFull extends SnapValues {
  /**
   * 快照格式版本。
   * 2 起：调色数组 25 位、带曲线。
   * 3 起：几何可信（此前导入不按 EXIF 转正，存档里的旋转/裁切是脏的）。
   * 4 起：带编辑页的鲜艳度 / 8 段 HSL / 通道混色。
   */
  ver?: number;
  f: string;
  fn: string;
  p: string;
  pn: string;
  g: number[];
  /** 五条曲线，每条摊平成 [x0,y0,x1,y1,…]。 */
  c?: number[][];
  /** 鲜艳度。老快照没有，按 0 算。 */
  vb?: number;
  /** 8 段 HSL，24 项。老快照没有，按全 0 算。 */
  hs?: number[];
  /** 通道混色 3×3（百分比）。老快照没有，按单位阵算。 */
  mx?: number[];
  q: number;
  fh: boolean;
  fv: boolean;
  ca: number;
  s: boolean[];
  /** 亚层颗粒（`grain_sublayers_active`）。老快照没有这一项，按默认 true 算。 */
  sl?: boolean;
  /** 测光方式下标（0 = 自定义/表关）。老快照没有这一项，按 0 算。 */
  m?: number;
  /** 相框：种类 / 边宽档 / 颜色档 / 文字开关。老快照没有，按「无」算。 */
  bk?: number;
  bz?: number;
  bt?: number;
  bx?: boolean;
}

/** 列表里的一张照片：自带缩略图和它自己的一套参数。 */
interface Photo {
  uri: string;
  name: string;
  thumb: image.PixelMap;
  isSample: boolean;
  filmStock: string;
  filmName: string;
  printStock: string;
  printName: string;
  keys: string[];
  values: number[];
}

/**
 * 图库索引里的一条（存在 preferences 的 `library` 里）。
 *
 * 只存**文件名**，不存绝对路径 —— 沙箱目录虽然装一天不变，但重装、换
 * user id 都会变，存死路径的索引一次就全废。缩略图也不存：PixelMap 没法
 * JSON 化，启动时按 180 长边重新解码一遍（几十毫秒，比塞 base64 划算）。
 */
interface LibraryEntry {
  file: string;
  name: string;
  filmStock: string;
  filmName: string;
  printStock: string;
  printName: string;
}

/** 图库照片落盘的子目录（相对 `filesDir`）与索引键。 */
const LIBRARY_DIRNAME: string = 'library';
const LIBRARY_KEY: string = 'library';

const GROUPS: string[] = ['相机', '胶片画幅', '放大机'];

/**
 * 解码缓存最多留几张。
 *
 * 一张 4096 长边的 PixelMap 约 48 MB，留 3 张约 144 MB。3 是刻意选的：
 * 用户往往就导三张、来回对比，只留 2 张会每次都落空，等于没缓存。
 */
const DECODE_KEEP: number = 3;

/** 裁切比例。第 0 项是自由（整幅）。 */
const ASPECTS: string[] = ['自由', '1:1', '4:3', '3:2', '16:9'];

/** 效果开关。引擎里这些都是 bool，默认全开（去抗光晕层默认关）。 */
class GSwitch {
  key: string = '';
  label: string = '';
  /**
   * 界面语义与线格式**相反**时置真。
   *
   * 目前只有「防光晕层」：引擎的参数叫 `antihalation_removed`（真 = 把防光晕
   * 层去掉了），而界面上的开关是「防光晕层」（开 = 还留着）。原版
   * `ToggleRow{ on: !e.antihalationRemoved }` 就是这么翻的。
   *
   * 开关动作本身不用特殊处理 —— 点一下永远是翻转线值，只有显示要取反。
   */
  invert: boolean = false;
  constructor(key: string, label: string, invert: boolean = false) {
    this.key = key;
    this.label = label;
    this.invert = invert;
  }
}
const SWITCHES: GSwitch[] = [
  new GSwitch('grain_active', '颗粒'),
  new GSwitch('halation_active', '光晕'),
  new GSwitch('dir_couplers_active', '耦合剂'),
  new GSwitch('antihalation_removed', '防光晕层', true),
  new GSwitch('glare_active', '耀光')
];

/** 左栏区块，顺序照桌面版 LeftRail.tsx。 */
const LEFT_SECTIONS: string[] = ['导航', '设置剪贴板', '胶片', '片边', '日期后背', '相纸', '裁切', '放大机'];
const LEFT_DISABLED: boolean[] = [false, false, false, true, true, false, false, false];

/** 右栏区块，顺序照桌面版 RightRail.tsx。 */
const RIGHT_SECTIONS: string[] = ['宽容度', '相机', '胶片画幅', '场景置位', '白平衡', '曝光', '曲线', '色彩平衡'];
const RIGHT_DISABLED: boolean[] = [false, false, false, true, false, false, false, false];

/**
 * 右栏的两页签。
 *
 * 桌面版按**引擎图层**分的，不是随便组的：显影前那四个都是拍摄层（SHOOT），
 * 改一次要重跑整条显影（900 长边 574 ms）；显影后那四个是印相/调色层（PRINT），
 * 只重印（166 ms）。分开摆的用处很实际 —— 微调曲线时不会滚过一堆
 * 「拖一下就等半秒」的滑杆上去误触。
 */
const PRE_SECTIONS: number[] = [0, 1, 2, 3];
const POST_SECTIONS: number[] = [4, 5, 6, 7];
const TAB_LABELS: string[] = ['显影前', '显影后'];

/**
 * 画幅预设。
 *
 * `film_format_mm` 传的是画幅**长边**（原版 `Session.filmFormatMM`，
 * 用边长和照片长宽比算出来的）。我们只做预设这一半：选一个画幅就把长边写进去，
 * 旁边把 `短 × 长` 如实显示出来，不假装支持自定义边长。
 */
const FRAMES: string[] = ['110', 'APS', '135', '120', 'Super 8', '16mm', 'Super 16', 'Super 35', '65mm'];
const FRAME_SHORT: number[] = [13, 16.7, 24, 56, 4.01, 7.49, 7.41, 14, 23.01];
const FRAME_LONG: number[] = [17, 30.2, 36, 56, 5.79, 10.26, 12.52, 24.89, 52.63];
const FRAME_TEXT: string[] = ['13 × 17', '16.7 × 30.2', '24 × 36', '56 × 56', '4.01 × 5.79', '7.49 × 10.26', '7.41 × 12.52', '14 × 24.89', '23.01 × 52.63'];

/**
 * 测光方式。照桌面版 `CameraSection` 的顺序：**自定义在最前**（就是表关，
 * 按解码原样曝），其余四项才是 `auto_exposure_method` 的线取值。
 *
 * 引擎其实认识七种（`is_known_exposure_method`），但原版界面只摆这五种，
 * 多出的两种是内部方法，摆出来只会让人以为还有别的选择。
 */
/**
 * 带渐变轨道的调色项（按 `grade[]` 下标）。
 *
 * 只有显影后的色温与色调有：色温那条从蓝经灰到黄，色调那条从绿经灰到洋红，
 * 颜色照抄桌面版 `WhiteBalanceSection` 的 `gradient`。轨道本身就是这两根
 * 滑杆的说明书 —— 往哪边拉会得到什么，看颜色比看数字快。
 */
const WB_GRAD: Map<number, string[]> = new Map<number, string[]>([
  [1, ['#5d7de8', '#bbbbbb', '#e8c04e']],
  [2, ['#62c462', '#bbbbbb', '#d05bd0']]
]);

/**
 * 宽容度那张小图。尺寸照桌面版 `LatitudePlot` 的比例（240×60），
 * 右栏内容宽 272，所以铺 256 两边各留 8。
 */
const LAT_W: number = 256;
const LAT_H: number = 56;

/** `spk_scene_latitude` 回复里用得上的那几个字段（RFC-023）。 */
interface LatHistogram {
  lo_ev: number;
  hi_ev: number;
  fractions: number[];
  /** 按当前拉回量重排过的分布；拟合被拒时没有这个键。 */
  placed_fractions?: number[];
}

interface LatMedium {
  shadow_ev: number;
  highlight_ev: number;
  latitude_stops: number;
}

interface LatReply {
  medium: LatMedium;
  scene: LatScene;
}

interface LatScene {
  histogram: LatHistogram;
}

const METER_LABELS: string[] = ['自定义', '均衡', '中央', '保护高光', '保护阴影'];
const METER_WIRE: string[] = ['balanced', 'center', 'protect_highlights', 'protect_shadows'];

/** 设置剪贴板的六组，照原版 CLIPBOARD_GROUPS。 */
const CLIP_GROUPS: string[] = ['胶片&相纸', '曝光', '白平衡', '胶片效果', '相纸效果', '场景置位'];
/** 每组对应哪些引擎参数。白平衡与场景置位在非 Apple 平台没有对应参数，故为空。 */
const CLIP_KEYS: string[][] = [
  [],
  ['exposure_compensation_ev'],
  [],
  ['film_format_mm', 'halation_amount', 'halation_boost_ev', 'dir_couplers_amount', 'density_curve_gamma'],
  ['preflash_exposure'],
  []
];
const PREVIEW_EDGE: number = 900;
/**
 * 拖动时的渲染长边。
 *
 * 引擎把 `preview_long_edge` 的合法区间钉在 [800, 8192]（params.cpp），
 * 早先这里写 480，于是拖动期间每一帧都被 set_params 拒掉：
 *
 *     'preview_long_edge'=480 is outside [800, 8192]
 *
 * 表现就是拖滑杆时画面一动不动、松手才跳一下 —— 这不是"慢"，是一帧都没有。
 * 800 是引擎允许的最小预览，也就是跟手能做到的极限。
 */
const DRAG_EDGE: number = 800;
/** 松手多久后补一张清晰图。 */
const SETTLE_MS: number = 420;

/** 内置样张。 */
const SAMPLE_FILE: string = 'sample/colorchart.jpg';

/**
 * 三栏布局的宽度断点（vp）。
 *
 * 左栏 254 + 右栏 288 = 542 是钉死的。窗口宽不了多少时画布会被挤成一条缝：
 * 818vp 的竖屏平板上画布只剩 276vp，900×675 的照片缩到 274×206，还没巴掌大。
 *
 * 所以按三档走：
 *   ≥ 1150      三栏常驻（横屏平板 1244、华为电脑拉宽）
 *   860…1150    只留右栏——参数几乎都在右边，左栏（胶片目录）可以先让位，
 *               这样画布能多出 254vp
 *   < 860       两侧都收，画布独占（竖屏平板 818）
 *
 * 被收起的一侧可以随时点顶栏的「左栏 / 右栏」叫回来。
 */
const WIDE_W: number = 1150;
const MID_W: number = 860;
/**
 * 手机档的上界（只对平板起作用，见 isPhone）。
 *
 * 2026-11-23 改成「先看设备类型，再看宽度」：
 *   - phone（含折叠屏手机）：一直是手机界面，展开也不变；
 *   - 2in1（电脑）：一直是平板界面，窗口拖得再窄也不变；
 *   - tablet：仍按宽度 —— 分屏 / 小窗窄于 600vp 用手机界面（也是开发期没有手机
 *     真机时验证手机档的办法），恢复全屏回到平板界面。
 */
const PHONE_W: number = 600;
/** 帮助与反馈邮箱（平板 / 电脑界面右下角）。 */
const FEEDBACK_EMAIL: string = 'daotianyiqi0617@outlook.com';
/** 设备类型，启动时读一次：'phone' / 'tablet' / '2in1' / …（读不到按 'tablet' 处理）。 */
const DEVICE_TYPE: string = deviceInfo.deviceType !== undefined && deviceInfo.deviceType.length > 0
  ? deviceInfo.deviceType : 'tablet';

/**
 * 手机「调整」页的工具轮播。
 *
 * 只放本平台真做得出来的五个。参考图里还有 场景置位 / 片边 / 日期后背，
 * 但引擎的 `core/params.cpp` 参数表里没有 `scene_placement` / `film_border`
 * / `date_back` 这几个键 —— 界面上摆出来也只能点开一句"本平台不提供"，
 * 所以直接不列（平板右栏那三格是置灰的，那是另一套界面）。
 *
 * 「效果」对应的 5 个开关在 SWITCHES 里；参考图还多了 预闪 / 漏光，
 * 引擎同样没有，不列。
 */
const ADJUST_TOOLS: string[] = ['冲印', '解码', '曲线', '格式', '效果', '相框'];
const ADJUST_GLYPHS: string[] = ['◉', '⟳', '∿', '▭', '✦', '▣'];

/**
 * 手机「编辑」页的 11 个工具。
 *
 * 和「冲洗」是两套东西：冲洗改的是**怎么显影**（胶片、相纸、显影参数，
 * 要重跑引擎），编辑改的是**显影完之后怎么调**（Layer 2 调色层，
 * 只重跑 `applyGrading`，所以拖着走是跟手的）。
 *
 * 图标用字形而不是 emoji —— 这条在闪光灯那轮踩过：`⚡` 在部分设备上走
 * 彩色 emoji 字形，`fontColor` 直接失效。下面这些是纯符号，能被染色。
 */
const EDIT_TOOLS: string[] = [
  '亮度', '对比度', '色调', 'HSL', '通道', '色轮',
  '鲜艳度', '饱和度', '色温', '曲线', '镜头'
];
const EDIT_GLYPHS: string[] = [
  '☼', '◐', '◍', '❖', '☰', '❉',
  '◈', '◠', '▮', '∿', '◎'
];
/**
 * 工具条图标的手画版本，与 `EDIT_TOOLS` 严格同序。
 *
 * 字符号那套（`EDIT_GLYPHS`）留给「冲洗」页和其它老地方用；
 * 编辑页走 `ToolIcon` —— 字形不可控、粗细不统一的问题一并解决。
 */
const EDIT_ICON_KINDS: string[] = [
  'brightness', 'contrast', 'tone', 'hsl', 'channel', 'wheel',
  'vibrance', 'saturation', 'temp', 'curve', 'lens'
];

/** 8 段 HSL 的段名与代表色，顺序必须和 `grading.h` 的 `hsl_centers()` 一致。 */
const HSL_NAMES: string[] = ['红', '橙', '黄', '绿', '青', '蓝', '紫', '品红'];
const HSL_SWATCH: string[] = [
  '#e8524e', '#f08a3c', '#f0d24e', '#62c462',
  '#4ecdc4', '#4e7ce8', '#9b5de5', '#e85fa8'
];

/** 饱和度 / 鲜艳度那根彩虹轨道（和参考图一样，中间灰、两头浓）。 */
const RAINBOW_TRACK: string[] = [
  '#6e6e6e', '#8a6e6e', '#c2624e', '#d9a13c',
  '#b9c24e', '#4ecdc4', '#4e7ce8', '#9b5de5', '#e85fa8'
];
/** 色温：冷蓝 → 中性 → 暖黄。 */
const TEMP_TRACK: string[] = ['#4e7ce8', '#9a9a9a', '#f0c46e'];
/** 着色（tint）：绿 → 中性 → 品红。 */
const TINT_TRACK: string[] = ['#4ec46e', '#9a9a9a', '#e85fa8'];
/** 通道混色的三个输出色，顺序 R/G/B。 */
const MIX_NAMES: string[] = ['红', '绿', '蓝'];
const MIX_SWATCH: string[] = ['#e8524e', '#62c462', '#4e7ce8'];
/** 窄屏下展开的侧栏宽度，比宽屏版略收一点，给画布多留些地方。 */
const NARROW_LEFT_W: number = 232;
const NARROW_RIGHT_W: number = 264;

/**
 * 键盘码，抄自 `@ohos.multimodalInput.keyCode`。
 *
 * 只列实际用到的十几个，省得为一个枚举多引一层依赖。
 * 这些值在 OpenHarmony 里是稳定的（Android keycode 的演变体）。
 */
const KC_LEFT: number = 2014;
const KC_RIGHT: number = 2015;
const KC_B: number = 2018;
const KC_E: number = 2021;
const KC_H: number = 2024;
const KC_O: number = 2031;
const KC_V: number = 2038;
const KC_Y: number = 2041;
const KC_Z: number = 2042;
const KC_COMMA: number = 2043;
const KC_PERIOD: number = 2044;
const KC_SHIFT_L: number = 2047;
const KC_SHIFT_R: number = 2048;
const KC_SPACE: number = 2050;
const KC_CTRL_L: number = 2072;
const KC_CTRL_R: number = 2073;

/** `SliderChangeMode.End` 的数值（2）。行组件把 mode 当数字传回来，这里对照着判。 */
const SLIDER_END: number = 2;

/** Layer 2 调色控件。index 是它在 `grade[]` 里的下标（= GW_* 线格式位）。 */
class GKnob {
  label: string = '';
  index: number = 0;
  min: number = -1;
  max: number = 1;
  step: number = 0.01;
  /** 0 = 「白平衡」组，1 = 「曝光」组，2 = 「相机」组（暗角）。 */
  section: number = 1;
  /** 小数位。 */
  digits: number = 2;
  constructor(label: string, index: number, min: number, max: number, step: number,
              section: number, digits: number) {
    this.label = label;
    this.index = index;
    this.min = min;
    this.max = max;
    this.step = step;
    this.section = section;
    this.digits = digits;
  }
}

/**
 * 数值范围照抄桌面版 `RightRail.tsx`：
 * 色温/色调 ±100（步进 5）、曝光 ±3（步进 1/3）、对比度/亮度 ±50、
 * 饱和/高光/阴影 ±100、黑白场 0…50、暗角 ±100。
 */
const G_KNOBS: GKnob[] = [
  new GKnob('色温', 1, -100, 100, 5, 0, 0),
  new GKnob('色调', 2, -100, 100, 5, 0, 0),
  new GKnob('曝光', 3, -3, 3, 0.333, 1, 2),
  new GKnob('对比度', 4, -50, 50, 5, 1, 0),
  new GKnob('亮度', 5, -50, 50, 5, 1, 0),
  new GKnob('饱和', 6, -100, 100, 5, 1, 0),
  // 2026-11-23 放宽：高光 / 阴影 ±100 → ±200（公式里 ±100 只推 25%，拉满也不够劲；
  // ±200 推到 50%，结果仍落在 0…1 内，不会出怪色）。黑场 / 白场 0…50 → -50…+50，
  // 照上游 Mac 版（`Adjustments.range` 的 `.whites, .blacks: -50...50`）：
  // 黑场往负拉 = 提起黑位（哑光 / 褪色），白场往负拉 = 压低白位。
  new GKnob('高光', 7, -200, 200, 5, 1, 0),
  new GKnob('阴影', 8, -200, 200, 5, 1, 0),
  new GKnob('黑场', 9, -50, 50, 1, 1, 0),
  new GKnob('白场', 10, -50, 50, 1, 1, 0),
  new GKnob('暗角', 23, -100, 100, 5, 2, 0)
];

/** 曲线通道名（对应 `grading.h` 的表行序）。 */
const CURVE_NAMES: string[] = ['RGB', '明度', '红', '绿', '蓝'];
/** 曲线通道在画布上的颜色，取原版主题里的 hist 色。 */
const CURVE_COLORS: string[] = ['#e8e8e8', '#c8c8c8', '#e8524e', '#62c462', '#5d7de8'];
/**
 * 曲线背后那层直方图的填充色。
 *
 * RGB 与「明度」都用同一个灰（原版 `--hist-y: #bdbdbd`：`STROKE[channel]`
 * 把这两个通道映射到同一支），红绿蓝各用自己那支。跟 `CURVE_COLORS` 分开
 * 存，因为曲线的颜色是"线上"的颜色，直方图是"面"的颜色，原版也是两套。
 */
const HIST_FILL: string[] = ['#bdbdbd', '#bdbdbd', '#e8524e', '#62c462', '#5d7de8'];
/**
 * 手机曲线（2026-11-22）：线和通道圆点的颜色。RGB 纯白、明度中灰，
 * 两条一眼分得开 —— 平板那套 #e8e8e8 / #c8c8c8 在黑底上几乎一样。
 */
const PHONE_CURVE_LINE: string[] = ['#ffffff', '#9a9a98', '#e0604f', '#6fbf6a', '#5a74e0'];
/** 手机曲线背后直方图的实心填充（比线暗一档，曲线压在上面还看得清）。 */
const PHONE_HIST_FILL: string[] = ['#a8a8a6', '#7c7c7a', '#9a3e33', '#4c8a4a', '#3d52a8'];
/** 色彩平衡分区名。 */
const CB_ZONES: string[] = ['整体', '阴影', '中间调', '高光'];
/**
 * 手机「色轮」页那三档，存的是 `CB_ZONES` 的下标。
 *
 * 参考图的顺序是「高光 / 中性 / 阴影」，所以我们这边也按高光→整体→阴影排；
 * 中间调（2）不进手机那三格 —— 参考图没有它，而且三档靠色轮轮着调，
 * 多一格反而让人不知道该选哪个。
 */
const WHEEL_ZONES: number[] = [3, 0, 1];
/** 色轮外框边长（vp）。右栏 288 宽，扣掉两侧内边距还富余，116 的直径正好不挤。 */
const WHEEL_S: number = 116;

const CURVE_WIRE_SLOTS: number = 8;   // 与 GW_MAX_POINTS 一致

/**
 * 每个引擎滑杆的出厂值。
 *
 * 分组「重置」要把滑杆拨回去，但 `knobs` 是运行时可变的数组，
 * 声明处的 `value` 已经不代表默认了——所以另存一张表。
 */
/** 效果开关的默认值（与 `SWITCHES` 同序）：颗粒 / 光晕 / 耦合剂开，去防光晕层关，耀光开。 */
const DEFAULT_SW: boolean[] = [true, true, true, false, true];
/** 通道混色的恒等矩阵（= 没调过）。 */
const MIX_IDENTITY: number[] = [100, 0, 0, 0, 100, 0, 0, 0, 100];

const DEFAULT_KNOB_VALUES: Map<string, number> = new Map<string, number>([
  ['exposure_compensation_ev', 0],
  ['lens_blur_um', 0],
  ['film_format_mm', 35],
  ['density_curve_gamma', 1],
  ['halation_amount', 1],
  ['halation_boost_ev', 0],
  ['dir_couplers_amount', 1],
  ['grain_amount', 1],
  ['halation_scatter_amount', 1],
  ['print_exposure', 0],
  ['y_filter_shift', 0],
  ['m_filter_shift', 0],
  ['preflash_exposure', 0],
  ['glare_amount', 1]
]);

/**
 * 界面刻度 → 引擎线格式。
 *
 * 放大机有两根滑杆在原版里「界面单位 ≠ 线格式」：
 *
 *  - **亮度**在界面是**档**（−3…3，0 = 不变），线格式 `print_exposure` 却是曝光
 *    倍数，而且方向是反的 —— 少给放大机光，印出来反而更亮，所以是 `2^(-档)`
 *    （原版 `FilmParams.printExposure`，再 clamp 到 0.05…20）。
 *    之前这里把倍数直接当刻度用（0.5…2、中点 1.00），拖起来手感不对、
 *    读数也跟原版对不上：一根等长的滑杆，往左 1 档只掉 0.5、往右 1 档却翻倍。
 *
 *  - **预曝光**界面 0…1（显示成 ×100），线格式只有 0…0.2
 *    （`FilmParams.preflashMax`）。
 *
 * 其余滑杆界面值就是线格式，原样返回。
 */
/**
 * 去掉厂商前缀的 stock 名。
 *
 * 桌面版 `LatitudeSection` 的 `trailing` 就是这么裁的（`/^(Kodak|Fujifilm|Ilford)
 * (Professional )?/`）：分组标题右边的位置只有几十 vp，「Kodak Professional
 * Portra 400 · Kodak Professional Endura」根本放不下，而"哪一卷 · 哪张纸"
 * 这个名字本来就够认了。
 */
function shortStockName(name: string): string {
  return name.replace(/^(Kodak|Fujifilm|Ilford|Agfa|CineStill) (Professional )?/, '');
}

function knobWire(k: KnobCell): number {
  if (k.key === 'print_exposure') {
    const v: number = Math.pow(2, -k.value);
    return Math.min(20, Math.max(0.05, v));
  }
  if (k.key === 'preflash_exposure') {
    return k.value * 0.2;
  }
  return k.value;
}

/**
 * 暗房（P7）—— 按 SpektraLab 的视觉身份重做。
 *
 * 对齐上游三栏：左栏（直方图 + 胶片/相纸卡片 + 参数）、中间画布 + 底部状态条。
 * 右侧胶片条需要多图会话，这一版没有，所以是两栏而不是摆一排假缩略图。
 */
@Entry
@Component
struct Index {
  @State stocks: Stock[] = [];
  @State filmName: string = 'Kodak Portra 400';
  @State printName: string = 'Kodak Professional Portra Endura';
  @State filmStock: string = 'kodak_portra_400';
  @State printStock: string = 'kodak_portra_endura';

  @State knobs: KnobCell[] = [
    // 右栏「相机」
    // 胶片曝光：-8…+8 EV、每格 0.1（2026-11-23 两次放宽：-2…+2 / 0.05 → -4…+4 → -8…+8，
    // 后者就是引擎 params.cpp 的上限，也和上游 Mac 版一致）。读数带正号和「 EV」，
    // 手机与平板同一份。
    new KnobCell('exposure_compensation_ev', '胶片曝光', -8, 8, 0.1, 0, 0, true,
      '', true, 1, '', '', ' EV'),
    new KnobCell('lens_blur_um', '镜头模糊', 0, 60, 0.5, 0, 0, true),
    // 右栏「胶片画幅」
    new KnobCell('film_format_mm', '尺寸 (mm)', 4, 120, 1, 35, 1, true),
    new KnobCell('density_curve_gamma', '显影 γ', 0.6, 1.6, 0.01, 1, 1, true),
    // 效果强度的量程与步长照 Swift 主版（`FilmParams.swift:424-439`
    // 的 `EffectStrengths` + `DevelopPanels.swift` 的 `snap: 0.01`）：
    // 颗粒 0…2、光晕 0…4、散射 0…1、耦合剂 0…1.5、耀光 0…30。
    //
    // 耦合剂是 1.5 而不是线格式的 0…4：超过 ≈1.736 耦合剂的反解不再单调
    // （`FilmParams.swift:430`、desktop `params.ts:162` 的 trap 22），
    // 拖过去会出现"往上拖反而更淡"的反直觉结果，所以界面收在 1.5。
    new KnobCell('halation_amount', '光晕', 0, 4, 0.01, 1, 1, true),
    new KnobCell('halation_boost_ev', '光晕阈值', 0, 8, 0.1, 0, 1, true),
    new KnobCell('dir_couplers_amount', '耦合剂', 0, 1.5, 0.01, 1, 1, true),
    new KnobCell('grain_amount', '颗粒', 0, 2, 0.01, 1, 1, true),
    new KnobCell('halation_scatter_amount', '散射', 0, 1, 0.01, 1, 1, true),
    // 左栏「放大机」。刻度照原版 `EnlargerGroup`：
    // 亮度是**档**（−3…3，0 = 不变），黄/品红带方向小字和渐变轨道，预曝光显示 ×100。
    new KnobCell('print_exposure', '亮度', -3, 3, 0.1, 0, 2, false, '档', true, 2),
    new KnobCell('y_filter_shift', '黄', -1, 1, 0.01, 0, 2, false, '→ 蓝', true, 2, '#E3C25A', '#5F86C9'),
    new KnobCell('m_filter_shift', '品红', -1, 1, 0.01, 0, 2, false, '→ 绿', true, 2, '#C86FB5', '#6FBF73'),
    new KnobCell('preflash_exposure', '预曝光', 0, 1, 0.01, 0, 2, false, '×100', false, 2),
    // 耀光 0…30 照 `EffectStrengths.glareRange`；步长 0.1 照
    // `DevelopPanels.swift` 的 `snap: 0.1`（一格四分之一档刻度）。
    new KnobCell('glare_amount', '耀光', 0, 30, 0.1, 1, 2, false),
  ];

  /** 右栏页签：0 = 显影前（拍摄层），1 = 显影后（印相/调色层）。 */
  @State rightTab: number = 0;
  /** 测光方式下标（引擎默认 center_weighted，所以默认落在 0）。 */
  @State meterIdx: number = 0;
  /**
   * 调色层是不是已经不是中性的了。
   *
   * 原版拿它给「显影后」页签点一个橙点（`isNeutral(adjustments)`），
   * 提示"这里面有改动没复位"。之所以单独存一个 @State，是因为页签上读
   * `grade[i].v` 不会被 @Observed 追踪到 —— 页面不会因为某个 NumCell 变了而重绘。
   */
  @State gradeTouched: boolean = false;
  /** 测光表这一次给的补偿（EV）。`aeEvValid` 为假表示表关着，不画提示行。 */
  @State aeEvShown: number = 0;
  @State aeEvValid: boolean = false;
  /**
   * 「胶片画幅」的三段式，照桌面版 `FilmFormatSection`：
   * 画幅 id → 基准边（短/长）→ 边长。
   *
   * 引擎只有一个数 `film_format_mm`（画幅长边的毫米数，按它算颗粒/散射的
   * 物理尺度），所以这三项不是三条参数，而是**同一个数**的三种给法：
   * 选画幅就等于选边长，基准边决定取短边还是长边，边长可以再手调。
   */
  /** 宽容度：分布与相纸的两条膝。空数组 = 还没测过（或这张照片测不出来）。 */
  @State latFrac: number[] = [];
  @State latLo: number = -12;
  @State latHi: number = 12;
  @State latShadowEv: number = 0;
  @State latHighlightEv: number = 0;
  @State latCaption: string = '';
  @State latNote: string = '';

  @State frameIdx: number = 2;      // 2 = 135；-1 = 不在预设表里（自定义）
  @State sideLong: boolean = true;  // 默认用长边

  @State open: boolean[] = [false, true, true];
  @State lOpen: boolean[] = [true, true, true, false, false, true, false, true];
  @State rOpen: boolean[] = [true, true, true, false, true, true, true, true];
  @State clipGroups: string[] = ['胶片&相纸', '曝光', '胶片效果', '相纸效果'];
  @State clipValues: number[] = [];
  @State clipFilm: string = '';
  @State clipPrint: string = '';
  @State clipSource: string = '';
  /**
   * Layer 2 调色。下标严格对应 `grading.h` 里的 `GW_*` 线格式，
   * 整表交给 `wireGrade()` 摊平成 110 个数再跨 NAPI 传过去。
   *
   * 0 总开关 · 1 色温 · 2 色调 · 3 曝光 · 4 对比度 · 5 亮度 · 6 饱和 ·
   * 7 高光 · 8 阴影 · 9 黑场 · 10 白场 ·
   * 11..22 色彩平衡四区（整体/阴影/中间调/高光 × 色相/饱和/亮度）·
   * 23 暗角强度 · 24 暗角中点
   */
  @State grade: NumCell[] = [
    new NumCell(1),
    new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(0), new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(0), new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(0), new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(0), new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(0), new NumCell(0), new NumCell(0),
    new NumCell(0), new NumCell(50)];
  /** 五条曲线，每条是摊平的 [x0,y0,x1,y1,…]；默认 (0,0)→(1,1) 恒等。 */
  @State curves: number[][] = [
    [0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1]
  ];
  /** 曲线面板当前通道：0 RGB / 1 明度 / 2 红 / 3 绿 / 4 蓝。 */
  @State curveCh: number = 0;
  /** 色彩平衡面板当前分区：0 整体 / 1 阴影 / 2 中间调 / 3 高光。 */
  @State cbZone: number = 0;
  /** 曲线面板底部读数。 */
  @State curveReadout: string = '';
  /** `regrade()` 正在跑；拖动期间用它做串行化，避免队列越堆越长。 */
  private regradeBusy: boolean = false;
  /** 跑着 regrade 时又被要求重算 —— 跑完拿最新参数补一张。 */
  private regradePending: boolean = false;
  /** 正在拖动的曲线控制点下标，-1 表示没在拖。 */
  private curveDrag: number = -1;
  /** 几何：0 自由 / 1 1:1 / 2 4:3 / 3 3:2 / 4 16:9 */
  @State cropAspect: number = 0;
  @State quarterTurns: number = 0;
  @State flipH: boolean = false;
  @State flipV: boolean = false;
  /** 五个开关：颗粒/光晕/耦合剂/去抗光晕层/耀光。 */
  @State sw: boolean[] = DEFAULT_SW.slice();
  /**
   * 系统栏避让高度（vp），由 EntryAbility 量好后经 AppStorage 送进来。
   *
   * 窗口是 fullscreen 布局（背景能画到系统栏底下，导航条底部才是「沉浸」的
   * 同色背景），系统不会替我们让位，得自己让：
   *   safeTop    —— 状态栏 / 摄像头挖孔的高度，顶栏和标题不能压在挖孔上；
   *   safeBottom —— 底部导航条（手势条）的高度，底部固定控件与胶片条要抬起来。
   *
   * 为什么不在页面里自己量：`aboutToAppear` 比「显示系统栏」早，那时量到的
   * 高度是 0，结果顶栏压在状态栏底下点不到（真机上踩到的就是这个）。
   */
  @StorageLink('safeTop') @Watch('onInsetChanged') topInset: number = 0;
  @StorageLink('safeBottom') @Watch('onInsetChanged') bottomInset: number = 0;
  /**
   * 手机档：底部页签（0 拍照 / 1 图库 / 2 调整）。
   *
   * 手机上没有左右栏，参数和导出都得有独立入口，所以用一个页签把原来
   * "三栏里到处都有"的功能收成几个平面。
   */
  @State phoneTab: number = 0;
  /**
   * 「关于与开源许可」是否打开。
   *
   * 用整页覆盖而不是弹窗：GPL 全文 35 KB，弹窗里读不了。盖在 Stack 最上层，
   * 底下的 shell 不销毁 —— 手机上销毁 phoneShell 会连带关掉相机会话，
   * 关掉「关于」回来还得重新申请权限、重开预览流。
   */
  @State aboutOpen: boolean = false;
  /** 手机档胶片条的滚动控制器 —— 用来把当前选中的那卷滚进可视区。 */
  private filmScroller: Scroller = new Scroller();
  /**
   * 图库的「选择」模式。
   *
   * 手机上没有「导出全部」这种大动作 —— 拍了几十张之后要的往往是挑几张发出去，
   * 所以导出必须能只导选中的。平板那边是「导出全部」，这边补上"挑"的能力。
   */
  @State libSelect: boolean = false;
  /** 选择模式下勾中的下标（对应 `photos`）。 */
  @State libPicked: number[] = [];
  /** 手机调整页当前选的工具。冲洗下标对应 ADJUST_TOOLS，编辑对应 EDIT_TOOLS。 */
  @State adjustTool: number = 0;
  /**
   * 调整页当前在哪个页签：false = 冲洗（胶片/显影），true = 编辑（调色）。
   *
   * 两套工具条共用一个 `adjustTool` 下标，切换页签时归零 —— 不归零的话
   * 从「镜头」（编辑第 11 个）切回冲洗会越界，取到 ADJUST_TOOLS[10]。
   */
  @State editMode: boolean = false;
  /** 调整页信息行展开没有。 */
  @State adjustInfoOpen: boolean = false;
  /** 编辑页「色调」那两根滑杆换到哪一组：0 = 高光与阴影，1 = 黑场与白场。 */
  @State tonePair: number = 0;
  /** 编辑页「色轮」当前选的分区，直接对应 CB_ZONES 的下标（3 高光 / 0 整体 / 1 阴影）。 */
  @State wheelZone: number = 0;
  /** 编辑页 HSL 当前选的颜色段（0…7）。 */
  @State hslBand: number = 0;
  /** 编辑页「通道」当前在改哪个输出通道（0 红 / 1 绿 / 2 蓝）。 */
  @State mixOut: number = 0;
  /**
   * 鲜艳度（-100…100）。
   *
   * 从这一项起的三组（鲜艳度 / 8 段 HSL / 通道混色）不进 `grade[]` ——
   * 那 25 个槽位是线格式里固定的编号，往里插会把既有编号全打乱，
   * 存过的配方也就全错位了。它们单独存，`wireGrade()` 时追加到尾部。
   */
  @State vib: number = 0;
  /** 8 段 × (色相/饱和/明度) = 24 项，布局是 [段0 h, s, l, 段1 h, s, l, …]。 */
  @State hsl: number[] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
  ];
  /** 通道混色 3×3，存百分比（100 = 100%），布局是 [R←R,R←G,R←B, G←…, B←…]。 */
  @State mix: number[] = [100, 0, 0, 0, 100, 0, 0, 0, 100];
  /**
   * 快门触发器。
   *
   * 快门按钮长在手机壳里，拍照逻辑在 CameraView 里（它才持有相机会话），
   * ArkTS 没有跨组件调方法的写法，所以用"计数 + @Watch"传信：外面点一下
   * 这个数 +1，CameraView 监听到就按一次快门。
   */
  @State shootTick: number = 0;
  /** 手机相机页：翻转镜头触发器（同 shootTick 的"计数 + @Watch"传信）。 */
  @State flipTick: number = 0;
  /**
   * 手机相机页的几个开关。按钮在顶栏 / 快门行（取景器里不放控件），
   * 相机会话在 CameraView 里，所以状态放这边、以 @Link 双向交给它。
   * 这几个只在手机拍照页签用到，平板不读。
   */
  @State camGrid: boolean = false;
  @State camFlashOn: boolean = false;
  /** CameraView 探测后写回：这颗镜头有没有闪光灯。 */
  @State camFlashReady: boolean = false;
  /** CameraView 写回：相机会话起好了没有（没起好时快门置灰）。 */
  @State camReady: boolean = false;
  /**
   * 相机页「下一张用的胶片 / 相纸」（2026-11-23）。
   *
   * 和 `filmStock / printStock`（当前打开那张照片的胶片）分开记：原来相机页
   * 胶片条点一下就直接改当前照片并存盘 —— 拍下一张前换卷，上一张也跟着换了。
   * 现在胶片条只改这一份，新拍 / 新导入的照片用它；已有的照片只在冲洗页改。
   * 跨重启保留（存在 preferences 的 `camFilm` 里）。
   */
  @State camFilm: string = 'kodak_portra_400';
  @State camFilmName: string = 'Kodak Portra 400';
  @State camPrint: string = 'kodak_portra_endura';
  @State camPrintName: string = 'Kodak Professional Portra Endura';
  /**
   * 相框（2026-11-23）。每张照片各记各的（进快照、存盘、可撤销）；
   * 新照片默认「无」。手机和平板读同一份。
   */
  @State borderKind: number = 0;
  @State borderSize: number = 1;
  @State borderTone: number = 0;
  @State borderText: boolean = true;
  /** 平板左栏「相框」这一段展开没有。 */
  @State borderOpen: boolean = true;
  /** 手机照片页成片区的实际尺寸，相纸按它算多大。 */
  @State phAreaW: number = 0;
  @State phAreaH: number = 0;
  /** 手机照片页：手指还按在照片上没有（按住看原片）。 */
  private holdingOrig: boolean = false;
  /** 手机照片页的缩放倍数（1 = 不放大）和平移量（vp，屏幕坐标）。换照片时归位。 */
  @State phZoom: number = 1;
  @State phOffX: number = 0;
  @State phOffY: number = 0;
  private zStart: number = 1;
  private oxStart: number = 0;
  private oyStart: number = 0;
  private pinching: boolean = false;
  private panning: boolean = false;
  /** 平板画布「适合窗口」那一档的缩放和平移（和手机那套分开记，互不影响）。 */
  @State tbZoom: number = 1;
  @State tbOffX: number = 0;
  @State tbOffY: number = 0;
  private tbZStart: number = 1;
  private tbXStart: number = 0;
  private tbYStart: number = 0;
  private tbPinching: boolean = false;
  private tbPanning: boolean = false;
  /**
   * 亚层颗粒（`grain_sublayers_active`）。
   *
   * 原版 `effects.grainLayered`，默认开。开着的胶片颗粒是**分层**的
   * （几层不同尺寸的感光层叠出真实的颗粒团），关掉只剩一层。
   * 它跟着「颗粒」走：颗粒关了，引擎那边 `active && sublayers_active` 本来就
   * 是假，界面这台也置灰（原版同样 `disabled={!p.grainActive}`）。
   */
  @State subLayers: boolean = true;
  /**
   * 「放大机」段是不是被动过 —— 段头那颗「重置」靠它决定亮不亮。
   *
   * 为什么不直接读 `this.knobs[i].value`：`knobs` 是 @State 数组，但它的
   * **元素是普通对象**，`k.value = x` 改的是属性，@State 看不见，页面不会
   * 重绘。滑杆上那个数字能实时变，是 `KnobRow` 自己内部的状态。
   * 所以由 `knobMove` 这个唯一的入口把结论同步到这个 @State 里。
   */
  @State enlargerDirty: boolean = false;
  /** 是否停在「原片」上（理由同上：勾选框得跟着胶片曝光一起变）。 */
  @State asShotDirty: boolean = true;
  @State loading: boolean = false;
  @State canUndo: boolean = false;
  @State canRedo: boolean = false;

  @State pixmap: image.PixelMap | undefined = undefined;
  @State original: image.PixelMap | undefined = undefined;

  /**
   * 解码结果缓存 —— 切换照片时不必每次从文件重新解码。
   *
   * 点底部胶片条换一张图，原先要卡近一秒：`openActive` 每次都 `decodeUri`
   * 一遍原图（长边 4096，一张 1200 万像素的照片约 48 MB），再整块拷进
   * ArrayBuffer 交给 worker。解码本身就要几百毫秒，来回对比两张照片时
   * 这笔钱被反复付。
   *
   * 缓存放页面级 Map 而不是塞进 Photo：`photos` 是 @State 数组，
   * 往元素上挂 PixelMap 这类原生对象会让状态观察变得不可预期。
   */
  private decodeCache: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private decodeOrder: string[] = [];

  @State comparing: boolean = false;
  /**
   * 整屏看原图（顶栏「原图」按钮 / 长按画布）。
   *
   * 和 `comparing`（分屏对照）是两件事：桌面版里前者是 `showingOriginal`
   * （compare=2），后者是 `comparing`（compare=1）。早先我们把两者挤在
   * `comparing` 一个开关上，加了分屏就得拆开。
   */
  @State showOriginal: boolean = false;
  /** 分屏对照的分割线位置，0…1。左半是原图，右半是成片。 */
  @State comparePos: number = 0.5;
  /**
   * 分屏对照用的「原图」，已经套上当前几何。
   *
   * 直接拿 `original` 叠成片是对不齐的：成片被转/翻/裁过，两者的
   * aspect 就不一样，`Contain` 会各自居中缩到不同大小。所以先把原图
   * 走一遍 crop → quarter turns → flips（和引擎里的顺序一致），
   * 让它和成片同比例，两层 Contain 到同一个框就天然重合。
   */
  @State compareBase: image.PixelMap | undefined = undefined;
  /** 画布可用尺寸（vp）。分割线和裁切口要用它定位。 */
  @State canvasW: number = 0;
  @State canvasH: number = 0;
  /** 窗口可用宽度（vp）。窄于 NARROW_W 就把两侧栏收起来。 */
  @State winW: number = 0;
  /** 侧栏当前是否展开。宽屏时恒为 true（三栏常驻）。 */
  @State leftShown: boolean = true;
  @State rightShown: boolean = true;
  @State busy: boolean = false;
  @State ready: boolean = false;
  @State hasPhoto: boolean = false;
  @State meta: string = '未载入';
  @State logLines: string[] = [];
  @State showLog: boolean = false;
  @State lastMs: number = 0;
  @State exporting: boolean = false;
  @State exportNote: string = '';
  @State exportedPath: string = '';
  /**
   * 这一次导出（单张或一批）写出的所有文件，按导出顺序（2026-11-23）。
   *
   * 原来只记最后一个文件（exportedPath），批量导出后「存相册 / 另存为」只处理了
   * 最后一张。现在每开始一次导出任务就清空，每写完一张就追加。
   */
  @State exportBatchPaths: string[] = [];
  /** 已经存进相册的文件（避免同一张点两次存两份）。 */
  @State savedPaths: string[] = [];
  /** 正在存相册（防止连点）。 */
  @State savingGallery: boolean = false;
  @State exportedExt: string = 'jpg';
  @State presets: Preset[] = [];
  /** 手机配方条上高亮的那一条（-1 = 还没套过配方）。 */
  @State activePresetIndex: number = -1;
  @State view: string = 'edit';
  @State zoom100: boolean = false;
  /** 导航框的实际尺寸（vp）。点导航图算 uv 要先知道它多大。 */
  @State navW: number = 0;
  @State navH: number = 0;

  // ---------------------------------------------------------------- 导出页
  @State exportOpen: boolean = false;
  @State recipes: Recipe[] = DEFAULT_RECIPES;
  @State recipeIdx: number = 0;
  /** 导出日志：一行一张照片。 */
  @State exportLog: string[] = [];
  /** 批量进度，空串表示没在跑。 */
  @State @Watch('onExportProgress') exportProgress: string = '';
  /** 批量导出的照片下标队列；空数组表示不是批量。 */
  @State batchList: number[] = [];
  private batchAt: number = 0;
  /** 批量里正在等"这一帧渲染完"再去导出。 */
  private batchAwaitFrame: boolean = false;
  /** 这次导出用的方案（`finishExport` 要用它的命名/质量/长边）。 */
  private pendingRecipe: Recipe | undefined = undefined;
  @State pmW: number = 0;
  @State pmH: number = 0;
  /**
   * 源图尺寸（EXIF 转正之后）。
   *
   * `cropRect()` 必须按它算，不能按 `pmW/pmH`——后者是**成片输出**尺寸，
   * 已经含了裁切，拿它反推裁切比例是循环依赖：几何一起用就会算出两个
   * 不同的裁切框（实测分屏左 900×900、右 675×900，两边对不上）。
   */
  @State origW: number = 0;
  @State origH: number = 0;
  /** 屏幕像素密度。100% 显示要按它换算，否则会被缩成 1/density。 */
  private density: number = 2.6;
  /** 100% 模式那个 Scroll 的控制器：导航图点哪儿，就把它推到哪儿。 */
  private canvasScroller: Scroller = new Scroller();
  /** 未调色的原始帧：调色参数一变就从它重新算，不必让引擎重渲染。 */
  /** 当前会话设定的预览长边；用于避免重复下发同一个值。
   *  必须是 @State：拖动时它会在 900 ↔ 800 之间跳，顶栏那个 "900p" 要跟着变色，
   *  普通字段改了界面不会重画，看起来就像降分辨率没生效。 */
  @State edge: number = PREVIEW_EDGE;
  /** 正在拖滑杆。 */
  private dragging: boolean = false;
  private settleTimer: number = -1;
  /** 被合并掉的那次请求要的档位与长边，等这一帧回来再原样重发。 */
  private pendingTier: string = 'live';
  private pendingEdge: number = -1;
  private pendingForce: boolean = false;
  /** 撤销栈：每项是一个状态快照（JSON）。原版 60 步。 */
  private undoStack: string[] = [];
  private redoStack: string[] = [];
  /** 同一次拖动只压一条：600 ms 内的同名参数改动合并。 */
  private lastPushKey: string = '';
  private lastPushAt: number = 0;
  /** 每张照片的设置，按 uri 存；键 'sample' 给示例图。 */
  private settingsMap: Map<string, string> = new Map<string, string>();
  private saveTimer: number = -1;
  private rawFrame: ArrayBuffer | undefined = undefined;
  private rawW: number = 0;
  private rawH: number = 0;
  @State photos: Photo[] = [];
  @State activeIndex: number = 0;
  @State renderNote: string = '';
  @State sourceNote: string = '';

  private renderer: worker.ThreadWorker | undefined = undefined;
  private sent: number[] = [];
  private inFlight: boolean = false;
  private pending: boolean = false;
  private progressTimer: number = -1;
  private pendingFormat: string = 'image/jpeg';
  private store: preferences.Preferences | undefined = undefined;

  /** 输出直方图：R/G/B 各 256 格，画在曲线面板背后（不再单独占一块画布）。 */
  private histData: Uint32Array = new Uint32Array(768);
  private histHasData: boolean = false;

  /**
   * 安全区数值从 EntryAbility 送到时的落点，只为打一行日志。
   *
   * 上次的坑：值确实送到了，但 `.padding()` 写在了 `exportPage()` 那个子视图上，
   * 根节点根本没接住 —— 于是"日志说量到了、界面上一点没动"。加这个 @Watch，
   * 下次再出问题，日志里能直接看到页面到底收没收到。
   */
  private onInsetChanged(): void {
    hilog.info(0x0000, 'testTag', '页面拿到安全区 top=%{public}fvp bottom=%{public}fvp',
      this.topInset, this.bottomInset);
  }

  aboutToAppear(): void {
    try {
      this.density = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      this.density = 2.6;
    }
    this.sent = this.knobs.map((k: KnobCell): number => k.value);
    this.bootLibrary();
    this.initEngine();
  }

  /**
   * 启动时先把配方 / 设置读回来，再按索引把图库恢复出来。
   *
   * 顺序不能反：`loadLibrary` 要用 `this.store`（`loadPresets` 里才拿），
   * 而且恢复出来的照片一旦被打开，`openActive` 会去 `settingsMap` 里取它
   * 自己的设置 —— 设置没读完就先恢复图库，打开的那张会被当成"没有存档"。
   */
  private async bootLibrary(): Promise<void> {
    await this.loadPresets();
    await this.loadLibrary();
  }

  /**
   * 系统栏避让高度由 EntryAbility 负责测量并写入 AppStorage（见那里的
   * `publishSafeArea`），页面只通过上面的 @StorageLink 接收，不再自己量。
   */

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private log(line: string): void {
    const next: string[] = this.logLines.concat([line]);
    this.logLines = next.length > 80 ? next.slice(next.length - 80) : next;
    // 同时写 hilog。
    //
    // 原来只进这个界面内的日志面板，真机连上去 `hilog | grep testTag` 一条都
    // 看不到 —— 手机档的界面比平板窄一半，日志面板根本露不出来，等于没有日志。
    // 两边各留一份，界面里给自己看，hilog 给接电脑排查用。
    hilog.info(0x0000, 'testTag', '%{public}s', line);
  }

  /**
   * 日志倒序。
   *
   * 面板高度只有 80，正序时最新一行永远在框外面 —— 出了错打开日志看到的
   * 还是启动那几条，等于没有日志。倒过来让最新的一条顶在最上面。
   */
  private logReversed(): string[] {
    const out: string[] = [];
    for (let i = this.logLines.length - 1; i >= 0; i--) {
      out.push(this.logLines[i]);
    }
    return out;
  }

  private err(e: Object): void {
    const be = e as BusinessError;
    const msg: string = be && be.message ? be.message : JSON.stringify(e);
    this.meta = '失败：' + this.humanize(msg);
    this.log('!! ' + msg);
  }

  /**
   * 引擎的英文错误，翻成一句人能读的话。
   *
   * 原文照旧进日志区（排障时要用），底栏只放结果 —— 最好笑的是
   * 最常撞上的那条：模拟器的显卡算不准，而原文是一串矩阵残差
   * （`got 1.28e-12, want -8.53e-08`），用户看了只会以为软件坏了。
   */
  private humanize(raw: string): string {
    if (raw.indexOf('Vulkan math probe') >= 0) {
      return '这台设备的显卡精度不够，没法显影。模拟器不支持，请用平板或华为电脑真机';
    }
    if (raw.indexOf('VK_ERROR_OUT_OF') >= 0 || raw.indexOf('out of memory') >= 0) {
      return '显存不够，换一张小一点的照片试试';
    }
    if (raw.indexOf('Vulkan') >= 0 && raw.indexOf('not supported') >= 0) {
      return '这台设备没有可用的 Vulkan 显卡接口';
    }
    return raw;
  }

  // ---------------------------------------------------------------- 引擎

  private initEngine(): void {
    if (this.renderer !== undefined) {
      return;
    }
    const context = this.ctx();
    const dir: string = context.filesDir + '/engine';
    const t0: number = Date.now();
    const copied: number = spk.prepareResources(context.resourceManager, dir);
    this.log(`资源：写入 ${copied} 个文件，${Date.now() - t0} ms`);

    const w: worker.ThreadWorker = new worker.ThreadWorker('entry/ets/workers/RenderWorker.ets');
    w.onmessage = (e: MessageEvents): void => {
      this.onWorkerMessage(e);
    };
    w.onerror = (e: Object): void => {
      const be = e as BusinessError;
      const msg: string = be && be.message ? be.message : '渲染线程异常';
      this.meta = '渲染线程出错：' + msg;
      this.log('!! worker ' + msg);
    };
    this.renderer = w;
    w.postMessage({ type: 'init', dir: dir });
  }

  private onWorkerMessage(e: MessageEvents): void {
    const msg = e.data as Record<string, Object>;
    const type: string = msg.type as string;
    const ok: boolean = msg.ok as boolean;
    if (!ok) {
      this.inFlight = false;
      this.pending = false;
      this.busy = false;
      this.exporting = false;
      // 渲染失败也必须摘掉载入遮罩。
      //
      // `loading` 原本只在 `showFrame`（渲染成功）里清，失败分支不管它，于是
      // 画布被 `.opacity(0.55)` 永久压暗、停在上一张的像素上 —— 看起来就是
      // 「点了切换没反应，画面还是上一张」。真正的错误只剩提示行一行小字，
      // 很容易被当成没生效。
      this.loading = false;
      this.meta = '失败：' + this.humanize(msg.message as string);
      this.log('!! ' + (msg.message as string));
      if (this.pendingSwitch >= 0) {
        const t: number = this.pendingSwitch;
        this.pendingSwitch = -1;
        this.switchTo(t);
      }
      return;
    }
    if (type === 'ready') {
      this.ready = true;
      this.busy = false;
      const list: Stock[] = JSON.parse(msg.stocks as string) as Stock[];
      this.stocks = list;
      // 胶片条要等这一行之后才有东西可滚。
      //
      // 只挂 `onAppear` 是不够的：界面先画出来，引擎过几百毫秒才吐胶片清单，
      // 那时 `films()` 还是空的，`revealFilm()` 直接返回，条子就停在最左边。
      // 真机上量到过这种情况 —— 明明用的是 Portra 400，条子却从 CineStill 开始。
      const cf: Stock | undefined = list.find((x: Stock): boolean => x.stock === this.camFilm);
      if (cf !== undefined) {
        this.camFilmName = cf.name;
      }
      const cp: Stock | undefined = list.find((x: Stock): boolean => x.stock === this.camPrint);
      if (cp !== undefined) {
        this.camPrintName = cp.name;
      }
      if (this.isPhone()) {
        this.revealFilm();
      }
      this.log(`引擎就绪，${list.length} 个胶片/相纸`);
      this.meta = '未载入';
    } else if (type === 'opened') {
      this.hasPhoto = true;
      this.resetSent();
      this.log(`打开 ${msg.width}×${msg.height}（引擎 ${(msg.openMs as number).toFixed(0)} ms）`);
      this.log('输入采样 ' + (msg.probe as string));
      // 先出一张 480 的：约 150 ms 就能看到东西，而不是干等 1.1 秒
      this.requestRender('live', true, DRAG_EDGE);
      if (this.settleTimer !== -1) {
        clearTimeout(this.settleTimer);
      }
      this.settleTimer = setTimeout(() => {
        this.settleTimer = -1;
        this.requestRender('live', true, PREVIEW_EDGE);
      }, SETTLE_MS);
    } else if (type === 'latitude') {
      this.onLatitude(msg.message as string);
    } else if (type === 'exported') {
      this.inFlight = false;
      this.busy = false;
      this.exporting = false;
      if (this.progressTimer !== -1) {
        clearInterval(this.progressTimer);
        this.progressTimer = -1;
      }
      this.finishExport(msg, this.pendingFormat);
    } else if (type === 'frame') {
      this.inFlight = false;
      this.showFrame(msg);
      // 忙的时候有人点了别的照片：这一帧回来了，先切过去（批量导出的等待标记留着，
      // 切过去那张的帧回来时才导出）
      if (this.pendingSwitch >= 0) {
        const t: number = this.pendingSwitch;
        this.pendingSwitch = -1;
        this.pending = false;
        this.busy = false;
        this.switchTo(t);
        return;
      }
      if (this.batchAwaitFrame) {
        // 批量导出在等这一张渲染完：先停掉 settle 重绘，免得和全尺寸导出抢引擎
        this.batchAwaitFrame = false;
        this.pending = false;
        if (this.settleTimer !== -1) {
          clearTimeout(this.settleTimer);
          this.settleTimer = -1;
        }
        this.exportCurrent();
      } else if (this.pending) {
        this.pending = false;
        this.requestRender(this.pendingTier, this.pendingForce, this.pendingEdge);
      } else {
        this.busy = false;
      }
    }
  }

  private async showFrame(msg: Record<string, Object>): Promise<void> {
    try {
      const data = msg.data as ArrayBuffer;
      const w: number = msg.width as number;
      const h: number = msg.height as number;
      this.rawFrame = data.slice(0);
      this.rawW = w;
      this.rawH = h;
      const graded: ArrayBuffer = data.slice(0);
      spk.applyGrading(graded, w, h, this.wireGrade());
      this.pixmap = await image.createPixelMap(graded, {
        size: { width: w, height: h },
        pixelFormat: image.PixelMapFormat.BGRA_8888,
        alphaType: image.AlphaType.OPAQUE,
        editable: false
      });
      this.loading = false;
      const ms: number = msg.ms as number;
      this.lastMs = ms;
      this.pmW = w;
      this.pmH = h;
      this.renderNote = `${w}×${h} · ${ms.toFixed(0)} ms` +
        `${(msg.reprint as number) === 1 ? ' · 重印' : ' · 显影'}`;
      // 测光表这一次给的补偿。只有 auto_exposure 开着、引擎真跑了曝光节点才有，
      // 关表时 hasAeEv=0 —— 那时提示行不画。
      this.aeEvShown = (msg.hasAeEv as number) === 1 ? (msg.aeEv as number) : 0;
      this.aeEvValid = (msg.hasAeEv as number) === 1;
      this.log(`帧 ${w}×${h} ${ms.toFixed(0)} ms`);
      this.meta = `${w}×${h}`;
      // 顺手缩一张缩略图：胶片条显示"显影后的样子"，而不是解码原图
      this.updateThumb(graded, w, h);

      const hist = msg.histogram as ArrayBuffer;
      if (hist !== undefined && hist.byteLength >= 768 * 4) {
        this.histData = new Uint32Array(hist);
        this.histHasData = true;
        // 直方图现在画在曲线面板背后，数据一到就把那块画布重画一遍
        this.drawCurve();
      }
      // 出了一帧才有负片可分析，所以宽容度挂在这里；折叠着时里面自己会跳过。
      this.requestLatitude();
    } catch (e) {
      this.err(e);
    }
  }

  /** 把当前帧缩成 180px 存进胶片条那条记录。 */
  private async updateThumb(buf: ArrayBuffer, w: number, h: number): Promise<void> {
    try {
      const target: number = 180;
      const tw: number = w >= h ? target : Math.max(1, Math.round(w * target / h));
      const th: number = w >= h ? Math.max(1, Math.round(h * target / w)) : target;
      const small: ArrayBuffer = spk.makeThumb(buf, w, h, target);
      const thumb: image.PixelMap = await image.createPixelMap(small, {
        size: { width: tw, height: th },
        pixelFormat: image.PixelMapFormat.BGRA_8888,
        alphaType: image.AlphaType.OPAQUE,
        editable: false
      });
      if (this.photos.length === 0 || this.activeIndex >= this.photos.length) {
        return;
      }
      const p: Photo = this.photos[this.activeIndex];
      const list: Photo[] = this.photos.slice();
      list[this.activeIndex] = {
        uri: p.uri, name: p.name, thumb: thumb, isSample: p.isSample,
        filmStock: p.filmStock, filmName: p.filmName,
        printStock: p.printStock, printName: p.printName,
        keys: p.keys, values: p.values
      };
      this.photos = list;
    } catch (e) {
      // 缩略图失败不影响主流程
    }
  }

  /**
   * 把界面状态摊成 `grading.h` 要的 110 个数。
   *
   * 为什么不传对象：NAPI 侧每读一个字段都要过一遍 `napi_get_named_property`，
   * 而曲线是变长的（2…8 个点 × 5 条），用定长槽位摊平后 C++ 侧只要一个
   * `memcpy` 式的循环就能还原，省掉一个 JSON 解析器。
   */
  // ---------------------------------------------------------------- 调色数组读写
  //
  // `grade` 现在是 NumCell[]（@Observed 对象）而不是纯数字数组：
  // 每一行滑杆都是一个 @ObjectLink 订阅者，改值只重画那一行，不需要整页重建。
  // 下面这几个是唯一入口，别直接去 `this.grade[i].v = x` 之外的路子，
  // 也别整体替换数组 —— 换数组会让行组件挂在旧对象上，界面就再也不跟着变了。

  private gv(i: number): number {
    return i >= 0 && i < this.grade.length ? this.grade[i].v : 0;
  }

  private setGv(i: number, v: number): void {
    if (i >= 0 && i < this.grade.length) {
      this.grade[i].v = v;
      // 只改 `.v` 的话，页面自己观察不到 —— `NumCell` 是 @Observed，改动只通知
      // 订阅它的 @ObjectLink（平板右栏那些 NumRow）。手机「编辑」页的滑杆是
      // `@Prop value: this.grade[i].v`，页面不重建就永远显示第一次读到的数。
      // 换一次数组身份（元素还是同一批对象，@ObjectLink 不受影响），
      // 让页面重新执行一遍 build。
      this.grade = this.grade.slice();
    }
  }

  private gradeNums(): number[] {
    const out: number[] = [];
    for (let i = 0; i < this.grade.length; i++) {
      out.push(this.grade[i].v);
    }
    return out;
  }

  /**
   * 把快照里编辑页那三组（鲜艳度 / 8 段 HSL / 通道混色）套回界面。
   *
   * 撤销和"切到某张照片"两条路都要它，所以单拎出来 —— 老快照（ver ≤ 3）
   * 没有这三项，缺哪项就保持哪项的当前值不动。
   */
  private applyEditGrade(snap: SnapFull): void {
    if (snap.vb !== undefined) {
      this.vib = snap.vb;
    }
    if (snap.hs !== undefined && snap.hs.length === 24) {
      this.hsl = snap.hs;
    }
    if (snap.mx !== undefined && snap.mx.length === 9) {
      this.mix = snap.mx;
    }
  }

  private applyGrade(nums: number[]): void {
    const n: number = Math.min(nums.length, this.grade.length);
    for (let i = 0; i < n; i++) {
      this.grade[i].v = nums[i];
    }
    this.gradeTouched = this.gradeEdited();
  }

  /** 调色项里有没有偏离中性的（白平衡两根 + 曝光八根 + 色彩平衡四区 = 1…22）。 */
  private gradeEdited(): boolean {
    for (let i = 1; i <= 22; i++) {
      if (Math.abs(this.grade[i].v) > 1e-6) {
        return true;
      }
    }
    // 编辑页的三组也属于调色层，漏查会"动了但橙点不亮"
    if (Math.abs(this.vib) > 1e-6) {
      return true;
    }
    for (let i = 0; i < this.hsl.length; i++) {
      if (Math.abs(this.hsl[i]) > 1e-6) {
        return true;
      }
    }
    const identity: number[] = [100, 0, 0, 0, 100, 0, 0, 0, 100];
    for (let i = 0; i < identity.length; i++) {
      if (Math.abs(this.mix[i] - identity[i]) > 1e-6) {
        return true;
      }
    }
    // 曲线也属于调色层：五条里有一条不是恒等，画面就已经不是中性了。
    // （只查 grade[] 会漏掉整条曲线 —— 那是"动了但橙点不亮"，比不亮更糟。）
    return !this.curvesIdentity();
  }

  private wireGrade(): number[] {
    const out: number[] = new Array<number>(144).fill(0);
    const n: number = Math.min(this.grade.length, 25);
    for (let i = 0; i < n; i++) {
      out[i] = this.grade[i].v;
    }
    // 曲线：25..29 是各通道点数，30 起是 5×8×2 的控制点
    for (let ch = 0; ch < 5; ch++) {
      const pts: number[] = this.curves[ch];
      const count: number = Math.min(Math.floor(pts.length / 2), CURVE_WIRE_SLOTS);
      out[25 + ch] = count;
      for (let i = 0; i < count; i++) {
        const base: number = 30 + (ch * CURVE_WIRE_SLOTS + i) * 2;
        out[base] = pts[i * 2];
        out[base + 1] = pts[i * 2 + 1];
      }
    }
    // 110 起是编辑页那三项。追加在尾部而不是插在前面 —— 前面 110 个位置
    // 是既定线格式，动一个就要连 native 和已存配方一起改。
    out[110] = this.vib;
    for (let i = 0; i < 24; i++) {
      out[111 + i] = this.hsl[i];
    }
    // 混色存的是百分比，线格式要 0…1
    for (let i = 0; i < 9; i++) {
      out[135 + i] = this.mix[i] / 100;
    }
    return out;
  }

  /**
   * 单调三次插值（Fritsch–Carlson），和 `grading.h` 的 `evaluate_curve`
   * 是同一套公式——曲线画出来的样子必须和实际调色的结果一致，
   * 所以这里是照抄而不是近似。
   */
  private evalCurve(pts: number[], x: number): number {
    const n: number = Math.floor(pts.length / 2);
    if (n < 2) {
      return x;
    }
    const px = (i: number): number => pts[i * 2];
    const py = (i: number): number => pts[i * 2 + 1];
    if (x <= px(0)) {
      return py(0);
    }
    if (x >= px(n - 1)) {
      return py(n - 1);
    }
    const d: number[] = [];
    for (let i = 0; i + 1 < n; i++) {
      const dx: number = Math.max(px(i + 1) - px(i), 1e-6);
      d.push((py(i + 1) - py(i)) / dx);
    }
    const m: number[] = new Array<number>(n).fill(0);
    m[0] = d[0];
    m[n - 1] = d[n - 2];
    for (let i = 1; i + 1 < n; i++) {
      m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
    }
    for (let i = 0; i + 1 < n; i++) {
      if (d[i] === 0) {
        continue;
      }
      const a: number = m[i] / d[i];
      const b: number = m[i + 1] / d[i];
      const s: number = a * a + b * b;
      if (s > 9) {
        const t: number = 3 / Math.sqrt(s);
        m[i] = t * a * d[i];
        m[i + 1] = t * b * d[i];
      }
    }
    let i: number = 0;
    while (i + 2 < n && x > px(i + 1)) {
      i++;
    }
    const h: number = Math.max(px(i + 1) - px(i), 1e-6);
    const t: number = (x - px(i)) / h;
    const t2: number = t * t;
    const t3: number = t2 * t;
    const y: number = (2 * t3 - 3 * t2 + 1) * py(i) + (t3 - 2 * t2 + t) * h * m[i] +
      (-2 * t3 + 3 * t2) * py(i + 1) + (t3 - t2) * h * m[i + 1];
    return Math.min(1, Math.max(0, y));
  }

  /** 曲线是不是恒等（用来在通道标签上加个小点）。 */
  private curveIsIdentity(pts: number[]): boolean {
    return pts.length === 4 && pts[0] === 0 && pts[1] === 0 && pts[2] === 1 && pts[3] === 1;
  }

  /** 曲线是否全部恒等。 */
  private curvesIdentity(): boolean {
    for (let i = 0; i < 5; i++) {
      if (!this.curveIsIdentity(this.curves[i])) {
        return false;
      }
    }
    return true;
  }

  // ---------------------------------------------------------------- 曲线编辑器

  /**
   * 曲线画布边长。右栏 288 减两侧内边距就是 236；手机上调整页只给面板
   * 232vp，减掉通道条和读数行剩不下 236，所以窄窗时收到 176 ——
   * 画布必须整块可见，拖动时要能一眼看到右下角那个端点在哪。
   */
  @State private curveSize: number = 236;
  /** 曲线画布的实际宽度。手机上是满宽，平板右栏是 236 的正方形。 */
  @State private curveW: number = 236;
  private curveCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  // ================================================================ 宽容度

  private latCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private latTimer: number = -1;

  /**
   * 让 worker 测一次场景宽容度。
   *
   * 这是**纯分析**（`spk_scene_latitude` 只测不渲染），但它要跑 GPU，所以跟
   * 渲染一样必须在 worker 那条线程上。三个前提缺一不可：有照片、右栏开着、
   * 宽容度这一段是展开的 —— 折叠着的时候没必要每帧多花一次分析。
   */
  private requestLatitude(): void {
    if (!this.hasPhoto || this.renderer === undefined) {
      return;
    }
    // 只在「显影前」那一页测：宽容度是那页的第一段，切到显影后时它根本
    // 不在视野里，再测就是白烧一次 GPU。
    if (!this.rightVisible() || !this.rOpen[0] || this.rightTab !== 0) {
      return;
    }
    // 跟渲染一样防抖：拖滑杆时一秒能出十几帧，每帧都分析等于白烧。
    if (this.latTimer !== -1) {
      clearTimeout(this.latTimer);
    }
    this.latTimer = setTimeout(() => {
      this.latTimer = -1;
      const w: worker.ThreadWorker = this.renderer as worker.ThreadWorker;
      w.postMessage({ type: 'latitude', params: '' });
    }, 260);
  }

  /**
   * 收到宽容度分析结果。
   *
   * 统计口径照桌面版 `LatitudePlot`：把每个 bin 的中心换算成 EV，落在相纸
   * 阴影膝以下 / 两膝之间 / 高光膝以上的比例。用 `placed_fractions`
   * （按当前拉回量重排过的分布）优先，没有才退回原始分布。
   */
  private onLatitude(json: string): void {
    try {
      const r = JSON.parse(json) as LatReply;
      const h: LatHistogram = r.scene.histogram;
      const f: number[] = h.placed_fractions !== undefined ? h.placed_fractions : h.fractions;
      const n: number = f.length;
      if (n === 0) {
        this.latNote = '这一帧没有可分析的正像素';
        this.latFrac = [];
        this.drawLatitude();
        return;
      }
      let below: number = 0;
      let above: number = 0;
      let total: number = 0;
      for (let i = 0; i < n; i++) {
        const c: number = h.lo_ev + ((i + 0.5) * (h.hi_ev - h.lo_ev)) / n;
        total += f[i];
        if (c < r.medium.shadow_ev) {
          below += f[i];
        } else if (c > r.medium.highlight_ev) {
          above += f[i];
        }
      }
      const denom: number = total > 0 ? total : 1;
      const pct = (v: number): string => ((v / denom) * 100).toFixed(1) + '%';
      this.latLo = h.lo_ev;
      this.latHi = h.hi_ev;
      this.latShadowEv = r.medium.shadow_ev;
      this.latHighlightEv = r.medium.highlight_ev;
      this.latFrac = f;
      this.latNote = '';
      this.latCaption = `低于 ${pct(below)} · 范围内 ${pct(total - below - above)}` +
        ` · 高于 ${pct(above)} · ${r.medium.latitude_stops.toFixed(2)} 档保留`;
      this.drawLatitude();
    } catch (e) {
      this.latNote = '宽容度分析失败';
      this.latFrac = [];
      this.drawLatitude();
      this.err(e);
    }
  }

  /** 画那条小直方图：相纸吃得下的那一段铺深底，分布盖在上面。 */
  private drawLatitude(): void {
    const c: CanvasRenderingContext2D = this.latCtx;
    c.clearRect(0, 0, LAT_W, LAT_H);
    c.fillStyle = T.plot;
    c.fillRect(0, 0, LAT_W, LAT_H);
    // 两条膝之间的范围：这张相纸"能吃下"的那一段
    const span: number = this.latHi - this.latLo;
    const xOf = (ev: number): number =>
      span === 0 ? 0 : ((ev - this.latLo) / span) * LAT_W;
    const x0: number = Math.max(0, Math.min(LAT_W, xOf(this.latShadowEv)));
    const x1: number = Math.max(0, Math.min(LAT_W, xOf(this.latHighlightEv)));
    c.fillStyle = '#3f3f3d';
    c.fillRect(x0, 0, Math.max(1, x1 - x0), LAT_H);

    const n: number = this.latFrac.length;
    if (n === 0) {
      return;
    }
    let peak: number = 1e-9;
    for (let i = 0; i < n; i++) {
      peak = Math.max(peak, this.latFrac[i]);
    }
    const bw: number = LAT_W / n;
    c.fillStyle = '#9c9c9a';
    for (let i = 0; i < n; i++) {
      const hh: number = (this.latFrac[i] / peak) * (LAT_H - 4);
      if (hh > 0) {
        c.fillRect(i * bw, LAT_H - hh, Math.max(1, bw - 0.5), hh);
      }
    }
  }

  /** 重画当前通道的曲线：网格 → 对角线 → 曲线 → 控制点。 */
  /**
   * 曲线背后的输出直方图。
   *
   * 照原版 `CurveEditor.tsx` 的三处细节：
   *
   *  - **通道跟着曲线走**：选红就画红。原版把 RGB 与「明度」都映射到
   *    `--hist-y` 那一支灰，所以这里也只有一条，不是三条叠一起。
   *  - **峰值取第三大值**，不是最大值。一片死黑或天光过曝会在端点堆出一根
   *    尖刺，拿最大值当峰值的话其余部分全被压成一条贴底的线；取第三大就把
   *    那两三根尖刺削掉，形状还能认。
   *  - 高度只占 0.9，顶上留一截，免得柱子顶到边框。
   */
  private drawCurveHistogram(c: CanvasRenderingContext2D, w: number, h: number): void {
    if (!this.histHasData) {
      return;
    }
    const n: number = 256;
    const bins: number[] = [];
    for (let i = 0; i < n; i++) {
      const r: number = this.histData[i];
      const g: number = this.histData[n + i];
      const b: number = this.histData[2 * n + i];
      if (this.curveCh === 2) {
        bins.push(r);
      } else if (this.curveCh === 3) {
        bins.push(g);
      } else if (this.curveCh === 4) {
        bins.push(b);
      } else {
        // RGB / 明度：按 Rec.709 的权重把三条混成一条。
        // 我们对直方图本身加权，不是逐像素求亮度 —— 形状上够用，
        // 而且不用再存一份 256 格的亮度直方图。
        bins.push(0.2126 * r + 0.7152 * g + 0.0722 * b);
      }
    }
    const sorted: number[] = bins.slice().sort((a: number, b: number): number => a - b);
    let peak: number = 1;
    if (sorted.length >= 3) {
      peak = Math.max(1, sorted[sorted.length - 3]);
    }
    c.beginPath();
    c.moveTo(0, h);
    for (let i = 0; i < n; i++) {
      const bh: number = Math.min(1, bins[i] / peak) * h * 0.9;
      c.lineTo((i / (n - 1)) * w, h - bh);
    }
    c.lineTo(w, h);
    c.closePath();
    c.globalAlpha = 0.15;   // 原版 `fillOpacity={0.15}`：曲线压在上面还得看得清
    c.fillStyle = HIST_FILL[this.curveCh];
    c.fill();
    c.globalAlpha = 1;
  }

  private drawCurve(): void {
    // 手机另画一版（黑底 + 实心彩色直方图 + 粗线），平板右栏下面这套原样不动
    if (this.isPhone()) {
      this.drawCurvePhone();
      return;
    }
    // 宽高分开取：手机「编辑」页那块是满宽的长方形（参考图就这样），
    // 平板右栏还是正方形。之前只有一个 `curveSize`，两边都画正方形。
    const w: number = this.curveW;
    const h: number = this.curveSize;
    const c: CanvasRenderingContext2D = this.curveCtx;
    const color: string = CURVE_COLORS[this.curveCh];
    c.clearRect(0, 0, w, h);
    c.fillStyle = T.plot;
    c.fillRect(0, 0, w, h);

    c.strokeStyle = T.plotGrid;
    c.lineWidth = 0.5;
    for (let i = 1; i < 4; i++) {
      const gx: number = (w * i) / 4;
      const gy: number = (h * i) / 4;
      c.beginPath();
      c.moveTo(gx, 0);
      c.lineTo(gx, h);
      c.stroke();
      c.beginPath();
      c.moveTo(0, gy);
      c.lineTo(w, gy);
      c.stroke();
    }
    // 网格之上、恒等线与曲线之下 —— 就是原版的层序
    // （`CurveEditor.tsx` 里 `<g grid>` 在前、`<path hist>` 居中、曲线最后）。
    this.drawCurveHistogram(c, w, h);
    // 恒等参考线（左下到右上）
    c.strokeStyle = T.rule;
    c.lineWidth = 0.5;
    c.beginPath();
    c.moveTo(0, h);
    c.lineTo(w, 0);
    c.stroke();

    const pts: number[] = this.curves[this.curveCh];
    c.strokeStyle = color;
    c.lineWidth = 1.6;
    c.beginPath();
    for (let i = 0; i <= 100; i++) {
      const x: number = i / 100;
      const px: number = x * w;
      const py: number = h - this.evalCurve(pts, x) * h;
      if (i === 0) {
        c.moveTo(px, py);
      } else {
        c.lineTo(px, py);
      }
    }
    c.stroke();

    for (let i = 0; i * 2 + 1 < pts.length; i++) {
      const px: number = pts[i * 2] * w;
      const py: number = h - pts[i * 2 + 1] * h;
      c.beginPath();
      c.arc(px, py, 4, 0, Math.PI * 2);
      c.fillStyle = T.card;
      c.fill();
      c.strokeStyle = color;
      c.lineWidth = 1.4;
      c.stroke();
    }
  }

  /**
   * 手机曲线画布：纯黑底 → 4×4 网格（含外框）→ 当前通道的实心直方图 →
   * 通道色的粗曲线 → 白色控制点。
   *
   * 和平板那版的区别：直方图是实心、按通道着色的（平板是 15% 的淡灰），
   * 曲线本身就是参考线，不再另画一条灰色对角线。
   */
  private drawCurvePhone(): void {
    const w: number = this.curveW;
    const h: number = this.curveSize;
    const c: CanvasRenderingContext2D = this.curveCtx;
    const ch: number = this.curveCh;
    c.clearRect(0, 0, w, h);
    c.fillStyle = '#000000';
    c.fillRect(0, 0, w, h);

    // 网格：0…4 五道，含外框
    c.strokeStyle = '#2e2e2d';
    c.lineWidth = 0.8;
    for (let i = 0; i <= 4; i++) {
      const gx: number = Math.min(w - 0.5, Math.max(0.5, (w * i) / 4));
      const gy: number = Math.min(h - 0.5, Math.max(0.5, (h * i) / 4));
      c.beginPath();
      c.moveTo(gx, 0);
      c.lineTo(gx, h);
      c.stroke();
      c.beginPath();
      c.moveTo(0, gy);
      c.lineTo(w, gy);
      c.stroke();
    }

    // 直方图：通道跟着曲线走（RGB / 明度按 Rec.709 混成一条），
    // 峰值取第三大值 —— 端点那两三根尖刺不该把其余部分压成一条线
    if (this.histHasData) {
      const n: number = 256;
      const bins: number[] = [];
      for (let i = 0; i < n; i++) {
        const r: number = this.histData[i];
        const g: number = this.histData[n + i];
        const b: number = this.histData[2 * n + i];
        if (ch === 2) {
          bins.push(r);
        } else if (ch === 3) {
          bins.push(g);
        } else if (ch === 4) {
          bins.push(b);
        } else {
          bins.push(0.2126 * r + 0.7152 * g + 0.0722 * b);
        }
      }
      const sorted: number[] = bins.slice().sort((a: number, b: number): number => a - b);
      const peak: number = Math.max(1, sorted[sorted.length - 3]);
      c.beginPath();
      c.moveTo(0, h);
      for (let i = 0; i < n; i++) {
        const bh: number = Math.min(1, bins[i] / peak) * h * 0.92;
        c.lineTo((i / (n - 1)) * w, h - bh);
      }
      c.lineTo(w, h);
      c.closePath();
      c.fillStyle = PHONE_HIST_FILL[ch];
      c.fill();
    }

    // 曲线
    const color: string = PHONE_CURVE_LINE[ch];
    const pts: number[] = this.curves[ch];
    c.strokeStyle = color;
    c.lineWidth = 2.4;
    c.lineCap = 'round';
    c.lineJoin = 'round';
    c.beginPath();
    for (let i = 0; i <= 120; i++) {
      const x: number = i / 120;
      const px: number = x * w;
      const py: number = h - this.evalCurve(pts, x) * h;
      if (i === 0) {
        c.moveTo(px, py);
      } else {
        c.lineTo(px, py);
      }
    }
    c.stroke();

    // 控制点：白色实心圆，正在拖的那个放大一号
    for (let i = 0; i * 2 + 1 < pts.length; i++) {
      const px: number = pts[i * 2] * w;
      const py: number = h - pts[i * 2 + 1] * h;
      c.beginPath();
      c.arc(px, py, i === this.curveDrag ? 6.5 : 4.5, 0, Math.PI * 2);
      c.fillStyle = '#ffffff';
      c.fill();
      c.strokeStyle = '#000000';
      c.lineWidth = 1;
      c.stroke();
    }
  }

  /**
   * 曲线画布上的触摸。
   *
   * 抽出来是因为「编辑」页那块画布是满宽的长方形、平板右栏是正方形，
   * 两处手感必须一致 —— 之前同一段逻辑抄在两处，改一处就会分叉。
   * 归一化按**各自的实际宽高**换算，曲线本身仍然存在 0…1 的方阵里。
   */
  private handleCurveTouch(e: TouchEvent): void {
    if (e.touches.length === 0) {
      return;
    }
    const t: TouchObject = e.touches[0];
    const x: number = this.curveW > 0 ? t.x / this.curveW : 0;
    const y: number = this.curveSize > 0 ? 1 - t.y / this.curveSize : 0;
    if (e.type === TouchType.Down) {
      this.pushUndo('curve');
      let i: number = this.curveNear(x, y);
      if (i < 0) {
        i = this.curveInsert(x, y);
      }
      this.curveDrag = i;
      this.drawCurve();
    } else if (e.type === TouchType.Move) {
      const cx: number = Math.min(1, Math.max(0, x));
      this.curveReadout = `输入 ${Math.round(cx * 255)} · 输出 ${Math.round(this.evalCurve(this.curves[this.curveCh], cx) * 255)}`;
      if (this.curveDrag >= 0) {
        this.curveMove(this.curveDrag, x, y);
        this.drawCurve();
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      // 拖出画布外就是"扔掉这个点"（桌面版同样的交互）
      if (this.curveDrag >= 0 && (y < -0.1 || y > 1.1)) {
        this.curveRemove(this.curveDrag);
      }
      if (this.curveDrag >= 0) {
        this.regrade();
        this.scheduleSave();
      }
      this.curveDrag = -1;
      this.drawCurve();
    }
  }

  /** 找离 (x,y) 最近的控制点；够不着返回 -1。阈值 10px 与桌面版一致。 */
  private curveNear(x: number, y: number): number {
    const pts: number[] = this.curves[this.curveCh];
    const n: number = Math.floor(pts.length / 2);
    let best: number = -1;
    let bd: number = 10 / Math.min(this.curveW, this.curveSize);
    for (let i = 0; i < n; i++) {
      const dx: number = pts[i * 2] - x;
      const dy: number = pts[i * 2 + 1] - y;
      const d: number = Math.sqrt(dx * dx + dy * dy);
      if (d <= bd) {
        bd = d;
        best = i;
      }
    }
    return best;
  }

  /** 在 (x,y) 插一个控制点，返回它的下标。 */
  private curveInsert(x: number, y: number): number {
    const pts: number[] = this.curves[this.curveCh].slice();
    const qx: number = Math.min(1, Math.max(0, x));
    const qy: number = Math.min(1, Math.max(0, y));
    let at: number = -1;
    for (let i = 0; i * 2 < pts.length; i += 1) {
      if (pts[i * 2] > qx) {
        at = i;
        break;
      }
    }
    if (at < 0) {
      at = Math.floor(pts.length / 2);
    }
    pts.splice(at * 2, 0, qx, qy);
    const next: number[][] = this.curves.slice();
    next[this.curveCh] = pts;
    this.curves = next;
    return at;
  }

  /**
   * 移动控制点。首尾点锁死 x（0 和 1），中间点不许越过邻居——
   * 否则曲线会自己打结，插值就没有意义了。
   */
  private curveMove(i: number, x: number, y: number): void {
    const pts: number[] = this.curves[this.curveCh].slice();
    const n: number = Math.floor(pts.length / 2);
    if (i < 0 || i >= n) {
      return;
    }
    let qx: number = Math.min(1, Math.max(0, x));
    const qy: number = Math.min(1, Math.max(0, y));
    if (i === 0) {
      qx = 0;
    } else if (i === n - 1) {
      qx = 1;
    } else {
      const lo: number = pts[(i - 1) * 2] + 0.01;
      const hi: number = pts[(i + 1) * 2] - 0.01;
      qx = Math.min(Math.max(qx, Math.min(lo, hi)), Math.max(lo, hi));
    }
    pts[i * 2] = qx;
    pts[i * 2 + 1] = qy;
    const next: number[][] = this.curves.slice();
    next[this.curveCh] = pts;
    this.curves = next;
  }

  /** 删掉一个控制点；首尾点和只剩两点时不动。 */
  private curveRemove(i: number): void {
    const pts: number[] = this.curves[this.curveCh].slice();
    const n: number = Math.floor(pts.length / 2);
    if (n <= 2 || i <= 0 || i >= n - 1) {
      return;
    }
    pts.splice(i * 2, 2);
    const next: number[][] = this.curves.slice();
    next[this.curveCh] = pts;
    this.curves = next;
  }

  /** 把当前通道恢复恒等。 */
  private curveReset(): void {
    const next: number[][] = this.curves.slice();
    next[this.curveCh] = [0, 0, 1, 1];
    this.curves = next;
    this.curveReadout = '';   // 重置了还留着上一次的"输入/输出"读数会让人以为没生效
    this.drawCurve();
    this.regrade();
    this.scheduleSave();
  }

  /** 五条全部恢复恒等。 */
  private curvesResetAll(): void {
    this.curves = [[0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1], [0, 0, 1, 1]];
    this.drawCurve();
    this.regrade();
    this.scheduleSave();
  }

  /**
   * 只重跑调色，不碰引擎——所以拖调色滑杆是即时的。
   *
   * 但"即时"是相对引擎那 500 ms 说的：它自己要把整幅 raw 复制一份
   * （1220 万像素 = 49 MB）再逐像素跑。拖动时手指每帧都调一次，队列会越堆
   * 越长，松手之后还要再抖几秒。所以这里做**串行 + 丢中间帧**：正在跑就
   * 记一笔"还要再来一次"，跑完拿最新参数补一张。视觉上效果一样，但队列
   * 长度永远是 1。
   */
  private async regrade(): Promise<void> {
    // 橙点（"调色不是中性"）跟着调色一起更新：曲线、色轮、调色滑杆、重置
    // 全都汇到 regrade 这一处，放在这里只有一处要维护。
    this.gradeTouched = this.gradeEdited();
    if (this.rawFrame === undefined) {
      return;
    }
    if (this.regradeBusy) {
      this.regradePending = true;
      return;
    }
    this.regradeBusy = true;
    try {
      const work: ArrayBuffer = this.rawFrame.slice(0);
      spk.applyGrading(work, this.rawW, this.rawH, this.wireGrade());
      this.pixmap = await image.createPixelMap(work, {
        size: { width: this.rawW, height: this.rawH },
        pixelFormat: image.PixelMapFormat.BGRA_8888,
        alphaType: image.AlphaType.OPAQUE,
        editable: false
      });
      this.meta = '已调色';
    } catch (e) {
      this.err(e);
    } finally {
      this.regradeBusy = false;
      if (this.regradePending) {
        this.regradePending = false;
        this.regrade();
      }
    }
  }

  /** 切换某个效果开关。bool 参数不在滑杆表里，单独下发。 */
  /**
   * 勾选/取消「设置剪贴板」的一个分组。
   *
   * 这活儿原先挂在 Toggle 的 onChange 上：只有那个 18×18 的小方块能点，
   * 行高又只有 22vp，手一抖就点到隔壁组去了。现在整行都能点。
   */
  private toggleClipGroup(g: string): void {
    const next: string[] = this.clipGroups.slice();
    const at: number = next.indexOf(g);
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(g);
    }
    this.clipGroups = next;
  }

  /**
   * 每次**全量**下发都要带的两组东西：测光方式 + 放大机滤色片的标尺。
   *
   * **测光**：选「自定义」= 表关（`auto_exposure:false`），照片按解码原样曝；
   * 其余项才写 `auto_exposure_method`。两项必须成套下发 —— 只写 method
   * 而 auto_exposure 还是 false 的话表根本不会跑。
   *
   * **滤色片标尺 `filter_shift_scale`**：黄/品红滑杆的 −1…1 在引擎里要乘它
   * 才是放大机头上的 CC 数。引擎自己的默认值是 1 —— 那是上游参考实现的口径，
   * 整根滑杆从 −1 拖到 +1 只挪 1 CC、约 1/20 档，肉眼一点看不出来。少了它，
   * 现象就是「黄和品红拖了照片没有任何变化」。原版每帧都写 40
   * （`FilmParams.filterShiftCC`）：两端约三分之一档，黄往蓝、品红往绿。
   *
   * 这个是常量，但必须跟着全量下发走：增量下发（`dirtyJson`）只带变了的键，
   * 而它从不变，所以只靠增量永远等不到它。
   */
  private baseJson(): string {
    const fixed: string = '"filter_shift_scale":40';
    if (this.meterIdx <= 0) {
      return '"auto_exposure":false,' + fixed;
    }
    return `"auto_exposure":true,"auto_exposure_method":"${METER_WIRE[this.meterIdx - 1]}",${fixed}`;
  }

  private pickMeter(i: number): void {
    if (i === this.meterIdx || i < 0 || i > METER_WIRE.length) {
      return;
    }
    this.pushUndo(`meter${i}`);
    this.meterIdx = i;
    // 换了测光方式就不再是「原片」了（除非又选回自定义）
    this.asShotDirty = this.isAsShot();
    if (this.renderer !== undefined && this.hasPhoto) {
      this.renderer.postMessage({ type: 'params', params: '{' + this.baseJson() + '}' });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    this.scheduleSave();
  }

  /** 提示行里的补偿：带符号，两位小数，−0.00 要收成 0.00。 */
  private aeEvText(): string {
    const v: number = Math.abs(this.aeEvShown) < 0.005 ? 0 : this.aeEvShown;
    const t: string = v.toFixed(2);
    return v > 0 ? '+' + t : t;
  }

  /** 画幅边长对应的那颗 KnobCell（`film_format_mm`）。 */
  private filmFormatCell(): KnobCell | undefined {
    for (let i = 0; i < this.knobs.length; i++) {
      if (this.knobs[i].key === 'film_format_mm') {
        return this.knobs[i];
      }
    }
    return undefined;
  }

  /**
   * 从毫米数反推「画幅 + 基准边」。
   *
   * 引擎那边只有 `film_format_mm` 一个数，画幅名与基准边都是**显示层**的
   * 反推结果：找一个短边或长边最接近的预设。差超过 0.6mm 就当自定义 ——
   * 手调过的尺寸不该被硬套成某个画幅。
   */
  private syncFrame(): void {
    const cell: KnobCell | undefined = this.filmFormatCell();
    if (cell === undefined) {
      return;
    }
    const v: number = cell.value;
    let best: number = -1;
    let bestD: number = 1e9;
    for (let i = 0; i < FRAMES.length; i++) {
      const d: number = Math.min(Math.abs(FRAME_SHORT[i] - v), Math.abs(FRAME_LONG[i] - v));
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    // 容差 1.2mm：引擎的默认 `film_format_mm` 是 35，而 135 画幅的长边是 36 ——
    // 这 1mm 差是"片宽 vs 成像长边"的历史口径，不该因此判成自定义。
    if (best < 0 || bestD > 1.2) {
      this.frameIdx = -1;
      return;
    }
    this.frameIdx = best;
    this.sideLong = Math.abs(FRAME_LONG[best] - v) <= Math.abs(FRAME_SHORT[best] - v);
  }

  /** 把某个毫米数写进引擎。画幅、基准边、滑杆三条路最后都汇到这里。 */
  private applySideMM(v: number): void {
    const cell: KnobCell | undefined = this.filmFormatCell();
    if (cell === undefined) {
      return;
    }
    const clamped: number = Math.min(cell.max, Math.max(cell.min, v));
    cell.value = clamped;
    this.syncFrame();
    this.scheduleSave();
    this.requestRender('live', true, PREVIEW_EDGE);
  }

  private pickFrame(i: number): void {
    if (i < 0 || i >= FRAMES.length) {
      return;
    }
    this.pushUndo(`frame${i}`);
    this.sideLong = true;    // 默认取长边（原版选画幅后也是长边）
    this.frameIdx = i;
    this.applySideMM(FRAME_LONG[i]);
  }

  private pickSide(long: boolean): void {
    if (long === this.sideLong) {
      return;
    }
    this.pushUndo(`side${long}`);
    this.sideLong = long;
    if (this.frameIdx >= 0) {
      this.applySideMM(long ? FRAME_LONG[this.frameIdx] : FRAME_SHORT[this.frameIdx]);
    }
  }

  /** 本行最右那颗「开」的开关，是按 `invert` 算过的那一个。 */
  private switchOn(i: number): boolean {
    return SWITCHES[i].invert ? !this.sw[i] : this.sw[i];
  }

  /** 这一项此刻是否该置灰。目前只有「防光晕层」跟着「光晕」走。 */
  private switchOff(i: number): boolean {
    return i === 3 && !this.sw[1];
  }

  private toggleEffect(i: number): void {
    // 先压栈再改 sw：反过来的话压进去的就是"改完之后"的状态，撤销等于没撤。
    this.pushUndo(`sw${i}`);
    const next: boolean[] = this.sw.slice();
    next[i] = !next[i];
    this.sw = next;
    if (this.renderer !== undefined && this.hasPhoto) {
      this.renderer.postMessage({
        type: 'params',
        params: `{"${SWITCHES[i].key}":${next[i] ? 'true' : 'false'}}`
      });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    this.scheduleSave();
  }

  /**
   * 亚层颗粒开关。
   *
   * 线格式上是 `grain_sublayers_active`，属于拍摄层（改它要重新显影，
   * 引擎 `pipeline.cpp:296` 那句 `active && sublayers_active` 决定挂几层）。
   * 原版这一行的说明文案会跟着颗粒状态变（`PanelNotes.subLayers`），
   * 我们只画开关本身 —— 那两句按胶片卷名逐条变化的注释留在原版里。
   */
  private toggleSubLayers(): void {
    if (!this.sw[0]) {
      return;   // 颗粒关着，这一行是灰的
    }
    this.pushUndo('subLayers');
    this.subLayers = !this.subLayers;
    if (this.renderer !== undefined && this.hasPhoto) {
      this.renderer.postMessage({
        type: 'params',
        params: `{"grain_sublayers_active":${this.subLayers ? 'true' : 'false'}}`
      });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    this.scheduleSave();
  }

  // ---------------------------------------------------------------- 原片

  /**
   * 是不是还停在"原片"：测光表关着、胶片曝光 0。
   *
   * 原版 `CameraSection` 的 `asShot` 就是这个判据
   * （`!p.autoExposure && p.exposureCompensationEV === 0`）。
   */
  private isAsShot(): boolean {
    return this.meterIdx === 0 && Math.abs(this.knobs[0].value) < 0.005;
  }

  /**
   * 打回原片：测光关掉、胶片曝光归零。
   *
   * 原版那颗复选框的 `onChange` 没有参数 —— 它只能"打回"，勾上之后不能再
   * 点成别的状态。所以这里也只在离开原片时响应一次。
   */
  private setAsShot(): void {
    if (this.isAsShot()) {
      return;
    }
    this.pushUndo('asShot');
    this.meterIdx = 0;
    // 胶片曝光归零走 dirtyJson（它会发现值变了，自己发出去）
    this.knobs[0].value = 0;
    this.asShotDirty = true;
    if (this.renderer !== undefined && this.hasPhoto) {
      // 测光不在 knobs 里，单独发一次
      this.renderer.postMessage({ type: 'params', params: '{' + this.baseJson() + '}' });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    this.scheduleSave();
  }

  // ---------------------------------------------------------------- 几何

  /**
   * 把裁切/旋转/翻转发给引擎。
   *
   * 引擎的 `io.geometry.*` 都在 params 里，改它们属于拍摄层（会重新显影），
   * 所以按下按钮时先出低分辨率，松手补清晰图。
   */
  private applyGeometry(): void {
    if (this.renderer === undefined || !this.hasPhoto) {
      return;
    }
    const crop = this.cropRect();
    const json: string =
      `{"geometry_quarter_turns":${this.quarterTurns},"geometry_flip_h":${this.flipH ? 'true' : 'false'},` +
      `"geometry_flip_v":${this.flipV ? 'true' : 'false'},` +
      `"geometry_crop_x":${crop[0]},"geometry_crop_y":${crop[1]},` +
      `"geometry_crop_w":${crop[2]},"geometry_crop_h":${crop[3]}}`;
    this.renderer.postMessage({ type: 'params', params: json });
    this.edge = PREVIEW_EDGE;
    this.requestRender('live', true, DRAG_EDGE);
    if (this.settleTimer !== -1) {
      clearTimeout(this.settleTimer);
    }
    this.settleTimer = setTimeout(() => {
      this.settleTimer = -1;
      this.requestRender('live', true, PREVIEW_EDGE);
    }, SETTLE_MS);
    // 几何变了，对照/整屏原图用的那张也得跟上，否则和成片对不上。
    // （签名没变时这里是空跑，随便调。）
    this.syncCompareBase();
    this.scheduleSave();
  }

  /** 按当前比例算一个居中的裁切矩形（归一化到源图）。自由比例就是整幅。 */
  private cropRect(): number[] {
    // 基准是源图，不是成片——成片尺寸本身就被裁切改过（见 origW 的注释）
    const sw: number = this.origW > 0 ? this.origW : this.pmW;
    const sh: number = this.origH > 0 ? this.origH : this.pmH;
    if (this.cropAspect === 0 || sw === 0 || sh === 0) {
      return [0, 0, 1, 1];
    }
    const ratios: number[] = [1, 1, 4 / 3, 3 / 2, 16 / 9];
    const target: number = ratios[this.cropAspect];
    // 旋转 90/270 度后画面是横竖互换的
    const turned: boolean = this.quarterTurns % 2 === 1;
    const w0: number = turned ? sh : sw;
    const h0: number = turned ? sw : sh;
    const have: number = w0 / h0;
    let wOut: number = 1;   // 转完之后那个画面上的比例
    let hOut: number = 1;
    if (have > target) {
      wOut = target / have;   // 太宽，左右裁
    } else {
      hOut = have / target;   // 太高，上下裁
    }
    // 引擎的 crop 是归一化到**源图**的、而且**先裁再转**（见 shared/geometry.ts）。
    // 转过 90° 之后宽高互换，所以要把"转之后的比例"换回源图的 w/h，
    // 否则 1:1 会被裁成 16:9 —— 左右裁变成了上下裁。
    const w: number = turned ? hOut : wOut;
    const h: number = turned ? wOut : hOut;
    const x: number = (1 - w) / 2;
    const y: number = (1 - h) / 2;
    const r = (v: number): number => Math.round(v * 10000) / 10000;
    return [r(x), r(y), r(w), r(h)];
  }

  // ---------------------------------------------------------------- 分屏对照

  /**
   * 对照用的原图是按哪一套几何做的。变了就说明得重做一份。
   *
   * 带 `pmW×pmH` 是因为裁切比例是按成片尺寸反推的——同一套
   * quarter turns 在成片尺寸变了之后裁出来的位置也不一样。
   */
  private compareSig(): string {
    return `${this.quarterTurns}|${this.flipH ? 1 : 0}|${this.flipV ? 1 : 0}|` +
      `${this.cropAspect}|${this.pmW}x${this.pmH}`;
  }

  /** 上一次生成 `compareBase` 时的签名。 */
  private compareBuilt: string = '';

  /** 拖分割线开始时它在哪里，`GestureEvent.offsetX` 是相对这个起点的总位移。 */
  private compareStart: number = 0.5;

  /**
   * 把原图重做成一张「和成片同比例」的图，供分屏左侧使用。
   *
   * 顺序照桌面版 `shared/geometry.ts` 的注释来：归一化坐标 **先裁**，
   * 再转 90° 的整数倍，最后翻转。做完之后长宽比就等于成片的长宽比，
   * 两层 `ImageFit.Contain` 往同一个框里一放就自动重合，不需要算偏移。
   *
   * 几何没动过时直接把 `original` 借过来——它本来就是成片的比例，
   * 复制一份纯属浪费内存。
   */
  private async syncCompareBase(): Promise<void> {
    const src: image.PixelMap | undefined = this.original;
    const sig: string = this.compareSig();
    if (src === undefined) {
      this.compareBase = undefined;
      this.compareBuilt = '';
      return;
    }
    const idle: boolean = this.quarterTurns === 0 && !this.flipH && !this.flipV && this.cropAspect === 0;
    if (idle) {
      this.compareBase = src;
      this.compareBuilt = sig;
      return;
    }
    if (sig === this.compareBuilt && this.compareBase !== undefined) {
      return;
    }
    try {
      const copy: image.PixelMap = await src.clone();
      const info: image.ImageInfo = await copy.getImageInfo();
      const w: number = info.size.width;
      const h: number = info.size.height;
      const r: number[] = this.cropRect();
      if (r[2] < 1 || r[3] < 1) {
        // Region 只收整数像素，除不尽就取整；差一两个像素肉眼看不出
        const cx: number = Math.max(0, Math.min(w - 1, Math.round(r[0] * w)));
        const cy: number = Math.max(0, Math.min(h - 1, Math.round(r[1] * h)));
        const cw: number = Math.max(1, Math.min(w - cx, Math.round(r[2] * w)));
        const ch: number = Math.max(1, Math.min(h - cy, Math.round(r[3] * h)));
        await copy.crop({ x: cx, y: cy, size: { width: cw, height: ch } });
      }
      if (this.quarterTurns !== 0) {
        await copy.rotate(this.quarterTurns * 90);
      }
      if (this.flipH || this.flipV) {
        await copy.flip(this.flipH, this.flipV);
      }
      // 上一份是临时做的，换掉之前先放内存。借来的 original 不能 release。
      const old: image.PixelMap | undefined = this.compareBase;
      this.compareBase = copy;
      this.compareBuilt = sig;
      if (old !== undefined && old !== src && old !== copy) {
        try {
          await old.release();
        } catch (e) {
          console.info(`[spektra] 释放对照图失败 ${(e as BusinessError).message}`);
        }
      }
    } catch (e) {
      // 重做失败就退回原图：比例可能对不上，但对照还能看
      this.compareBase = src;
      this.compareBuilt = sig;
      this.log(`对照图准备失败：${(e as BusinessError).message}`);
    }
  }

  /** 顶栏「原图」：整屏看未经显影的画面（也套几何，方向和成片一致）。 */
  private async toggleOriginal(): Promise<void> {
    if (this.pixmap === undefined) {
      return;
    }
    if (this.showOriginal) {
      this.showOriginal = false;
      return;
    }
    await this.syncCompareBase();
    this.comparing = false;
    this.showOriginal = true;
  }

  /** 顶栏「对照」：开/关分屏。 */
  private async toggleCompare(): Promise<void> {
    if (this.pixmap === undefined || this.original === undefined) {
      return;
    }
    if (this.comparing) {
      this.comparing = false;
      return;
    }
    // 分屏和整屏原图互斥，否则两层叠在一起看不清
    this.showOriginal = false;
    await this.syncCompareBase();
    this.comparing = true;
    this.log('对照：左原图 / 右成片，可拖分割线');
  }

  // ---------------------------------------------------------------- 宽度自适应

  /** 够宽，三栏放得下。窗口宽度还没测出来时按宽屏算。 */
  private isWide(): boolean {
    return this.winW <= 0 || this.winW >= WIDE_W;
  }

  /** 很窄（竖屏平板、电脑窗口拖到很窄），顶栏要精简。 */
  private isTight(): boolean {
    return this.winW > 0 && this.winW < MID_W;
  }

  /**
   * 手机档：顶栏再砍一刀。
   *
   * 「很窄」那一档只是藏掉标题和几个次要项，手机上（360…430vp）还得更狠：
   * 顶栏 12 个控件挤在 400vp 里必然溢出，所以这里只留拍照/出片这条主链路
   * 上的入口，其余全部收进右端那个「⋮」菜单。
   */
  private isPhone(): boolean {
    if (DEVICE_TYPE === 'phone') {
      // 手机和折叠屏手机：一直手机界面（启动第一帧就是，不会先闪一下平板界面）
      return true;
    }
    if (DEVICE_TYPE === '2in1') {
      // 电脑：窗口再窄也是平板界面（窄的时候两侧栏自己会收起）
      return false;
    }
    // 平板：按窗口宽度，分屏 / 小窗窄于 600vp 时用手机界面
    return this.winW > 0 && this.winW < PHONE_W;
  }

  /**
   * 左/右栏此刻该不该出现在布局里。
   *
   * 跨档时会由 `onWinResize` 写默认值；用户点顶栏按钮可以覆盖它。
   * 展开侧栏会挤压画布，但那是用户主动要调参数，画布让一让是合理的。
   */
  private leftVisible(): boolean {
    return this.leftShown;
  }

  private rightVisible(): boolean {
    return this.rightShown;
  }

  private leftW(): number {
    return this.isWide() ? 254 : NARROW_LEFT_W;
  }

  private rightW(): number {
    return this.isWide() ? 288 : NARROW_RIGHT_W;
  }

  /** 宽度落在哪一档：0 = 三栏，1 = 只右栏，2 = 都收。 */
  private tierOf(w: number): number {
    if (w <= 0 || w >= WIDE_W) {
      return 0;
    }
    return w >= MID_W ? 1 : 2;
  }

  /**
   * 窗口宽度变化（旋转、电脑上拖边框、分屏）。
   *
   * 只有跨档时才重置侧栏——同档内拖来拖去不打断用户刚调好的布局，
   * 否则在电脑上微调窗口就会一直被弹回首栏。
   */
  private onWinResize(w: number): void {
    if (w <= 0 || w === this.winW) {
      return;
    }
    const was: number = this.tierOf(this.winW);
    const now: number = this.tierOf(w);
    this.winW = w;
    // 曲线画布跟着档位换尺：手机上的调整页放不下 236vp 的画布。
    // 只在跨档时改，同档内拖边框不动它，免得曲线一抖一抖地重画。
    if (was !== now && !this.isPhone()) {
      this.curveSize = now === 2 ? 176 : 236;
    }
    if (was === now) {
      return;
    }
    if (now === 0) {
      this.leftShown = true;
      this.rightShown = true;
      this.log(`窗口 ${Math.round(w)}vp：三栏`);
    } else if (now === 1) {
      // 中档只留右栏：参数几乎都在右边，左栏（胶片目录）先让位
      this.leftShown = false;
      this.rightShown = true;
      this.log(`窗口 ${Math.round(w)}vp：收左栏，画布 ${Math.round(w - this.rightW())}vp`);
    } else {
      this.leftShown = false;
      this.rightShown = false;
      this.log(`窗口 ${Math.round(w)}vp：侧栏收起，画布独占`);
    }
  }

  // ---------------------------------------------------------------- 键盘（华为电脑 / 外接键盘）

  /** 修饰键的按下状态。KeyEvent 只给单个键码，组合键得自己攒。 */
  private ctrlHeld: boolean = false;
  private shiftHeld: boolean = false;
  /**
   * Ctrl/Shift 最近一次变化的时间。
   *
   * 单靠 `ctrlHeld` 会卡死：按住 Ctrl 时切到别的应用，抬起事件落在别人
   * 那里，我们永远收不到 Up，之后所有按键都被当成组合键吞掉（实测复现过）。
   * 所以加个时间窗兜底——超过 5 秒没再有修饰键消息就当作已松开。
   */
  private ctrlAt: number = 0;
  private shiftAt: number = 0;

  private ctrlActive(): boolean {
    return this.ctrlHeld && Date.now() - this.ctrlAt < 5000;
  }

  private shiftActive(): boolean {
    return this.shiftHeld && Date.now() - this.shiftAt < 5000;
  }

  /** 失焦时把修饰键状态清干净（切窗口、弹系统对话框都会走这里）。 */
  private clearModifiers(): void {
    this.ctrlHeld = false;
    this.shiftHeld = false;
    // 空格抬起事件丢了的话，画面会一直停在原图上，这里一并复位
    this.showOriginal = false;
  }

  /**
   * 键盘处理，挂在根容器上。
   *
   * 对应桌面版的 `windows/keys.ts`：Ctrl+Z 撤销、Ctrl+O 打开、Y 对照、
   * 空格看原图、方向键翻页。平板接键盘、华为电脑都走这一条路。
   */
  private onKey(e: KeyEvent): void {
    const kc: number = e.keyCode;

    // 修饰键必须先拦，否则组合键判断不到
    if (kc === KC_CTRL_L || kc === KC_CTRL_R) {
      this.ctrlHeld = e.type === KeyType.Down;
      this.ctrlAt = Date.now();
      return;
    }
    if (kc === KC_SHIFT_L || kc === KC_SHIFT_R) {
      this.shiftHeld = e.type === KeyType.Down;
      this.shiftAt = Date.now();
      return;
    }

    // 空格是"按住看原图"，按下和抬起都要接
    if (kc === KC_SPACE) {
      if (this.pixmap !== undefined && !this.comparing) {
        this.showOriginal = e.type === KeyType.Down;
        e.stopPropagation();
      }
      return;
    }

    if (e.type !== KeyType.Down) {
      return;
    }

    if (this.ctrlActive()) {
      if (kc === KC_Z) {
        if (this.shiftActive()) {
          this.redo();
        } else {
          this.undo();
        }
      } else if (kc === KC_O) {
        this.pickFile();
      } else if (kc === KC_E) {
        if (this.hasPhoto && !this.busy) {
          this.captureParams();
          this.exportOpen = true;
        }
      } else if (kc === KC_B) {
        // 侧栏折叠（桌面版同款）
        this.leftShown = !this.leftShown;
      } else {
        return;
      }
      e.stopPropagation();
      return;
    }

    if (kc === KC_Y) {
      this.toggleCompare();
    } else if (kc === KC_V) {
      if (this.hasPhoto) {
        this.zoom100 = !this.zoom100;
      }
    } else if (kc === KC_H) {
      this.zoom100 = false;
      this.tbResetZoom(true);
    } else if (kc === KC_LEFT || kc === KC_COMMA) {
      this.stepPhoto(-1);
    } else if (kc === KC_RIGHT || kc === KC_PERIOD) {
      this.stepPhoto(1);
    } else {
      return;
    }
    e.stopPropagation();
  }

  /** 翻到相邻那张。到头就不动，不循环。 */
  private stepPhoto(delta: number): void {
    const t: number = this.activeIndex + delta;
    if (t >= 0 && t < this.photos.length && t !== this.activeIndex) {
      this.switchTo(t);
    }
  }

  // ---------------------------------------------------------------- 拖拽导入（华为电脑 / 平板）

  /**
   * 接到拖进来的文件。
   *
   * 画布上一直写着"也可以将照片或文件夹拖到这里"，但之前根本没绑拖拽
   * 事件——电脑上拖过去毫无反应。这里补上。
   *
   * 取 uri 有两条路，不同版本/设备给的位置不一样：
   * 一是 `extraParams` 里的 `uris` 数组（最常见），二是 UDMF 的 records。
   * 先试前者，拿不到就提示走「打开」，不猜。
   */
  private async handleDrop(event: DragEvent, extraParams?: string): Promise<void> {
    let uris: string[] = [];
    if (extraParams !== undefined && extraParams.length > 0) {
      try {
        const obj: Record<string, Object> = JSON.parse(extraParams) as Record<string, Object>;
        const raw: Object | undefined = obj.uris;
        if (raw !== undefined) {
          uris = raw as string[];
        }
      } catch (e) {
        this.log('拖拽：解析拖入数据失败');
      }
    }
    if (uris.length === 0) {
      // 退一步走 UDMF，File 型 record 的 uri 挂在 details 上
      try {
        const data: unifiedDataChannel.UnifiedData | undefined = event.getData();
        const records: unifiedDataChannel.UnifiedRecord[] | undefined = data?.getRecords();
        if (records !== undefined) {
          for (let i = 0; i < records.length; i++) {
            const r: unifiedDataChannel.UnifiedRecord = records[i];
            if (r instanceof unifiedDataChannel.File) {
              const f: unifiedDataChannel.File = r as unifiedDataChannel.File;
              if (f.uri !== undefined && f.uri.length > 0) {
                uris.push(f.uri);
              }
            }
          }
        }
      } catch (e) {
        this.log('拖拽：读取拖入文件失败');
      }
    }
    if (uris.length === 0) {
      this.log('拖拽：没拿到文件路径，请点「打开」选择');
      return;
    }
    this.log(`拖入 ${uris.length} 个文件`);
    await this.importUris(uris);
  }

  // ---------------------------------------------------------------- 撤销 · 持久化

  /**
   * 当前状态的快照（材质 + 引擎参数 + 调色 + 曲线 + 几何）。
   *
   * `v` 是快照格式版本。调色的 `g` 从 8 位扩到 25 位、曲线从无到有之后，
   * 老快照的下标含义全变了——所以读的时候先看版本，对不上就整段丢掉用默认值，
   * 而不是把"曝光"当成"色温"套进去。
   */
  private snapshot(): string {
    return JSON.stringify({
      ver: 4,
      f: this.filmStock, fn: this.filmName, p: this.printStock, pn: this.printName,
      k: this.knobKeys(), v: this.knobValues(), g: this.gradeNums(), c: this.curves,
      // 编辑页那三组（Layer 2 的新通道）
      vb: this.vib, hs: this.hsl, mx: this.mix,
      q: this.quarterTurns, fh: this.flipH, fv: this.flipV, ca: this.cropAspect,
      s: this.sw,
      // 亚层颗粒与测光方式早先没进快照，撤销一次就只剩画面回滚、控件还停在
      // 改完之后的样子。两个都是能被撤销的动作，得一起存。
      sl: this.subLayers,
      m: this.meterIdx,
      bk: this.borderKind,
      bz: this.borderSize,
      bt: this.borderTone,
      bx: this.borderText
    });
  }

  /**
   * 从快照里取某个参数的值。
   *
   * 优先按**参数名**找——滑杆表增减过，下标就会错位（P8 记过这条，
   * 但快照当时仍是按下标存的，结果新增"颗粒/散射"后，散射被塞进了别的值）。
   * 老快照没有 `k` 字段，退回按下标取。
   */
  private valueByName(snap: SnapValues, key: string, index: number,
                      fallback: number): number {
    const keys: string[] | undefined = snap.k;
    if (keys !== undefined) {
      const at: number = keys.indexOf(key);
      return at >= 0 && at < snap.v.length ? snap.v[at] : fallback;
    }
    return index < snap.v.length ? snap.v[index] : fallback;
  }

  /** 改动之前压一条；同一次拖动里的连续改动只留第一条。 */
  private pushUndo(key: string): void {
    const now: number = Date.now();
    if (key.length > 0 && key === this.lastPushKey && now - this.lastPushAt < 600) {
      this.lastPushAt = now;
      return;
    }
    this.lastPushKey = key;
    this.lastPushAt = now;
    this.undoStack.push(this.snapshot());
    if (this.undoStack.length > 60) {
      this.undoStack.shift();
    }
    this.redoStack = [];
    this.canUndo = this.undoStack.length > 0;
    this.canRedo = false;
  }

  /** 把快照套回界面并重画。 */
  private applySnapshot(json: string): void {
    const snap = JSON.parse(json) as SnapFull;
    if (snap.s !== undefined) {
      this.sw = snap.s;
    }
    // 老快照没有这两项，就留着当前值不动（`sl` 默认 true、`m` 默认 0）
    if (snap.sl !== undefined) {
      this.subLayers = snap.sl;
    }
    if (snap.m !== undefined) {
      this.meterIdx = snap.m;
    }
    this.quarterTurns = snap.q;
    this.flipH = snap.fh;
    this.flipV = snap.fv;
    this.cropAspect = snap.ca;
    this.filmStock = snap.f;
    this.filmName = snap.fn;
    this.printStock = snap.p;
    this.printName = snap.pn;
    // 就地写值：换整张数组会让 ForEach 里的行挂在旧对象上（见 KnobRow 的注释）
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      k.value = this.valueByName(snap, k.key, i, k.value);
    }
    this.applyGrade(this.normalizeGrade(snap.g));
    this.curves = this.normalizeCurves(snap.c);
    this.applyEditGrade(snap);
    this.applyBorderSnap(snap);
    this.syncFrame();
    this.resetSent();
    // 快照把值直接写进了 knobs，这两个页面级结论得跟着重算
    this.enlargerDirty = this.enlargerMoved();
    this.asShotDirty = this.isAsShot();
    if (this.renderer !== undefined) {
      const parts: string[] = [];
      parts.push(`"film_stock":"${this.filmStock}"`);
      parts.push(`"print_stock":"${this.printStock}"`);
      // 正片（反转片）必须走"直接扫描幻灯片"：引擎默认把片基当负片印到相纸上，
      // 正片于是被反相一次 —— 这就是选 Provia 却看到负片的原因。
      parts.push(`"scan_film":${this.filmIsPositive(this.filmStock) ? 'true' : 'false'}`);
      parts.push(this.baseJson());
      for (let i = 0; i < this.knobs.length; i++) {
        parts.push(`"${this.knobs[i].key}":${knobWire(this.knobs[i])}`);
      }
      // 几何和开关也在快照里，必须一起下发 —— 否则撤销一次旋转只回滚了状态，
      // 画面还是转着的（早先这里靠再调一次 applyGeometry 补，白等一次渲染）。
      const crop: number[] = this.cropRect();
      parts.push(`"geometry_quarter_turns":${this.quarterTurns}`);
      parts.push(`"geometry_flip_h":${this.flipH ? 'true' : 'false'}`);
      parts.push(`"geometry_flip_v":${this.flipV ? 'true' : 'false'}`);
      parts.push(`"geometry_crop_x":${crop[0]},"geometry_crop_y":${crop[1]},` +
        `"geometry_crop_w":${crop[2]},"geometry_crop_h":${crop[3]}`);
      for (let i = 0; i < SWITCHES.length; i++) {
        parts.push(`"${SWITCHES[i].key}":${this.sw[i] ? 'true' : 'false'}`);
      }
      // 亚层颗粒独立于这五个开关（原版它是单独一行），一并带上
      parts.push(`"grain_sublayers_active":${this.subLayers ? 'true' : 'false'}`);
      this.renderer.postMessage({ type: 'params', params: '{' + parts.join(',') + '}' });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    // 快照里带着几何，撤销/重做/套配方之后对照用的那张原图得跟着重做
    this.syncCompareBase();
    this.scheduleSave();
  }

  private undo(): void {
    if (this.undoStack.length === 0) {
      return;
    }
    this.redoStack.push(this.snapshot());
    const prev: string = this.undoStack.pop() as string;
    this.applySnapshot(prev);
    this.canUndo = this.undoStack.length > 0;
    this.canRedo = true;
    this.log('撤销');
  }

  private redo(): void {
    if (this.redoStack.length === 0) {
      return;
    }
    this.undoStack.push(this.snapshot());
    const next: string = this.redoStack.pop() as string;
    this.applySnapshot(next);
    this.canUndo = true;
    this.canRedo = this.redoStack.length > 0;
    this.log('重做');
  }

  private currentKey(): string {
    if (this.photos.length === 0 || this.activeIndex >= this.photos.length) {
      return '';
    }
    const p: Photo = this.photos[this.activeIndex];
    return p.isSample ? 'sample' : p.uri;
  }

  /** 800 ms 内的连续改动合并成一次写盘。 */
  private scheduleSave(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.saveSettings();
    }, 800);
  }

  private async saveSettings(): Promise<void> {
    const key: string = this.currentKey();
    if (key.length === 0 || this.store === undefined) {
      return;
    }
    this.settingsMap.set(key, this.snapshot());
    await this.persistSettingsMap();
  }

  /** 只把 settingsMap 原样写盘（不往里加当前照片的快照）。删除照片时用。 */
  private async persistSettingsMap(): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    const obj: Record<string, string> = {};
    this.settingsMap.forEach((v: string, k: string) => {
      obj[k] = v;
    });
    try {
      await this.store.put('photoSettings', JSON.stringify(obj));
      await this.store.flush();
    } catch (e) {
      this.log('保存设置失败');
    }
  }

  /**
   * 打开某张照片前，把它自己的设置捞回来（有的话）。
   *
   * 2026-11-23 改：**先把胶片 / 相纸 / 引擎滑杆以外的状态全部拨回默认**，再套
   * 这张照片的存档。原来没有存档时只清了旋转裁切，有存档时也漏了亚层颗粒和
   * 测光方式（老存档还缺鲜艳度 / HSL / 混色）—— 漏掉的那几项就停在上一张照片
   * 的样子，新照片打开就带着上一张的调色和效果开关。
   * 胶片、相纸、引擎滑杆在这之前已经由 `restoreParams` 按这张照片自己的记录套好。
   */
  private restoreSaved(uri: string): void {
    // 换了照片，放大 / 平移归位（手机照片页和平板画布各一套）
    this.resetPhZoom(false);
    this.tbResetZoom(false);
    // ---- 默认值（没有存档的照片就停在这里）
    this.quarterTurns = 0;
    this.flipH = false;
    this.flipV = false;
    this.cropAspect = 0;
    this.sw = DEFAULT_SW.slice();
    this.subLayers = true;
    this.meterIdx = 0;
    this.applyGrade(this.normalizeGrade(undefined));
    this.curves = this.normalizeCurves(undefined);
    this.vib = 0;
    this.hsl = new Array<number>(24).fill(0);
    this.mix = MIX_IDENTITY.slice();
    this.borderKind = 0;
    this.borderSize = 1;
    this.borderTone = 0;
    this.borderText = true;

    const key: string = uri.length === 0 ? 'sample' : uri;
    const saved: string | undefined = this.settingsMap.get(key);
    if (saved !== undefined) {
      const snap = JSON.parse(saved) as SnapFull;
      if (snap.s !== undefined) {
        this.sw = snap.s;
      }
      if (snap.sl !== undefined) {
        this.subLayers = snap.sl;
      }
      if (snap.m !== undefined) {
        this.meterIdx = snap.m;
      }
      // ver < 3 的存档是在"导入方向不转正"的版本里存的：旋转/裁剪都是那会儿被
      // 继承下来的脏状态，不能信 —— 一律回原样，只保留胶片和调色。
      const staleGeo: boolean = snap.ver === undefined || snap.ver < 3;
      this.quarterTurns = staleGeo ? 0 : snap.q;
      this.flipH = staleGeo ? false : snap.fh;
      this.flipV = staleGeo ? false : snap.fv;
      this.cropAspect = staleGeo ? 0 : snap.ca;
      this.filmStock = snap.f;
      this.filmName = snap.fn;
      this.printStock = snap.p;
      this.printName = snap.pn;
      // 就地写值：换整张数组会让 ForEach 里的行挂在旧对象上（见 KnobRow 的注释）
      for (let i = 0; i < this.knobs.length; i++) {
        const k: KnobCell = this.knobs[i];
        k.value = this.valueByName(snap, k.key, i, k.value);
      }
      this.applyGrade(this.normalizeGrade(snap.g));
      this.curves = this.normalizeCurves(snap.c);
      this.applyEditGrade(snap);
      this.applyBorderSnap(snap);
      this.syncFrame();
      this.log('恢复该照片的设置');
    }
    // 几个"页面级的结论"按刚套上的值重算（段头橙点、「原片」勾、曲线画布）
    this.gradeTouched = this.gradeEdited();
    this.enlargerDirty = this.enlargerMoved();
    this.asShotDirty = this.isAsShot();
    this.drawCurve();
  }

  /**
   * 调色数组补到 25 位。
   *
   * 两种情况：
   *  - 长度已经是 25 —— 原样用。
   *  - 长度是 8 —— 老格式（曝光/对比度/亮度/饱和/高光/阴影/黑场/白场，
   *    全部 -1…1）。按新布局搬到 3…10 位，并把 -1…1 折算成界面刻度
   *    （对比度等 ×100，黑白场 ×50，因为老代码里 blacks 是乘 0.5 用的）。
   *    直接丢掉会白扔用户调好的一整层调色，所以做迁移。
   *  - 其它 —— 对不上就归零。
   */
  private normalizeGrade(src: number[] | undefined): number[] {
    const base: number[] = [1,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      0, 50];
    if (src === undefined) {
      return base;
    }
    if (src.length === base.length) {
      // 色彩平衡四区的「亮度 / 明度」（13 / 16 / 19 / 22）引擎量程是 -1…1。
      // 手机色轮以前没做 ÷100，存下过 ±100 这种值 —— 读回来时收进量程，
      // 否则那张照片打开就是一片过曝 / 死黑。
      const out: number[] = src.slice();
      for (let z = 0; z < 4; z++) {
        const i: number = 13 + z * 3;
        out[i] = Math.max(-1, Math.min(1, out[i]));
      }
      return out;
    }
    if (src.length === 8) {
      const m: number[] = base.slice();
      m[3] = src[0];                                      // 曝光（档，单位不变）
      m[4] = Math.round(src[1] * 100);                    // 对比度
      m[5] = Math.round(src[2] * 100);                    // 亮度
      m[6] = Math.round(src[3] * 100);                    // 饱和
      m[7] = Math.round(src[4] * 100);                    // 高光
      m[8] = Math.round(src[5] * 100);                    // 阴影
      m[9] = Math.max(0, Math.min(50, Math.round(src[6] * 50)));   // 黑场
      m[10] = Math.max(0, Math.min(50, Math.round(src[7] * 50)));  // 白场
      return m;
    }
    return base;
  }

  /** 曲线补成 5 条、每条至少两个点；缺就补恒等。 */
  private normalizeCurves(src: number[][] | undefined): number[][] {
    const out: number[][] = [];
    for (let i = 0; i < 5; i++) {
      const pts: number[] | undefined = (src !== undefined && i < src.length) ? src[i] : undefined;
      out.push((pts !== undefined && pts.length >= 4) ? pts : [0, 0, 1, 1]);
    }
    return out;
  }

  // ---------------------------------------------------------------- 导航

  /**
   * 点导航图就把画布挪到那一点（原版 `NavigatorSection` 的 `pan`）。
   *
   * 原版是把视图切到 `fitZoom × 2` 再把中心挪到点到的 uv；我们的画布只有
   * 「适应 / 100%」两档，所以切 100% 再把滚动条推到让那一点居中。
   *
   * uv 的算法照抄原版：导航图是 `Contain` 进这个框的，先扣掉两侧的
   * letterbox 再归一 —— 直接拿 `px / 框宽` 算，点在留白上就会偏。
   */
  private navGoto(px: number, py: number): void {
    if (this.pixmap === undefined || this.pmW <= 0 || this.pmH <= 0) {
      return;
    }
    if (this.navW <= 0 || this.navH <= 0) {
      return;
    }
    const k: number = Math.min(this.navW / this.pmW, this.navH / this.pmH);
    if (k <= 0) {
      return;
    }
    const ox: number = (this.navW - this.pmW * k) / 2;
    const oy: number = (this.navH - this.pmH * k) / 2;
    const u: number = Math.min(1, Math.max(0, (px - ox) / (this.pmW * k)));
    const v: number = Math.min(1, Math.max(0, (py - oy) / (this.pmH * k)));

    const fullW: number = this.pmW * this.density;
    const fullH: number = this.pmH * this.density;
    const wantX: number = Math.min(Math.max(0, fullW - this.canvasW),
      Math.max(0, u * fullW - this.canvasW / 2));
    const wantY: number = Math.min(Math.max(0, fullH - this.canvasH),
      Math.max(0, v * fullH - this.canvasH / 2));

    this.zoom100 = true;
    // 切到 100% 之后那个 Scroll 才刚变成可滚的，滚动得给布局一帧
    setTimeout(() => {
      this.canvasScroller.scrollTo({
        xOffset: wantX, yOffset: wantY, animation: { duration: 120 }
      });
    }, 40);
  }

  // ---------------------------------------------------------------- 参数

  private dirtyJson(): string {
    const parts: string[] = [];
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (k.value !== this.sent[i]) {
        parts.push(`"${k.key}":${knobWire(k)}`);
        this.sent[i] = k.value;
      }
    }
    return parts.length === 0 ? '' : '{' + parts.join(',') + '}';
  }

  private resetSent(): void {
    this.sent = this.knobs.map((k: KnobCell): number => k.value);
  }

  /**
   * 请求渲染。
   *
   * `edge > 0` 时顺便把预览长边改掉（用于拖动时降分辨率）。
   * 长边是同一次 params 里带下去的，省一次往返。
   */
  private requestRender(tier: string, force: boolean, edge: number): void {
    if (this.renderer === undefined) {
      return;
    }
    // 大图不切档。
    //
    // `preview_long_edge` 一变，引擎就得把**整张原图**重新做一遍抗锯齿降采样
    // （engine.cpp 的 downscale：两个轴向的高斯卷积 + 双线性）。1200×900 的样张
    // 上这一步几乎免费，所以早先"拖动降到 800、松手回到 900"是有赚的；
    // 但 4000×3000 上每次要过 1200 万像素，而省下的渲染时间只有几十毫秒，
    // 一进一出净亏几百毫秒 —— 用户感觉就是"拖一下卡一秒"。
    //
    // 源图超过两倍预览长边时，一律钉在 PREVIEW_EDGE，让降采样只发生一次。
    const big: boolean = Math.max(this.origW, this.origH) > PREVIEW_EDGE * 2;
    const want: number = big && edge > 0 ? PREVIEW_EDGE : edge;
    if (this.inFlight) {
      // 记下这次想要什么，等当前帧回来原样再发一次
      this.pending = true;
      this.pendingTier = tier;
      this.pendingEdge = want;
      this.pendingForce = force;
      return;
    }
    let delta: string = this.dirtyJson();
    if (want > 0 && want !== this.edge) {
      this.edge = want;
      delta = delta.length === 0
        ? `{"preview_long_edge":${want}}`
        : delta.substring(0, delta.length - 1) + `,"preview_long_edge":${want}}`;
    }
    if (delta.length === 0 && !force) {
      return;
    }
    this.inFlight = true;
    this.busy = true;
    if (delta.length > 0) {
      this.renderer.postMessage({ type: 'params', params: delta });
    }
    this.renderer.postMessage({ type: 'render', tier: tier });
  }

  /**
   * 引擎滑杆动了。由 KnobRow 回调进来。
   *
   * 关键是**不重建数组**：`knobs` 里每个 KnobCell 都是 @Observed 对象，
   * 行组件用 @ObjectLink 盯着自己那一个，`k.value = v` 只重画这一行。
   * 以前这里是 `knobs = next`（换整张数组、换掉对象），ForEach 每动一格就把
   * 整行销毁重建，Slider 的拖动状态随之丢失 —— 拖动时只有第一格生效。
   */
  private knobMove(k: KnobCell, v: number, mode: number): void {
    this.pushUndo(k.key);
    k.value = v;
    // 尺寸滑杆就是「边长」那一项：手动拖到 30.2，画幅下拉显示 APS。
    if (k.key === 'film_format_mm') {
      this.syncFrame();
    }
    // 两个只有页面级才知道的结论：放大机动没动过、还停不停在原片上。
    // 只在**翻转**时写 @State —— 每帧都赋值会让整页跟着重绘，拖动就发涩了。
    if (k.group === 2) {
      const moved: boolean = this.enlargerMoved();
      if (moved !== this.enlargerDirty) {
        this.enlargerDirty = moved;
      }
    }
    if (k.key === 'exposure_compensation_ev') {
      const asShot: boolean = this.isAsShot();
      if (asShot !== this.asShotDirty) {
        this.asShotDirty = asShot;
      }
    }
    this.scheduleSave();
    if (mode === SLIDER_END) {
      // 手指抬起：立刻补清晰图，不用再等防抖
      if (this.settleTimer !== -1) {
        clearTimeout(this.settleTimer);
        this.settleTimer = -1;
      }
      this.dragging = false;
      if (k.shootLayer) {
        this.requestRender('live', true, PREVIEW_EDGE);
      }
      return;
    }
    this.dragRender(k.shootLayer);
  }

  /** 调色滑杆（含色彩平衡）动了。写值方式同上，只是走 grade[]。 */
  private gradeMove(index: number, v: number, undoKey: string): void {
    this.pushUndo(undoKey);
    this.setGv(index, v);
    this.gradeTouched = this.gradeEdited();
    this.regrade();
    this.scheduleSave();
  }

  /**
   * 拖动滑杆时的调度。
   *
   * 拍摄层参数每动一次都要重跑整条显影，900 长边要 574 ms —— 拖着走根本跟不上。
   * 所以拖动期间降到 800 长边（约 300 ms），松手 420 ms 后再补一张 900 的。
   * 印相层参数只重印（约 166 ms），不降分辨率，否则反而多付一次切换成本。
   */
  private dragRender(shootLayer: boolean): void {
    if (!shootLayer) {
      this.requestRender('live', false, -1);
      return;
    }
    this.dragging = true;
    if (this.settleTimer !== -1) {
      clearTimeout(this.settleTimer);
    }
    this.settleTimer = setTimeout(() => {
      this.settleTimer = -1;
      this.dragging = false;
      // 松手：补一张清晰的
      this.requestRender('live', true, PREVIEW_EDGE);
    }, SETTLE_MS);
    this.requestRender('live', false, DRAG_EDGE);
  }

  private switchStock(): void {
    if (!this.hasPhoto || this.renderer === undefined) {
      this.meta = '未载入';
      return;
    }
    this.resetSent();
    this.renderer.postMessage({
      type: 'params',
      params: `{"film_stock":"${this.filmStock}","print_stock":"${this.printStock}",` +
        `"scan_film":${this.filmIsPositive(this.filmStock) ? 'true' : 'false'},` +
        this.baseJson() + '}'
    });
    this.captureParams();   // 换卷后立刻同步照片记录，否则导出文件名仍用旧胶片名
    this.scheduleSave();
    this.log(`换卷 ${this.filmName} / ${this.printName}`);
    this.requestRender('live', true, -1);
  }

  // ---------------------------------------------------------------- 导入

  /**
   * 读 EXIF 方向，统一成 1…8 的整数。
   *
   * 坑：鸿蒙 `getImageProperty(ORIENTATION)` 返回的不是数字，而是**语义字符串**
   * （"Top-left" / "Right-top" / "Bottom-right" …）。早先这里拿 `o === '6'` 判断，
   * 于是永远不成立 —— 手机竖拍的照片在画布上就横躺着，看起来"导入后方向不对"。
   * 没有 EXIF、读不到、或值不认识时按 1（正常方向）处理。
   */
  private async readOrientation(source: image.ImageSource): Promise<number> {
    let raw: string = '';
    try {
      raw = await source.getImageProperty(image.PropertyKey.ORIENTATION);
    } catch (e) {
      return 1;
    }
    if (raw === undefined || raw === null || raw.length === 0) {
      return 1;
    }
    // 有的实现直接给数字字符串，有的给名字；两种都认
    const numeric: number = parseInt(raw.trim(), 10);
    if (!Number.isNaN(numeric) && numeric >= 1 && numeric <= 8) {
      return numeric;
    }
    const names: string[] = ['Top-left', 'Top-right', 'Bottom-right', 'Bottom-left',
      'Left-top', 'Right-top', 'Right-bottom', 'Left-bottom'];
    const at: number = names.indexOf(raw.trim());
    return at >= 0 ? at + 1 : 1;
  }

  /** 解码到指定长边，并把 EXIF 方向烘焙进像素（解码器不替你转）。 */
  private async decodeUri(uri: string, maxEdge: number): Promise<image.PixelMap> {
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    const source: image.ImageSource = image.createImageSource(file.fd);
    const info: image.ImageInfo = await source.getImageInfo();
    const o: number = await this.readOrientation(source);

    // 5/6/7/8 是"转过 90°"的，长边落在另一边：先按**转完之后**的尺寸算缩放，
    // 再把 desiredSize 换回旋转前的宽高交给解码器 —— 否则竖拍照片会被按短边缩，
    // 白白丢掉一半分辨率。
    const turned: boolean = o >= 5;
    const orientedLong: number = Math.max(
      turned ? info.size.height : info.size.width,
      turned ? info.size.width : info.size.height);
    const scale: number = orientedLong > maxEdge ? maxEdge / orientedLong : 1;

    const pm: image.PixelMap = await source.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)),
        height: Math.max(1, Math.round(info.size.height * scale))
      },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888
    });
    // 按 EXIF 表还原方向。5 和 7 是"先镜像再转"，顺序不能反。
    await this.applyOrientation(pm, o);
    fileIo.closeSync(file);
    if (maxEdge >= 1000 && o !== 1) {
      this.log(`EXIF 方向 ${o}，已转正`);
    }
    return pm;
  }

  /**
   * 把 EXIF 方向烘焙进像素。
   *
   * 表（与官方 FAQ 一致，rotate 正角 = 顺时针）：
   *  1 Top-left 不动        2 Top-right 水平镜像
   *  3 Bottom-right 180°    4 Bottom-left 垂直镜像
   *  5 Left-top 水平镜像后顺时针 270°
   *  6 Right-top 顺时针 90°
   *  7 Right-bottom 水平镜像后顺时针 90°
   *  8 Left-bottom 顺时针 270°
   */
  private async applyOrientation(pm: image.PixelMap, o: number): Promise<void> {
    if (o === 2) {
      await pm.flip(true, false);
    } else if (o === 3) {
      await pm.rotate(180);
    } else if (o === 4) {
      await pm.flip(false, true);
    } else if (o === 5) {
      await pm.flip(true, false);
      await pm.rotate(270);
    } else if (o === 6) {
      await pm.rotate(90);
    } else if (o === 7) {
      await pm.flip(true, false);
      await pm.rotate(90);
    } else if (o === 8) {
      await pm.rotate(270);
    }
  }

  /**
   * 解码示例色卡。
   *
   * `desiredSize` 不能超过原图尺寸——否则解码器会**上采样**（示例图 1200×900，
   * 早先直接要 4096 宽，等于凭空插值放大 3.4 倍，白占内存还更糊）。
   */
  private async decodeSample(maxEdge: number): Promise<image.PixelMap> {
    const raw: Uint8Array = await this.ctx().resourceManager.getRawFileContent(SAMPLE_FILE);
    const buffer: ArrayBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength);
    const source: image.ImageSource = image.createImageSource(buffer);
    const info: image.ImageInfo = await source.getImageInfo();
    const o: number = await this.readOrientation(source);
    const turned: boolean = o >= 5;
    const orientedLong: number = Math.max(
      turned ? info.size.height : info.size.width,
      turned ? info.size.width : info.size.height);
    const scale: number = orientedLong > maxEdge ? maxEdge / orientedLong : 1;
    const pm: image.PixelMap = await source.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)),
        height: Math.max(1, Math.round(info.size.height * scale))
      },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888
    });
    await this.applyOrientation(pm, o);
    return pm;
  }

  /** 从 uri 取文件名；取不到就用序号。 */
  private nameFromUri(uri: string, index: number): string {
    try {
      const slash: number = uri.lastIndexOf('/');
      const raw: string = slash >= 0 ? uri.substring(slash + 1) : uri;
      const cut: number = raw.indexOf('?');
      const base: string = cut >= 0 ? raw.substring(0, cut) : raw;
      const name: string = decodeURIComponent(base);
      return name.length > 0 ? name : `照片 ${index + 1}`;
    } catch (e) {
      return `照片 ${index + 1}`;
    }
  }

  private knobKeys(): string[] {
    return this.knobs.map((k: KnobCell): string => k.key);
  }

  private knobValues(): number[] {
    return this.knobs.map((k: KnobCell): number => k.value);
  }

  /** 把当前参数写回当前这张照片的记录里（切走之前调用）。 */
  private captureParams(): void {
    if (this.photos.length === 0 || this.activeIndex >= this.photos.length) {
      return;
    }
    const p: Photo = this.photos[this.activeIndex];
    const next: Photo = {
      uri: p.uri, name: p.name, thumb: p.thumb, isSample: p.isSample,
      filmStock: this.filmStock, filmName: this.filmName,
      printStock: this.printStock, printName: this.printName,
      keys: this.knobKeys(), values: this.knobValues()
    };
    const list: Photo[] = this.photos.slice();
    list[this.activeIndex] = next;
    this.photos = list;
  }

  /** 把某张照片的参数套回界面。 */
  private restoreParams(p: Photo): void {
    this.filmStock = p.filmStock;
    this.filmName = p.filmName;
    this.printStock = p.printStock;
    this.printName = p.printName;
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      const idx: number = p.keys.indexOf(k.key);
      if (idx >= 0) {
        k.value = p.values[idx];
      }
    }
    // 换照片会换掉尺寸，画幅名与基准边得跟着重算，否则下拉还停在上一张的画幅。
    this.syncFrame();
    // 每张照片自己的一套值刚被塞进 knobs，段头的「重置」和「原片」勾得重算
    this.enlargerDirty = this.enlargerMoved();
    this.asShotDirty = this.isAsShot();
  }

  /** 打开当前选中的那张（重开会话），参数与材质一起恢复。 */
  /** 缓存键：示例图只有一张，用固定值；真实照片按 uri。 */
  private decodeKey(p: Photo): string {
    return p.isSample ? 'sample' : p.uri;
  }

  /**
   * 解码这张照片，命中缓存就不碰文件。
   *
   * 淘汰时**跳过 `original` 和 `compareBase`** —— 那两个正被画布和分屏对照
   * 引用着，release 掉就是野指针。跳过它们只是少省一次解码，不会出错。
   */
  private async decodeCached(p: Photo): Promise<image.PixelMap> {
    const key: string = this.decodeKey(p);
    const hit: image.PixelMap | undefined = this.decodeCache.get(key);
    if (hit !== undefined) {
      const at: number = this.decodeOrder.indexOf(key);
      if (at >= 0) {
        this.decodeOrder.splice(at, 1);
      }
      this.decodeOrder.push(key);
      return hit;
    }
    const pm: image.PixelMap = p.isSample
      ? await this.decodeSample(4096)
      : await this.decodeUri(p.uri, 4096);
    this.decodeCache.set(key, pm);
    this.decodeOrder.push(key);
    while (this.decodeOrder.length > DECODE_KEEP) {
      const old: string | undefined = this.decodeOrder.shift();
      if (old === undefined) {
        break;
      }
      const gone: image.PixelMap | undefined = this.decodeCache.get(old);
      this.decodeCache.delete(old);
      if (gone !== undefined && gone !== this.original && gone !== this.compareBase) {
        try {
          gone.release();
        } catch (e) {
          // 已被系统回收过，忽略
        }
      }
    }
    return pm;
  }

  /** 照片被移除时把它的解码缓存也丢掉，免得白占几十兆。 */
  private dropDecode(p: Photo): void {
    const key: string = this.decodeKey(p);
    const pm: image.PixelMap | undefined = this.decodeCache.get(key);
    this.decodeCache.delete(key);
    const at: number = this.decodeOrder.indexOf(key);
    if (at >= 0) {
      this.decodeOrder.splice(at, 1);
    }
    if (pm !== undefined && pm !== this.original && pm !== this.compareBase) {
      try {
        pm.release();
      } catch (e) {
        // 同上
      }
    }
  }

  private async openActive(label: string): Promise<void> {
    if (this.photos.length === 0 || this.renderer === undefined ||
      this.activeIndex < 0 || this.activeIndex >= this.photos.length) {
      return;
    }
    const p: Photo = this.photos[this.activeIndex];
    this.restoreParams(p);
    this.restoreSaved(p.uri);
    const t0: number = Date.now();
    const pm: image.PixelMap = await this.decodeCached(p);
    const t1: number = Date.now();
    const info: image.ImageInfo = await pm.getImageInfo();
    const buffer: ArrayBuffer = new ArrayBuffer(pm.getPixelBytesNumber());
    await pm.readPixelsToBuffer(buffer);
    const t2: number = Date.now();
    this.original = pm;
    // 源图尺寸要在算裁切之前就位，否则 cropRect 会退回去用上一张的成片尺寸
    this.origW = info.size.width;
    this.origH = info.size.height;
    // 换了照片，对照用的原图必须重做（几何和尺寸都可能变了）
    this.compareBase = undefined;
    this.compareBuilt = '';
    await this.syncCompareBase();
    this.sourceNote = `${info.size.width}×${info.size.height}`;

    // 一次把材质、预览尺寸和全部参数塞进 open，省掉一串 setParams
    const parts: string[] = [];
    parts.push(`"film_stock":"${p.filmStock}"`);
    parts.push(`"print_stock":"${p.printStock}"`);
    // 正片要按"扫描幻灯片"走，否则会被当成负片再反相一次（见 scan_film 注释）
    parts.push(`"scan_film":${this.filmIsPositive(p.filmStock) ? 'true' : 'false'}`);
    parts.push(this.baseJson());
    parts.push('"output_color_space":"sRGB"');
    parts.push(`"preview_long_edge":${PREVIEW_EDGE}`);
    for (let i = 0; i < this.knobs.length; i++) {
      parts.push(`"${this.knobs[i].key}":${knobWire(this.knobs[i])}`);
    }
    // 几何也一起带上：重新打开这张照片时，裁切/旋转/翻转要跟着回来
    const crop = this.cropRect();
    parts.push(`"geometry_quarter_turns":${this.quarterTurns}`);
    parts.push(`"geometry_flip_h":${this.flipH ? 'true' : 'false'}`);
    parts.push(`"geometry_flip_v":${this.flipV ? 'true' : 'false'}`);
    parts.push(`"geometry_crop_x":${crop[0]},"geometry_crop_y":${crop[1]},` +
      `"geometry_crop_w":${crop[2]},"geometry_crop_h":${crop[3]}`);
    for (let i = 0; i < SWITCHES.length; i++) {
      parts.push(`"${SWITCHES[i].key}":${this.sw[i] ? 'true' : 'false'}`);
    }
    // 亚层颗粒不在这五个开关里（原版它是单独一行），但打开照片必须一起带上，
    // 否则引擎按自己的默认 true 走，用户设过的 false 就丢了。
    parts.push(`"grain_sublayers_active":${this.subLayers ? 'true' : 'false'}`);
    const params: string = '{' + parts.join(',') + '}';

    this.busy = true;
    const w: worker.ThreadWorker = this.renderer as worker.ThreadWorker;
    w.postMessage({
      type: 'open', buffer: buffer, width: info.size.width, height: info.size.height,
      channels: 4, maxEdge: 4096, params: params
    }, [buffer]);
    this.resetSent();
    this.edge = PREVIEW_EDGE;
    // 解码 0ms 说明命中了缓存（第二趟起就该是 0）
    hilog.info(0x0000, 'perf', 'open %{public}s: decode=%{public}dms read=%{public}dms',
      label, t1 - t0, t2 - t1);
    this.log(`${label} ${p.name} ${info.size.width}×${info.size.height}` +
      ` · 解码 ${t1 - t0}ms 拷贝 ${t2 - t1}ms`);
  }

  /** 切到列表里的第 index 张。 */
  private async switchTo(index: number): Promise<void> {
    if (index < 0 || index >= this.photos.length) {
      this.pendingSwitch = -1;
      return;
    }
    // 已经是这张、而且真的在显示它 —— 才算"不用切"。
    //
    // 2026-11-30：重启后图库是恢复出来的，`activeIndex` 指着最新那张但
    // `hasPhoto` 是 false（还没开图）。这时点它必须真的去开，否则
    // 下标相同就被当成"已经在了"，画面一片空。
    if (index === this.activeIndex && this.hasPhoto) {
      this.pendingSwitch = -1;
      return;
    }
    // 引擎还没起来就先等着，起来了再切。
    // 2026-11-30：图库改成一启动就从本地恢复，用户完全可能在引擎就绪前就点
    // 缩略图 —— 原来 `openActive` 见到 `renderer === undefined` 直接静默返回，
    // 表现就是"点了这张，画面还是空的"。
    if (!this.ready || this.renderer === undefined) {
      this.afterReady((): void => { this.switchTo(index); });
      return;
    }
    // 2026-11-23 修：原来忙的时候直接 return，什么也不说 —— 手机图库点了一张，
    // 进的却是上一张的照片页；批量导出时切不过去，下一帧回来导出的就是错的那张。
    // 现在先记下来，等这一帧回来再切。
    if (this.busy) {
      this.pendingSwitch = index;
      return;
    }
    this.pendingSwitch = -1;
    await this.flushSave();
    this.captureParams();
    this.undoStack = [];
    this.redoStack = [];
    this.canUndo = false;
    this.canRedo = false;
    this.activeIndex = index;
    this.loading = true;
    this.histHasData = false;
    this.drawCurve();   // 上一张的直方图还印在曲线画布上，抹掉
    try {
      await this.openActive('切换');
    } catch (e) {
      this.err(e);
      this.busy = false;
    }
  }

  private afterReady(run: () => void): void {
    if (this.ready) {
      run();
      return;
    }
    this.busy = true;
    this.initEngine();
    const timer: number = setInterval(() => {
      if (this.ready) {
        clearInterval(timer);
        run();
      }
    }, 60);
  }

  private pickPhoto(): void {
    this.afterReady((): void => {
      this.doPick();
    });
  }

  /** 多选导入：每张都解一张小缩略图，参数继承当前这套。 */
  private async doPick(): Promise<void> {
    try {
      const pickerView = new photoAccessHelper.PhotoViewPicker();
      const selected = await pickerView.select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 30
      });
      await this.importUris(selected.photoUris);
    } catch (e) {
      this.err(e);
      this.busy = false;
    }
  }

  /**
   * 从文件系统打开（等价原版的「打开文件 / 打开文件夹」）。
   *
   * 相册选择器是系统 UIExtension，某些设备上不给截图、也不便自动化；文件
   * 选择器是常规系统能力，作为第二条路兜底，同时支持拖进来的散图。
   */
  private async pickFile(): Promise<void> {
    try {
      const view = new picker.DocumentViewPicker(this.ctx());
      const uris: string[] = await view.select({
        maxSelectNumber: 30,
        fileSuffixFilters: ['.jpg', '.jpeg', '.png', '.webp', '.bmp', '.tif', '.tiff']
      });
      await this.importUris(uris);
    } catch (e) {
      this.err(e);
      this.busy = false;
    }
  }

  private openMenuItems(): MenuElement[] {
    return [
      { value: '从相册选择…', action: (): void => { this.pickPhoto(); } },
      { value: '从文件选择…', action: (): void => { this.pickFile(); } }
    ];
  }

  /**
   * 手机档顶栏右端的「⋮」。
   *
   * 平板上一排按钮在 400vp 的手机上放不下（十几个控件必然溢出），只能把
   * 非主链路的入口收进来。留在外面的是拍照/出片这条主线：
   * 打开 · 配光 · 配方 · 导出。这里放的都是"偶尔用一次"的。
   *
   * 左栏/右栏在手机上是互斥的：两边加起来 496vp，比屏幕还宽，同时展开画布
   * 会被挤成负数。所以展开一侧时顺手把另一侧收掉。
   */
  private phoneMoreMenu(): MenuElement[] {
    return [
      {
        value: this.view === 'library' ? '切到编辑' : '切到图库',
        action: (): void => { this.view = this.view === 'library' ? 'edit' : 'library'; }
      },
      { value: '撤销', action: (): void => { this.undo(); } },
      { value: '重做', action: (): void => { this.redo(); } },
      {
        value: this.leftShown ? '收起左栏' : '展开左栏',
        action: (): void => { this.leftShown = !this.leftShown; this.rightShown = false; }
      },
      {
        value: this.rightShown ? '收起右栏' : '展开右栏',
        action: (): void => { this.rightShown = !this.rightShown; this.leftShown = false; }
      },
      { value: this.comparing ? '关闭对照' : '分屏对照', action: (): void => { this.toggleCompare(); } },
      { value: this.showOriginal ? '返回成片' : '看原图', action: (): void => { this.toggleOriginal(); } }
    ];
  }

  /**
   * 把一批 uri 解码成照片条目并打开第一张新图。相册、文件、拍照三条路共用。
   *
   * 新照片**只继承胶片和相纸**（相机页胶片条上选的那卷），其余参数一律从
   * 默认值开始（2026-11-23 修）。原来这里把当前界面上那一整套参数拷给新照片，
   * 打开后调色层、效果开关、测光方式也都留着上一张的 —— 调完一张再拍 / 导入
   * 一张，新照片就被调成和上一张一样。
   */
  private importUris(uris: string[]): Promise<void> {
    // 排队：一次导完再导下一次（2026-11-23 修）。连按两下快门时两次导入同时跑，
    // 都从同一份旧列表开始追加，后写的那次把先拍的那张覆盖掉 —— 照片丢了。
    const run: Promise<void> = this.importChain.then((): Promise<void> => this.importUrisNow(uris));
    this.importChain = run.catch((): void => {});
    return run;
  }

  private async importUrisNow(uris: string[]): Promise<void> {
    if (uris.length === 0) {
      this.busy = false;
      return;
    }
    this.busy = true;
    // 先把上一张收好：没写盘的改动立刻写，内存里的照片记录同步一次
    await this.flushSave();
    this.captureParams();
    this.clearHistoryForNewPhoto();
    const list: Photo[] = this.photos.slice();
    const firstNew: number = list.length;
    const ns: string[] = this.newPhotoStock();
    // 相机拍的那张已经直接落在图库目录里了（CameraView.savePhoto），
    // 不能再复制一遍 —— 否则每条都会留一个孤儿文件，还会被启动时的
    // 目录扫描当成第二张照片。
    const libPrefix: string = this.libDir() + '/';
    for (let i = 0; i < uris.length; i++) {
      const uri: string = uris[i];
      try {
        // 先复制进图库目录再解码：相册/文件给的 uri 是临时授权，cacheDir 又会被
        // 系统清 —— 只记原 uri 的话，重启后这张就是打不开的死条目（2026-11-30 修）。
        // 解码用的是复制后的那份，缩略图和实际打开的文件保证是同一张。
        const stored: string = uri.startsWith(libPrefix) ? uri : this.copyIntoLibrary(uri, list.length);
        const path: string = stored.length > 0 ? stored : uri;
        const thumb: image.PixelMap = await this.decodeUri(path, 180);
        list.push({
          uri: path, name: this.nameFromUri(uri, list.length), thumb: thumb, isSample: false,
          filmStock: ns[0], filmName: ns[1],
          printStock: ns[2], printName: ns[3],
          keys: this.knobKeys(), values: this.defaultKnobValues()
        });
      } catch (e) {
        this.log('跳过一张：' + JSON.stringify(e));
      }
    }
    // 一张都没读出来：不能再往下走 —— activeIndex 会指到列表外面，
    // 相机页缩略图和 openActive 都会读到 undefined 直接崩（2026-11-23 修）
    if (list.length === firstNew) {
      this.busy = false;
      this.meta = '这张照片读不出来';
      this.log('导入失败：没有一张能解码');
      return;
    }
    this.photos = list;
    this.log(`导入 ${list.length - firstNew} 张，共 ${list.length} 张`);
    this.activeIndex = firstNew;
    await this.persistLibrary();
    await this.openActive('打开');
  }

  /** 导入排队用的链（见 importUris）。 */
  private importChain: Promise<void> = Promise.resolve();
  /**
   * 引擎正忙时点了别的照片：先记下来，这一帧回来再切（见 switchTo）。-1 = 没有。
   */
  private pendingSwitch: number = -1;

  /** 引擎滑杆的默认值，与 `knobKeys()` 同序。表里没有的那一项保留当前值。 */
  private defaultKnobValues(): number[] {
    const out: number[] = [];
    for (let i = 0; i < this.knobs.length; i++) {
      const d: number | undefined = DEFAULT_KNOB_VALUES.get(this.knobs[i].key);
      out.push(d !== undefined ? d : this.knobs[i].value);
    }
    return out;
  }

  /**
   * 换到一张新照片之前清掉撤销栈。
   *
   * 不清的话，在新照片上点撤销会把上一张的快照（连胶片带调色）套到新照片上 ——
   * 又一条"新照片变成上一张的样子"的路。切照片（switchTo）一直是这么清的。
   */
  private clearHistoryForNewPhoto(): void {
    this.undoStack = [];
    this.redoStack = [];
    this.canUndo = false;
    this.canRedo = false;
    this.histHasData = false;
  }

  /**
   * 还没写盘的改动立刻写掉。
   *
   * 存盘有 800 ms 防抖，键是「当前照片」。在这 800 ms 里换了照片，定时器到点时
   * 存的就是新照片、键也是新照片 —— 上一张最后那几下改动就丢了。
   */
  private async flushSave(): Promise<void> {
    if (this.saveTimer === -1) {
      return;
    }
    clearTimeout(this.saveTimer);
    this.saveTimer = -1;
    await this.saveSettings();
  }

  private openSample(): void {
    this.afterReady((): void => {
      this.doOpenSample();
    });
  }

  /** 示例图也作为一张"照片"进列表，这样列表和切换逻辑只有一条路。 */
  private async doOpenSample(): Promise<void> {
    try {
      await this.flushSave();
      this.captureParams();
      this.clearHistoryForNewPhoto();
      const thumb: image.PixelMap = await this.decodeSample(180);
      const list: Photo[] = this.photos.slice();
      const ns: string[] = this.newPhotoStock();
      list.push({
        uri: '', name: '示例色卡', thumb: thumb, isSample: true,
        filmStock: ns[0], filmName: ns[1],
        printStock: ns[2], printName: ns[3],
        keys: this.knobKeys(), values: this.defaultKnobValues()
      });
      this.photos = list;
      this.activeIndex = list.length - 1;
      this.busy = true;
      await this.openActive('示例');
    } catch (e) {
      this.err(e);
      this.busy = false;
    }
  }

  // ---------------------------------------------------------------- 配方

  private async loadPresets(): Promise<void> {
    try {
      this.store = await preferences.getPreferences(this.ctx(), 'silver');
      const raw: string = await this.store.get('presets', '[]') as string;
      this.presets = JSON.parse(raw) as Preset[];
      const saved: string = await this.store.get('photoSettings', '{}') as string;
      const obj = JSON.parse(saved) as Record<string, string>;
      Object.keys(obj).forEach((k: string) => {
        this.settingsMap.set(k, obj[k]);
      });
      this.log(`已载入 ${this.settingsMap.size} 张照片的设置`);
      const cam: string = await this.store.get('camFilm', '') as string;
      if (cam.length > 0) {
        const c = JSON.parse(cam) as Record<string, string>;
        const cf: string | undefined = c['f'];
        if (cf !== undefined && cf.length > 0) {
          const cfn: string | undefined = c['fn'];
          const cp: string | undefined = c['p'];
          const cpn: string | undefined = c['pn'];
          this.camFilm = cf;
          this.camFilmName = cfn !== undefined ? cfn : cf;
          this.camPrint = cp !== undefined ? cp : this.camPrint;
          this.camPrintName = cpn !== undefined ? cpn : this.camPrintName;
        }
      }
      if (this.presets.length > 0) {
        this.log(`已载入 ${this.presets.length} 个配方`);
      }
    } catch (e) {
      this.log('读取配方失败：' + JSON.stringify(e));
    }
  }

  // ------------------------------------------------------------ 图库持久化

  /**
   * 图库目录：`filesDir/library`，随应用数据一起留存，卸载才没。
   *
   * 2026-11-30 修：原来拍照落的是 `cacheDir`（见 CameraView.savePhoto），
   * 那个目录系统随时可以清，而且里面本来就不该放用户的东西 —— 重启一次
   * 相册就空了。现在统一落到这儿，文件名当索引。
   */
  private libDir(): string {
    const dir: string = this.ctx().filesDir + '/' + LIBRARY_DIRNAME;
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir);
    }
    return dir;
  }

  /**
   * 把一张照片复制进图库目录，返回新路径；失败返回空串。
   *
   * 导入的两条路（相册、文件）给的是 uri，那种读权限是**临时**的 ——
   * 应用一退就失效，下次打开同一个 uri 会直接 open 失败。所以一律复制一份
   * 进自己沙箱，而不是只记下 uri。
   */
  private copyIntoLibrary(src: string, slot: number): string {
    try {
      const dir: string = this.libDir();
      const lower: string = src.toLowerCase();
      const ext: string = lower.endsWith('.png') ? 'png'
        : (lower.endsWith('.heic') || lower.endsWith('.heif') ? 'heic' : 'jpg');
      const stamp: string = `${Date.now()}`;
      let dst: string = `${dir}/lib_${stamp}_${slot}.${ext}`;
      for (let n = 2; n < 999 && fileIo.accessSync(dst); n++) {
        dst = `${dir}/lib_${stamp}_${slot}-${n}.${ext}`;
      }
      // 走 fd 而不是直接 copyFileSync(uri, dst)：相册/文件给的是
      // `file://media/...` 这种 uri，能 openSync 打开，但不保证被 copyFileSync
      // 当路径认（decodeUri 本来也是 openSync 的，这条路验证过）。
      const src_file: fileIo.File = fileIo.openSync(src, fileIo.OpenMode.READ_ONLY);
      try {
        fileIo.copyFileSync(src_file.fd, dst);
      } finally {
        fileIo.closeSync(src_file);
      }
      return dst;
    } catch (e) {
      this.log('照片入库失败：' + JSON.stringify(e));
      return '';
    }
  }

  /** 把内存里这份图库写成索引。示例色卡不写（它不是文件）。 */
  private async persistLibrary(): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    const dir: string = this.libDir() + '/';
    const arr: LibraryEntry[] = [];
    for (let i = 0; i < this.photos.length; i++) {
      const p: Photo = this.photos[i];
      if (p.isSample || p.uri.length === 0) {
        continue;
      }
      // 不在图库目录里的（例如复制失败、退回用原 uri 的那张）不记 ——
      // 记了下次启动也是打不开的死条目。
      if (!p.uri.startsWith(dir)) {
        continue;
      }
      arr.push({
        file: p.uri.substring(dir.length), name: p.name,
        filmStock: p.filmStock, filmName: p.filmName,
        printStock: p.printStock, printName: p.printName
      });
    }
    try {
      await this.store.put(LIBRARY_KEY, JSON.stringify(arr));
      await this.store.flush();
    } catch (e) {
      this.log('图库索引保存失败');
    }
  }

  /** 目录里有哪些照片文件（索引丢了时的兜底）。按文件名排序，时间戳在名字里。 */
  private scanLibraryDir(): string[] {
    try {
      const names: string[] = fileIo.listFileSync(this.libDir());
      const out: string[] = [];
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i].toLowerCase();
        if (n.endsWith('.jpg') || n.endsWith('.jpeg') || n.endsWith('.png') || n.endsWith('.heic')) {
          out.push(names[i]);
        }
      }
      out.sort();
      return out;
    } catch (e) {
      return [];
    }
  }

  /**
   * 启动时按索引把图库恢复出来。
   *
   * 只解缩略图，**不往引擎里打开**：开图要读整张、跑一次降采样，启动时做
   * 这个会让第一帧白屏；用户点哪张，现有的 `switchTo` 再去开。
   */
  private async loadLibrary(): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    let entries: LibraryEntry[] = [];
    try {
      const raw: string = await this.store.get(LIBRARY_KEY, '[]') as string;
      entries = JSON.parse(raw) as LibraryEntry[];
    } catch (e) {
      this.log('图库索引读取失败，改扫目录');
    }
    // 索引为空（老版本装过来的、或者索引写坏了）就扫目录，至少把文件捞回来
    if (entries.length === 0) {
      const names: string[] = this.scanLibraryDir();
      const ns: string[] = this.newPhotoStock();
      for (let i = 0; i < names.length; i++) {
        entries.push({
          file: names[i], name: this.nameFromUri(names[i], i),
          filmStock: ns[0], filmName: ns[1], printStock: ns[2], printName: ns[3]
        });
      }
      if (entries.length > 0) {
        this.log(`图库索引缺失，扫目录找回 ${entries.length} 个文件`);
      }
    }
    const dir: string = this.libDir();
    const list: Photo[] = [];
    let missing: number = 0;
    for (let i = 0; i < entries.length; i++) {
      const e: LibraryEntry = entries[i];
      const path: string = `${dir}/${e.file}`;
      if (!fileIo.accessSync(path)) {
        missing++;
        continue;
      }
      try {
        const thumb: image.PixelMap = await this.decodeUri(path, 180);
        list.push({
          uri: path, name: e.name, thumb: thumb, isSample: false,
          filmStock: e.filmStock, filmName: e.filmName,
          printStock: e.printStock, printName: e.printName,
          keys: this.knobKeys(), values: this.defaultKnobValues()
        });
      } catch (err) {
        missing++;
      }
    }
    if (list.length > 0) {
      this.photos = list;
      // 指向最新的一张，取景器左下角那颗缩略图才有东西显示
      this.activeIndex = list.length - 1;
      this.log(`图库恢复 ${list.length} 张` + (missing > 0 ? `（${missing} 张文件已不在）` : ''));
    } else if (missing > 0) {
      this.log(`图库 ${missing} 个文件都打不开了`);
    }
  }

  private async savePreset(): Promise<void> {
    const keys: string[] = [];
    const values: number[] = [];
    for (let i = 0; i < this.knobs.length; i++) {
      keys.push(this.knobs[i].key);
      values.push(this.knobs[i].value);
    }
    let name: string = `${this.filmName} · ${this.printName}`;
    if (name.length > 26) {
      name = name.substring(0, 26) + '…';
    }
    const base: string = name;
    let n: number = 2;
    while (this.presets.some((p: Preset): boolean => p.name === name)) {
      name = `${base} (${n})`;
      n++;
    }
    const preset: Preset = {
      name: name, film: this.filmStock, filmName: this.filmName,
      print: this.printStock, printName: this.printName, keys: keys, values: values
    };
    this.presets = this.presets.concat([preset]);
    try {
      if (this.store !== undefined) {
        await this.store.put('presets', JSON.stringify(this.presets));
        await this.store.flush();
      }
      this.meta = '已存为配方';
      this.log('配方已保存：' + name);
    } catch (e) {
      this.err(e);
    }
  }

  private applyPreset(preset: Preset): void {
    this.pushUndo('preset');
    // 手机配方条靠它高亮当前选中的那一条（平板那边没有这个概念）
    this.activePresetIndex = this.presets.indexOf(preset);
    this.filmStock = preset.film;
    this.filmName = preset.filmName;
    this.printStock = preset.print;
    this.printName = preset.printName;
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      const idx: number = preset.keys.indexOf(k.key);
      if (idx >= 0) {
        k.value = preset.values[idx];
      }
    }
    this.captureParams();   // 配方里也带胶片/相纸，同步给照片记录
    this.meta = '已应用配方';
    this.log('应用配方：' + preset.name);
    if (this.hasPhoto && this.renderer !== undefined) {
      this.renderer.postMessage({
        type: 'params',
        params: `{"film_stock":"${this.filmStock}","print_stock":"${this.printStock}",` +
        `"scan_film":${this.filmIsPositive(this.filmStock) ? 'true' : 'false'},` +
        this.baseJson() + '}'
      });
      const parts: string[] = [];
      for (let i = 0; i < this.knobs.length; i++) {
        parts.push(`"${this.knobs[i].key}":${knobWire(this.knobs[i])}`);
      }
      this.renderer.postMessage({ type: 'params', params: '{' + parts.join(',') + '}' });
      this.resetSent();
      this.requestRender('live', true, -1);
    }
  }

  private presetMenuItems(): MenuElement[] {
    const items: MenuElement[] = [
      { value: '保存当前配方', action: (): void => { this.savePreset(); } }
    ];
    for (let i = 0; i < this.presets.length; i++) {
      const preset: Preset = this.presets[i];
      items.push({ value: preset.name, action: (): void => { this.applyPreset(preset); } });
    }
    return items;
  }

  // ---------------------------------------------------------------- 导出

  private startExport(recipe: Recipe): void {
    if (!this.hasPhoto || this.exporting || this.renderer === undefined) {
      return;
    }
    // 不在批量队列里 = 单张导出，自己就是一次任务
    if (this.batchList.length === 0) {
      this.exportBatchPaths = [];
    }
    this.pendingRecipe = recipe;
    this.pendingFormat = recipe.format;
    this.exporting = true;
    this.busy = true;
    const t0: number = Date.now();
    this.meta = '全尺寸渲染 0 s';
    this.progressTimer = setInterval((): void => {
      this.meta = `全尺寸渲染 ${((Date.now() - t0) / 1000).toFixed(0)} s`;
    }, 500);
    this.renderer.postMessage({ type: 'export', format: recipe.format });
  }

  /** 文件名主干：按方案的片段顺序拼，空片段跳过，非法字符换掉。 */
  private stemFor(r: Recipe, p: Photo, date: Date): string {
    const base: string = p.name.replace(/\.[^.]+$/, '');
    const pad = (n: number): string => (n < 10 ? '0' + n : `${n}`);
    const parts: string[] = [];
    for (let i = 0; i < r.tokens.length; i++) {
      const t: string = r.tokens[i];
      if (t === 'name') {
        parts.push(base);
      } else if (t === 'film') {
        parts.push(stockToken(p.filmName));
      } else if (t === 'print') {
        parts.push(stockToken(p.printName));
      } else if (t === 'date') {
        parts.push(`${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`);
      }
    }
    const kept: string[] = parts.filter((s: string): boolean => s.length > 0);
    const joined: string = kept.length > 0 ? kept.join(r.separator) : base;
    return joined.replace(/[/\\:*?"<>|]/g, '-');
  }

  /** 导出页里那行「示例文件名」。 */
  private recipeSample(): string {
    if (this.recipes.length === 0 || this.photos.length === 0) {
      return '—';
    }
    const r: Recipe = this.recipes[Math.min(this.recipeIdx, this.recipes.length - 1)];
    const p: Photo = this.photos[Math.min(this.activeIndex, this.photos.length - 1)];
    const ext: string = r.format === 'image/png' ? 'png' : 'jpg';
    return `${this.stemFor(r, p, new Date())}.${ext}`;
  }

  private async finishExport(msg: Record<string, Object>, format: string): Promise<void> {
    const recipe: Recipe | undefined = this.pendingRecipe;
    try {
      const data = msg.data as ArrayBuffer;
      const w: number = msg.width as number;
      const h: number = msg.height as number;
      spk.applyGrading(data, w, h, this.wireGrade());   // 导出与预览用同一套调色
      let pm: image.PixelMap = await image.createPixelMap(data, {
        size: { width: w, height: h },
        pixelFormat: image.PixelMapFormat.BGRA_8888,
        alphaType: image.AlphaType.OPAQUE,
        editable: true
      });
      // 长边：先按比例缩照片，再画相框（2026-11-23 改顺序）。
      // 相框尺寸和照片成正比，所以按「照片 + 相框」的外框算缩放比，缩完再套框，
      // 成品长边仍是方案里写的那个数。原来是全尺寸先画框（离屏画布按全尺寸开，
      // 2400 万像素要多吃一百多 MB），再对画布出来的图做 scale。
      let pw: number = w;
      let ph: number = h;
      if (recipe !== undefined && recipe.longEdge > 0) {
        const og: BorderGeom = borderGeom(w, h, this.borderSpec());
        const outer: number = Math.max(og.W, og.H);
        if (outer > recipe.longEdge) {
          const k: number = recipe.longEdge / outer;
          await pm.scale(k, k);
          const si: image.ImageInfo = await pm.getImageInfo();
          pw = si.size.width;
          ph = si.size.height;
        }
      }
      pm = await this.borderForExport(pm, pw, ph);

      // 旋转/翻转/裁剪**不要在这里再补一次**。
      // 引擎渲染时已经按 geometry_* 做过一遍（full 档出的是已经摆正、已经裁好的像素），
      // 这里再 rotate/flip/crop 就是做两遍：转 90° 会变成 180°，裁切也会被再裁一刀。
      // 之前导出方向和预览对不上，就是这么来的。
      // （长边缩放已经挪到上面、套相框之前做了）

      const outInfo: image.ImageInfo = await pm.getImageInfo();
      const packer: image.ImagePacker = image.createImagePacker();
      const opts: image.PackingOption = {
        format: format,
        quality: recipe !== undefined && format === 'image/jpeg' ? recipe.quality : 100
      };
      const encoded: ArrayBuffer = await packer.packToData(pm, opts);
      packer.release();

      const dir: string = this.ctx().filesDir + '/exports';
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir);
      }
      const ext: string = format === 'image/png' ? 'png' : 'jpg';
      const active: Photo | undefined = this.photos.length > 0 && this.activeIndex < this.photos.length
        ? this.photos[this.activeIndex] : undefined;
      const stem: string = recipe !== undefined && active !== undefined
        ? this.stemFor(recipe, active, new Date())
        : `silver-${Date.now()}`;
      // 重名就加编号，和桌面版的 addSuffix 一致
      let path: string = `${dir}/${stem}.${ext}`;
      for (let n = 2; n < 9999 && fileIo.accessSync(path); n++) {
        path = `${dir}/${stem}-${n}.${ext}`;
      }
      const file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, encoded);
      fileIo.closeSync(file);

      this.exportedPath = path;
      this.exportedExt = ext;
      this.exportBatchPaths = this.exportBatchPaths.concat([path]);
      const mb: number = encoded.byteLength / 1048576;
      this.exportNote = `${outInfo.size.width}×${outInfo.size.height} · ${mb.toFixed(1)} MB`;

      // 回读校验：写出的文件再解一次，均值应与引擎自己算的对得上
      const check = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      const verifySource: image.ImageSource = image.createImageSource(check.fd);
      const vPm: image.PixelMap = await verifySource.createPixelMap({
        desiredSize: { width: 64, height: 48 },
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888
      });
      const vBuf: ArrayBuffer = new ArrayBuffer(vPm.getPixelBytesNumber());
      await vPm.readPixelsToBuffer(vBuf);
      const bytes: Uint8Array = new Uint8Array(vBuf);
      let sum: number = 0;
      let count: number = 0;
      for (let i = 0; i + 3 < bytes.length; i += 4) {
        sum += bytes[i] + bytes[i + 1] + bytes[i + 2];
        count += 3;
      }
      fileIo.closeSync(check);
      const mean: number = count > 0 ? sum / count : 0;

      let engineMean: number = -1;
      const statsText: string = (msg.stats as string) ?? '';
      const at: number = statsText.indexOf('"mean":');
      if (at >= 0) {
        engineMean = parseFloat(statsText.substring(at + 7));
      }
      this.meta = `已导出 ${mb.toFixed(1)} MB · 均值 ${engineMean.toFixed(1)}→${mean.toFixed(1)}`;
      this.log(`导出 ${path}`);
      const line: string = `${stem}.${ext} · ${outInfo.size.width}×${outInfo.size.height} · ${mb.toFixed(2)} MB`;
      const logNext: string[] = this.exportLog.slice();
      logNext.push(line);
      this.exportLog = logNext;
    } catch (e) {
      this.err(e);
      const logNext: string[] = this.exportLog.slice();
      logNext.push('失败：' + (e as BusinessError).message);
      this.exportLog = logNext;
    } finally {
      this.pendingRecipe = undefined;
      this.advanceBatch();
    }
  }

  // ---------------------------------------------------------------- 批量导出

  /** 开始批量：队列是胶片条里的全部照片。 */
  private startBatch(): void {
    const all: number[] = [];
    for (let i = 0; i < this.photos.length; i++) {
      all.push(i);
    }
    this.startBatchFrom(all);
  }

  /**
   * 按给定队列批量导出。
   *
   * 队列里存的是 `photos` 的下标。原来 `startBatch()` 里写死了"全部"，
   * 图库里勾几张导几张就得把它拆开。
   */
  private startBatchFrom(queue: number[]): void {
    // 队列还在跑（两张之间 exporting 会短暂为 false）也不能再开一批 ——
    // 原来平板「导出全部」在导出中还能点，点了就从头再来，队列整个乱掉
    if (queue.length === 0 || this.photos.length === 0 || this.exporting || this.batchList.length > 0) {
      return;
    }
    // 越界保护：选择期间照片列表理论上不会变，但下标是最脆的东西，
    // 真越界了宁可这张不导，也别让整个队列卡在中间。
    const safe: number[] = [];
    for (let i = 0; i < queue.length; i++) {
      if (queue[i] >= 0 && queue[i] < this.photos.length) {
        safe.push(queue[i]);
      }
    }
    if (safe.length === 0) {
      return;
    }
    this.exportLog = [];
    this.exportBatchPaths = [];
    this.batchList = safe;
    this.batchAt = 0;
    this.exportProgress = `0 / ${safe.length}`;
    this.gotoBatchFrame();
  }

  /** 切到队列当前这张，并标记"等一帧回来就导出"。 */
  private gotoBatchFrame(): void {
    if (this.batchAt >= this.batchList.length) {
      this.finishBatch();
      return;
    }
    const target: number = this.batchList[this.batchAt];
    this.exportProgress = `${this.batchAt} / ${this.batchList.length}`;
    if (target === this.activeIndex && this.hasPhoto) {
      // 已经在看的这张：不用重开，直接导
      this.batchAwaitFrame = false;
      this.exportCurrent();
    } else {
      this.batchAwaitFrame = true;
      this.pendingSwitch = -1;
      this.switchTo(target);
    }
  }

  /** 导当前这张，用面板上选中的方案。 */
  private exportCurrent(): void {
    if (this.recipes.length === 0) {
      return;
    }
    const r: Recipe = this.recipes[Math.min(this.recipeIdx, this.recipes.length - 1)];
    this.startExport(r);
  }

  /** 一张写完：记一笔，走到队列下一张。 */
  private advanceBatch(): void {
    if (this.batchAwaitFrame) {
      this.batchAwaitFrame = false;
    }
    if (this.batchList.length === 0) {
      return;
    }
    this.batchAt++;
    if (this.batchAt >= this.batchList.length) {
      this.finishBatch();
    } else {
      this.gotoBatchFrame();
    }
  }

  private finishBatch(): void {
    const total: number = this.batchList.length;
    this.exportProgress = `${total} / ${total}`;
    this.batchList = [];
    this.batchAt = 0;
    this.batchAwaitFrame = false;
    this.meta = `批量导出完成 ${total} 张`;
    this.log(`批量导出 ${total} 张`);
  }

  /** 手机图库导出完成后那句话：成功几张、失败几张、存没存进相册。 */
  private exportBannerText(): string {
    const ok: number = this.exportBatchPaths.length;
    const failed: number = Math.max(0, this.exportTotal() - ok);
    if (ok === 0) {
      return '导出失败，没有生成文件';
    }
    const tail: string = failed > 0 ? `（${failed} 张失败）` : '';
    if (this.unsavedExports().length === 0) {
      return `已存入相册 ${ok} 张${tail}`;
    }
    return `已导出 ${ok} 张${tail}，还没存进相册`;
  }

  /** 这次导出里还没存进相册的文件。 */
  private unsavedExports(): string[] {
    return this.exportBatchPaths.filter((x: string): boolean => this.savedPaths.indexOf(x) < 0);
  }

  /**
   * 存相册：必须由 SaveButton 点击触发（安全控件给临时授权，API 20 起是 1 分钟）。
   *
   * 把这次导出的**全部**文件一张张写进系统相册（原来只写最后一张）。已经存过的跳过；
   * 某一张失败不影响其余的，最后报一句"存了几张、失败几张"。
   */
  private async saveToGallery(): Promise<void> {
    const todo: string[] = this.unsavedExports();
    if (todo.length === 0 || this.savingGallery) {
      if (this.exportBatchPaths.length > 0) {
        this.meta = '这次导出的照片已经都在相册里了';
      }
      return;
    }
    this.savingGallery = true;
    let ok: number = 0;
    let fail: number = 0;
    const done: string[] = this.savedPaths.slice();
    try {
      const context = this.ctx();
      const helper = photoAccessHelper.getPhotoAccessHelper(context);
      for (let i = 0; i < todo.length; i++) {
        try {
          const request = photoAccessHelper.MediaAssetChangeRequest.createImageAssetRequest(
            context, 'file://' + todo[i]);
          await helper.applyChanges(request);
          done.push(todo[i]);
          ok++;
        } catch (e) {
          fail++;
          this.log(`存相册失败：${todo[i]} ${JSON.stringify(e)}`);
        }
      }
    } catch (e) {
      this.err(e);
    }
    this.savedPaths = done;
    this.savingGallery = false;
    this.meta = fail > 0 ? `已存入相册 ${ok} 张，${fail} 张失败` : `已存入相册 ${ok} 张`;
    this.log(this.meta);
    // 手机图库的提示条：全部存完后 3 秒收起
    if (this.isPhone() && this.unsavedExports().length === 0) {
      const seen: string = this.exportProgress;
      setTimeout(() => {
        if (this.exportProgress === seen && this.unsavedExports().length === 0) {
          this.exportProgress = '';
        }
      }, 3000);
    }
  }

  /** 路径里的文件名（另存为时沿用导出方案拼好的名字）。 */
  private baseName(path: string): string {
    const at: number = path.lastIndexOf('/');
    return at >= 0 ? path.substring(at + 1) : path;
  }

  /**
   * 另存为：把这次导出的全部文件存到用户选的位置。
   *
   * 文件名沿用导出时按方案拼好的名字（原来是 `silver-时间戳`，和导出方案对不上）。
   * 系统保存面板一次可以给多个文件名，返回同样多个位置。
   */
  private async saveAs(): Promise<void> {
    const files: string[] = this.exportBatchPaths.length > 0
      ? this.exportBatchPaths.slice()
      : (this.exportedPath.length > 0 ? [this.exportedPath] : []);
    if (files.length === 0) {
      return;
    }
    try {
      const names: string[] = files.map((f: string): string => this.baseName(f));
      const view = new picker.DocumentViewPicker(this.ctx());
      const uris: string[] = await view.save({ newFileNames: names });
      if (uris.length === 0) {
        return;
      }
      const n: number = Math.min(uris.length, files.length);
      for (let i = 0; i < n; i++) {
        const src = fileIo.openSync(files[i], fileIo.OpenMode.READ_ONLY);
        const dst = fileIo.openSync(uris[i], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        fileIo.copyFileSync(src.fd, dst.fd);
        fileIo.closeSync(src);
        fileIo.closeSync(dst);
      }
      this.meta = n > 1 ? `已另存 ${n} 张` : '已另存为';
      this.log(`另存为 ${n} 张：${uris[0]}${n > 1 ? ' …' : ''}`);
    } catch (e) {
      this.err(e);
    }
  }

  private exportMenuItems(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < this.recipes.length; i++) {
      const r: Recipe = this.recipes[i];
      items.push({
        value: `用「${r.name}」导出`,
        action: (): void => {
          this.recipeIdx = i;
          this.startExport(r);
        }
      });
    }
    return items;
  }

  // ---------------------------------------------------------------- 设置剪贴板

  /** 复制当前这套设置到剪贴板。 */
  private copySettings(): void {
    this.clipValues = this.knobValues();
    this.clipFilm = this.filmStock;
    this.clipPrint = this.printStock;
    this.clipSource = this.filmName;
    this.log(`已复制设置（${this.clipGroups.length} 组）`);
  }

  /** 这次要套用哪些参数名。没勾任何组时按"全选"处理。 */
  private clipTargetKeys(): string[] {
    if (this.clipGroups.length === 0) {
      return this.knobKeys();
    }
    const keys: string[] = [];
    for (let i = 0; i < CLIP_GROUPS.length; i++) {
      if (this.clipGroups.indexOf(CLIP_GROUPS[i]) < 0) {
        continue;
      }
      const sub: string[] = CLIP_KEYS[i];
      for (let j = 0; j < sub.length; j++) {
        if (keys.indexOf(sub[j]) < 0) {
          keys.push(sub[j]);
        }
      }
    }
    return keys;
  }

  /** 粘贴到当前照片；syncAll=true 时粘贴到列表里所有照片。 */
  private pasteSettings(syncAll: boolean): void {
    if (this.clipValues.length === 0 || this.photos.length === 0) {
      return;
    }
    this.pushUndo('paste');
    const keys: string[] = this.clipTargetKeys();
    const withStock: boolean = this.clipGroups.indexOf('胶片&相纸') >= 0 || this.clipGroups.length === 0;

    // 把剪贴板里的值按参数名映射成一张表
    const srcKeys: string[] = this.knobKeys();
    const map: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < srcKeys.length; i++) {
      if (i < this.clipValues.length) {
        map.set(srcKeys[i], this.clipValues[i]);
      }
    }

    const list: Photo[] = this.photos.slice();
    let touched: number = 0;
    for (let i = 0; i < list.length; i++) {
      if (!syncAll && i !== this.activeIndex) {
        continue;
      }
      const p: Photo = list[i];
      const values: number[] = [];
      for (let k = 0; k < this.knobs.length; k++) {
        const key: string = this.knobs[k].key;
        const at: number = p.keys.indexOf(key);
        const cur: number = at >= 0 ? p.values[at] : this.knobs[k].value;
        const incoming: number | undefined = map.get(key);
        values.push(keys.indexOf(key) >= 0 && incoming !== undefined ? incoming : cur);
      }
      list[i] = {
        uri: p.uri, name: p.name, thumb: p.thumb, isSample: p.isSample,
        filmStock: withStock && this.clipFilm.length > 0 ? this.clipFilm : p.filmStock,
        filmName: withStock && this.clipFilm.length > 0 ? this.clipFilm : p.filmName,
        printStock: withStock && this.clipPrint.length > 0 ? this.clipPrint : p.printStock,
        printName: withStock && this.clipPrint.length > 0 ? this.clipPrint : p.printName,
        keys: this.knobKeys(),
        values: values
      };
      touched++;
    }
    this.photos = list;
    this.log(syncAll ? `同步到 ${touched} 张` : `粘贴到当前`);

    // 当前这张要立刻生效
    const active: Photo = this.photos[this.activeIndex];
    this.restoreParams(active);
    if (this.renderer !== undefined) {
      this.renderer.postMessage({
        type: 'params',
        params: `{"film_stock":"${active.filmStock}","print_stock":"${active.printStock}",` +
          `"scan_film":${this.filmIsPositive(active.filmStock) ? 'true' : 'false'},` +
          this.baseJson() + '}'
      });
      const parts: string[] = [];
      for (let i = 0; i < this.knobs.length; i++) {
        parts.push(`"${this.knobs[i].key}":${knobWire(this.knobs[i])}`);
      }
      this.renderer.postMessage({ type: 'params', params: '{' + parts.join(',') + '}' });
      this.resetSent();
      this.requestRender('live', true, -1);
    }
  }

  // ---------------------------------------------------------------- 视图

  @Builder
  headLeft(i: number) {
    Row() {
      Text(this.lOpen[i] ? '▾' : '▸').fontSize(8).fontColor(T.dim).width(10)
      Text(LEFT_SECTIONS[i])
        .fontSize(12)
        .fontColor(LEFT_DISABLED[i] ? T.dim : T.text)
        .opacity(LEFT_DISABLED[i] ? T.disabled : 1)
        .layoutWeight(1)
      // 「放大机」段头的重置 —— 原版 `EnlargerGroup` 标题右边那颗 ↺。
      //
      // 一根都没动过的时候它是暗的、按不动（原版 `rowEnabled(... && moved)`）。
      //
      // 这里必须把 `enlargerDirty` 放进 ForEach 的**数据源**、而不是只放进 key：
      // 外层 `headLeft(i)` 带按值参数，i 永远是 7，@Builder 不会因为里面读到的
      // this 状态变了而重跑 —— 只换 key 是等不到 diff 的。数据源从 [false]
      // 变成 [true]，ForEach 才会真的重建这颗按钮。
      if (i === 7 && !LEFT_DISABLED[i]) {
        ForEach([this.enlargerDirty], (dirty: boolean) => {
          Text('重置')
            .fontSize(8.5)
            .fontColor(dirty ? T.accent : T.dim)
            .opacity(dirty ? 1 : T.disabled)
            .padding({ left: 6, right: 6 })
            .onClick(() => { this.resetEnlarger(); })
        }, (dirty: boolean) => `enl-reset-${dirty}`)
      }
    }
    .width('100%')
    .height(26)
    .padding({ left: 8, right: 8 })
    .onClick(() => {
      const n: boolean[] = this.lOpen.slice();
      n[i] = !n[i];
      this.lOpen = n;
    })
  }

  @Builder
  headRight(i: number) {
    Row() {
      Text(this.rOpen[i] ? '▾' : '▸').fontSize(8).fontColor(T.dim).width(10)
      Text(RIGHT_SECTIONS[i])
        .fontSize(10.5)
        .fontColor(RIGHT_DISABLED[i] ? T.dim : T.text)
        .opacity(RIGHT_DISABLED[i] ? T.disabled : 1)
      // 标题右侧的灰字：桌面版 `Section` 的 `trailing`。宽容度报「胶片 · 相纸」，
      // 白平衡声明自己的作用范围（"对印相扫描结果进行调整"）。
      if (this.trailingText(i).length > 0) {
        Text(this.trailingText(i))
          .fontSize(8)
          .fontColor(T.dim)
          // 不要再乘 RIGHT_DISABLED 的 0.38：置灰区块的底色本来就暗，
          // 两层透明度叠上去这行就彻底看不见了（宽容度正是置灰的那一段）。
          .opacity(0.8)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .textAlign(TextAlign.End)
          .margin({ left: 6, right: 2 })
      } else {
        Blank()
      }
      // 原版每个分组标题右边都有个「重置」；置灰的区块不给。
      // 手机上「相机」(1) 和「白平衡」(4) 也不给（2026-11-22 按用户要求去掉）；
      // 平板右栏照旧。
      if (!RIGHT_DISABLED[i] && i !== 0 && i !== 3 &&
        !(this.isPhone() && (i === 1 || i === 4))) {
        Text('重置')
          .fontSize(8.5)
          .fontColor(T.dim)
          .padding({ left: 6, right: 4 })
          .onClick(() => { this.resetSection(i); })
      }
      // 「⋯」：桌面版 `Section` 的 `menu`。只有相机 / 胶片画幅 / 曲线有。
      if (this.hasSectionMenu(i) && !(this.isPhone() && i === 2)) {
        Text('•••')
          .fontSize(7)
          .fontColor(T.dim)
          .letterSpacing(1)
          .padding({ left: 5, right: 6 })
          .bindMenu(this.sectionMenu(i))
          .onClick(() => {})
      }
    }
    .width('100%')
    .height(26)
    .padding({ left: 8, right: 6 })
    .onClick(() => {
      const n: boolean[] = this.rOpen.slice();
      n[i] = !n[i];
      this.rOpen = n;
      // 折叠时 requestLatitude 会直接返回，所以展开的这一刻要补一次 ——
      // 否则得等下一次渲染才看得到图。
      if (i === 0 && n[i]) {
        this.requestLatitude();
      }
    })
  }

  /**
   * 一段完整的分组：标题行 + 展开后的内容。
   *
   * 原来这八段是直接摊在 Column 里的 `if (this.rOpen[i])`。加页签后要按
   * PRE_SECTIONS / POST_SECTIONS 过滤，摊在页面里就得把八段各写一遍、
   * 两边还不能漏，所以收进 builder，由 ForEach 遍历分组号。
   */
  @Builder
  rightSection(i: number) {
    Column() {
      // 分隔线挂在"不是本页第一段"的分组头上：显影前从 0 起、显影后从 4 起
      if (i !== 0 && i !== 4) {
        Divider().color(T.rule).strokeWidth(0.5)
      }
      this.headRight(i)

      if (this.rOpen[i]) {
        if (i === 0) {
          Column() {
            Canvas(this.latCtx)
              .width(LAT_W)
              .height(LAT_H)
              .backgroundColor(T.plot)
              .onReady(() => { this.drawLatitude(); })
            if (this.latCaption.length > 0) {
              Text(this.latCaption)
                .fontSize(8)
                .fontColor(T.dim)
                .width('100%')
                .maxLines(2)
                .textAlign(TextAlign.Center)
                .padding({ top: 4 })
            } else if (this.latNote.length > 0) {
              Text(this.latNote)
                .fontSize(8)
                .fontColor(T.dim)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 4 })
            } else {
              Text(this.hasPhoto ? '分析中…' : '还没打开照片')
                .fontSize(8)
                .fontColor(T.dim)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 4 })
            }
          }
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 8 })
        } else if (i === 1) {
          Column() {
            this.meterRow()
            // 胶片曝光从 ForEach 里摘出来单独画：它下面要插一行「自动补偿」，
            // 混在列表里就没有插的位置了。
            if (this.knobs.length > 0) {
              this.knobRow(this.knobs[0], false)
            }
            // 「原片」勾选框。状态走 `asShotDirty` 这个 @State —— 不传值参，
            // 直接读 this，父级重绘时它就会跟着重新求值。
            this.asShotRow()
            if (this.aeEvValid) {
              this.autoNote()
            }
            ForEach(this.knobs.filter((k: KnobCell): boolean =>
              k.group === 0 && k.key !== 'exposure_compensation_ev'),
              (k: KnobCell) => {
                this.knobRow(k, false)
              }, (k: KnobCell) => `g0-${k.key}`)
            // 镜头校正：这台机器做不到，平板上画出来但置灰（原版同样处理）。
            // 手机上不显示（2026-11-22 按用户要求去掉）：一行永远按不动的开关
            // 在手机的小面板里只是占地方。
            if (!this.isPhone()) {
              this.lensCorrectionRow()
            }
            // 暗角属于调色层（Layer 2），但桌面版把它放在「相机」里
            ForEach(G_KNOBS.filter((g: GKnob): boolean => g.section === 2),
              (g: GKnob) => {
                this.gradeRow(g)
              }, (g: GKnob) => `gc-${g.index}`)
          }
          .width('100%')
        } else if (i === 2) {
          Column() {
            // 原版这里是三段式：尺寸（画幅预设）/ 基准边 / 边长。
            // 引擎只有一个 `film_format_mm`，所以前两项是"选一个毫米数"的
            // 快捷方式，第三项就是下面那根「尺寸 (mm)」滑杆，用来手调。
            // 包一层只有一项的 ForEach：@Builder 的**按值**参数变了不会让它重新
            // 执行，直接写 this.pillRow(...) 的话换了画幅、数字变了，胶囊上的
            // 文字还停在第一次画出来的那个（这个坑本项目已经踩过一次）。
            ForEach([this.frameIdx], (f: number) => {
              this.pillRow('画幅', f >= 0 ? FRAMES[f] : '自定义', this.frameMenu())
            }, (f: number) => `frame-${f}`)
            ForEach([this.sideLong], (l: boolean) => {
              this.pillRow('基准边', l ? '长边' : '短边', this.sideMenu())
            }, (l: boolean) => `side-${l}`)
            // 手机上效果强度（光晕 / 阈值 / 耦合剂 / 颗粒 / 散射）只在「效果」里，
            // 这里只留尺寸和显影 γ（2026-11-23 去重）。平板照旧整组都在。
            ForEach(this.knobs.filter((k: KnobCell): boolean => k.group === 1 &&
              (!this.isPhone() || FORMAT_PHONE_KEYS.indexOf(k.key) >= 0)),
              (k: KnobCell) => {
                this.knobRow(k, false)
              }, (k: KnobCell) => `g1-${k.key}`)
            // 效果开关和亚层颗粒：手机上只在「效果」里（2026-11-23 去重）
            if (!this.isPhone()) {
              // 四个效果开关（耀光在「放大机」里）
              // 「防光晕层」跟着「光晕」走：光晕关了，它调的那层膜也就无所谓了，
              // 原版这时把它置灰并给出原因（`reasonEffectOff`）。
              ForEach([0, 1, 2, 3], (i: number) => {
                Row() {
                  Text(SWITCHES[i].label)
                    .fontSize(10)
                    .fontColor(T.text)
                    .opacity(this.switchOff(i) ? T.disabled : 1)
                    .layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.switchOn(i) })
                    .width(34)
                    .height(18)
                    .selectedColor(T.accent)
                    .enabled(!this.switchOff(i))
                    // 点按交给整行，理由同左边剪贴板
                    .hitTestBehavior(HitTestMode.None)
                }
                .width('100%')
                .height(36)
                .padding({ left: 8, right: 8 })
                .onClick(() => {
                  if (this.switchOff(i)) {
                    return;
                  }
                  this.toggleEffect(i);
                })
              }, (i: number) => `sw-${i}-${this.sw[i]}-${this.switchOff(i)}`)
              // 亚层颗粒：不在上面那四个开关里，原版它是效果区单独一行。
              // 同样不传值参，读 this 的 @State，父级重绘就会跟上。
              this.subLayersRow()
            }
          }
          .width('100%')
        } else if (i === 3) {
          this.disabledNote('场景置位需要 scene_latitude_mapping，引擎在非 Apple 平台未提供。')
        } else if (i === 4) {
          Column() {
            ForEach(G_KNOBS.filter((g: GKnob): boolean => g.section === 0),
              (g: GKnob) => {
                this.gradeRow(g)
              }, (g: GKnob) => `gw-${g.index}`)
          }
          .width('100%')
        } else if (i === 5) {
          Column() {
            ForEach(G_KNOBS.filter((g: GKnob): boolean => g.section === 1),
              (g: GKnob) => {
                this.gradeRow(g)
              }, (g: GKnob) => `ge-${g.index}`)
          }
          .width('100%')
        } else if (i === 6) {
          this.curvePanel()
        } else if (i === 7) {
          this.balancePanel()
        }
      }
    }
    .width('100%')
  }

  /** 标题右侧的灰字（桌面版 `Section.trailing`）。空串表示这一组没有。 */
  private trailingText(i: number): string {
    if (i === 0) {
      // 宽容度：这部胶片印在这张相纸上。厂商前缀在这么窄的位置上是噪音。
      return `${shortStockName(this.filmName)} · ${shortStockName(this.printName)}`;
    }
    if (i === 4) {
      // 显影后的白平衡不是"拍摄时的白平衡"，它调的是印相扫描出来的结果。
      return '对印相扫描结果进行调整。';
    }
    return '';
  }

  private hasSectionMenu(i: number): boolean {
    return i === 1 || i === 2 || i === 6;
  }

  /** 桌面版 `Section.menu`：只有这三组给了 ⋯ 菜单，别处不画。 */
  private sectionMenu(i: number): MenuElement[] {
    const items: MenuElement[] = [];
    if (i === 1) {
      items.push({ value: '重置胶片曝光', action: () => { this.resetFilmExposure(); } });
    } else if (i === 2) {
      items.push({ value: '开启所有效果', action: () => { this.setAllEffects(true); } });
      items.push({ value: '关闭所有效果', action: () => { this.setAllEffects(false); } });
      items.push({ value: '将效果强度恢复为胶片默认值', action: () => { this.resetEffectStrengths(); } });
    } else if (i === 6) {
      items.push({
        value: '重置所有通道',
        action: () => { this.pushUndo('curvesResetAll'); this.curvesResetAll(); }
      });
    }
    return items;
  }

  /**
   * 只把**效果强度**拨回胶片默认值。
   *
   * 不能直接 `resetKnobGroup(1)` —— 尺寸（`film_format_mm`）也在这一组里，
   * 那样连画幅都一起变回 35mm 了。原版这一项只管 grain/halation/scatter/
   * couplers/glare 五个强度。
   */
  private resetEffectStrengths(): void {
    this.pushUndo('effectStrengths');
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (k.group !== 1 || k.key === 'film_format_mm') {
        continue;
      }
      const dflt: number | undefined = DEFAULT_KNOB_VALUES.get(k.key);
      if (dflt !== undefined) {
        k.value = dflt;
      }
    }
    this.resetSent();
    this.requestRender('shoot', false, PREVIEW_EDGE);
    this.scheduleSave();
  }

  /** 把胶片曝光拨回 0（相机分组菜单的第一项）。 */
  private resetFilmExposure(): void {
    if (this.knobs.length === 0) {
      return;
    }
    this.pushUndo('resetFilmExposure');
    this.knobs[0].value = 0;
    this.asShotDirty = this.isAsShot();
    this.scheduleSave();
    this.requestRender('live', true, PREVIEW_EDGE);
  }

  /**
   * 放大机是不是已经不是它出厂的样子了。
   *
   * 原版那颗 ↺ 上有 `rowEnabled(reason == nil && moved)`：一根都没动过的时候
   * 它是灰的、按不动。这里照办 —— 顺手也就省掉了"点了没反应还压一次撤销栈"。
   */
  private enlargerMoved(): boolean {
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (k.group !== 2) {
        continue;
      }
      const dflt: number | undefined = DEFAULT_KNOB_VALUES.get(k.key);
      if (dflt !== undefined && Math.abs(k.value - dflt) > 1e-9) {
        return true;
      }
    }
    return false;
  }

  /**
   * 放大机复位：亮度 / 黄 / 品红 / 预曝光 / 耀光。
   *
   * 原版 `EnlargerGroup` 的 Reset 只归位**前四项**
   * （`resetPage(.enlarger)` 加 `.preflash`，`FrameEdit.swift:372`），
   * 耀光不在里面 —— 它是相纸的纱雾，归 `.effects`，不是放大机头上的滤色片。
   *
   * 这里连耀光一起归位，是因为我们的界面把那根滑杆摆在了「放大机」段里：
   * 用户看见的是一整段五根滑杆，段头的「重置」就该把这一段都放回去，
   * 少一根反而像是没生效。
   */
  private resetEnlarger(): void {
    if (!this.enlargerMoved()) {
      return;
    }
    // 先压栈再改值，反过来的话撤回去的是"改完之后"的样子
    this.pushUndo('resetEnlarger');
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (k.group !== 2) {
        continue;
      }
      const dflt: number | undefined = DEFAULT_KNOB_VALUES.get(k.key);
      if (dflt !== undefined) {
        k.value = dflt;
      }
    }
    this.enlargerDirty = false;   // 段头那颗「重置」跟着暗回去
    this.scheduleSave();
    // 亮度/黄/品红/预曝光/耀光都在 knobs 里，dirtyJson 会把这几个变化带下去
    this.requestRender('live', true, PREVIEW_EDGE);
  }

  /**
   * 三个效果开关一起拨。
   *
   * 桌面版管的是 `grainActive / halationActive / glareActive` —— 就是
   * 「颗粒 / 光晕 / 耀光」，不包括耦合剂和去抗光晕层（那两个另有归属）。
   */
  private setAllEffects(on: boolean): void {
    this.pushUndo(`allEffects${on}`);
    const next: boolean[] = this.sw.slice();
    next[0] = on;   // 颗粒
    next[1] = on;   // 光晕
    next[4] = on;   // 耀光
    this.sw = next;
    if (this.renderer !== undefined && this.hasPhoto) {
      const parts: string[] = [];
      for (let i = 0; i < SWITCHES.length; i++) {
        parts.push(`"${SWITCHES[i].key}":${next[i] ? 'true' : 'false'}`);
      }
      this.renderer.postMessage({ type: 'params', params: '{' + parts.join(',') + '}' });
      this.requestRender('live', true, PREVIEW_EDGE);
    }
    this.scheduleSave();
  }

  /**
   * 把一个分组恢复默认。对应桌面版 `Section` 的 `onReset`。
   *
   * 滑杆走 `knobs` 的初始值；调色项走 `grade[]` 的线格式位。
   */
  private resetSection(i: number): void {
    this.pushUndo(`reset${i}`);
    if (i === 1) {
      this.resetKnobGroup(0);
      this.setGv(23, 0);      // 暗角
      this.regrade();
    } else if (i === 2) {
      if (this.isPhone()) {
        this.resetFormatOnly();
      } else {
        this.resetKnobGroup(1);
      }
    } else if (i === 4) {
      this.setGv(1, 0);       // 色温
      this.setGv(2, 0);       // 色调
      this.regrade();
    } else if (i === 5) {
      for (let k = 3; k <= 10; k++) {
        this.setGv(k, 0);
      }
      this.regrade();
    } else if (i === 6) {
      this.curveReset();
      return;
    } else if (i === 7) {
      for (let k = 11; k <= 22; k++) {
        this.setGv(k, 0);
      }
      this.regrade();
    }
    this.scheduleSave();
  }

  /**
   * 手机「格式」的重置：只把尺寸和显影 γ 拨回默认。
   *
   * 平板那组的重置（`resetKnobGroup(1)`）连效果强度一起清，手机上效果强度
   * 已经挪到「效果」里了，在「格式」里点重置不该把那边调好的东西也抹掉。
   */
  private resetFormatOnly(): void {
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (FORMAT_PHONE_KEYS.indexOf(k.key) < 0) {
        continue;
      }
      const dflt: number | undefined = DEFAULT_KNOB_VALUES.get(k.key);
      if (dflt !== undefined) {
        k.value = dflt;
      }
    }
    this.resetSent();
    this.requestRender('shoot', false, PREVIEW_EDGE);
    this.syncFrame();
  }

  /** 把某一组引擎滑杆恢复默认（值取自 `DEFAULT_KNOB_VALUES`）。 */
  private resetKnobGroup(group: number): void {
    let shoot: boolean = false;
    for (let i = 0; i < this.knobs.length; i++) {
      const k: KnobCell = this.knobs[i];
      if (k.group !== group) {
        continue;
      }
      const dflt: number | undefined = DEFAULT_KNOB_VALUES.get(k.key);
      if (dflt !== undefined) {
        k.value = dflt;
      }
      if (k.shootLayer) {
        shoot = true;
      }
    }
    this.resetSent();
    this.requestRender(shoot ? 'shoot' : 'print', false, PREVIEW_EDGE);
    this.syncFrame();
  }

  /**
   * 一行「标签 + 胶囊下拉」。桌面版 `PillMenu` 的样子。
   *
   * 参数只有一个值：胶囊右边下拉三角省掉了 —— 288vp 宽里，一个圆角块
   * 加一条 8.5 号灰字已经足够读成"可以点"，再插三角会挤掉标签。
   */
  @Builder
  pillRow(label: string, value: string, items: MenuElement[]) {
    Row() {
      Text(label).fontSize(10).fontColor(T.dim).layoutWeight(1)
      Text(value)
        .fontSize(9.5)
        .fontColor(T.text)
        .backgroundColor(T.ruleRegion)
        .borderRadius(3)
        .maxLines(1)
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .bindMenu(items)
    }
    .width('100%')
    .height(28)
    .padding({ left: 8, right: 8 })
  }

  private frameMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < FRAMES.length; i++) {
      items.push({ value: `${FRAMES[i]}　${FRAME_TEXT[i]}`, action: () => { this.pickFrame(i); } });
    }
    return items;
  }

  private sideMenu(): MenuElement[] {
    return [
      { value: '长边', action: () => { this.pickSide(true); } },
      { value: '短边', action: () => { this.pickSide(false); } }
    ];
  }

  /**
   * 测光方式：一行「测光 + 胶囊」，点胶囊弹五项菜单。
   *
   * 对应桌面版 `CameraSection` 里的 `PillMenu`。选「自定义」= 关表，照片按
   * 解码原样曝 —— 那不是第六种算法，而是"不算"，所以写在菜单第一项。
   */
  @Builder
  meterRow() {
    Row() {
      Text('测光').fontSize(10).fontColor(T.secondary).layoutWeight(1)
      Text(METER_LABELS[this.meterIdx])
        .fontSize(9.5)
        .fontColor(T.text)
        .backgroundColor(T.ruleRegion)
        .borderRadius(9)
        .padding({ left: 9, right: 9, top: 3, bottom: 3 })
        .bindMenu(this.meterMenu())
    }
    .width('100%')
    .height(30)
    .padding({ left: 8, right: 8 })
  }

  /**
   * 测光表这一帧自己下的补偿。
   *
   * 只说明两件事：表替你挪了多少、以及**胶片曝光那根滑条读的是总曝光**
   * （你自己的补偿 + 表的补偿）。不写这句的话，用户会以为滑条上的数字
   * 被表改坏了。
   */
  @Builder
  autoNote() {
    Text(`自动补偿 ${this.aeEvText()} EV · 滑条显示总曝光`)
      .fontSize(8.5)
      .fontColor(T.dim)
      .opacity(0.85)
      .width('100%')
      .padding({ left: 18, right: 8, bottom: 4 })
  }

  private meterMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < METER_LABELS.length; i++) {
      items.push({ value: METER_LABELS[i], action: () => { this.pickMeter(i); } });
    }
    return items;
  }

  /** 原版的做法：不支持的区块照样画出来，置灰并给出原因。 */
  @Builder
  disabledNote(text: string) {
    Text(text)
      .fontSize(9)
      .fontColor(T.dim)
      .opacity(0.8)
      .width('100%')
      .padding({ left: 18, right: 8, bottom: 6 })
  }

  /**
   * 「原片」：测光关掉、胶片曝光归零。
   *
   * 原版它是胶片曝光那根滑杆**标签行里的复选框**（`CameraSection` 的
   * `sublabel`）。我们那根滑杆是独立组件，插不进它的标签行，所以单列一行，
   * 紧贴在胶片曝光下面 —— 位置换了，行为一样：点了就回到拍摄时的样子。
   */
  @Builder
  asShotRow() {
    Row() {
      Text('原片')
        .fontSize(10)
        .fontColor(T.text)
        .layoutWeight(1)
      Text('测光关 · 曝光 0')
        .fontSize(8.5)
        .fontColor(T.dim)
        .margin({ right: 8 })
      Toggle({ type: ToggleType.Checkbox, isOn: this.asShotDirty })
        .width(18)
        .height(18)
        .selectedColor(T.accent)
        // 点按交给整行，理由同左边剪贴板
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height(30)
    .padding({ left: 8, right: 8 })
    .onClick(() => { this.setAsShot(); })
  }

  /** 亚层颗粒。颗粒关了这行就置灰（原版 `disabled={!p.grainActive}`）。 */
  @Builder
  subLayersRow() {
    Row() {
      Column() {
        Text('亚层颗粒')
          .fontSize(10)
          .fontColor(T.text)
          .opacity(this.sw[0] ? 1 : T.disabled)
        Text('几层感光层叠出颗粒团')
          .fontSize(8)
          .fontColor(T.dim)
          .opacity(this.sw[0] ? 0.85 : T.disabled)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.subLayers })
        .width(34)
        .height(18)
        .selectedColor(T.accent)
        .enabled(this.sw[0])
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height(40)
    .padding({ left: 8, right: 8 })
    .onClick(() => { this.toggleSubLayers(); })
  }

  /**
   * 镜头校正：**永远置灰**。
   *
   * 非 Apple 平台的 RAW 解码器不含镜头配置文件 —— 原版在 Linux / Windows 上
   * 也是这么置灰的（`CameraSection` 的 `lensReason`），文案一致，只把
   * "Linux 与 Windows"换成了"本平台"。
   *
   * 画出来而不是藏起来：从 Mac 版过来的人应该看到"这项有，只是这台机器做
   * 不到"，而不是怀疑界面缺了一块。
   */
  @Builder
  lensCorrectionRow() {
    Row() {
      Column() {
        Text('镜头校正')
          .fontSize(10)
          .fontColor(T.text)
          .opacity(T.disabled)
        Text('本平台不提供：RAW 解码器不含镜头配置文件')
          .fontSize(8)
          .fontColor(T.dim)
          .opacity(T.disabled)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: false })
        .width(34)
        .height(18)
        .enabled(false)
    }
    .width('100%')
    .height(40)
    .padding({ left: 8, right: 8 })
  }

  /** 一排互斥的小按钮（曲线通道 / 色彩平衡分区）。 */
  @Builder
  segRow(p: SegArgs) {
    Row({ space: 3 }) {
      ForEach(p.labels, (label: string, i: number) => {
        Text(label)
          .fontSize(9)
          .fontColor(i === p.selected ? T.onSelection : T.secondary)
          .backgroundColor(i === p.selected ? T.accent : T.ruleRegion)
          .borderRadius(2)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .onClick(() => { p.onPick(i); })
      // key 里必须带上"是否选中"：ForEach 只按 key 复用旧节点，key 不变就不会
      // 重新执行 item 构建器 —— 高亮会一直停在第一次画出来的那个页签上。
      }, (label: string, i: number) => `${p.keys}-${i}-${label}-${i === p.selected}`)
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 2, bottom: 4 })
  }

  /** Layer 2 的一根调色滑杆。值域与小数位来自 G_KNOBS。 */
  @Builder
  gradeRow(g: GKnob) {
    NumRow({
      cell: this.grade[g.index],
      label: g.label,
      min: g.min,
      max: g.max,
      step: g.step,
      digits: g.digits,
      suffix: '',
      grad: WB_GRAD.get(g.index) ?? [],
      // 手机上读数居中（压在滑杆零点上方）；平板不变
      centerValue: this.isPhone(),
      onMove: (v: number, mode: number) => { this.gradeMove(g.index, v, `g${g.index}`); }
    })
  }

  /** 曲线面板：通道切换 + 可拖的画布 + 读数。 */
  @Builder
  curvePanel() {
    Column() {
      this.segRow({
        labels: CURVE_NAMES, selected: this.curveCh, keys: 'cvch',
        onPick: (i: number) => {
          this.curveCh = i;
          this.curveReadout = '';
          this.drawCurve();
        }
      })

      Canvas(this.curveCtx)
        .width(this.curveSize)
        .height(this.curveSize)
        .backgroundColor(T.plot)
        .onReady(() => { this.drawCurve(); })
        // 关键：右栏是个 Scroll，它内部的拖动识别器会跟画布的 onTouch 抢手势。
        // 只有 onTouch 的组件在手势竞争里是"没有声明"，Scroll 一旦判成拖动就把
        // 事件收走（onTouch 收到 Cancel），表现就是拖曲线时整栏跟着滚。
        // 这里挂一个空 PanGesture 只为"占位认领"：子组件的手势优先级高于父
        // Scroll，认领之后父级的滚动就不会启动，onTouch 也能一直收到 Move。
        .gesture(
          PanGesture({ fingers: 1, distance: 1 })
            .onActionStart(() => {})
            .onActionUpdate(() => {})
            .onActionEnd(() => {})
        )
        .onTouch((e: TouchEvent) => { this.handleCurveTouch(e); })

      Row() {
        Text(this.curveReadout.length > 0 ? this.curveReadout : '点按加点 · 拖出画布删点')
          .fontSize(8).fontColor(T.dim).layoutWeight(1).maxLines(1)
        Text('重置').fontSize(9).fontColor(T.accent)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .onClick(() => { this.pushUndo('curveReset'); this.curveReset(); })
        Text('全部').fontSize(9).fontColor(T.dim).margin({ left: 6 })
          .padding({ left: 2, right: 2, top: 2, bottom: 2 })
          .onClick(() => { this.pushUndo('curveReset'); this.curvesResetAll(); })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 2, bottom: 4 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  /** 色彩平衡面板：分区切换 + 色轮 + 色相/饱和/亮度。 */
  @Builder
  balancePanel() {
    Column() {
      this.segRow({
        labels: CB_ZONES, selected: this.cbZone, keys: 'cbz',
        onPick: (i: number) => { this.cbZone = i; }
      })
      // 色轮：拖一次同时写色相和饱和度（桌面版也是这个行为，两个值绑在一根手柄上）
      Row() {
        HueWheel({
          hue: this.grade[11 + this.cbZone * 3],
          sat: this.grade[12 + this.cbZone * 3],
          side: WHEEL_S,
          onChange: (h: number, s: number) => { this.cbWheelMove(h, s); }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 6, bottom: 6 })

      // 三根滑杆必须跟着分区一起重建。`cbRow` 是 @Builder，按值参数变了也不会
      // 重新执行（ParamRow.ets 顶部记过这条），已建好的 NumRow 里那个 @ObjectLink
      // 就一直指着上一个分区的 cell —— 实测切到「阴影」时，色相读数还停在
      // 「整体」的 337°，色轮却已经对上了，两处打架。
      // 用一个只有一项的 ForEach 把分区号写进 key：key 变 → 整段重建 → 重新绑。
      ForEach([this.cbZone], (z: number) => {
        this.cbRow('色相', 11 + z * 3, 0, 360, 15, 0, '°', true)
        this.cbRow('饱和', 12 + z * 3, 0, 1, 0.05, 2, '', false)
        this.cbRow('亮度', 13 + z * 3, -1, 1, 0.05, 2, '', false)
      }, (z: number) => `cbrows-${z}`)    }
    .width('100%')
  }

  /**
   * 色轮拖了一下：同一分区的**色相 + 饱和度**一起写。
   *
   * 不能分两次调 `gradeMove`：那会推两次撤销栈、跑两遍 `regrade()`（每条都是
   * 一次重印）。这里照 `gradeMove` 的写法手工做一遍，只重印一次。
   *
   * 色相按 0.1° 取整、饱和度按 0.01：圆盘本身不吸附（桌面版也不吸附），
   * 但不取整的话滑杆上会显示 76.00000000000001° 这种东西。
   */
  private cbWheelMove(hue: number, sat: number): void {
    this.pushUndo('cbwheel');
    this.setGv(11 + this.cbZone * 3, Math.round(hue * 10) / 10);
    this.setGv(12 + this.cbZone * 3, Math.round(sat * 100) / 100);
    this.gradeTouched = this.gradeEdited();
    this.regrade();
    this.scheduleSave();
  }

  /** 色彩平衡里的一根滑杆。`cbZone` 决定它写进 grade[] 的哪三个位置。 */
  @Builder
  cbRow(label: string, index: number, min: number, max: number, step: number,
        digits: number, suffix: string, hueTrack: boolean) {
    NumRow({
      cell: this.grade[index],
      label: label,
      min: min,
      max: max,
      step: step,
      digits: digits,
      suffix: suffix,
      hueTrack: hueTrack,
      onMove: (v: number, mode: number) => { this.gradeMove(index, v, `cb${index}`); }
    })
  }

  @Builder
  knobRow(k: KnobCell, off: boolean) {
    KnobRow({
      k: k,
      off: off,
      onMove: (v: number, mode: number) => { this.knobMove(k, v, mode); }
    })
  }

  @Builder
  /**
   * 一行胶片 / 相纸。
   *
   * 早先这里传的是"组内下标"，回调却拿它去查全量列表 —— 正片组只有 4 部，
   * 于是点「Velvia 100」实际选中了列表里的第 2 部，越往下错得越远（点
   * Gold 200 会跳到 HP5）。改成直接传 stock id，杜绝下标对不上。
   */
  stockRow(name: string, selected: boolean, stockId: string, isFilm: boolean, off: boolean) {
    Row() {
      Text(name)
        .fontSize(10)
        .fontColor(selected && !off ? T.onSelection : T.text)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Rect()
        .width(10)
        .height(10)
        .radius(1.5)
        .fill(selected && !off ? T.accent : T.rule)
    }
    .width('100%')
    .height(22)
    .padding({ left: 8, right: 8 })
    // `off`：这一行点了也不会有事发生（正片不印相），那就不该画成"可选中"。
    // 原版连当前选中项的高亮都一并去掉 —— 那卷纸只是休眠着，不是生效中。
    .backgroundColor(selected && !off ? T.selection : Color.Transparent)
    .opacity(off ? 0.45 : 1)
    .onClick(() => {
      if (off) {
        return;
      }
      if (isFilm) {
        if (stockId === this.filmStock) {
          return;
        }
        // 压栈必须在改 filmStock 之前，否则快照里已经是新片子，撤销没效果
        this.pushUndo('stock');
        this.filmStock = stockId;
        this.filmName = name;
        this.pairPaperToFilm(stockId);
      } else {
        if (stockId === this.printStock) {
          return;
        }
        this.pushUndo('stock');
        this.printStock = stockId;
        this.printName = name;
      }
      this.switchStock();
    })
  }

  /**
   * 这张胶片是不是正片（反转片）。
   *
   * 引擎的 `scan_film` 开关：false = 负片流程（片基是负像，要印到相纸上才正过来）；
   * true = 直接扫描幻灯片（片基本来就是正像，跳过印相）。
   * 桌面版在 `preview_host.cpp::opening_params` 里就是按 `type == "positive"`
   * 自动下发这个字段的，我们之前漏了 —— 于是 Provia/Velvia/Ektachrome/Kodachrome
   * 全被当成负片印了一遍，看到的是一片橙红的反相画面。
   */
  private filmIsPositive(stockId: string): boolean {
    const f: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === stockId);
    return f !== undefined && f.type === 'positive';
  }

  /**
   * 当前这一卷**没有印相阶段**，于是相纸和放大机的参数全是空转。
   *
   * 正片按幻灯片直接扫描（`scan_film = true`），引擎那边是整段跳过的：
   * 相纸曲线不烘焙、印相三个节点不建、彩扩机查表不加载、EDR 不用相纸的表、
   * 扫描的光谱积分改用胶片的、耀光节点直接透传。所以换相纸、拖亮度对画面
   * **一个字节都不影响** —— 这不是手感问题，是物理上没有这一步。
   *
   * 桌面版对这件事的处理是「收起来并说明理由」：Windows 版把相纸列表的
   * 鼠标区域直接 disable、文字转灰、连选中高亮都不画；macOS 版则是
   * `.rowEnabled(!slide)` 加一行「X 是反转片：它是被扫描的，不是被印的。
   * 相纸在等一张负片」。这里照做，免得用户以为点了没反应是坏了。
   *
   * 注意相纸**不是清空**：那卷纸休眠着，换回负片立刻生效 —— 跟原版一致。
   */
  private noPrint(): boolean {
    return this.filmIsPositive(this.filmStock);
  }

  /**
   * 黑白片配彩色相纸会得到一片奇怪的偏色（负片没有色罩，彩色相纸按默认
   * 平衡印就是满屏暖色）——引擎照算不误，但没人想要这个结果。原版把这件事
   * 交给一个「使用胶片推荐的相纸」菜单；这里在换片时顺手纠正，并留一行日志
   * 说明，免得用户以为软件坏了。
   */
  private pairPaperToFilm(filmId: string): void {
    const film: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === filmId);
    if (film === undefined) {
      return;
    }
    // 正片是直接扫描幻灯片，不经过相纸（profile 里 target_print 也是 null），
    // 换相纸对它没有任何影响 —— 别动用户已经选好的那卷纸。
    if (film.type === 'positive') {
      return;
    }
    const target: string = film.channelModel === 'bw' ? 'ilford_multigrade_iv_rc'
      : 'kodak_portra_endura';
    const paper: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === this.printStock);
    if (paper === undefined || paper.channelModel === film.channelModel) {
      return;
    }
    const next: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === target);
    if (next === undefined) {
      return;
    }
    this.printStock = next.stock;
    this.printName = next.name;
    this.log(`相纸自动换成 ${next.name}（${film.channelModel === 'bw' ? '黑白' : '彩色'}片需要同类型相纸）`);
  }

  /**
   * 从会话里移除一张照片。
   *
   * 移除当前正在看的那张时要接上下一张（没有下一张就接上一张）；移除排在
   * 前面的那张不能让 activeIndex 指偏 —— 否则画布上的图和张号就对不上了。
   */
  private removePhoto(index: number): void {
    if (index < 0 || index >= this.photos.length) {
      return;
    }
    const gone: Photo = this.photos[index];
    // 2026-11-23 修：原来先删 key 再调 saveSettings() —— 那一刻「当前照片」还是要删的
    // 这张，saveSettings 又把它的快照写回去了，设置根本没删掉（再导入同一张会带着旧设置）。
    // 删的是别的照片：先把当前照片没落盘的改动存掉；删的是当前这张：把定时保存取消。
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
      if (index !== this.activeIndex) {
        this.saveSettings();
      }
    }
    this.settingsMap.delete(gone.isSample ? 'sample' : gone.uri);
    this.persistSettingsMap();
    this.dropDecode(gone);
    // 连同文件一起删：图库目录里的那份是应用自己的副本，留着只会变成
    // 下次启动时"索引里没有、目录里却有"的孤儿（2026-11-30 修）。
    if (!gone.isSample && gone.uri.startsWith(this.libDir() + '/')) {
      try {
        fileIo.unlinkSync(gone.uri);
      } catch (e) {
        this.log('删文件失败：' + JSON.stringify(e));
      }
    }

    const next: Photo[] = this.photos.slice();
    next.splice(index, 1);
    this.photos = next;
    this.persistLibrary();

    if (next.length === 0) {
      this.hasPhoto = false;
      this.pixmap = undefined;
      this.original = undefined;
      this.activeIndex = 0;
      this.meta = '未载入';
      this.renderNote = '';
      this.histHasData = false;
      this.drawCurve();   // 关掉照片后曲线背后的直方图也得跟着清
      if (this.renderer !== undefined) {
        this.renderer.postMessage({ type: 'close' });
      }
      this.log(`移除 ${gone.name}，会话已空`);
      return;
    }
    if (index === this.activeIndex) {
      const target: number = Math.min(index, next.length - 1);
      this.activeIndex = target;
      this.undoStack = [];
      this.redoStack = [];
      this.canUndo = false;
      this.canRedo = false;
      this.loading = true;
      this.openActive('切换').catch((e: Object) => { this.err(e); this.busy = false; });
    } else if (index < this.activeIndex) {
      this.activeIndex = this.activeIndex - 1;
    }
    this.log(`移除 ${gone.name}`);
  }

  /**
   * 删除前先问一句（2026-11-23）。
   *
   * 删掉的不只是列表里的一项：这张照片存下的调整设置也一起删，不能撤销。
   * 用本应用拍的照片只在缓存目录里、没进系统相册，删了就真没了，提示要说清楚。
   * 确认后按 uri 重新找下标再删 —— 对话框开着的时候列表万一变了，也不会删错。
   */
  private confirmRemove(index: number): void {
    if (index < 0 || index >= this.photos.length) {
      return;
    }
    // 批量导出进行中不能删：队列里存的是下标，删一张后面的全错位，会导错照片
    if (this.batchList.length > 0) {
      this.meta = '正在导出，导完再删';
      this.getUIContext().getPromptAction().showToast({ message: '正在导出，导完再删', duration: 1500 });
      return;
    }
    const p: Photo = this.photos[index];
    const shot: boolean = !p.isSample && p.uri.startsWith('/') && p.uri.indexOf('/shot_') >= 0;
    const msg: string = p.isSample
      ? '示例色卡随时可以重新打开。'
      : (shot
        ? '这张是用本应用拍的，原片还没存进系统相册，删除后就找不回来了。调整设置也会一起删除。'
        : '只从本应用里移除，相册或文件里的原图不受影响。这张照片的调整设置会一起删除，不能撤销。');
    this.getUIContext().showAlertDialog({
      title: '删除这张照片？',
      message: msg,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#e5484d',
        action: (): void => {
          const at: number = this.photos.findIndex((x: Photo): boolean =>
            x.uri === p.uri && x.name === p.name && x.isSample === p.isSample);
          if (at >= 0) {
            this.removePhoto(at);
          }
        }
      }
    });
  }

  // ------------------------------------------------------ 手机「图库」页

  /**
   * 删除勾选的多张：先问一句，再逐张删。
   *
   * 和单张的 `confirmRemove` 一样必须先确认 —— 批量删的破坏面更大，而且
   * 照片的设置和文件是跟着一起走的，撤销栈里没有这一步。
   */
  private confirmRemovePicked(): void {
    const n: number = this.libPicked.length;
    if (n === 0) {
      return;
    }
    // 批量导出进行中不能删：队列里存的是下标，删一张后面的全错位，会导错照片
    if (this.batchList.length > 0) {
      this.meta = '正在导出，导完再删';
      this.getUIContext().getPromptAction().showToast({ message: '正在导出，导完再删', duration: 1500 });
      return;
    }
    let shots: number = 0;
    for (let i = 0; i < this.libPicked.length; i++) {
      const at: number = this.libPicked[i];
      if (at >= 0 && at < this.photos.length) {
        const p: Photo = this.photos[at];
        if (!p.isSample && p.uri.indexOf('/shot_') >= 0) {
          shots++;
        }
      }
    }
    const tail: string = shots > 0
      ? `其中 ${shots} 张是用本应用拍的、还没存进系统相册，删掉就真没了。`
      : '原片在系统相册或文件里，不受影响。';
    this.getUIContext().showAlertDialog({
      title: `删除选中的 ${n} 张照片？`,
      message: `这些照片的调整设置会一起删除，不能撤销。${tail}`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#e5484d',
        action: (): void => { this.removePicked(); }
      }
    });
  }

  /**
   * 真删勾选的那些。
   *
   * 必须**从后往前**删：`removePhoto` 用的是 `splice`，从前往后删的话
   * 后面每一项的下标都会往前挪一格，等于删到隔壁那张去。
   */
  private removePicked(): void {
    const idx: number[] = this.libPicked.slice();
    if (idx.length === 0) {
      return;
    }
    // 必须**从后往前**删：`removePhoto` 用的是 `splice`，从前往后删的话
    // 后面每一项的下标都会往前挪一格，等于删到隔壁那张去。
    idx.sort((a: number, b: number): number => b - a);

    const wasActive: number = this.activeIndex;
    const hadSession: boolean = this.hasPhoto;
    const activeDeleted: boolean = idx.indexOf(wasActive) >= 0;
    // 先把 activeIndex 挂到 -1 再删。
    //
    // `removePhoto` 里有一条 `index === activeIndex` 的分支，会顺手
    // `openActive` 重开一张。连删几张时那条分支会被触发好几次，每次都是一次
    // 异步开图：既白跑好几遍解码，又可能和后面正在删的那张抢 —— 最后画面
    // 停在已经删掉的照片上。这里先让它一次都不命中，删完再统一决定留在哪张。
    this.activeIndex = -1;

    let done: number = 0;
    for (let i = 0; i < idx.length; i++) {
      if (idx[i] >= 0 && idx[i] < this.photos.length) {
        this.removePhoto(idx[i]);
        done++;
      }
    }
    this.libPicked = [];
    this.getUIContext().getPromptAction().showToast({
      message: `已删除 ${done} 张`, duration: 1500
    });
    this.log(`批量删除 ${done} 张，剩 ${this.photos.length} 张`);

    if (this.photos.length === 0) {
      this.libSelect = false;
      return;
    }
    // 还剩照片：决定停在谁身上。
    // 原先看的那张没被删 → 按"它前面删掉了几张"把下标平移回来（画面不用动）；
    // 被删了 → 退到列表最后一张。
    let target: number = this.photos.length - 1;
    if (!activeDeleted && wasActive >= 0) {
      let shift: number = 0;
      for (let i = 0; i < idx.length; i++) {
        if (idx[i] < wasActive) {
          shift++;
        }
      }
      target = Math.min(this.photos.length - 1, Math.max(0, wasActive - shift));
    }
    this.activeIndex = target;
    // 正在看的那张被删掉了，才需要重开一张（和单张删除的行为保持一致）
    if (hadSession && activeDeleted) {
      this.undoStack = [];
      this.redoStack = [];
      this.canUndo = false;
      this.canRedo = false;
      this.loading = true;
      this.openActive('切换').catch((e: Object) => { this.err(e); this.busy = false; });
    }
  }

  /**
   * 手机图库页的顶栏。
   *
   * 原来图库页叠着两条栏（上面「打开·配光·拍照·导出」，下面「选择·添加更多」），
   * 合成一条：
   *   浏览：‹ 拍照 ｜ 图库 · N 张 ｜ ＋ 选择
   *   选择：取消 ｜ 已选 N 张 ｜ 全选
   * 动作全部沿用原来那几个函数（pickPhoto / selectAllLib / 进出选择模式的清理）。
   */
  @Builder
  libraryTopBar() {
    if (this.libSelect) {
      Text('取消')
        .fontSize(15)
        .fontColor(T.text)
        .height(44)
        .padding({ left: 10, right: 10 })
        .onClick(() => { this.leaveLibSelect(); })
      Text(`已选 ${this.libPicked.length} 张`)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(T.text)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
      Text(this.libPicked.length === this.photos.length ? '取消全选' : '全选')
        .fontSize(15)
        .fontColor(T.accent)
        .height(44)
        .padding({ left: 10, right: 10 })
        .onClick(() => { this.selectAllLib(); })
    } else {
      Row({ space: 2 }) {
        ToolIcon({ kind: 'back', color: T.text, side: 22 })
        Text('拍照')
          .fontSize(15)
          .fontColor(T.text)
      }
      .height(44)
      .padding({ left: 4, right: 8 })
      .onClick(() => { this.phoneTab = 0; })

      Column() {
        Text('图库')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(T.text)
        Text(this.photos.length === 0 ? '还没有照片' : `${this.photos.length} 张`)
          .fontSize(11)
          .fontColor(T.dim)
          .margin({ top: 1 })
      }
      .layoutWeight(1)

      // ＋：导入（相册 / 文件），顺带挂「关于」——图库页没有「⋯」，
      // 这是这一页唯一能点进关于页的入口。
      Row() {
        ToolIcon({ kind: 'plus', color: T.text, side: 22 })
      }
      .justifyContent(FlexAlign.Center)
      .width(44)
      .height(44)
      .bindMenu(this.libraryMenuItems())

      Text('选择')
        .fontSize(14)
        .fontColor(T.text)
        .height(32)
        .padding({ left: 14, right: 14 })
        .borderRadius(16)
        .backgroundColor(CAM_CARD_ON)
        .opacity(this.photos.length === 0 ? T.disabled : 1)
        .margin({ right: 4 })
        .onClick(() => {
          if (this.photos.length === 0) {
            return;
          }
          this.libSelect = true;
          this.libPicked = [];
          // 进来时清掉上一次导出的进度，免得一直挂着「3 / 3」
          this.exportProgress = '';
        })
    }
  }

  /** 退出选择模式：勾选一起清掉，否则下次进来还留着上次的勾。 */
  private leaveLibSelect(): void {
    this.libSelect = false;
    this.libPicked = [];
  }

  /**
   * 图库页「＋」的菜单：导入两项 + 关于。
   *
   * 图库页没有「⋯」，不在这儿补一条的话，用户停在这一页就再也点不到
   * 「关于与开源许可」—— 而 GPL 要求分发时能拿到源码，署名也要求在
   * 关于页可见，入口不能只挂在取景器那一页。
   */
  private libraryMenuItems(): MenuElement[] {
    const items: MenuElement[] = this.openMenuItems().slice();
    items.push({
      value: '关于与开源许可',
      action: (): void => { this.aboutOpen = true; }
    });
    return items;
  }

  /**
   * 手机图库页正文：导出提示条 → 三列照片（或空状态）→ 选择模式的底部按钮。
   *
   * 和平板 `libraryGrid()` 分家的原因：那段里手机/平板靠 `isPhone()` 交错着写，
   * 改手机的样子就得在平板的代码行里动刀。拆开之后平板那段原样不动。
   */
  @Builder
  phoneLibrary() {
    Column() {
      // ---- 导出提示条（2026-11-23 改）。
      // 导出中：进度 + 一根细进度条。导完：「已导出 N 张」+「存到相册」「另存为」，
      // 一直留着直到存好或点 × 收起 —— 原来 3 秒后自己消失，手机上导出的照片
      // 只在应用私有目录里，用户根本拿不出来。存完全部后再 3 秒收起。
      if (this.exportProgress.length > 0) {
        if (!this.exportDone()) {
          Row({ space: 10 }) {
            Text(`正在导出 ${this.exportProgress}`)
              .fontSize(13)
              .fontColor(T.accent)
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(3)
                .borderRadius(2)
                .backgroundColor('#4a3c26')
              Row()
                .width(`${this.exportPct()}%`)
                .height(3)
                .borderRadius(2)
                .backgroundColor(T.accent)
            }
            .layoutWeight(1)
            .height(3)
          }
          .width('100%')
          .height(40)
          .padding({ left: 14, right: 14 })
          .margin({ top: 4, bottom: 8 })
          .borderRadius(12)
          .backgroundColor('#2a2318')
        } else {
          Column({ space: 10 }) {
            Row() {
              Text(this.exportBannerText())
                .fontSize(13)
                .fontColor(T.accent)
                .layoutWeight(1)
              Text('×')
                .fontSize(18)
                .fontColor(T.dim)
                .width(36)
                .height(28)
                .textAlign(TextAlign.Center)
                .onClick(() => { this.exportProgress = ''; })
            }
            .width('100%')
            if (this.unsavedExports().length > 0) {
              Row({ space: 10 }) {
                // 安全控件：点它的那一刻系统给临时授权，不用申请相册权限。
                // 这类控件不能套透明度、不能被别的东西盖住，否则授权会失败。
                // SaveButton 不支持 layoutWeight（编译报错），套一层普通容器来分宽度，
                // 按钮自己铺满这一层
                Row() {
                  SaveButton({
                    icon: SaveIconStyle.FULL_FILLED,
                    text: SaveDescription.SAVE_IMAGE,
                    buttonType: ButtonType.Capsule
                  })
                    .width('100%')
                    .height(38)
                    .fontSize(14)
                    .fontColor(T.onSelection)
                    .backgroundColor(T.accent)
                    .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
                      if (result === SaveButtonOnClickResult.SUCCESS) {
                        this.saveToGallery();
                      } else {
                        this.meta = '没有拿到相册授权';
                        this.log('相册写入未获授权');
                      }
                    })
                }
                .layoutWeight(1)
                Text('另存为…')
                  .fontSize(14)
                  .fontColor(T.text)
                  .textAlign(TextAlign.Center)
                  .height(38)
                  .layoutWeight(1)
                  .borderRadius(19)
                  .backgroundColor(CAM_CARD_ON)
                  .onClick(() => { this.saveAs(); })
              }
              .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 14, right: 6, top: 10, bottom: 12 })
          .margin({ top: 4, bottom: 8 })
          .borderRadius(12)
          .backgroundColor('#2a2318')
        }
      }

      if (this.photos.length === 0) {
        // ---- 空图库：给出路，不只是一行小字
        Column({ space: 10 }) {
          Row() {
            ToolIcon({ kind: 'gallery', color: T.dim, side: 34 })
          }
          .justifyContent(FlexAlign.Center)
          .width(76)
          .height(76)
          .borderRadius(22)
          .backgroundColor(CAM_CARD)
          .margin({ bottom: 8 })
          Text('还没有照片')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(T.text)
          Text('拍一张，或者从系统相册导入。')
            .fontSize(13)
            .fontColor(T.dim)
          Row({ space: 10 }) {
            Text('去拍一张')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(T.onSelection)
              .textAlign(TextAlign.Center)
              .width(140)
              .height(48)
              .borderRadius(24)
              .backgroundColor(T.accent)
              .onClick(() => { this.phoneTab = 0; })
            Text('从相册导入')
              .fontSize(15)
              .fontColor(T.text)
              .textAlign(TextAlign.Center)
              .width(140)
              .height(48)
              .borderRadius(24)
              .backgroundColor(CAM_CARD_ON)
              .onClick(() => { this.pickPhoto(); })
          }
          .margin({ top: 14 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ bottom: 60 })
      } else {
        // ---- 三列正方形，3vp 缝，去掉原来每张的灰框和 9 号字文件名，
        // 改在底部渐变上标胶片（品牌色条 + 型号，和相机页胶片条一套颜色）
        Grid() {
          ForEach(this.photos, (p: Photo, i: number) => {
            GridItem() {
              this.libCell(p, i)
            }
          }, (p: Photo, i: number) =>
            `plib-${i}-${p.name}-${p.filmStock}-${this.libSelect}-${this.libPicked.indexOf(i) >= 0}-${i === this.activeIndex}`)
        }
        .columnsTemplate('1fr 1fr 1fr')
        .columnsGap(3)
        .rowsGap(3)
        .padding({ left: 3, right: 3 })
        .width('100%')
        .layoutWeight(1)
        // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
        .edgeEffect(EdgeEffect.Spring)
        .scrollBar(BarState.Off)
      }

      // ---- 选择模式：底部「删除」+「导出 N 张」，一张没选时都置灰。
      // 删除走 confirmRemovePicked()（二次确认 + 从后往前逐张删），
      // 导出仍走原来的 exportPicked()（批量导出链路）。
      if (this.libSelect) {
        Row({ space: 10 }) {
          // 描边红字，和实心的「导出」分开：一颗是收尾动作，一颗是破坏性的
          Text('删除')
            .fontSize(15)
            .fontColor(this.libPicked.length > 0 ? '#e5484d' : T.dim)
            .textAlign(TextAlign.Center)
            .height(48)
            .width(96)
            .borderRadius(24)
            .border({
              width: 1,
              color: this.libPicked.length > 0 ? '#e5484d' : '#333332'
            })
            .opacity(this.libPicked.length > 0 && !this.exporting ? 1 : T.disabled)
            .onClick(() => {
              if (this.libPicked.length > 0 && !this.exporting) {
                this.confirmRemovePicked();
              }
            })
          Text(this.libPicked.length > 0 ? `导出 ${this.libPicked.length} 张` : '导出')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(T.onSelection)
            .textAlign(TextAlign.Center)
            .height(48)
            .layoutWeight(1)
            .borderRadius(24)
            .backgroundColor(T.accent)
            .opacity(this.libPicked.length > 0 && !this.exporting ? 1 : T.disabled)
            .onClick(() => {
              if (this.libPicked.length > 0 && !this.exporting) {
                this.exportPicked();
              }
            })
        }
        .width('100%')
        .height(76)
        .padding({ left: 16, right: 16, bottom: 10 })
        .border({ width: { top: 1 }, color: '#1f1f1e' })
        .backgroundColor(CAM_BG)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(CAM_BG)
  }

  /** 图库里的一格。全部读 `this`，不靠按值参数刷新（见 @Builder 的坑）。 */
  @Builder
  libCell(p: Photo, i: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Image(p.thumb)
        .objectFit(ImageFit.Cover)
        .width('100%')
        .aspectRatio(1)
        .opacity(this.libSelect && this.libPicked.indexOf(i) < 0 ? 0.55 : 1)

      // 底部渐变 + 胶片标签（选择模式不画，免得和勾选框抢）
      if (!this.libSelect) {
        Row({ space: 5 }) {
          Row()
            .width(3)
            .height(11)
            .borderRadius(1.5)
            .backgroundColor(this.brandColorOf(p.filmStock, p.filmName))
          Text(this.filmModel(p.filmName))
            .fontSize(10.5)
            .fontColor('#eeeeee')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .height(30)
        .alignItems(VerticalAlign.Bottom)
        .padding({ left: 7, right: 6, bottom: 6 })
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [['#00000000', 0], ['#B8000000', 1]]
        })
        .position(this.cellFoot())
      }

      // 正在编辑的那张：一圈橙框
      if (!this.libSelect && this.hasPhoto && i === this.activeIndex) {
        Row()
          .width('100%')
          .height('100%')
          .border({ width: 2, color: T.accent })
          .hitTestBehavior(HitTestMode.None)
      }

      // 选择模式：右上角圆形勾选框
      if (this.libSelect) {
        Text(this.libPicked.indexOf(i) >= 0 ? '✓' : '')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(T.onSelection)
          .width(24)
          .height(24)
          .borderRadius(12)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.libPicked.indexOf(i) >= 0 ? T.accent : '#40000000')
          .border({
            width: 1.5,
            color: this.libPicked.indexOf(i) >= 0 ? T.accent : '#D9FFFFFF'
          })
          .margin({ top: 6, right: 6 })
      }
    }
    .width('100%')
    .aspectRatio(1)
    .clip(true)
    .onClick(() => {
      // 选择模式下点一张就是勾/取消，不切照片 ——
      // 这时候切照片会把界面跳走，勾选状态就白费了
      if (this.libSelect) {
        this.togglePick(i);
        return;
      }
      // 批量导出进行中：不切照片，切过去会打断队列（导出要靠切到每一张来渲染）
      if (this.batchList.length > 0) {
        this.meta = '正在导出，导完再打开照片';
        return;
      }
      // 和原来手机分支完全一样：拨到「调整」页再切照片
      this.view = 'edit';
      this.phoneTab = 2;
      this.switchTo(i);
    })
  }

  /** 图库格子里胶片标签贴底。 */
  private cellFoot(): Edges {
    return { left: 0, bottom: 0 };
  }

  /** 照片用的胶片对应的品牌色。引擎清单里查得到就用清单（能认出黑白片）。 */
  private brandColorOf(stockId: string, name: string): string {
    const hit: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === stockId);
    if (hit !== undefined) {
      return this.brandColor(hit);
    }
    const guess: Stock = { stock: stockId, name: name, stage: 'filming', type: '' };
    return this.brandColor(guess);
  }

  /** 「2 / 3」→ [2, 3]；格式不对给 [0, 0]。 */
  private exportParts(): number[] {
    const parts: string[] = this.exportProgress.split('/');
    if (parts.length !== 2) {
      return [0, 0];
    }
    const a: number = Number(parts[0].trim());
    const b: number = Number(parts[1].trim());
    return isNaN(a) || isNaN(b) ? [0, 0] : [a, b];
  }

  private exportTotal(): number {
    return this.exportParts()[1];
  }

  private exportDone(): boolean {
    const ab: number[] = this.exportParts();
    return ab[1] > 0 && ab[0] >= ab[1] && !this.exporting;
  }

  private exportPct(): number {
    const ab: number[] = this.exportParts();
    return ab[1] > 0 ? Math.min(100, Math.round(ab[0] / ab[1] * 100)) : 0;
  }

  /**
   * 手机图库的导出提示条导完几秒后自己收起。
   *
   * 只在手机档生效：平板顶栏也显示这个字符串，那边一直挂着是原来的行为，不动。
   * 收起前再对一次值 —— 这几秒里又开了一批的话，别把新进度抹掉。
   */
  private onExportProgress(): void {
    // 还有没存进相册的就不收：要等用户点「存到相册」或 ×（2026-11-23）
    if (!this.isPhone() || !this.exportDone() || this.unsavedExports().length > 0) {
      return;
    }
    const seen: string = this.exportProgress;
    setTimeout(() => {
      if (this.exportProgress === seen && this.exportDone()) {
        this.exportProgress = '';
      }
    }, 3000);
  }

  @Builder
  libraryGrid() {
    Column() {
      // 手机档才有这条头：平板上的图库只用来切照片，导出走顶栏的导出页。
      if (this.isPhone()) {
        Row({ space: 6 }) {
          Text(this.libSelect ? '取消' : '选择')
            .fontSize(13)
            .fontColor(this.libSelect ? T.dim : T.accent)
            .height(44)
            .padding({ left: 10, right: 10 })
            .opacity(this.photos.length === 0 ? T.disabled : 1)
            .onClick(() => {
              if (this.photos.length === 0) {
                return;
              }
              this.libSelect = !this.libSelect;
              // 退出选择模式要把勾选一起清掉，否则下次进来还留着上次的勾
              if (!this.libSelect) {
                this.libPicked = [];
              } else {
                // 进来时清掉上一次导出的进度，免得一直挂着「3 / 3」
                this.exportProgress = '';
              }
            })
          if (this.exportProgress.length > 0) {
            Text(this.exportProgress).fontSize(11).fontColor(T.accent)
          } else if (this.libSelect) {
            Text(`已选 ${this.libPicked.length}`).fontSize(11).fontColor(T.dim)
          }
          Blank()
          Text('添加更多')
            .fontSize(13)
            .fontColor(T.dim)
            .height(44)
            .padding({ left: 10, right: 10 })
            .onClick(() => { this.pickPhoto(); })
        }
        .width('100%')
        .height(48)
        .padding({ left: 6, right: 6 })
        .backgroundColor(T.ruleRegion)
      }
      Scroll() {
        Column() {
          if (this.photos.length === 0) {
            Text('还没有照片。点右上角「添加更多」从相册导入。')
              .fontSize(11)
              .fontColor(T.dim)
              .width('100%')
              .padding({ left: 14, top: 14 })
          }
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.photos, (p: Photo, i: number) => {
              Column() {
                // 勾选框盖在缩略图右上角。只在手机的选择模式下出现，
                // 平板那边这块还是原来的一张纯缩略图。
                Stack({ alignContent: Alignment.TopEnd }) {
                  Image(p.thumb)
                    .objectFit(ImageFit.Cover)
                    .width('100%')
                    .height(104)
                    .borderRadius(2)
                  if (this.isPhone() && this.libSelect) {
                    Text(this.libPicked.indexOf(i) >= 0 ? '✓' : '')
                      .fontSize(11)
                      .fontColor(T.onSelection)
                      .width(20)
                      .height(20)
                      .borderRadius(10)
                      .textAlign(TextAlign.Center)
                      .backgroundColor(this.libPicked.indexOf(i) >= 0 ? T.accent : '#00000066')
                      .border({
                        width: 1,
                        color: this.libPicked.indexOf(i) >= 0 ? T.accent : '#FFFFFFAA'
                      })
                      .margin({ top: 4, right: 4 })
                  }
                }
                .width('100%')
                .height(104)

                Text(p.name).fontSize(9).fontColor(T.text).margin({ top: 3 })
              }
              .width(156)
              .padding(6)
              .margin(6)
              .backgroundColor(T.ruleRegion)
              .border({
                width: this.isPhone() && this.libSelect && this.libPicked.indexOf(i) >= 0 ? 2 : 1,
                color: this.isPhone() && this.libSelect && this.libPicked.indexOf(i) >= 0
                  ? T.accent : T.rule
              })
              .borderRadius(3)
              .onClick(() => {
                // 选择模式下点一张就是勾/取消，不切照片 ——
                // 这时候切照片会把界面跳走，勾选状态就白费了
                if (this.isPhone() && this.libSelect) {
                  this.togglePick(i);
                  return;
                }
                this.view = 'edit';
                // 手机档不靠 view 渲染，得把页签也一起拨到「调整」，
                // 否则点了照片界面纹丝不动（看着像没响应）
                if (this.isPhone()) {
                  this.phoneTab = 2;
                }
                this.switchTo(i);
              })
            }, (p: Photo, i: number) => `lib-${i}-${p.name}`)
          }
          .width('100%')
          .padding({ left: 8, right: 8 })
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .justifyContent(FlexAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)

      // 选择模式下的操作条：全选 / 删除选中 / 导出选中。
      // 不做「导出到相册还是存文件」的二选一 —— 走的是已有的批量导出链路，
      // 导出完和「导出全部」落到同一个地方，不另开一套。
      //
      // 2026-11-30：这个判断原来写的是 `this.isPhone() && this.libSelect`，
      // 而 `libraryGrid()` 只在 `!isPhone()` 时才会渲染 —— 等于这条操作条
      // 从来没有出现过，平板进选择模式后既不能导出也不能删。改成只看 libSelect。
      if (this.libSelect) {
        Row({ space: 8 }) {
          Text(this.libPicked.length === this.photos.length ? '取消全选' : '全选')
            .fontSize(12)
            .fontColor(T.text)
            .height(44)
            .padding({ left: 12, right: 12 })
            .onClick(() => { this.selectAllLib(); })
          Blank()
          Text('删除选中')
            .fontSize(12)
            .fontColor(this.libPicked.length > 0 ? '#e5484d' : T.dim)
            .height(44)
            .padding({ left: 12, right: 12 })
            .onClick(() => {
              if (this.libPicked.length > 0) {
                this.confirmRemovePicked();
              }
            })
          Button(this.libPicked.length > 0
            ? `导出选中 ${this.libPicked.length} 张` : '导出选中')
            .height(44)
            .fontSize(13)
            .fontColor(T.onSelection)
            .backgroundColor(this.libPicked.length > 0 ? T.accent : T.dim)
            .enabled(this.libPicked.length > 0 && !this.exporting)
            .onClick(() => { this.exportPicked(); })
        }
        .width('100%')
        .height(60)
        .padding({ left: 12, right: 12 })
        .backgroundColor(T.ruleRegion)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** 勾/取消勾一张。 */
  private togglePick(i: number): void {
    const at: number = this.libPicked.indexOf(i);
    const next: number[] = this.libPicked.slice();
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(i);
    }
    this.libPicked = next;
  }

  private selectAllLib(): void {
    if (this.libPicked.length === this.photos.length) {
      this.libPicked = [];
      return;
    }
    const next: number[] = [];
    for (let i = 0; i < this.photos.length; i++) {
      next.push(i);
    }
    this.libPicked = next;
  }

  /**
   * 导出勾中的那几张。
   *
   * 不弹导出页 —— 那个页面是三栏的（方案 300vp + 画面 + 列表），377vp 的手机
   * 上根本放不下。手机这边直接按当前这套方案跑，进度回到图库头上去显示。
   */
  private exportPicked(): void {
    const queue: number[] = this.libPicked.slice();
    if (queue.length === 0) {
      return;
    }
    this.captureParams();
    this.libSelect = false;
    this.libPicked = [];
    this.startBatchFrom(queue);
  }

  // ---------------------------------------------------------------- 导出页 UI

  /** 改选中方案的某个字段（ArkTS 不支持部分对象字面量，所以分字段写）。 */
  private patchRecipe(i: number, name: string, format: string, quality: number,
                      longEdge: number, tokens: string[], separator: string): void {
    const next: Recipe[] = this.recipes.slice();
    next[i] = {
      id: next[i].id, name: name, format: format, quality: quality,
      longEdge: longEdge, tokens: tokens, separator: separator
    };
    this.recipes = next;
  }

  private setRecipeFormat(mime: string): void {
    const i: number = this.recipeIdx;
    const r: Recipe = this.recipes[i];
    this.patchRecipe(i, r.name, mime, mime === 'image/png' ? 100 : r.quality, r.longEdge,
      r.tokens, r.separator);
  }

  private setRecipeQuality(q: number): void {
    const i: number = this.recipeIdx;
    const r: Recipe = this.recipes[i];
    this.patchRecipe(i, r.name, r.format, q, r.longEdge, r.tokens, r.separator);
  }

  private setRecipeLongEdge(v: number): void {
    const i: number = this.recipeIdx;
    const r: Recipe = this.recipes[i];
    this.patchRecipe(i, r.name, r.format, r.quality, v, r.tokens, r.separator);
  }

  /** 勾/去勾一个文件名片段；至少留一个。 */
  private toggleToken(tok: string): void {
    const i: number = this.recipeIdx;
    const r: Recipe = this.recipes[i];
    const has: boolean = r.tokens.indexOf(tok) >= 0;
    if (has && r.tokens.length <= 1) {
      return;
    }
    const next: string[] = [];
    // 按固定顺序重建，保证文件名里片段次序稳定
    const all: string[] = ['name', 'film', 'print', 'date'];
    for (let k = 0; k < all.length; k++) {
      const t: string = all[k];
      if (t === tok ? !has : r.tokens.indexOf(t) >= 0) {
        next.push(t);
      }
    }
    this.patchRecipe(i, r.name, r.format, r.quality, r.longEdge, next, r.separator);
  }

  private addRecipe(): void {
    const r: Recipe = this.recipes[this.recipeIdx];
    const next: Recipe[] = this.recipes.slice();
    next.push({
      id: 'r' + Date.now(), name: r.name + ' 副本', format: r.format, quality: r.quality,
      longEdge: r.longEdge, tokens: r.tokens, separator: r.separator
    });
    this.recipes = next;
    this.recipeIdx = next.length - 1;
  }

  private removeRecipe(): void {
    if (this.recipes.length <= 1) {
      return;
    }
    const next: Recipe[] = this.recipes.slice();
    next.splice(this.recipeIdx, 1);
    this.recipes = next;
    this.recipeIdx = 0;
  }

  @Builder
  exportPage() {
    Column() {
      // ---- 顶栏
      Row({ space: 8 }) {
        Text('导出').fontSize(12).fontColor(T.text)
        Text(this.exportProgress.length > 0 ? this.exportProgress : '')
          .fontSize(9).fontColor(T.accent)
        Blank()
        Text(`${this.photos.length} 张`).fontSize(9).fontColor(T.dim)
        Text('关闭')
          .fontSize(10).fontColor(T.text)
          .backgroundColor(T.ruleRegion).borderRadius(3)
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .onClick(() => { this.exportOpen = false; })
        Text('导出当前')
          .fontSize(10).fontColor(T.text)
          .backgroundColor(T.ruleRegion).borderRadius(3)
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .enabled(!this.exporting && this.hasPhoto && this.batchList.length === 0)
          .opacity(this.exporting || !this.hasPhoto || this.batchList.length > 0 ? T.disabled : 1)
          .onClick(() => {
            if (this.batchList.length === 0) {
              this.exportCurrent();
            }
          })
        Text(this.batchList.length > 0 ? '导出中…' : '导出全部')
          .fontSize(10).fontColor(T.onSelection)
          .backgroundColor(this.batchList.length > 0 ? T.dim : T.accent)
          .borderRadius(3)
          .padding({ left: 12, right: 12, top: 3, bottom: 3 })
          .onClick(() => { this.startBatch(); })
      }
      .width('100%')
      .height(38)
      .padding({ left: 10, right: 10 })
      .backgroundColor(T.ruleRegion)

      Row() {
        // ---- 左：方案与设置
        Scroll() {
          Column() {
            this.headExport('导出方案')
            Column() {
              ForEach(this.recipes, (r: Recipe, i: number) => {
                Row() {
                  Text(r.name).fontSize(10)
                    .fontColor(i === this.recipeIdx ? T.onSelection : T.dim)
                    .layoutWeight(1).maxLines(1)
                }
                .width('100%')
                .height(24)
                .padding({ left: 8, right: 8 })
                .backgroundColor(i === this.recipeIdx ? T.selection : Color.Transparent)
                .onClick(() => { this.recipeIdx = i; })
              }, (r: Recipe, i: number) => `rc-${r.id}-${i === this.recipeIdx}`)

              Row({ space: 6 }) {
                Blank()
                Text('＋').fontSize(12).fontColor(T.dim)
                  .padding({ left: 6, right: 6 })
                  .onClick(() => { this.addRecipe(); })
                Text('－').fontSize(12).fontColor(this.recipes.length > 1 ? T.dim : T.rule)
                  .padding({ left: 6, right: 6 })
                  .onClick(() => { this.removeRecipe(); })
              }
              .width('100%')
              .height(22)
              .padding({ right: 8 })
            }
            .width('100%')

            Divider().color(T.rule).strokeWidth(0.5)

            // ---- 格式与尺寸
            this.headExport('格式与尺寸')
            Column() {
              this.segRow({
                labels: ['JPEG', 'PNG'],
                selected: this.recipes[this.recipeIdx].format === 'image/png' ? 1 : 0,
                keys: 'efmt',
                onPick: (i: number) => { this.setRecipeFormat(i === 0 ? 'image/jpeg' : 'image/png'); }
              })

              Column() {
                Row() {
                  Text('质量').fontSize(10).fontColor(T.dim).width(60)
                  Text(this.recipes[this.recipeIdx].quality.toFixed(0))
                    .fontSize(10)
                    .fontColor(this.recipes[this.recipeIdx].format === 'image/jpeg' ? T.text : T.dim)
                    .width(40).textAlign(TextAlign.End)
                }
                .width('100%')
                Slider({
                  value: this.recipes[this.recipeIdx].quality, min: 10, max: 100, step: 5,
                  style: SliderStyle.OutSet
                })
                  .width('100%')
                  .selectedColor(T.accent)
                  .trackColor(T.rule)
                  .trackThickness(2)
                  .height(20)
                  .enabled(this.recipes[this.recipeIdx].format === 'image/jpeg')
                  .onChange((v: number) => { this.setRecipeQuality(v); })
              }
              .width('100%')
              .padding({ left: 8, right: 8 })
              .opacity(this.recipes[this.recipeIdx].format === 'image/jpeg' ? 1 : T.disabled)

              Row() {
                Text('长边').fontSize(10).fontColor(T.dim).width(60)
                Blank()
                Text(this.recipes[this.recipeIdx].longEdge === 0
                  ? '原始' : `${this.recipes[this.recipeIdx].longEdge} px`)
                  .fontSize(10).fontColor(T.text)
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })

              this.segRow({
                labels: ['原始', '3000', '4000', '6000'],
                selected: this.recipes[this.recipeIdx].longEdge === 0 ? 0
                  : (this.recipes[this.recipeIdx].longEdge === 3000 ? 1
                    : (this.recipes[this.recipeIdx].longEdge === 4000 ? 2 : 3)),
                keys: 'elng',
                onPick: (i: number) => {
                  this.setRecipeLongEdge(i === 0 ? 0 : (i === 1 ? 3000 : (i === 2 ? 4000 : 6000)));
                }
              })
            }
            .width('100%')

            Divider().color(T.rule).strokeWidth(0.5)

            // ---- 命名
            this.headExport('命名')
            Column() {
              Row({ space: 4 }) {
                ForEach(['name', 'film', 'print', 'date'], (tok: string) => {
                  Text(NAME_TOKEN_LABEL.get(tok) as string)
                    .fontSize(9)
                    .fontColor(this.recipes[this.recipeIdx].tokens.indexOf(tok) >= 0 ? T.onSelection : T.secondary)
                    .backgroundColor(this.recipes[this.recipeIdx].tokens.indexOf(tok) >= 0 ? T.accent : T.ruleRegion)
                    .borderRadius(2)
                    .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                    .onClick(() => { this.toggleToken(tok); })
                }, (tok: string) => `tk-${tok}-${this.recipes[this.recipeIdx].tokens.indexOf(tok) >= 0}`)
              }
              .width('100%')
              .padding({ left: 8, right: 8, top: 2, bottom: 4 })

              Row() {
                Text('示例').fontSize(9).fontColor(T.dim).width(40)
                Text(this.recipeSample()).fontSize(9).fontColor(T.secondary).layoutWeight(1).maxLines(1)
              }
              .width('100%')
              .padding({ left: 8, right: 8, bottom: 6 })
            }
            .width('100%')

            Divider().color(T.rule).strokeWidth(0.5)

            // ---- 摘要与日志
            this.headExport('摘要')
            Column() {
              Text('文件即画布上的画面：裁剪、旋转与显影后调色都写进文件。')
                .fontSize(9).fontColor(T.dim).width('100%')
                .padding({ left: 8, right: 8, bottom: 4 })
              ForEach(this.exportLog, (line: string, i: number) => {
                Text(line).fontSize(9).fontColor(T.secondary).width('100%')
                  .padding({ left: 8, right: 8 })
              }, (line: string, i: number) => `el-${i}-${line.length}`)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

          Divider().color(T.rule).strokeWidth(0.5)

          // ---- 输出：写进系统相册 / 另存到文件
          //
          // 相册必须走 SaveButton —— 它会在点击瞬间给一次临时授权，
          // 直接调 MediaAssetChangeRequest 会报 Internal system error
          // （WRITE_IMAGEVIDEO 是 ACL 受限权限，普通应用申请不到）。
          this.headExport('输出')
          Column({ space: 6 }) {
            if (this.exportedPath.length > 0) {
              SaveButton({
                icon: SaveIconStyle.FULL_FILLED,
                text: SaveDescription.SAVE_IMAGE,
                buttonType: ButtonType.Capsule
              })
                .width('100%')
                .height(30)
                .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
                  if (result === SaveButtonOnClickResult.SUCCESS) {
                    this.saveToGallery();
                  } else {
                    this.log('相册写入未获授权');
                  }
                })
              Button('另存为…')
                .width('100%')
                .height(30)
                .fontSize(10)
                .fontColor(T.text)
                .backgroundColor(T.rule)
                .onClick(() => { this.saveAs(); })
              Text(this.exportBatchPaths.length > 1
                ? `本次导出 ${this.exportBatchPaths.length} 张，存相册 / 另存为会处理全部` +
                  (this.unsavedExports().length < this.exportBatchPaths.length
                    ? ` · 已存 ${this.exportBatchPaths.length - this.unsavedExports().length} 张` : '')
                : this.exportedPath)
                .fontSize(8)
                .fontColor(T.dim)
                .width('100%')
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            } else {
              Text('先导出一次，再保存到相册或另存为。')
                .fontSize(9)
                .fontColor(T.dim)
                .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 8, right: 8, bottom: 10 })
          .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width(300)
        .height('100%')
        // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
        .edgeEffect(EdgeEffect.Spring)
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)
        .backgroundColor(T.card)

        // ---- 中：当前画面
        Column() {
          if (this.pixmap !== undefined) {
            Image(this.pixmap).objectFit(ImageFit.Contain).layoutWeight(1).width('100%')
          } else {
            Text('还没有载入照片').fontSize(10).fontColor(T.dim)
          }
          Text(this.exportNote.length > 0 ? this.exportNote : this.recipeSample())
            .fontSize(9).fontColor(T.dim).margin({ top: 4, bottom: 6 })
        }
        .layoutWeight(1)
        .height('100%')
        .justifyContent(FlexAlign.Center)

        // ---- 右：批量列表
        Scroll() {
          Column({ space: 4 }) {
            ForEach(this.photos, (p: Photo, i: number) => {
              Row({ space: 6 }) {
                Image(p.thumb).objectFit(ImageFit.Cover).width(44).height(32).borderRadius(2)
                Text(p.name).fontSize(9)
                  .fontColor(i === this.activeIndex ? T.onSelection : T.dim)
                  .layoutWeight(1).maxLines(2)
              }
              .width('100%')
              .padding(3)
              .backgroundColor(i === this.activeIndex ? T.selection : T.ruleRegion)
              .border({ width: 1, color: i === this.activeIndex ? T.accent : T.rule })
              .borderRadius(3)
              .onClick(() => { this.switchTo(i); })
            }, (p: Photo, i: number) => `ex-${i}-${p.name}`)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(6)
        }
        .width(190)
        .height('100%')
        // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
        .edgeEffect(EdgeEffect.Spring)
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)
        .backgroundColor(T.card)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(T.ground)
  }

  /** 导出页里的小标题（不带折叠，导出页的分组一直是展开的）。 */
  @Builder
  headExport(title: string) {
    Text(title)
      .fontSize(10.5)
      .fontColor(T.text)
      .width('100%')
      .height(26)
      .padding({ left: 8 })
  }

  build() {
    // 「关于」盖在 shell 之上而不是替换它：替换会销毁 phoneShell 里的
    // CameraView，相机会话跟着关掉，返回后要重新申请权限、重开预览流。
    Stack() {
      if (this.isPhone()) {
        this.phoneShell()
      } else {
        this.tabletShell()
      }
      if (this.aboutOpen) {
        AboutPage({
          topInset: this.topInset,
          bottomInset: this.bottomInset,
          onClose: (): void => { this.aboutOpen = false; }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 手机档：相机优先。
   *
   * 和桌面的三栏工作台是两套东西 —— 手机屏幕放不下左参数 / 中画布 / 右分组，
   * 硬塞进去只会得到一堆 12vp 的触控目标和看不清的 10px 字号（真机量过：
   * 「配光」的点击区只有 11.7vp，规范要求 44vp）。
   *
   * 所以这里按参考图的层级重排：一条 56vp 顶栏、一块占满的取景器、一条
   * 配方带、一行快门。参数调整放到「调整」页签里去，不在这里挤。
   */
  /**
   * 手机取景器页的顶栏：
   *
   *   闪光 · 网格 ｜ PORTRA 400 · 135 ｜ ⋯
   *
   * 原来这里是「打开 · 配光 · 调整 · 导出」四个文字按钮，而闪光/网格/翻转
   * 叠在取景画面上。现在反过来：取景器里不放控件，顶栏只放跟"拍"有关的
   * 开关和一行状态，入口收进「⋯」（见 cameraMenu）。
   * 「配光」那颗已经整个删掉了（2026-11-30），见 adjustPage 的说明。
   */
  @Builder
  cameraTopBar() {
    // 闪光灯：开着垫一层暖色底；这颗镜头没有闪光灯时置灰且不响应
    Row() {
      ToolIcon({
        kind: 'flash',
        color: !this.camFlashReady ? '#5a5a5a' : (this.camFlashOn ? T.accent : T.dim),
        side: 22
      })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundColor(this.camFlashOn && this.camFlashReady ? '#2Ef0b96e' : Color.Transparent)
    .onClick(() => {
      if (this.camFlashReady) {
        this.camFlashOn = !this.camFlashOn;
      }
    })
    // 三分法网格
    Row() {
      ToolIcon({ kind: 'grid', color: this.camGrid ? T.accent : T.dim, side: 22 })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .onClick(() => { this.camGrid = !this.camGrid; })

    // 中间读数：胶片 · 画幅。引擎没起来时说实话。
    // 分两个 Text 写而不在 Text 里套 if：Span 外面包条件渲染不保险。
    if (this.stocks.length === 0) {
      Text('胶片载入中')
        .fontSize(12)
        .letterSpacing(1.4)
        .fontColor(T.dim)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
    } else {
      Text() {
        Span(this.filmModelUpper())
          .fontColor(T.text)
          .fontWeight(FontWeight.Medium)
        Span('  ·  ' + this.camFrameLabel())
          .fontColor(T.dim)
      }
      .fontSize(12)
      .letterSpacing(1.4)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
    }

    // 右侧留一个 44 的空位和左边两颗对称，读数才落在正中
    Row().width(44).height(44)
    Row() {
      ToolIcon({ kind: 'more', color: T.text, side: 22 })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .borderRadius(22)
    .bindMenu(this.cameraMenu())
  }

  /**
   * 取景器页「⋯」菜单：原来顶栏那四个入口（打开 / 调整 / 导出 / 反馈）。
   *
   * 要先有照片才能用的项置灰并写明原因 —— 点了没反应会被当成坏了。
   */
  private cameraMenu(): MenuElement[] {
    const items: MenuElement[] = this.openMenuItems().slice();
    items.push({
      value: '调整当前照片',
      action: (): void => { this.phoneTab = 2; }
    });
    items.push({
      value: this.exporting ? '导出中…' : (this.photos.length === 0 ? '导出（还没有照片）' : '导出…'),
      enabled: !this.busy && this.photos.length > 0,
      action: (): void => {
        this.captureParams();
        this.exportProgress = '';
        this.phoneTab = 1;
        this.libSelect = true;
        this.libPicked = [];
      }
    });
    // 帮助与反馈（2026-11-23）：点开弹一个小对话框写邮箱，可以一键复制
    items.push({
      value: '帮助与反馈',
      action: (): void => { this.showFeedback(); }
    });
    // 关于与开源许可（2026-12-03）：GPL-3.0 §6 要求分发时能拿到源代码，
    // CC BY-SA 4.0 要求署名出现在「关于」页 —— 这两条都得有个能点到的入口。
    items.push({
      value: '关于与开源许可',
      action: (): void => { this.aboutOpen = true; }
    });
    return items;
  }

  /** 手机「帮助与反馈」：弹框显示邮箱，「复制邮箱」把它放进剪贴板。 */
  private showFeedback(): void {
    this.getUIContext().showAlertDialog({
      title: '帮助与反馈',
      message: `遇到问题或有建议，欢迎发邮件到：\n${FEEDBACK_EMAIL}`,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '关闭',
        action: (): void => {}
      },
      secondaryButton: {
        value: '复制邮箱',
        action: (): void => { this.copyFeedbackEmail(); }
      }
    });
  }

  private copyFeedbackEmail(): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, FEEDBACK_EMAIL);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.getUIContext().getPromptAction().showToast({ message: '邮箱已复制', duration: 1500 });
      }).catch((e: BusinessError) => {
        this.log('复制邮箱失败：' + e.message);
      });
    } catch (e) {
      this.log('复制邮箱失败：' + JSON.stringify(e));
    }
  }

  /** 「Kodak Portra 400」→「Kodak」。只有一个词（没有品牌）时给空串。 */
  private filmBrand(name: string): string {
    const at: number = name.indexOf(' ');
    return at < 0 ? '' : name.substring(0, at);
  }

  /** 「Kodak Portra 400」→「Portra 400」。 */
  private filmModel(name: string): string {
    const at: number = name.indexOf(' ');
    return at < 0 ? name : name.substring(at + 1);
  }

  /** 相机页顶栏读数：下一张用的那卷（不是当前打开那张照片的）。 */
  private filmModelUpper(): string {
    return this.filmModel(this.camFilmName).toUpperCase();
  }

  /**
   * 相机页顶栏的画幅：新照片一律从默认画幅开始（`film_format_mm` = 35 → 135），
   * 所以这里写默认的那个，不读当前照片的 frameIdx。
   */
  private camFrameLabel(): string {
    return FRAMES[2];
  }

  /** 画幅名。不在预设表里（-1）就写「自定义」。 */
  private frameLabel(): string {
    return this.frameIdx >= 0 && this.frameIdx < FRAMES.length ? FRAMES[this.frameIdx] : '自定义';
  }

  /** 取景器左下角的片边字：胶片全名 ▸ 下一张的张数。 */
  private edgeText(): string {
    if (this.stocks.length === 0) {
      return '';
    }
    return `${this.camFilmName.toUpperCase()} ▸ ${this.photos.length + 1}`;
  }

  /**
   * 胶片卡左边那道品牌色。黑白片一律灰（和品牌无关，黑白就是黑白）。
   * 不认识的品牌给中性灰，不硬凑颜色。
   */
  private brandColor(s: Stock): string {
    if (s.channelModel === 'bw') {
      return '#9a9a98';
    }
    const n: string = s.name.toLowerCase();
    if (n.startsWith('kodak')) {
      return '#e7b416';
    } else if (n.startsWith('fuji')) {
      return '#3aa05b';
    } else if (n.startsWith('cinestill')) {
      return '#d64541';
    } else if (n.startsWith('ilford')) {
      return '#9a9a98';
    }
    return '#6e6e6c';
  }

  /**
   * 照片页（点开一张之后）的顶栏，照参考图：
   *
   *   ‹ 照片 ｜ 冲洗|编辑 ｜ 对照·重拍·裁切
   *
   * 「冲洗」管的是怎么显影（胶片/相纸/显影参数，改一次要重跑引擎），
   * 「编辑」管的是显影完之后怎么调（Layer 2 调色层，拖着走跟手）。
   * 这两个页签必须分家 —— 混在一条工具条里，用户分不清"改这个会不会等半秒"。
   */
  @Builder
  photoTopBar() {
    // ‹：回取景器。原来右边还有一颗「重拍」做同一件事，去掉了
    Row() {
      ToolIcon({ kind: 'back', color: T.text, side: 22 })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .onClick(() => { this.phoneTab = 0; })
    // 占位：和右边两颗对称，页签才落在正中
    Row().width(44).height(44)

    // 冲洗 | 编辑：纯文字页签，选中项加粗 + 下方一道橙色短线
    Row({ space: 26 }) {
      Column() {
        Text('冲洗')
          .fontSize(16)
          .fontWeight(this.editMode ? FontWeight.Normal : FontWeight.Medium)
          .fontColor(this.editMode ? T.dim : T.text)
        Row()
          .width(18)
          .height(2.5)
          .borderRadius(2)
          .backgroundColor(this.editMode ? Color.Transparent : T.accent)
          .margin({ top: 5 })
      }
      .height(44)
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        if (this.editMode) {
          this.editMode = false;
          this.adjustTool = 0;
        }
      })
      Column() {
        Text('编辑')
          .fontSize(16)
          .fontWeight(this.editMode ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.editMode ? T.text : T.dim)
        Row()
          .width(18)
          .height(2.5)
          .borderRadius(2)
          .backgroundColor(this.editMode ? T.accent : Color.Transparent)
          .margin({ top: 5 })
      }
      .height(44)
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        if (!this.editMode) {
          this.editMode = true;
          this.adjustTool = 0;
        }
      })
    }
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)

    // 分屏对照（左原片 / 右成片，可拖分割线）
    Row() {
      ToolIcon({ kind: 'split', color: this.comparing ? T.accent : T.text, side: 22 })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .onClick(() => { this.toggleCompare(); })
    // 裁切：比例菜单（和左栏同一套）
    Row() {
      ToolIcon({ kind: 'crop', color: this.cropAspect !== 0 ? T.accent : T.text, side: 22 })
    }
    .justifyContent(FlexAlign.Center)
    .width(44)
    .height(44)
    .bindMenu(this.cropMenu())
  }

  /**
   * 裁切比例菜单。
   *
   * 平板左栏的「裁切」是一个分组，手机上没有那块地方，收成这颗按钮的菜单。
   * 项和 `ASPECTS` 一一对应，选中项打勾 —— 不给勾的话点完看不出生效没有。
   */
  private cropMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    for (let i = 0; i < ASPECTS.length; i++) {
      const mark: string = i === this.cropAspect ? '✓ ' : '   ';
      items.push({
        value: mark + ASPECTS[i],
        action: () => {
          this.pushUndo('geo');
          this.cropAspect = i;
          this.applyGeometry();
        }
      });
    }
    return items;
  }

  @Builder
  phoneShell() {
    Column() {
      // ---- 顶栏 56vp（平板是 38vp，手机上要放大到能点）
      //
      // 两套：拍照/图库用「打开·配光·调整·导出」（配光那颗已移除），
      // 照片页换成参考图那种「‹ 照片 | 冲洗|编辑 | 对照·重拍·裁切」。
      // 照片页是独立的一个界面，
      // 顶栏要表达的是"这一步在改什么"，不再是"去哪个页签"。
      Row({ space: 6 }) {
        if (this.phoneTab === 2) {
          this.photoTopBar()
        } else if (this.phoneTab === 1) {
          // 图库页单独一条：‹ 拍照 ｜ 图库 · N 张 ｜ ＋ 选择（选择模式换成 取消｜已选｜全选）
          this.libraryTopBar()
        } else {
          // 取景器页单独一条：左闪光/网格，中间胶片读数，右「⋯」菜单
          this.cameraTopBar()
        }
      }
      .width('100%')
      .height(56)
      .padding({ left: 6, right: 6 })
      // 三个页签统一纯黑
      .backgroundColor(CAM_BG)

      // ---- 内容区，占满中间。三个页签互斥，不要试着同时留着 ——
      // 取景器一旦挂上去就会独占相机会话，藏起来（而不是销毁）会让相机
      // 一直开着耗电，所以这里用 if/else 真销毁。
      if (this.phoneTab === 0) {
        CameraView({
          onShot: (uri: string): void => { this.useShot(uri); },
          shootTick: this.shootTick,
          flipTick: this.flipTick,
          edgeText: this.edgeText(),
          grid: this.camGrid,
          flashOn: this.camFlashOn,
          flashReady: this.camFlashReady,
          ready: this.camReady
        })
          .layoutWeight(1)
          .width('100%')
      } else if (this.phoneTab === 1) {
        // 图库：手机用自己的 phoneLibrary()（自带 layoutWeight(1)）。
        // 平板仍然是 libraryGrid()，那段一个字没改。
        this.phoneLibrary()
      } else {
        // 调整页：成片 + 信息行 + 工具轮播 + 面板 + 底部条。
        //
        // 原来是"一整条长滚动列表，把所有参数一次铺完"，照着参考图改成了
        // 工具轮播：一次只开一个面板。实现在 adjustPage()。
        this.adjustPage()
      }

      // ---- 配方条 + 快门行：只有取景器页才给。
      // 图库页用不上（在那儿选照片），调整页也用不上（成片已经显影完了，
      // 换配方要回取景器重拍）—— 硬留着只是占掉 140vp 的调整空间。
      if (this.phoneTab === 0) {
      // ---- 胶片条：左右滑动换卷。
      //
      // 这里列的是**引擎给的胶片**（`stage === 'filming'`），不是用户存下的
      // 配方。手机上没有左栏可以展开，胶片条是唯一切胶片的入口 ——
      // 挂 `presets` 的话，新装的应用一个配方都没有，这条带子就是空的。
      //
      // 换卷只改 `filmStock`，不重渲染：取景器里是实景预览，配方等按下
      // 快门才由引擎套上去。`switchStock()` 自己会在没照片时提前返回。
      //
      // 用 List 而不是 Scroll + Row：胶片是按字母序排的，默认那卷
      // （Kodak Portra 400）在列表很后面，真机上量到它整条落在可视区外 ——
      // 条子里找不到自己选的是哪一卷。List 能按序号滚过去。
      List({ space: 8, scroller: this.filmScroller }) {
        // 引擎还没吐出胶片清单时：三张占位卡 + 一句实话，
        // 别留一条空带子让人以为界面坏了
        if (this.stocks.length === 0) {
          ForEach([0, 1, 2], (k: number) => {
            ListItem() {
              Row()
                .width(104)
                .height(52)
                .borderRadius(14)
                .backgroundColor('#151514')
            }
          }, (k: number) => `phone-film-ghost-${k}`)
          ListItem() {
            Text('胶片载入中…')
              .fontSize(12)
              .fontColor(T.dim)
              .height(52)
              .padding({ left: 4, right: 12 })
          }
        }
        ForEach(this.films(), (s: Stock, i: number) => {
          ListItem() {
            // 一卷一卷的胶片：左边一道品牌色，小字品牌、大字型号。
            // 选中只给白边 + 稍亮的底（和编辑页工具卡的选中态同一套语言），
            // 不再整块填白 —— 白药丸在黑底上太跳，盖过了取景画面。
            Row({ space: 9 }) {
              Row()
                .width(4)
                .height(26)
                .borderRadius(2)
                .backgroundColor(this.brandColor(s))
              Column() {
                if (this.filmBrand(s.name).length > 0) {
                  Text(this.filmBrand(s.name).toUpperCase())
                    .fontSize(10)
                    .letterSpacing(1)
                    .fontColor(T.dim)
                    .maxLines(1)
                }
                Text(this.filmModel(s.name))
                  .fontSize(14)
                  .fontWeight(s.stock === this.camFilm ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(s.stock === this.camFilm ? T.text : '#d6d4d0')
                  .maxLines(1)
              }
              .alignItems(HorizontalAlign.Start)
            }
            .height(52)
            .constraintSize({ minWidth: 104 })
            .padding({ left: 10, right: 13 })
            .borderRadius(14)
            .backgroundColor(s.stock === this.camFilm ? CAM_CARD_ON : CAM_CARD)
            .border({
              width: 1.5,
              color: s.stock === this.camFilm ? T.selection : Color.Transparent
            })
            .onClick(() => { this.pickCamFilm(s.stock, s.name); })
          }
        }, (s: Stock) => `phone-film-${s.stock}-${s.stock === this.camFilm}`)
      }
      .width('100%')
      .height(76)
      .listDirection(Axis.Horizontal)
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Off)
      .padding({ left: 14, right: 14 })
      .alignListItem(ListItemAlign.Center)
      .backgroundColor(CAM_BG)
      .onAppear(() => { this.revealFilm(); })

      // ---- 快门行：左最近一张 / 中快门 / 右翻转镜头
      Row() {
        // 左：最近一张的缩略图，点它进图库。没有照片时放一个相册图标，
        // 也能点进图库 —— 原来右边那个文字「图库」去掉了，入口统一在这。
        if (this.photos.length > 0 && this.activeIndex >= 0 && this.activeIndex < this.photos.length) {
          Image(this.photos[this.activeIndex].thumb)
            .width(50)
            .height(50)
            .borderRadius(12)
            .objectFit(ImageFit.Cover)
            .border({ width: 1.5, color: '#E6FFFFFF' })
            .onClick(() => { this.phoneTab = 1; })
        } else {
          Row() {
            ToolIcon({ kind: 'gallery', color: T.dim, side: 22 })
          }
          .justifyContent(FlexAlign.Center)
          .width(50)
          .height(50)
          .borderRadius(12)
          .backgroundColor(CAM_CARD)
          .border({ width: 1.5, color: '#383837' })
          .onClick(() => { this.phoneTab = 1; })
        }
        Blank()
        // 中：快门。白色外环 + 暖橙实心：外环让它读起来像能按的按钮，
        // 橙色和片边字、闪光灯开态同一个强调色。相机没起好时整颗压暗。
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width(80)
            .height(80)
            .borderRadius(40)
            .border({ width: 3, color: Color.White })
          Row()
            .width(64)
            .height(64)
            .borderRadius(32)
            .backgroundColor(T.accent)
        }
        .width(80)
        .height(80)
        .opacity(this.camReady ? 1 : 0.45)
        .onClick(() => {
          if (this.camReady) {
            this.shootTick = this.shootTick + 1;
          }
        })
        Blank()
        // 右：翻转镜头（原来在取景器右下角）
        Row() {
          ToolIcon({ kind: 'flip', color: T.text, side: 24 })
        }
        .justifyContent(FlexAlign.Center)
        .width(50)
        .height(50)
        .borderRadius(25)
        .backgroundColor(CAM_CARD_ON)
        .onClick(() => { this.flipTick = this.flipTick + 1; })
      }
      .width('100%')
      .height(120)
      .padding({ left: 30, right: 30, bottom: 10 })
      .backgroundColor(CAM_BG)
      }
    }
    .width('100%')
    .height('100%')
    // 手机三个页签整页纯黑
    .backgroundColor(CAM_BG)
    // 顶部避让状态栏 / 挖孔，底部避让手势条
    .padding({ top: this.topInset, bottom: this.bottomInset })
    // 手机界面也要量窗口宽度（2026-11-23）：原来只有平板界面在量，平板一旦分屏变窄
    // 进了手机界面，恢复全屏后宽度没人更新，就一直卡在手机界面。
    .onAreaChange((_o: Area, n: Area) => {
      this.onWinResize(Number(n.width));
    })
  }

  /**
   * 能够上卷的胶片（引擎里 `stage === 'filming'` 那一批）。
   *
   * 相纸（`printing`）不进这条带子 —— 手机上拍完直接显影，印相这一步
   * 在「调整」页里由 `pairPaperToFilm` 自动配对，不需要单独选。
   */
  private films(): Stock[] {
    return this.stocks.filter((s: Stock): boolean => s.stage === 'filming');
  }

  /**
   * 把当前选中的胶片滚进可视区。
   *
   * 不做这件事的话，胶片条永远停在最左边（CineStill 800T 打头），而默认
   * 那卷 Kodak Portra 400 按字母序排在很后面 —— 真机上整条带子里找不到
   * 自己正在用哪一卷，只能盲滑。
   */
  private revealFilm(): void {
    const list: Stock[] = this.films();
    const at: number = list.findIndex((s: Stock): boolean => s.stock === this.camFilm);
    if (at < 0) {
      return;
    }
    // 放在下一帧再滚：onAppear 时 List 还没量完子项，直接滚会被吞掉
    setTimeout(() => {
      try {
        // 往左留一格，让相邻的卷也露个边，暗示还能滑
        this.filmScroller.scrollToIndex(Math.max(0, at - 1));
      } catch (e) {
      }
    }, 0);
  }

  /**
   * 在胶片条上换卷。
   *
   * 和左栏 `stockRow` 走同一套动作：压 undo 快照 → 改卷 → 配对相纸 →
   * 重算。少任何一步都会出问题 —— 不压栈就撤不回，不配对相纸就会拿
   * 彩负的相纸去印正片。
   */
  private pickFilm(stockId: string, name: string): void {
    if (stockId === this.filmStock) {
      return;
    }
    this.pushUndo('stock');
    this.filmStock = stockId;
    this.filmName = name;
    this.pairPaperToFilm(stockId);
    this.switchStock();
  }

  /**
   * 相机页胶片条换卷：只改「下一张用的胶片」，不碰当前照片、不压撤销、不重渲染。
   * 相纸按 `pairPaperToFilm` 同一条规则配（黑白片配黑白纸，彩色配彩色，正片不换）。
   */
  private pickCamFilm(stockId: string, name: string): void {
    if (stockId === this.camFilm) {
      return;
    }
    this.camFilm = stockId;
    this.camFilmName = name;
    const paper: string[] = this.pairedPaper(stockId, this.camPrint, this.camPrintName);
    this.camPrint = paper[0];
    this.camPrintName = paper[1];
    this.saveCamFilm();
    this.log(`下一张用 ${name} / ${this.camPrintName}`);
  }

  /** 和 `pairPaperToFilm` 同一条规则，但只算结果、不改状态。返回 [相纸 id, 名字]。 */
  private pairedPaper(filmId: string, curId: string, curName: string): string[] {
    const film: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === filmId);
    if (film === undefined || film.type === 'positive') {
      return [curId, curName];
    }
    const paper: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === curId);
    if (paper !== undefined && paper.channelModel === film.channelModel) {
      return [curId, curName];
    }
    const target: string = film.channelModel === 'bw' ? 'ilford_multigrade_iv_rc' : 'kodak_portra_endura';
    const next: Stock | undefined = this.stocks.find((s: Stock): boolean => s.stock === target);
    return next !== undefined ? [next.stock, next.name] : [curId, curName];
  }

  private async saveCamFilm(): Promise<void> {
    if (this.store === undefined) {
      return;
    }
    try {
      await this.store.put('camFilm', JSON.stringify({
        f: this.camFilm, fn: this.camFilmName, p: this.camPrint, pn: this.camPrintName
      }));
      await this.store.flush();
    } catch (e) {
      this.log('保存相机胶片失败');
    }
  }

  /** 新照片该用哪卷：手机用相机页选的；平板没有相机页，沿用当前胶片（原行为）。 */
  private newPhotoStock(): string[] {
    if (this.isPhone()) {
      return [this.camFilm, this.camFilmName, this.camPrint, this.camPrintName];
    }
    return [this.filmStock, this.filmName, this.printStock, this.printName];
  }

  // ------------------------------------------------------ 手机「调整」页

  /**
   * 手机点开一张照片后的操作页，照着参考图的形态排：
   *
   *   成片 → 信息行 → 工具轮播 → 选中工具的面板 → 底部条
   *
   * 和原来那版最大的区别是**一次只开一个面板**。原来是把平板右栏的 8 个分组
   * 一股脑铺成一条长列表，在 377vp 的手机上要滑十几屏才到底，找"色温"得先
   * 记住它在第几屏。
   *
   * 2026-11-30：「配光」按钮已从手机和平板两处入口全部移除。它对应的是引擎的
   * `spk_solve`（桌面原版的 Process），但那个调用**只测不写** —— 曝光由
   * `auto_exposure` 每帧自己套用，中性滤色包由相纸库在每次 `set_params` 的
   * `digest()` 里重取，所以配光算出来的就是正在用的那一个值。实测（同源引擎，
   * portra_400/portra_endura）：按下前后整帧均值差 < 1/21000，即 0.004%，
   * 落在 grain 噪声里 —— 画面是真的一个像素都没变。它唯一会动的只有把手动
   * 「黄/品红」偏移归零，而那个功能在工具面板里本来就能做。
   * 留着只会让人以为按钮坏了，所以干脆去掉。要恢复的话：App 侧回滚这次改动，
   * worker / NAPI / 引擎的 solve 通路都还在（`spk_solve` 未删）。
   */
  @Builder
  adjustPage() {
    Column() {
      // ---- 成片：做成一张相纸，下边印胶片名和张数（和相机页片边字一套语言）。
      // 按住照片看原片，松手回成片；顶栏那颗分屏开关打开左右对照。
      Stack({ alignContent: Alignment.Center }) {
        if (this.photos.length === 0) {
          Column({ space: 6 }) {
            Text('还没有照片').fontSize(14).fontColor(T.dim)
            Text('回到取景器拍一张，或从图库导入').fontSize(12).fontColor(T.dim)
          }
        } else {
          // 照片直接铺在黑底上：不加相纸白边、片边字和阴影（2026-11-22 按用户要求去掉）
          // 放大缩小（2026-11-23）：缩放 / 平移量作用在照片这一层，裁切和手势挂在
          // 外面整块成片区上 —— 放大后照片可以铺满整块区域，不被它自己的框截住。
          // 相框（2026-11-23）：外框按相框比例塞进成片区，照片落在框里的洞上；
          // 相框是盖在上面的一块透明画布（不接触摸）。没有相框时外框就是照片本身。
          Stack({ alignContent: Alignment.TopStart }) {
            Stack({ alignContent: Alignment.Center }) {
              this.printImage()
            }
            .width(this.printInnerW())
            .height(this.printInnerH())
            .clip(true)
            .position({ x: this.phBox()[2], y: this.phBox()[3] })
            if (this.borderKind !== 0) {
              BorderOverlay({ sig: this.borderSig(this.phBox()[6], this.phBox()[7]) })
                .width('100%')
                .height('100%')
                .hitTestBehavior(HitTestMode.None)
            }
          }
          .width(this.phBox()[0])
          .height(this.phBox()[1])
          .translate({ x: this.phTx(), y: this.phTy() })
          .scale({ x: this.phZ(), y: this.phZ() })
        }

        // 引擎没出成片时给一句实话，别让人以为调整没生效
        if (this.pixmap === undefined && this.photos.length > 0) {
          Text('显影中')
            .fontSize(11)
            .fontColor('#ffffff')
            .backgroundColor('#99000000')
            .borderRadius(4)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .position(this.phCornerTL())
            .hitTestBehavior(HitTestMode.None)
        }
        // 右下角：平时不显示（2026-11-23 按用户要求去掉「按住看原片 · 双指缩放」），
        // 只在看原片 / 分屏对照 / 放大时显示当前状态 —— 否则按住时画面变了，
        // 却不知道看的是原片还是成片；放大后也不知道怎么还原。
        if (this.pixmap !== undefined && (this.showOriginal || this.comparing || this.phZ() > 1.01)) {
          Row({ space: 6 }) {
            Row()
              .width(6)
              .height(6)
              .borderRadius(3)
              .backgroundColor(this.showOriginal || this.comparing || this.phZ() > 1.01 ? T.accent : T.dim)
            Text(this.phHint())
              .fontSize(11)
              .fontColor(this.showOriginal || this.comparing || this.phZ() > 1.01 ? T.accent : T.dim)
          }
          .position(this.phCornerBR())
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      // 成片 : 面板 = 3 : 2（原 5 : 4，2026-11-22 按用户要求放大照片）。
      // 比例仍是定死的 —— 试过按工具切换，切工具时整排图标会在手指底下跳。
      // 面板放不下的部分（HSL 第三根、色轮的明度）交给面板的 Scroll 滚。
      .layoutWeight(3)
      .backgroundColor('#050505')
      .clip(true)
      .onAreaChange((_o: Area, n: Area) => {
        const w: number = Number(n.width);
        const h: number = Number(n.height);
        if (Math.abs(w - this.phAreaW) > 0.5) {
          this.phAreaW = w;
        }
        if (Math.abs(h - this.phAreaH) > 0.5) {
          this.phAreaH = h;
        }
      })
      .gesture(
        GestureGroup(GestureMode.Parallel,
          // 双指缩放：1×…5×，围绕画面中心缩放，平移量按比例跟着缩，
          // 手指底下的内容大致不跑
          PinchGesture({ fingers: 2 })
            .onActionStart(() => {
              if (this.comparing || this.photos.length === 0) {
                return;
              }
              this.pinching = true;
              this.zStart = this.phZoom;
              this.oxStart = this.phTx();
              this.oyStart = this.phTy();
            })
            .onActionUpdate((e: GestureEvent) => {
              if (!this.pinching) {
                return;
              }
              const nz: number = Math.max(1, Math.min(PH_ZOOM_MAX, this.zStart * e.scale));
              const r: number = this.zStart > 0 ? nz / this.zStart : 1;
              this.phZoom = nz;
              this.phOffX = this.oxStart * r;
              this.phOffY = this.oyStart * r;
            })
            .onActionEnd(() => { this.endPinch(); })
            .onActionCancel(() => { this.endPinch(); }),
          // 放大后单指拖着看；没放大时什么都不做（这块区域不在 Scroll 里，不会抢滚动）
          PanGesture({ fingers: 1, distance: 5 })
            .onActionStart(() => {
              if (this.comparing || this.phZoom <= 1.001) {
                this.panning = false;
                return;
              }
              this.panning = true;
              this.oxStart = this.phTx();
              this.oyStart = this.phTy();
            })
            .onActionUpdate((e: GestureEvent) => {
              if (!this.panning || this.pinching) {
                return;
              }
              this.phOffX = this.oxStart + e.offsetX;
              this.phOffY = this.oyStart + e.offsetY;
            })
            .onActionEnd(() => { this.endPan(); })
            .onActionCancel(() => { this.endPan(); }),
          // 双击：没放大时放大到 2.5× 并把点的位置拉到画面中间；放大着就还原
          TapGesture({ count: 2 })
            .onAction((e: GestureEvent) => { this.doubleTapZoom(e); })
        )
      )
      // 长按看原片：原来挂在照片上，现在挂到整块区域，放大后照样能按
      .parallelGesture(
        LongPressGesture({ repeat: false, duration: 220 })
          .onAction(() => {
            if (!this.pinching && !this.panning) {
              this.holdOriginal(true);
            }
          })
          .onActionEnd(() => { this.holdOriginal(false); })
          .onActionCancel(() => { this.holdOriginal(false); })
      )

      // ---- 信息行：左边一行等宽橙字「胶片 → 相纸 · 画幅」，右边改了几项。
      // 点整行展开原来那几行详情（原片尺寸、显影耗时、导出方案）。
      Column() {
        Row({ space: 10 }) {
          Text(this.recipeLine())
            .fontSize(11)
            .letterSpacing(1.6)
            .fontColor(T.accent)
            .fontFamily('monospace')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Row({ space: 6 }) {
            Row()
              .width(6)
              .height(6)
              .borderRadius(3)
              .backgroundColor(this.editedCount() > 0 ? T.accent : '#555555')
            Text(this.editedCount() > 0 ? `已改 ${this.editedCount()} 项` : '未调色')
              .fontSize(11.5)
              .fontColor(this.editedCount() > 0 ? T.text : T.dim)
          }
          Text(this.adjustInfoOpen ? '⌃' : '⌄')
            .fontSize(13)
            .fontColor(T.dim)
            .width(28)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .height(32)
        .padding({ left: 16, right: 6 })
        .onClick(() => { this.adjustInfoOpen = !this.adjustInfoOpen; })

        if (this.adjustInfoOpen) {
          Column({ space: 3 }) {
            Text(`${this.filmName} · ${this.printName}`)
              .fontSize(10).fontColor(T.dim).width('100%')
            Text(`原片 ${this.sourceNote.length > 0 ? this.sourceNote : '—'}` +
              ` · 显影 ${this.renderNote.length > 0 ? this.renderNote : '—'}`)
              .fontSize(10).fontColor(T.dim).width('100%')
            Text(`画幅 ${this.frameLabel()} · ${this.recipeSample()}`)
              .fontSize(10).fontColor(T.dim).width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })
        }
      }
      .width('100%')
      .backgroundColor(CAM_BG)
      .border({ width: { bottom: 1 }, color: '#1a1a19' })

      // ---- 工具条：编辑页分「光影 / 色彩」两组，一组一屏放下，不横滑；
      // 冲洗页一组「暗房」，旁边说清楚改这里要等。
      Column() {
        Row({ space: 16 }) {
          if (this.editMode) {
            ForEach(EDIT_GROUP_NAMES, (g: string, gi: number) => {
              Text(g)
                .fontSize(12)
                .letterSpacing(1)
                .fontColor(gi === this.editGroupOf() ? T.text : '#6d6d6b')
                .height(22)
                .onClick(() => {
                  if (gi !== this.editGroupOf()) {
                    this.adjustTool = EDIT_GROUPS[gi][0];
                  }
                })
            }, (g: string, gi: number) => `eg-${gi}-${gi === this.editGroupOf()}`)
          } else {
            Text('暗房')
              .fontSize(12)
              .letterSpacing(1)
              .fontColor(T.text)
              .height(22)
            // 右边原来有一句「改这里会重新显影，约半秒」/「相框只加在照片外面…」，
            // 2026-11-23 按用户要求去掉
          }
        }
        .width('100%')
        .height(18)
        .padding({ left: 16, right: 16 })

        Row() {
          if (this.editMode) {
            ForEach(EDIT_GROUPS[this.editGroupOf()], (ti: number) => {
              this.toolItem(PHONE_EDIT_ICONS[ti], EDIT_TOOLS[ti], ti, this.editToolEdited(ti))
            }, (ti: number) => `et-${ti}-${this.adjustTool === ti}-${this.editToolEdited(ti)}`)
          } else {
            ForEach(ADJUST_TOOLS, (name: string, i: number) => {
              this.toolItem(ADJUST_ICONS[i], name, i, i === 5 && this.borderKind !== 0)
            }, (name: string, i: number) => `at-${i}-${this.adjustTool === i}-${i === 5 && this.borderKind !== 0}`)
          }
        }
        .width('100%')
        .height(56)
        .padding({ left: 6, right: 6, top: 2 })
      }
      .width('100%')
      .height(78)
      .padding({ top: 4 })
      .backgroundColor(CAM_BG)

      // ---- 面板：一次只开一个。标题行写工具名，右边「重置」只重置这一个工具
      Scroll() {
        Column() {
          // 冲洗页不放这一行：工具名在工具条上已经高亮，又没有「重置」，
          // 它只是重复一遍、白占 40vp。编辑页留着（放「重置」和色调的子模式）。
          if (this.editMode) {
            Row({ space: 10 }) {
              Text(this.panelTitle())
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(T.text)
              // 色调有两组（高光与阴影 / 黑场与白场），在标题旁边切
              if (this.editMode && this.toolHasMenu()) {
                Row({ space: 3 }) {
                  Text(this.tonePair === 0 ? '高光与阴影' : '黑场与白场')
                    .fontSize(12)
                    .fontColor(T.accent)
                  Text('⌄').fontSize(11).fontColor(T.accent)
                }
                .height(28)
                .padding({ left: 10, right: 10 })
                .borderRadius(14)
                .backgroundColor(CAM_CARD)
                .bindMenu(this.toolSubMenu())
              }
              Blank()
              if (this.editMode) {
                Text('重置')
                  .fontSize(12)
                  .fontColor(T.text)
                  .height(28)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(14)
                  .backgroundColor(CAM_CARD)
                  .opacity(this.editToolEdited(this.adjustTool) ? 1 : T.disabled)
                  .onClick(() => { this.resetEditTool(); })
              }
            }
            .width('100%')
            .height(28)
            .padding({ left: 18, right: 18 })
            .margin({ top: 8 })
          }

          Column() {
            if (this.editMode) {
              this.editPanel()
            } else if (this.adjustTool === 0) {
              this.toolDevelop()
            } else if (this.adjustTool === 1) {
              // 解码 = 曝光 + 白平衡
              this.rightSection(1)
              this.rightSection(4)
            } else if (this.adjustTool === 2) {
              // 和编辑页同一块手机曲线（同一份曲线数据）。平板右栏仍是 curvePanel()
              this.curvePanelPhone()
            } else if (this.adjustTool === 3) {
              // 格式 = 画幅 / 基准边 / 尺寸
              this.rightSection(2)
            } else if (this.adjustTool === 5) {
              // 相框：缩略图横排 + 选项。不重新显影
              this.toolBorder()
            } else {
              this.toolEffects()
            }
          }
          .width('100%')
          // 冲洗页没有标题行，内容顶上补一点空
          .padding({ left: 8, right: 8, top: this.editMode ? 0 : 6 })
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(2)
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)
      .backgroundColor(CAM_BG)
      .border({ width: { top: 1 }, color: '#1a1a19' })

      // ---- 底部条：删除 · 撤销 · 重做 ……「完成」。
      // 删除留在最左、离「完成」最远，免得收尾时手滑点到。
      Row({ space: 4 }) {
        Row() {
          ToolIcon({ kind: 'trash', color: T.text, side: 22 })
        }
        .justifyContent(FlexAlign.Center)
        .width(44)
        .height(44)
        .opacity(this.photos.length > 0 ? 1 : T.disabled)
        .onClick(() => {
          if (this.photos.length > 0) {
            this.confirmRemove(this.activeIndex);
          }
        })
        Row().width(1).height(20).backgroundColor('#2a2a29').margin({ left: 2, right: 2 })
        Row() {
          ToolIcon({ kind: 'undo', color: T.text, side: 22 })
        }
        .justifyContent(FlexAlign.Center)
        .width(44)
        .height(44)
        .opacity(this.canUndo ? 1 : 0.35)
        .onClick(() => { this.undo(); })
        Row() {
          ToolIcon({ kind: 'redo', color: T.text, side: 22 })
        }
        .justifyContent(FlexAlign.Center)
        .width(44)
        .height(44)
        .opacity(this.canRedo ? 1 : 0.35)
        .onClick(() => { this.redo(); })
        Blank()
        // 完成 = 收起这一步，回图库。所有调整都是即时生效的，这颗不是"提交"
        Text('完成')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(T.onSelection)
          .height(40)
          .padding({ left: 22, right: 22 })
          .borderRadius(20)
          .backgroundColor(T.accent)
          .onClick(() => { this.phoneTab = 1; })
      }
      .width('100%')
      .height(56)
      .padding({ left: 8, right: 12 })
      .backgroundColor(CAM_BG)
      .border({ width: { top: 1 }, color: '#1a1a19' })
    }
    .width('100%')
    .layoutWeight(1)
    .backgroundColor(CAM_BG)
  }

  /**
   * 相纸里那张照片：成片 / 原片 / 分屏对照三选一。
   *
   * 外框（printInnerW × printInnerH）已经按成片的长宽比算好，所以这里一律用
   * Fill —— 和外框同比例，不会变形，也不会留黑边。
   */
  @Builder
  printImage() {
    if (this.comparing && this.compareBase !== undefined && this.pixmap !== undefined) {
      Image(this.pixmap)
        .objectFit(ImageFit.Cover)
        .width('100%')
        .height('100%')
      Column() {
        Image(this.compareBase)
          .objectFit(ImageFit.Cover)
          .width(this.printInnerW())
          .height(this.printInnerH())
      }
      .width(this.printInnerW() * this.comparePos)
      .height('100%')
      .clip(true)
      .alignItems(HorizontalAlign.Start)
      .position({ x: 0, y: 0 })
      // 分割线：1vp 的线 + 居中把手；响应区左右各放宽 12vp，手指够得着
      Stack({ alignContent: Alignment.Center }) {
        Row().width(1).height('100%').backgroundColor(T.accent)
        Row()
          .width(12)
          .height(26)
          .borderRadius(6)
          .backgroundColor(T.accent)
      }
      .width(1)
      .height('100%')
      .position({ x: this.printInnerW() * this.comparePos, y: 0 })
      .responseRegion({ x: -12, y: 0, width: 25, height: '100%' })
      .gesture(
        PanGesture({ fingers: 1, distance: 1 })
          .onActionStart(() => { this.compareStart = this.comparePos; })
          .onActionUpdate((e: GestureEvent) => {
            const w: number = this.printInnerW();
            if (w <= 0) {
              return;
            }
            const p: number = this.compareStart + e.offsetX / w;
            this.comparePos = Math.max(0.02, Math.min(0.98, p));
          })
      )
    } else if (this.showOriginal && this.compareBase !== undefined) {
      // compareBase 套过几何（旋转 / 裁切），方向和范围都和成片一致
      Image(this.compareBase)
        .objectFit(ImageFit.Cover)
        .width('100%')
        .height('100%')
    } else {
      // 两层：底下先铺导入时就有的缩略图，引擎渲好了再用成片盖上 ——
      // 只画成片的话，从按下快门到出图这一段这里是空的，看起来像照片丢了。
      if (this.activeIndex >= 0 && this.activeIndex < this.photos.length) {
        Image(this.photos[this.activeIndex].thumb)
          .objectFit(ImageFit.Cover)
          .width('100%')
          .height('100%')
      }
      if (this.pixmap !== undefined) {
        Image(this.pixmap)
          .objectFit(ImageFit.Cover)
          .width('100%')
          .height('100%')
          .opacity(this.loading ? 0.55 : 1)
      }
    }
  }

  // ---------------------------------------------------- 相框（2026-11-23）

  private borderSpec(): BorderSpec {
    return { kind: this.borderKind, size: this.borderSize, tone: this.borderTone, text: this.borderText };
  }

  /** 相框上写的字：全部取自这张照片自己的胶片 / 相纸 / 画幅。 */
  private borderInfo(): BorderInfo {
    const pn: string = this.printName.trim();
    const at: number = pn.lastIndexOf(' ');
    const st: Stock | undefined = this.stocks.find((x: Stock): boolean => x.stock === this.filmStock);
    const dark: boolean = st !== undefined && (st.channelModel === 'bw' || st.type === 'positive');
    const d: Date = new Date();
    const pad = (n: number): string => (n < 10 ? '0' + n : `${n}`);
    return {
      film: this.filmName,
      filmShort: this.filmModel(this.filmName),
      paperShort: at < 0 ? pn : pn.substring(at + 1),
      frameName: this.frameLabel(),
      date: `${d.getFullYear()}.${pad(d.getMonth() + 1)}.${pad(d.getDate())}`,
      frameNo: this.activeIndex + 1,
      darkBase: dark,
      seed: borderSeed(this.currentKey())
    };
  }

  /** 交给 BorderOverlay 的那一包（照片显示尺寸 pw×ph，vp）。 */
  private borderSig(pw: number, ph: number): string {
    const sig: BorderSig = { pw: pw, ph: ph, spec: this.borderSpec(), info: this.borderInfo() };
    return JSON.stringify(sig);
  }

  /**
   * 手机成片区：相框外框按比例塞进去。
   * 返回 [外框W, 外框H, 照片x, 照片y, 照片w, 照片h, 未裁照片w, 未裁照片h]（vp）。
   * 没有相框时外框就是照片，和原来的 printFit 一样。
   */
  private phBox(): number[] {
    const ok: boolean = this.pmW > 0 && this.pmH > 0;
    const pw0: number = ok ? this.pmW : 1;
    const ph0: number = ok ? this.pmH : 1;
    const g: BorderGeom = borderGeom(pw0, ph0, this.borderSpec());
    const maxW: number = Math.max(40, this.phAreaW - 16);
    const maxH: number = Math.max(40, this.phAreaH - 30);
    const k: number = Math.min(maxW / g.W, maxH / g.H);
    return [Math.floor(g.W * k), Math.floor(g.H * k), g.ix * k, g.iy * k,
      Math.floor(g.iw * k), Math.floor(g.ih * k), pw0 * k, ph0 * k];
  }

  /** 平板画布：同上，四周留 4%。 */
  private tbBox(): number[] {
    const ok: boolean = this.pmW > 0 && this.pmH > 0;
    const pw0: number = ok ? this.pmW : 1;
    const ph0: number = ok ? this.pmH : 1;
    const g: BorderGeom = borderGeom(pw0, ph0, this.borderSpec());
    const cw: number = Math.max(40, this.canvasW);
    const ch: number = Math.max(40, this.canvasH);
    const k: number = Math.min(cw / g.W, ch / g.H) * 0.96;
    return [Math.floor(g.W * k), Math.floor(g.H * k), g.ix * k, g.iy * k,
      Math.floor(g.iw * k), Math.floor(g.ih * k), pw0 * k, ph0 * k];
  }

  private applyBorderSnap(snap: SnapFull): void {
    this.borderKind = snap.bk !== undefined ? snap.bk : 0;
    this.borderSize = snap.bz !== undefined ? snap.bz : 1;
    this.borderTone = snap.bt !== undefined ? snap.bt : 0;
    this.borderText = snap.bx !== undefined ? snap.bx : true;
  }

  private setBorderKind(k: number): void {
    if (k === this.borderKind) {
      return;
    }
    this.pushUndo('borderKind');
    this.borderKind = k;
    this.borderSize = borderDefaultSize(k);
    this.scheduleSave();
  }

  private setBorderSize(i: number): void {
    this.pushUndo('borderSize');
    this.borderSize = i;
    this.scheduleSave();
  }

  private setBorderTone(i: number): void {
    this.pushUndo('borderTone');
    this.borderTone = i;
    this.scheduleSave();
  }

  private toggleBorderText(): void {
    this.pushUndo('borderText');
    this.borderText = !this.borderText;
    this.scheduleSave();
  }

  private resetBorder(): void {
    if (this.borderKind === 0) {
      return;
    }
    this.pushUndo('borderReset');
    this.borderKind = 0;
    this.borderSize = 1;
    this.borderTone = 0;
    this.borderText = true;
    this.scheduleSave();
  }

  private borderSizeIx(): number {
    const n: number = BORDER_SIZES[this.borderKind].length;
    return Math.max(0, Math.min(n - 1, this.borderSize));
  }

  private borderToneIx(): number {
    const n: number = BORDER_TONES[this.borderKind].length;
    return Math.max(0, Math.min(n - 1, this.borderTone));
  }

  /** 这种相框的一句说明（选项下面那行小字）。 */
  private borderNote(): string {
    const k: number = this.borderKind;
    if (k === 0) {
      return '选一种相框。相框只加在照片外面，导出时一起画进成片。';
    } else if (k === 2) {
      return '黑边的毛刺按照片固定，重新导出形状不变。';
    } else if (k === 3) {
      return '片基颜色跟着胶片走：彩负是橙褐，黑白片和正片是黑灰。';
    } else if (k === 4) {
      return '画面在相框里居中取方，照片本身的裁切不变。日期是今天。';
    } else if (k === 6) {
      return '写这张照片的冲洗配方：胶片 → 相纸 · 画幅 · 日期（今天）。';
    } else if (k === 7) {
      return '120 中画幅的片边：边窄、没有齿孔。片基颜色跟着胶片走。';
    } else if (k === 8) {
      return '电影负片：片子竖着走，两侧小齿孔，左边一道声带（按照片固定）。';
    } else if (k === 9) {
      return '50 mm 见方的幻灯片框，照片在圆角窗里。正片配它最合适。';
    } else if (k === 10) {
      return '剥离式即显的黑边：毛刺和药膜痕迹按照片固定，重新导出不变。';
    } else if (k === 11) {
      return '印样上的一格：片边印成黑色、片边字反白，再用蜡笔圈出来。';
    } else if (k === 12) {
      return '暗房试条：下面是 2 秒到 64 秒六档曝光（装饰用，不对应真实曝光）。';
    } else if (k === 13) {
      return '放大机压纸尺：一圈带刻度的压条，压出一道相纸白边。';
    } else if (k === 14) {
      return '底片袋：上面的标签写日期、胶片、格号、相纸（日期是今天）。';
    } else if (k === 15) {
      return '印刷打样：四角裁切线、套准标和色条，下面一行打样信息。';
    } else if (k === 16) {
      return '贴在相册里：四个相角，下面用白笔写胶片和日期（日期是今天）。';
    }
    return '';
  }

  /**
   * 导出：照片 + 相框画进一张离屏画布（物理像素），取回 PixelMap。
   * 失败就按无相框导出，并记一行日志 —— 不能因为相框画不出来就整张导出失败。
   */
  private async borderForExport(pm: image.PixelMap, w: number, h: number): Promise<image.PixelMap> {
    if (this.borderKind === 0) {
      return pm;
    }
    try {
      const spec: BorderSpec = this.borderSpec();
      const g: BorderGeom = borderGeom(w, h, spec);
      // 外框尺寸取整，并让相框铺满到整数边：不然最后一行 / 一列像素没人画，
      // 编码成 JPEG 是一道黑线（预览里量到过）
      const W: number = Math.ceil(g.W);
      const H: number = Math.ceil(g.H);
      g.W = W;
      g.H = H;
      const oc: OffscreenCanvas = new OffscreenCanvas(W, H, LengthMetricsUnit.PX);
      const c: OffscreenCanvasRenderingContext2D = oc.getContext('2d');
      drawBorderedPhoto(c, pm, w, h, g);
      paintBorder(c, g, spec, this.borderInfo(), 'px', 0);
      const out: image.PixelMap = c.getPixelMap(0, 0, W, H);
      try {
        await pm.release();
      } catch (e) {
      }
      this.log(`相框 ${BORDER_NAMES[this.borderKind]}：${w}×${h} → ${W}×${H}`);
      return out;
    } catch (e) {
      this.log('相框绘制失败，按无相框导出：' + JSON.stringify(e));
      return pm;
    }
  }

  /** 手机工具条上的一个相框缩略图（「相框」组）。 */
  @Builder
  borderItem(k: number) {
    Column({ space: 3 }) {
      Row() {
        ToolIcon({ kind: BORDER_ICONS[k], color: k === this.borderKind ? T.text : '#8d8d8b', side: 24 })
      }
      .justifyContent(FlexAlign.Center)
      .width(36)
      .height(26)
      Text(BORDER_NAMES[k])
        .fontSize(11)
        .fontColor(k === this.borderKind ? T.text : '#8d8d8b')
        .maxLines(1)
      Row()
        .width(4)
        .height(4)
        .borderRadius(2)
        .backgroundColor(k === this.borderKind ? T.accent : Color.Transparent)
    }
    // 定宽（不是等分）：外面是横滑的 Scroll
    .width(62)
    .height(52)
    .padding({ top: 2 })
    .onClick(() => { this.setBorderKind(k); })
  }

  /**
   * 手机冲洗页「相框」面板：上面一排可横滑的相框缩略图，下面是当前相框的选项。
   * 冲洗页没有标题行，所以「重置」放在缩略图那一行的上面。
   */
  @Builder
  toolBorder() {
    Column({ space: 6 }) {
      Row() {
        Text(`相框 · ${BORDER_NAMES[this.borderKind]}`)
          .fontSize(13)
          .fontColor(T.text)
          .layoutWeight(1)
        if (this.borderKind !== 0) {
          Text('去掉相框')
            .fontSize(12)
            .fontColor(T.text)
            .height(28)
            .padding({ left: 12, right: 12 })
            .borderRadius(14)
            .backgroundColor(CAM_CARD)
            .onClick(() => { this.resetBorder(); })
        }
      }
      .width('100%')
      .height(30)
      .padding({ left: 10, right: 6 })

      Scroll() {
        Row() {
          ForEach(BORDER_NAMES, (name: string, k: number) => {
            this.borderItem(k)
          }, (name: string, k: number) => `dbd-${k}-${this.borderKind === k}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .height(58)
      .borderRadius(12)
      .backgroundColor(CAM_CARD)

      Column() {
        this.borderOptions(true)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 6 })
    }
    .width('100%')
    .padding({ left: 4, right: 4, bottom: 12 })
  }

  /** 手机编辑页「相框」面板：当前相框的选项。 */
  @Builder
  panelBorder() {
    Column() {
      this.borderOptions(true)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 6 })
  }

  /**
   * 相框选项（边宽 / 颜色 / 文字 + 一句说明）。手机和平板共用，big 控制字号。
   * 全部读 this —— 不靠按值参数刷新（选中态写进 ForEach 的 key）。
   */
  @Builder
  borderOptions(big: boolean) {
    Column({ space: big ? 12 : 6 }) {
      if (BORDER_SIZES[this.borderKind].length > 0) {
        Row({ space: 6 }) {
          Text('边宽')
            .fontSize(big ? 13 : 10)
            .fontColor(T.secondary)
            .width(big ? 56 : 40)
          ForEach(BORDER_SIZES[this.borderKind], (lab: string, i: number) => {
            Text(lab)
              .fontSize(big ? 12.5 : 9.5)
              .fontColor(i === this.borderSizeIx() ? T.onSelection : T.secondary)
              .backgroundColor(i === this.borderSizeIx() ? T.selection : (big ? CAM_CARD : T.ruleRegion))
              .height(big ? 30 : 22)
              .padding({ left: big ? 14 : 9, right: big ? 14 : 9 })
              .borderRadius(big ? 15 : 11)
              .onClick(() => { this.setBorderSize(i); })
          }, (lab: string, i: number) => `bsz-${this.borderKind}-${i}-${i === this.borderSizeIx()}`)
        }
        .width('100%')
      }
      if (BORDER_TONES[this.borderKind].length > 0) {
        Row({ space: 6 }) {
          Text(BORDER_TONE_LABEL[this.borderKind])
            .fontSize(big ? 13 : 10)
            .fontColor(T.secondary)
            .width(big ? 56 : 40)
          ForEach(BORDER_TONES[this.borderKind], (lab: string, i: number) => {
            Text(lab)
              .fontSize(big ? 12.5 : 9.5)
              .fontColor(i === this.borderToneIx() ? T.onSelection : T.secondary)
              .backgroundColor(i === this.borderToneIx() ? T.selection : (big ? CAM_CARD : T.ruleRegion))
              .height(big ? 30 : 22)
              .padding({ left: big ? 14 : 9, right: big ? 14 : 9 })
              .borderRadius(big ? 15 : 11)
              .onClick(() => { this.setBorderTone(i); })
          }, (lab: string, i: number) => `btn-${this.borderKind}-${i}-${i === this.borderToneIx()}`)
        }
        .width('100%')
      }
      if (BORDER_TEXT[this.borderKind].length > 0) {
        Row() {
          Text(BORDER_TEXT[this.borderKind])
            .fontSize(big ? 13 : 10)
            .fontColor(T.secondary)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.borderText })
            .width(big ? 40 : 34)
            .height(big ? 22 : 18)
            .selectedColor(T.accent)
            .hitTestBehavior(HitTestMode.None)
        }
        .width('100%')
        .height(big ? 40 : 30)
        .onClick(() => { this.toggleBorderText(); })
      }
      // 相框说明：手机上去掉（2026-11-23 按用户要求），平板左栏仍然显示
      if (!big && this.borderNote().length > 0) {
        Text(this.borderNote())
          .fontSize(big ? 11 : 8.5)
          .fontColor(T.dim)
          .width('100%')
      }
    }
    .width('100%')
  }

  /** 平板左栏「相框」段头（和 headLeft 同一套样子，右边是这一段的重置）。 */
  @Builder
  headBorder() {
    Row() {
      Text(this.borderOpen ? '▾' : '▸').fontSize(8).fontColor(T.dim).width(10)
      Text('相框')
        .fontSize(12)
        .fontColor(T.text)
        .layoutWeight(1)
      if (this.borderKind !== 0) {
        Text('重置')
          .fontSize(8.5)
          .fontColor(T.accent)
          .padding({ left: 6, right: 6 })
          .onClick(() => { this.resetBorder(); })
      }
    }
    .width('100%')
    .height(26)
    .padding({ left: 8, right: 8 })
    .onClick(() => { this.borderOpen = !this.borderOpen; })
  }

  /** 平板左栏「相框」：7 个缩略图（两行）+ 选项。 */
  @Builder
  borderSectionTablet() {
    Column({ space: 8 }) {
      Grid() {
        ForEach(BORDER_NAMES, (name: string, k: number) => {
          GridItem() {
            Column({ space: 3 }) {
              Row() {
                ToolIcon({ kind: BORDER_ICONS[k], color: k === this.borderKind ? T.text : T.dim, side: 22 })
              }
              .justifyContent(FlexAlign.Center)
              .width(46)
              .height(38)
              .borderRadius(4)
              .backgroundColor(T.ruleRegion)
              .border({ width: 1, color: k === this.borderKind ? T.accent : T.rule })
              Text(name)
                .fontSize(8.5)
                .fontColor(k === this.borderKind ? T.text : T.dim)
                .maxLines(1)
            }
            .onClick(() => { this.setBorderKind(k); })
          }
        }, (name: string, k: number) => `tbd-${k}-${this.borderKind === k}`)
      }
      .columnsTemplate('1fr 1fr 1fr 1fr')
      .rowsGap(6)
      .width('100%')
      // 每行 53（图标 38 + 名字），17 个排成 5 行
      .height(Math.ceil(BORDER_NAMES.length / 4) * 53 + (Math.ceil(BORDER_NAMES.length / 4) - 1) * 6)
      .scrollBar(BarState.Off)

      this.borderOptions(false)
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 8 })
  }

  /**
   * 平板画布：带相框的成片 / 原片。只在「适合窗口」那档、不分屏时用
   * （100% 那档看的是像素，分屏对照按整块画布算分割线，都不套相框）。
   */
  @Builder
  tabletBordered(orig: boolean) {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack() {
        if (orig && this.compareBase !== undefined) {
          Image(this.compareBase)
            .objectFit(ImageFit.Cover)
            .width('100%')
            .height('100%')
        } else if (this.pixmap !== undefined) {
          Image(this.pixmap)
            .objectFit(ImageFit.Cover)
            .width('100%')
            .height('100%')
            .opacity(this.loading ? 0.55 : 1)
        }
      }
      .width(this.tbBox()[4])
      .height(this.tbBox()[5])
      .clip(true)
      .position({ x: this.tbBox()[2], y: this.tbBox()[3] })
      BorderOverlay({ sig: this.borderSig(this.tbBox()[6], this.tbBox()[7]) })
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
    }
    .width(this.tbBox()[0])
    .height(this.tbBox()[1])
    .translate({ x: this.tbTx(), y: this.tbTy() })
    .scale({ x: this.tbZ(), y: this.tbZ() })
  }

  // ---------------------------------------------------- 平板画布缩放

  /** 「100%」那档（Scroll 自己滚）和分屏对照时不接手势。 */
  private tbCanZoom(): boolean {
    return !this.zoom100 && !this.comparing && this.pixmap !== undefined;
  }

  private tbZ(): number {
    return this.zoom100 || this.comparing ? 1 : this.tbZoom;
  }

  /** 成片按 Contain 摆进画布后的显示尺寸。 */
  private tbFit(): number[] {
    if (this.borderKind !== 0) {
      const b: number[] = this.tbBox();
      return [b[0], b[1]];
    }
    if (this.pmW <= 0 || this.pmH <= 0 || this.canvasW <= 0 || this.canvasH <= 0) {
      return [this.canvasW, this.canvasH];
    }
    const k: number = Math.min(this.canvasW / this.pmW, this.canvasH / this.pmH);
    return [this.pmW * k, this.pmH * k];
  }

  /** 平移上限：放大后照片超出画布多少就最多能拖多少，不让它被拖出画面。 */
  private tbLimit(): number[] {
    const f: number[] = this.tbFit();
    const z: number = this.tbZ();
    return [Math.max(0, (f[0] * z - this.canvasW) / 2), Math.max(0, (f[1] * z - this.canvasH) / 2)];
  }

  private tbTx(): number {
    const m: number = this.tbLimit()[0];
    return Math.max(-m, Math.min(m, this.tbOffX));
  }

  private tbTy(): number {
    const m: number = this.tbLimit()[1];
    return Math.max(-m, Math.min(m, this.tbOffY));
  }

  private tbResetZoom(animate: boolean): void {
    if (!animate) {
      this.tbZoom = 1;
      this.tbOffX = 0;
      this.tbOffY = 0;
      return;
    }
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.tbZoom = 1;
      this.tbOffX = 0;
      this.tbOffY = 0;
    });
  }

  private tbEndPinch(): void {
    if (!this.tbPinching) {
      return;
    }
    this.tbPinching = false;
    this.tbOffX = this.tbTx();
    this.tbOffY = this.tbTy();
    if (this.tbZoom < 1.05) {
      this.tbResetZoom(true);
    }
  }

  private tbEndPan(): void {
    if (!this.tbPanning) {
      return;
    }
    this.tbPanning = false;
    this.tbOffX = this.tbTx();
    this.tbOffY = this.tbTy();
  }

  private tbDoubleTap(e: GestureEvent): void {
    if (!this.tbCanZoom()) {
      return;
    }
    if (this.tbZoom > 1.01) {
      this.tbResetZoom(true);
      return;
    }
    let dx: number = 0;
    let dy: number = 0;
    if (e.fingerList !== undefined && e.fingerList.length > 0) {
      dx = e.fingerList[0].localX - this.canvasW / 2;
      dy = e.fingerList[0].localY - this.canvasH / 2;
    }
    const z: number = PH_ZOOM_TAP;
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.tbZoom = z;
      this.tbOffX = dx * (1 - z);
      this.tbOffY = dy * (1 - z);
    });
  }

  // ---------------------------------------------------- 手机照片页缩放

  /** 实际生效的缩放：分屏对照时一律 1（分割线的拖动按未缩放的坐标算）。 */
  private phZ(): number {
    return this.comparing ? 1 : this.phZoom;
  }

  /**
   * 平移量的上限：放大后照片超出成片区多少，就最多能拖多少，
   * 不让照片被拖离画面露出一大片黑。没放大、或放大后还没超出时为 0（居中）。
   */
  private phLimit(): number[] {
    const z: number = this.phZ();
    const mx: number = Math.max(0, (this.phBox()[0] * z - this.phAreaW) / 2);
    const my: number = Math.max(0, (this.phBox()[1] * z - this.phAreaH) / 2);
    return [mx, my];
  }

  private phTx(): number {
    const m: number = this.phLimit()[0];
    return Math.max(-m, Math.min(m, this.phOffX));
  }

  private phTy(): number {
    const m: number = this.phLimit()[1];
    return Math.max(-m, Math.min(m, this.phOffY));
  }

  /** 缩放 / 平移归位（换照片、双击还原）。 */
  private resetPhZoom(animate: boolean): void {
    if (!animate) {
      this.phZoom = 1;
      this.phOffX = 0;
      this.phOffY = 0;
      return;
    }
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.phZoom = 1;
      this.phOffX = 0;
      this.phOffY = 0;
    });
  }

  private endPinch(): void {
    if (!this.pinching) {
      return;
    }
    this.pinching = false;
    // 把越界的平移量收回到边界内再存，下一次拖动从看得见的位置起
    this.phOffX = this.phTx();
    this.phOffY = this.phTy();
    // 捏到接近 1× 就干脆归位，免得停在 1.03× 这种看不出来的放大上
    if (this.phZoom < 1.05) {
      this.resetPhZoom(true);
    }
  }

  private endPan(): void {
    if (!this.panning) {
      return;
    }
    this.panning = false;
    this.phOffX = this.phTx();
    this.phOffY = this.phTy();
  }

  private doubleTapZoom(e: GestureEvent): void {
    if (this.comparing || this.photos.length === 0) {
      return;
    }
    if (this.phZoom > 1.01) {
      this.resetPhZoom(true);
      return;
    }
    let dx: number = 0;
    let dy: number = 0;
    if (e.fingerList !== undefined && e.fingerList.length > 0) {
      dx = e.fingerList[0].localX - this.phAreaW / 2;
      dy = e.fingerList[0].localY - this.phAreaH / 2;
    }
    const z: number = PH_ZOOM_TAP;
    // 点的那一处放大后会跑到 d·z，平移 d·(1−z) 把它拉回手指底下
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => {
      this.phZoom = z;
      this.phOffX = dx * (1 - z);
      this.phOffY = dy * (1 - z);
    });
  }

  /** 成片区右下角那行提示。 */
  private phHint(): string {
    if (this.comparing) {
      return '左原片 · 右成片';
    }
    if (this.showOriginal) {
      return '原片';
    }
    if (this.phZoom > 1.01) {
      return `${Math.round(this.phZoom * 100)}% · 双击还原`;
    }
    return '按住看原片 · 双指缩放';
  }

  /** 照片的显示尺寸：按成片长宽比，塞进成片区。 */
  private printFit(): number[] {
    const b: number[] = this.phBox();
    return [b[4], b[5]];
  }

  private printInnerW(): number {
    return this.printFit()[0];
  }

  private printInnerH(): number {
    return this.printFit()[1];
  }

  private phCornerTL(): Edges {
    return { left: 12, top: 10 };
  }

  private phCornerBR(): Edges {
    return { right: 14, bottom: 10 };
  }

  /**
   * 按住照片看原片。
   *
   * 原片图（compareBase）要先准备好，那一步是异步的：手指如果在它准备好之前
   * 就松开了，不能再把原片翻出来 —— 所以记一下"还按着没有"。
   */
  private async holdOriginal(on: boolean): Promise<void> {
    this.holdingOrig = on;
    if (!on) {
      this.showOriginal = false;
      return;
    }
    if (this.pixmap === undefined || this.comparing) {
      return;
    }
    await this.syncCompareBase();
    if (this.holdingOrig) {
      this.showOriginal = true;
    }
  }

  /** 信息行左边：「PORTRA 400 → ENDURA · 135」。 */
  private recipeLine(): string {
    const pn: string = this.printName.trim();
    const at: number = pn.lastIndexOf(' ');
    const paper: string = at < 0 ? pn : pn.substring(at + 1);
    return `${this.filmModel(this.filmName)} → ${paper} · ${this.frameLabel()}`.toUpperCase();
  }

  /** 当前工具落在哪一组（光影 0 / 色彩 1）。 */
  private editGroupOf(): number {
    return EDIT_GROUPS[1].indexOf(this.adjustTool) >= 0 ? 1 : 0;
  }

  private panelTitle(): string {
    if (!this.editMode) {
      return ADJUST_TOOLS[this.adjustTool];
    }
    if (this.adjustTool === 3) {
      return `HSL · ${HSL_NAMES[this.hslBand]}`;
    }
    if (this.adjustTool === 11) {
      return `相框 · ${BORDER_NAMES[this.borderKind]}`;
    }
    return EDIT_TOOLS[this.adjustTool];
  }

  private gNZ(k: number): boolean {
    return Math.abs(this.grade[k].v) > 1e-6;
  }

  /** 编辑页第 i 个工具动过没有（工具条右上角的小橙点、面板「重置」都看它）。 */
  private editToolEdited(i: number): boolean {
    if (i === 11) {
      return this.borderKind !== 0;
    }
    if (i === 0) {
      return this.gNZ(5) || this.gNZ(3);
    } else if (i === 1) {
      return this.gNZ(4);
    } else if (i === 2) {
      return this.gNZ(7) || this.gNZ(8) || this.gNZ(9) || this.gNZ(10);
    } else if (i === 3) {
      for (let k = 0; k < this.hsl.length; k++) {
        if (Math.abs(this.hsl[k]) > 1e-6) {
          return true;
        }
      }
      return false;
    } else if (i === 4) {
      const id: number[] = [100, 0, 0, 0, 100, 0, 0, 0, 100];
      for (let k = 0; k < id.length; k++) {
        if (Math.abs(this.mix[k] - id[k]) > 1e-6) {
          return true;
        }
      }
      return false;
    } else if (i === 5) {
      for (let k = 11; k <= 22; k++) {
        if (this.gNZ(k)) {
          return true;
        }
      }
      return false;
    } else if (i === 6) {
      return Math.abs(this.vib) > 1e-6;
    } else if (i === 7) {
      return this.gNZ(6);
    } else if (i === 8) {
      return this.gNZ(1) || this.gNZ(2);
    } else if (i === 9) {
      return !this.curvesIdentity();
    }
    return this.gNZ(23) || Math.abs(this.grade[24].v - 50) > 1e-6;
  }

  /** 信息行右边「已改 N 项」：按工具数，不按滑杆数。 */
  private editedCount(): number {
    let n: number = 0;
    for (let i = 0; i < EDIT_TOOLS.length; i++) {
      if (this.editToolEdited(i)) {
        n++;
      }
    }
    return n;
  }

  /** 面板「重置」：只把当前这一个工具拨回默认值，压一次撤销。 */
  private resetEditTool(): void {
    const i: number = this.adjustTool;
    if (!this.editToolEdited(i)) {
      return;
    }
    if (i === 11) {
      this.resetBorder();
      return;
    }
    if (i === 9) {
      this.pushUndo('curveReset');
      this.curvesResetAll();
      return;
    }
    this.pushUndo(`edReset${i}`);
    if (i === 0) {
      this.setGv(5, 0);
      this.setGv(3, 0);
    } else if (i === 1) {
      this.setGv(4, 0);
    } else if (i === 2) {
      this.setGv(7, 0);
      this.setGv(8, 0);
      this.setGv(9, 0);
      this.setGv(10, 0);
    } else if (i === 3) {
      this.hsl = new Array<number>(this.hsl.length).fill(0);
    } else if (i === 4) {
      this.mix = [100, 0, 0, 0, 100, 0, 0, 0, 100];
    } else if (i === 5) {
      for (let k = 11; k <= 22; k++) {
        this.setGv(k, 0);
      }
    } else if (i === 6) {
      this.vib = 0;
    } else if (i === 7) {
      this.setGv(6, 0);
    } else if (i === 8) {
      this.setGv(1, 0);
      this.setGv(2, 0);
    } else {
      this.setGv(23, 0);
      this.setGv(24, 50);
    }
    this.gradeTouched = this.gradeEdited();
    this.regrade();
    this.scheduleSave();
  }

  /**
   * 工具条上的一格：不加框的线性图标 + 名字 + 选中时下方一颗橙点。
   * 动过的工具右上角再挂一颗小橙点。选中变化靠外层 ForEach 的 key 重建。
   */
  @Builder
  toolItem(kind: string, name: string, i: number, edited: boolean) {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Row() {
          ToolIcon({ kind: kind, color: i === this.adjustTool ? T.text : '#8d8d8b', side: 24 })
        }
        .justifyContent(FlexAlign.Center)
        .width(36)
        .height(26)
        if (edited) {
          Row()
            .width(5)
            .height(5)
            .borderRadius(3)
            .backgroundColor(T.accent)
        }
      }
      Text(name)
        .fontSize(11)
        .fontColor(i === this.adjustTool ? T.text : '#8d8d8b')
        .maxLines(1)
      Row()
        .width(4)
        .height(4)
        .borderRadius(2)
        .backgroundColor(i === this.adjustTool ? T.accent : Color.Transparent)
    }
    .layoutWeight(1)
    .height(52)
    .padding({ top: 2 })
    .onClick(() => { this.adjustTool = i; })
  }

  // ------------------------------------------------------ 手机「编辑」页

  /**
   * 编辑页的 11 个面板。
   *
   * 全部读 `this` 而不是靠 @Builder 的按值参数 —— 本项目踩过那条：
   * 按值参数变了 builder 不会重新执行，滑杆上的数字会停在第一次画出来的样子。
   */
  @Builder
  editPanel() {
    if (this.adjustTool === 0) {
      this.panelBrightness()
    } else if (this.adjustTool === 1) {
      this.panelContrast()
    } else if (this.adjustTool === 2) {
      this.panelTone()
    } else if (this.adjustTool === 3) {
      this.panelHsl()
    } else if (this.adjustTool === 4) {
      this.panelChannel()
    } else if (this.adjustTool === 5) {
      this.panelWheel()
    } else if (this.adjustTool === 6) {
      this.panelVibrance()
    } else if (this.adjustTool === 7) {
      this.panelSaturation()
    } else if (this.adjustTool === 8) {
      this.panelTemp()
    } else if (this.adjustTool === 9) {
      // 曲线在手机上另有一版（满宽画布 + 通道圆点在下方）
      this.curvePanelPhone()
    } else if (this.adjustTool === 11) {
      this.panelBorder()
    } else {
      this.panelLens()
    }
  }

  /** 两根滑杆并排。377vp 上每根 ~170vp，够拖动也够读数字。 */
  @Builder
  panelBrightness() {
    Row({ space: 8 }) {
      EditSlider({
        label: '亮度', value: this.grade[5].v, lo: -50, hi: 50,
        onSlide: (v: number, begin: boolean): void => { this.editSlide(5, v, begin, 'edBright'); }
      }).layoutWeight(1)
      EditSlider({
        label: '曝光', value: this.grade[3].v, lo: -3, hi: 3, digits: 2, suffix: ' EV',
        onSlide: (v: number, begin: boolean): void => { this.editSlide(3, v, begin, 'edExp'); }
      }).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12 })
  }

  @Builder
  panelContrast() {
    EditSlider({
      label: '对比度', value: this.grade[4].v, lo: -50, hi: 50,
      onSlide: (v: number, begin: boolean): void => { this.editSlide(4, v, begin, 'edContrast'); }
    })
    .padding({ left: 10, right: 10, top: 12 })
  }

  /**
   * 色调：高光/阴影，或者切到黑场/白场。
   *
   * 参考图底部那颗胶囊写「高光与阴影 ⌄」，说明它下面还有别的组。我们手上
   * 正好有黑场/白场两根（引擎里 0…50），就填进这个下拉，不另造新概念。
   */
  @Builder
  panelTone() {
    Row({ space: 8 }) {
      EditSlider({
        label: this.tonePair === 0 ? '高光' : '黑场',
        value: this.grade[this.tonePair === 0 ? 7 : 9].v,
        lo: this.tonePair === 0 ? -200 : -50,
        hi: this.tonePair === 0 ? 200 : 50,
        onSlide: (v: number, begin: boolean): void => {
          this.editSlide(this.tonePair === 0 ? 7 : 9, v, begin, `edTone${this.tonePair}a`);
        }
      }).layoutWeight(1)
      EditSlider({
        label: this.tonePair === 0 ? '阴影' : '白场',
        value: this.grade[this.tonePair === 0 ? 8 : 10].v,
        lo: this.tonePair === 0 ? -200 : -50,
        hi: this.tonePair === 0 ? 200 : 50,
        onSlide: (v: number, begin: boolean): void => {
          this.editSlide(this.tonePair === 0 ? 8 : 10, v, begin, `edTone${this.tonePair}b`);
        }
      }).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12 })
  }

  /**
   * HSL：先选一个颜色段，再调它的色相/饱和/明度。
   *
   * 8 段和 `grading.h` 的 `hsl_centers()` 严格同序（红橙黄绿青蓝紫品红），
   * 段与段之间按色相线性混合，所以调"橙"不会在 30° 那条线上突然断开。
   */
  @Builder
  panelHsl() {
    Column() {
      // 8 块色片铺满一行，下面写色名。选中的不透明 + 白描边，其余压淡。
      Row({ space: 4 }) {
        ForEach(HSL_SWATCH, (c: string, i: number) => {
          Column({ space: 4 }) {
            Row()
              .width('100%')
              .height(26)
              .borderRadius(6)
              .backgroundColor(c)
              .opacity(i === this.hslBand ? 1 : 0.5)
              .border({ width: i === this.hslBand ? 1.5 : 0, color: T.selection })
            Text(HSL_NAMES[i])
              .fontSize(10)
              .fontColor(i === this.hslBand ? T.text : T.dim)
          }
          .layoutWeight(1)
          .onClick(() => { this.hslBand = i; })
        }, (c: string, i: number) => `hsl-sw-${i}-${this.hslBand === i}`)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 4, bottom: 6 })

      EditSlider({
        label: '色相',
        value: this.hsl[this.hslBand * 3],
        lo: -100, hi: 100,
        track: RAINBOW_TRACK,
        onSlide: (v: number, begin: boolean): void => { this.hslSlide(0, v, begin); }
      })
      .padding({ left: 10, right: 10 })
      EditSlider({
        label: '饱和度',
        value: this.hsl[this.hslBand * 3 + 1],
        lo: -100, hi: 100,
        track: ['#7d7d7d', HSL_SWATCH[this.hslBand]],
        onSlide: (v: number, begin: boolean): void => { this.hslSlide(1, v, begin); }
      })
      .padding({ left: 10, right: 10 })
      EditSlider({
        label: '明度',
        value: this.hsl[this.hslBand * 3 + 2],
        lo: -100, hi: 100,
        track: ['#101010', HSL_SWATCH[this.hslBand], '#f7f7f7'],
        onSlide: (v: number, begin: boolean): void => { this.hslSlide(2, v, begin); }
      })
      .padding({ left: 10, right: 10 })
    }
    .width('100%')
    .padding({ top: 4 })
  }

  /**
   * 通道混色：选一个输出通道，调它里面三个输入各占多少。
   *
   * 和曲线不是一回事 —— 曲线改的是"同一通道的输入输出映射"，
   * 这里改的是"输出红里掺了多少绿和蓝"，所以能把整张图换色调。
   */
  @Builder
  panelChannel() {
    Column() {
      Row({ space: 10 }) {
        Text('输出')
          .fontSize(11)
          .fontColor(T.dim)
        ForEach(MIX_SWATCH, (c: string, i: number) => {
          Column({ space: 4 }) {
            Row()
              .width(56)
              .height(24)
              .borderRadius(6)
              .backgroundColor(c)
              .opacity(i === this.mixOut ? 1 : 0.5)
              .border({ width: i === this.mixOut ? 1.5 : 0, color: T.selection })
            Text(MIX_NAMES[i])
              .fontSize(10)
              .fontColor(i === this.mixOut ? T.text : T.dim)
          }
          .onClick(() => { this.mixOut = i; })
        }, (c: string, i: number) => `mix-sw-${i}-${this.mixOut === i}`)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 4, bottom: 4 })

      ForEach([0, 1, 2], (j: number) => {
        EditSlider({
          label: MIX_NAMES[j],
          value: this.mix[this.mixOut * 3 + j],
          // 交叉项（红里掺多少绿…）可以为负 = 减掉那个通道，黑白片调色、换色都靠它；
          // 上游 `ChannelMixer.range` 是 -100…100，上限这里留 200，旧配方不被截。
          // 输出通道对自己那一格仍是 0…200（上游同样）。2026-11-23
          lo: j === this.mixOut ? 0 : -100, hi: 200, suffix: '%',
          track: j === this.mixOut ? ['#3a3a38', MIX_SWATCH[j]] : ['#2a5a8a', '#3a3a38', MIX_SWATCH[j]],
          onSlide: (v: number, begin: boolean): void => { this.mixSlide(j, v, begin); }
        })
        .padding({ left: 10, right: 10 })
      }, (j: number) => `mix-row-${j}-${this.mixOut}`)
    }
    .width('100%')
  }

  /**
   * 色轮：高光/中性/阴影三档，一档一个色轮。
   *
   * 和参考图一样把三档竖排在左边、色轮放右边。名称沿用我们自己的
   * 「整体」而不是"中性" —— 界面上叫法要和平板右栏一致，否则同一件事
   * 两处两个名字。
   */
  /**
   * 色轮：高光/中性/阴影三档，一档一个色轮。
   *
   * 和参考图一样把三档竖排在左边、色轮放右边。名称沿用我们自己的
   * 「整体」而不是"中性" —— 界面上叫法要和平板右栏一致，否则同一件事
   * 两处两个名字。
   *
   * 这一版把色轮换成了参考图的**点阵方盘**，三档卡片左侧各带一张同款的
   * 小点阵预览 —— 原来只有一颗状态点，看不出那档"长什么样"。
   */
  @Builder
  panelWheel() {
    Column() {
      // 三档用文字页签切（叫法沿用平板右栏：高光 / 整体 / 阴影），
      // 动过的那档名字后面挂一颗小橙点
      Row({ space: 24 }) {
        ForEach(WHEEL_ZONES, (z: number) => {
          Column() {
            Row({ space: 4 }) {
              Text(CB_ZONES[z])
                .fontSize(13)
                .fontColor(z === this.wheelZone ? T.text : T.dim)
              if (this.zoneMoved(z)) {
                Row().width(5).height(5).borderRadius(3).backgroundColor(T.accent)
              }
            }
            Row()
              .width(16)
              .height(2)
              .borderRadius(1)
              .backgroundColor(z === this.wheelZone ? T.accent : Color.Transparent)
              .margin({ top: 4 })
          }
          .height(32)
          .justifyContent(FlexAlign.Center)
          .onClick(() => { this.wheelZone = z; })
        }, (z: number) => `wz-${z}-${this.wheelZone === z}-${this.zoneMoved(z)}`)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Row({ space: 16 }) {
        // 圆形色轮（色轮组件原有的渐变圆盘模式）。包一层只有一项的 ForEach：
        // `HueWheel` 用 @ObjectLink 绑分区的两个 cell，分区一换就得整块重建。
        ForEach([this.wheelZone], (z: number) => {
          HueWheel({
            hue: this.grade[11 + z * 3],
            sat: this.grade[12 + z * 3],
            side: 132,
            grid: false,
            onChange: (h: number, s: number) => { this.wheelMove(h, s); }
          })
        }, (z: number) => `wheel-${z}`)
        Column({ space: 4 }) {
          Text('色相').fontSize(11).fontColor(T.dim)
          Text(`${Math.round(this.grade[11 + this.wheelZone * 3].v)}°`)
            .fontSize(15)
            .fontColor(T.text)
            .fontFamily('monospace')
          Text('强度').fontSize(11).fontColor(T.dim).margin({ top: 8 })
          Text(`${Math.round(this.grade[12 + this.wheelZone * 3].v * 100)}`)
            .fontSize(15)
            .fontColor(T.text)
            .fontFamily('monospace')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 14, right: 10, top: 4 })
      .alignItems(VerticalAlign.Center)

      EditSlider({
        label: '明度',
        // 引擎和平板右栏这一项都是 -1…1，手机显示成 -100…100，读写各换算一次。
        // 之前这里直接把 -100…100 写进去，拖到 4 就等于平板拉满的 4 倍（2026-11-23 修）。
        value: Math.round(this.grade[13 + this.wheelZone * 3].v * 100),
        lo: -100, hi: 100,
        onSlide: (v: number, begin: boolean): void => {
          this.editSlide(13 + this.wheelZone * 3, Math.round(v) / 100, begin, `edWheelLum${this.wheelZone}`);
        }
      })
      .padding({ left: 10, right: 10, top: 2 })
    }
    .width('100%')
  }

  /** 鲜艳度：只推"还不够鲜艳"的地方，浓的地方几乎不动。 */
  @Builder
  panelVibrance() {
    EditSlider({
      label: '鲜艳度', value: this.vib, lo: -100, hi: 100,
      track: RAINBOW_TRACK,
      onSlide: (v: number, begin: boolean): void => { this.vibSlide(v, begin); }
    })
    .padding({ left: 10, right: 10, top: 12 })
  }

  /** 饱和度：整幅一起推。和鲜艳度并排放是故意的，两者差别一试就明白。 */
  @Builder
  panelSaturation() {
    EditSlider({
      label: '饱和度', value: this.grade[6].v, lo: -100, hi: 100,
      track: RAINBOW_TRACK,
      onSlide: (v: number, begin: boolean): void => { this.editSlide(6, v, begin, 'edSat'); }
    })
    .padding({ left: 10, right: 10, top: 12 })
  }

  /** 色温：色温（蓝↔黄）+ 着色（绿↔品红）。参考图把着色叫"着色"，我们叫"色调"。 */
  @Builder
  panelTemp() {
    Row({ space: 8 }) {
      EditSlider({
        label: '色温', value: this.grade[1].v, lo: -100, hi: 100,
        track: TEMP_TRACK,
        onSlide: (v: number, begin: boolean): void => { this.editSlide(1, v, begin, 'edTemp'); }
      }).layoutWeight(1)
      EditSlider({
        label: '着色', value: this.grade[2].v, lo: -100, hi: 100,
        track: TINT_TRACK,
        onSlide: (v: number, begin: boolean): void => { this.editSlide(2, v, begin, 'edTint'); }
      }).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12 })
  }

  /**
   * 镜头：暗角 + 中点。
   *
   * 「中点」的通道一直就有（`grade[24]`，线格式第 24 位，默认 50），只是
   * 平板右栏从没给过滑杆 —— 这次顺手露出来。
   */
  @Builder
  panelLens() {
    Row({ space: 8 }) {
      EditSlider({
        label: '暗角', value: this.grade[23].v, lo: -100, hi: 100,
        onSlide: (v: number, begin: boolean): void => { this.editSlide(23, v, begin, 'edVig'); }
      }).layoutWeight(1)
      EditSlider({
        label: '中点', value: this.grade[24].v, lo: 0, hi: 100,
        onSlide: (v: number, begin: boolean): void => { this.editSlide(24, v, begin, 'edVigMid'); }
      }).layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12 })
  }

  /**
   * 「曲线」：手机版。
   *
   * 平板右栏那块是 236 的正方形；参考图的手机版是**满宽的长方形** ——
   * 画布横着铺满，通道做成五个圆点摆在画布下面，读数行压到最底。
   * 数据、手势、撤销都和原来同一套，只是版式换了。
   *
   * 宽高由画布自己量（onAreaChange）：`drawCurve()` 按实际像素画，
   * 不用在别处再猜一次尺寸。
   */
  @Builder
  curvePanelPhone() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        Canvas(this.curveCtx)
          .width('100%')
          .height(this.curvePhoneH())
          .backgroundColor('#000000')
          .onReady(() => { this.drawCurve(); })
          .onAreaChange((_o: Area, n: Area) => {
            const w: number = Number(n.width);
            const h: number = Number(n.height);
            if (w > 0 && h > 0 &&
              (Math.abs(w - this.curveW) > 0.5 || Math.abs(h - this.curveSize) > 0.5)) {
              this.curveW = w;
              this.curveSize = h;
              this.drawCurve();
            }
          })
          // 面板是 Scroll，拖曲线时不能让它跟着滚（同 EditSlider 的处理）
          .gesture(
            PanGesture({ fingers: 1, distance: 1 })
              .onActionStart(() => {})
              .onActionUpdate(() => {})
              .onActionEnd(() => {})
          )
          .onTouch((e: TouchEvent) => { this.handleCurveTouch(e); })

        // 左上角：平时写当前通道名，拖的时候换成输入/输出读数。不挡触摸
        Text(this.curveReadout.length > 0 ? this.curveReadout : CURVE_NAMES[this.curveCh])
          .fontSize(11)
          .fontColor('#d6d4d0')
          .fontFamily('monospace')
          .textShadow({ radius: 2, color: '#000000', offsetX: 0, offsetY: 0 })
          .position(this.curveTagPos())
          .hitTestBehavior(HitTestMode.None)

        // 右上角：这条通道动过才出现「重置」（只重置当前通道）。
        // 默认命中模式会挡住下面的画布，点它不会顺手在曲线上加一个点
        if (!this.curveIsIdentity(this.curves[this.curveCh])) {
          Text('重置')
            .fontSize(11)
            .fontColor(T.text)
            .height(26)
            .padding({ left: 10, right: 10 })
            .borderRadius(13)
            .backgroundColor('#CC262625')
            .position(this.curveResetPos())
            .onClick(() => {
              this.pushUndo('curveReset');
              this.curveReset();
              this.curveReadout = '';
            })
        }
      }
      .width('100%')
      .height(this.curvePhoneH())

      // 五个通道：选中的实心，其余同色圆环。名字写在画布左上角
      Row() {
        ForEach(CURVE_NAMES, (name: string, i: number) => {
          Column() {
            Row()
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor(i === this.curveCh ? PHONE_CURVE_LINE[i] : Color.Transparent)
              .border({ width: 2.5, color: PHONE_CURVE_LINE[i] })
          }
          .layoutWeight(1)
          .height(44)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.curveCh = i;
            this.curveReadout = '';
            this.drawCurve();
          })
        }, (name: string, i: number) => `cvdot-${i}-${this.curveCh === i}`)
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 4 })
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 6 })
  }

  /** 手机曲线画布高度：编辑页上面有标题行，让出 26。 */
  private curvePhoneH(): number {
    return this.editMode ? 164 : 190;
  }

  private curveTagPos(): Edges {
    return { left: 8, top: 6 };
  }

  private curveResetPos(): Edges {
    return { right: 6, top: 6 };
  }

  // ------------------------------------------------------ 编辑页的动作

  /** 编辑页一根调色滑杆动了。`index` 是 `grade[]` 的下标。 */
  private editSlide(index: number, v: number, begin: boolean, undoKey: string): void {
    if (begin) {
      this.pushUndo(undoKey);
    }
    this.setGv(index, v);
    this.regrade();
    this.scheduleSave();
  }

  /** 鲜艳度。没有对应的 `grade[]` 槽位，单独存一份。 */
  private vibSlide(v: number, begin: boolean): void {
    if (begin) {
      this.pushUndo('edVib');
    }
    this.vib = v;
    this.regrade();
    this.scheduleSave();
  }

  /**
   * 8 段 HSL 的一根。`slot` 0/1/2 = 色相/饱和/明度。
   *
   * 数组整个换一份而不是就地改下标 —— 就地改 `@State number[]` 不会触发重绘，
   * 滑杆上的数字就会停住。
   */
  private hslSlide(slot: number, v: number, begin: boolean): void {
    if (begin) {
      this.pushUndo(`edHsl${this.hslBand}-${slot}`);
    }
    const next: number[] = this.hsl.slice();
    next[this.hslBand * 3 + slot] = v;
    this.hsl = next;
    this.regrade();
    this.scheduleSave();
  }

  /** 通道混色的一格。`inCh` 是输入通道（写进输出的那一路的哪一格）。 */
  private mixSlide(inCh: number, v: number, begin: boolean): void {
    if (begin) {
      this.pushUndo(`edMix${this.mixOut}-${inCh}`);
    }
    const next: number[] = this.mix.slice();
    next[this.mixOut * 3 + inCh] = v;
    this.mix = next;
    this.regrade();
    this.scheduleSave();
  }

  /**
   * 编辑页色轮拖了一下。
   *
   * 和 `cbWheelMove` 是同一套动作，只是分区取 `wheelZone` 而不是 `cbZone`
   * （两者指向同一份 `grade[]`，只是手机和平板各自记着自己选的是哪一档）。
   */
  private wheelMove(hue: number, sat: number): void {
    this.pushUndo('edWheel');
    this.setGv(11 + this.wheelZone * 3, Math.round(hue * 10) / 10);
    this.setGv(12 + this.wheelZone * 3, Math.round(sat * 100) / 100);
    this.gradeTouched = this.gradeEdited();
    this.regrade();
    this.scheduleSave();
  }

  /** 某个色彩平衡分区动过没有（用来在预设上打「已调」）。 */
  private zoneMoved(z: number): boolean {
    for (let k = 0; k < 3; k++) {
      if (Math.abs(this.grade[11 + z * 3 + k].v) > 1e-6) {
        return true;
      }
    }
    return false;
  }

  /** 底部胶囊上的字：当前在改哪一项。 */
  private toolCaption(): string {
    if (this.adjustTool === 2) {
      return this.tonePair === 0 ? '高光与阴影' : '黑场与白场';
    }
    if (this.adjustTool === 9) {
      return '曲线';
    }
    return EDIT_TOOLS[this.adjustTool];
  }

  /**
   * 信息行右边那半句：这一步在管线里算哪一段（参考图写的是「光」）。
   *
   * 名字按 `grading.h` 的分段来，不按工具条顺序 —— 这样两颗工具落在同一段
   * 时信息行不会跳（亮度和对比度都归「光」，波长和饱和度也是）。
   */
  private toolGroup(): string {
    if (!this.editMode) {
      return ADJUST_TOOLS[this.adjustTool];
    }
    if (this.adjustTool <= 2 || (this.adjustTool >= 6 && this.adjustTool <= 8)) {
      return '光';
    }
    if (this.adjustTool === 9) {
      return '阶调';
    }
    if (this.adjustTool === 10) {
      return '镜头';
    }
    if (this.adjustTool === 11) {
      return '相框';
    }
    return '色';
  }

  /** 只有「色调」有子模式可切，其余工具那颗胶囊就只是标签。 */
  private toolHasMenu(): boolean {
    return this.adjustTool === 2;
  }

  private toolSubMenu(): MenuElement[] {
    return [
      {
        value: this.tonePair === 0 ? '✓ 高光与阴影' : '   高光与阴影',
        action: () => { this.tonePair = 0; }
      },
      {
        value: this.tonePair === 1 ? '✓ 黑场与白场' : '   黑场与白场',
        action: () => { this.tonePair = 1; }
      }
    ];
  }

  /**
   * 「冲印」：选胶片和相纸。
   *
   * 参考图里每一卷都带一张"用这卷显影的样子"的缩略图，那得为每卷各渲一次
   * （34 卷 × 约 0.5 秒），还得配懒加载和缓存。这一步先用文字胶囊顶上，
   * 和取景器那条胶片条同一套样式，以后要补缩略图再换。
   */
  @Builder
  toolDevelop() {
    Column() {
      Text('胶片').fontSize(9).fontColor(T.dim).width('100%')
        .padding({ left: 10, top: 6, bottom: 2 })
      Scroll() {
        Row({ space: 6 }) {
          // 引擎没起来（或还在吐清单）时这条会是空的，给一句话垫着，
          // 否则面板看起来像坏了一块
          if (this.films().length === 0) {
            Text('胶片载入中…')
              .fontSize(11)
              .fontColor(T.dim)
              .height(32)
          }
          ForEach(this.films(), (s: Stock) => {
            Text(s.name)
              .fontSize(11)
              .fontColor(s.stock === this.filmStock ? T.onSelection : T.dim)
              .backgroundColor(s.stock === this.filmStock ? T.selection : T.ruleRegion)
              .height(32)
              .padding({ left: 10, right: 10 })
              .borderRadius(16)
              .border({ width: 1, color: s.stock === this.filmStock ? T.accent : T.rule })
              .onClick(() => { this.pickFilm(s.stock, s.name); })
          }, (s: Stock) => `td-film-${s.stock}-${s.stock === this.filmStock}`)
        }
        .padding({ left: 10, right: 10 })
      }
      .width('100%')
      .height(44)
      .scrollable(ScrollDirection.Horizontal)
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)

      Text('相纸').fontSize(9).fontColor(T.dim).width('100%')
        .padding({ left: 10, top: 6, bottom: 2 })
      Scroll() {
        Row({ space: 6 }) {
          if (this.papers().length === 0) {
            Text('相纸载入中…')
              .fontSize(11)
              .fontColor(T.dim)
              .height(32)
          }
          ForEach(this.papers(), (s: Stock) => {
            Text(s.name)
              .fontSize(11)
              .fontColor(s.stock === this.printStock ? T.onSelection : T.dim)
              .backgroundColor(s.stock === this.printStock ? T.selection : T.ruleRegion)
              .height(32)
              .padding({ left: 10, right: 10 })
              .borderRadius(16)
              .border({ width: 1, color: s.stock === this.printStock ? T.accent : T.rule })
              .onClick(() => { this.pickPaper(s.stock, s.name); })
          }, (s: Stock) => `td-paper-${s.stock}-${s.stock === this.printStock}`)
        }
        .padding({ left: 10, right: 10 })
      }
      .width('100%')
      .height(44)
      .scrollable(ScrollDirection.Horizontal)
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
    }
    .width('100%')
    .padding({ bottom: 10 })
  }

  /**
   * 「效果」：五个开关。
   *
   * 这几个开关在平板那边是塞在「胶片画幅」分组里的（耀光还单独在「放大机」），
   * 手机上参考图给它们单开了一个工具，所以这里重画一遍。都是调 `toggleEffect`，
   * 不存在两份状态。
   */
  @Builder
  toolEffects() {
    Column({ space: 8 }) {
      // 原来在「格式」···菜单里的三项，挪到这里（2026-11-23）。动作不变
      Row({ space: 8 }) {
        Text('全部开启')
          .fontSize(12)
          .fontColor(T.text)
          .height(32)
          .padding({ left: 12, right: 12 })
          .borderRadius(16)
          .backgroundColor(CAM_CARD)
          .onClick(() => { this.setAllEffects(true); })
        Text('全部关闭')
          .fontSize(12)
          .fontColor(T.text)
          .height(32)
          .padding({ left: 12, right: 12 })
          .borderRadius(16)
          .backgroundColor(CAM_CARD)
          .onClick(() => { this.setAllEffects(false); })
        Blank()
        Text('强度恢复默认')
          .fontSize(12)
          .fontColor(T.accent)
          .height(32)
          .padding({ left: 12, right: 12 })
          .borderRadius(16)
          .backgroundColor(CAM_CARD)
          .onClick(() => { this.resetEffectStrengths(); })
      }
      .width('100%')
      .padding({ left: 2, right: 2 })

      ForEach([0, 1, 2, 3, 4], (i: number) => {
        Column() {
          // 标题行：名字 + 一行说明 + 开关。点整行开关（Toggle 本身不接触摸）
          Row() {
            Column({ space: 2 }) {
              Text(SWITCHES[i].label)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(T.text)
              Text(EFFECT_NOTES[i])
                .fontSize(10.5)
                .fontColor(T.dim)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .opacity(this.switchOff(i) ? T.disabled : 1)
            Toggle({ type: ToggleType.Switch, isOn: this.switchOn(i) })
              .width(40)
              .height(22)
              .selectedColor(T.accent)
              .enabled(!this.switchOff(i))
              .hitTestBehavior(HitTestMode.None)
          }
          .width('100%')
          .height(48)
          .padding({ left: 12, right: 10 })
          .onClick(() => {
            if (this.switchOff(i)) {
              return;
            }
            this.toggleEffect(i);
          })

          // 数值滑杆：开关关着时置灰、拖不动（引擎那边整段跳过，拖了也没反应）
          if (EFFECT_KEYS[i].length > 0) {
            Column() {
              // 直接遍历 KnobCell（ForEach 的项可以交给 @ObjectLink）。原来遍历参数名、
              // 再用函数查出 cell 传进去，编译器警告"普通属性不能赋给 @ObjectLink"，
              // 撤销 / 套配方之后滑杆可能不跟着动（2026-11-23 检查时修）
              ForEach(this.effectCells(i), (k: KnobCell) => {
                KnobSlider({
                  k: k,
                  label: EFFECT_LABELS[i][EFFECT_KEYS[i].indexOf(k.key)],
                  digits: EFFECT_DIGITS[i][EFFECT_KEYS[i].indexOf(k.key)],
                  suffix: EFFECT_SUFFIX[i][EFFECT_KEYS[i].indexOf(k.key)],
                  off: !this.sw[i],
                  onMove: (v: number, mode: number): void => {
                    this.knobMove(k, v, mode);
                  }
                })
              }, (k: KnobCell) => `fx-${i}-${k.key}`)
            }
            .width('100%')
            .padding({ left: 12, right: 12, bottom: 6 })
          }

          // 颗粒下面多一个「亚层颗粒」开关（引擎里也只有布尔值）
          if (i === 0) {
            Row() {
              Text('亚层颗粒')
                .fontSize(12)
                .fontColor(T.text)
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.subLayers && this.sw[0] })
                .width(36)
                .height(20)
                .selectedColor(T.accent)
                .enabled(this.sw[0])
                .hitTestBehavior(HitTestMode.None)
            }
            .width('100%')
            .height(44)
            .padding({ left: 12, right: 10 })
            .opacity(this.sw[0] ? 1 : T.disabled)
            .onClick(() => { this.toggleSubLayers(); })
          }
        }
        .width('100%')
        .borderRadius(14)
        .backgroundColor(CAM_CARD)
      }, (i: number) => `te-fx-${i}-${this.switchOn(i)}-${this.switchOff(i)}-${this.sw[i]}-${this.subLayers}`)
    }
    .width('100%')
    .padding({ left: 4, right: 4, bottom: 12 })
  }

  /** 效果第 i 项下面那几根滑杆的 cell，按 EFFECT_KEYS 的顺序。 */
  private effectCells(i: number): KnobCell[] {
    const out: KnobCell[] = [];
    for (let j = 0; j < EFFECT_KEYS[i].length; j++) {
      const k: KnobCell | undefined = this.knobByKey(EFFECT_KEYS[i][j]);
      if (k !== undefined) {
        out.push(k);
      }
    }
    return out;
  }

  /** 按参数名找引擎滑杆的 cell（和平板右栏共用同一个对象）。 */
  private knobByKey(key: string): KnobCell | undefined {
    return this.knobs.find((k: KnobCell): boolean => k.key === key);
  }

  /** 相纸（引擎里 `stage === 'printing'` 那批）。 */
  private papers(): Stock[] {
    return this.stocks.filter((s: Stock): boolean => s.stage === 'printing');
  }

  /** 换相纸。和 `pickFilm` 对称，只是不动胶片、也不重新配对。 */
  private pickPaper(stockId: string, name: string): void {
    if (stockId === this.printStock) {
      return;
    }
    this.pushUndo('stock');
    this.printStock = stockId;
    this.printName = name;
    this.switchStock();
  }

  /**
   * 拍完一张：直接走已有的导入链路。
   *
   * CameraView 落盘给的是缓存目录里的绝对路径，`importUris` 收的就是这个，
   * 所以缩略图、胶片条、引擎预渲染全都不用改一行。
   */
  private async useShot(uri: string): Promise<void> {
    this.log('拍照：' + uri);
    const before: number = this.photos.length;
    await this.importUris([uri]);
    // 只在照片真的进来了才翻页。导入失败（解码不了、文件写坏了）时要是
    // 照旧翻过去，用户看到的就是一张「还没有照片」的空页面，而快门那边
    // 一点反馈都没有 —— 既不知道为什么，也不知道该重拍还是怎么办。
    if (this.photos.length > before) {
      this.phoneTab = 2;
    }
  }

  /**
   * 平板 / 电脑的三栏工作台。
   *
   * 这一段是从原来的 `build()` 整体搬进来的，**逻辑一行没改**，只是从
   * `build()` 变成了 `@Builder`，好让 `build()` 去按宽度二选一。
   */
  @Builder
  tabletShell() {
    Column() {
      // ============================ 顶栏
      Row({ space: 6 }) {
        // 窄屏把这行标题让给按钮——818vp 时顶栏本来就快放不下了
        if (!this.isTight()) {
          Text('胶片与相纸')
            .fontSize(12)
            .fontColor(T.text)
        }
        Blank()
        // 窄屏专属：两侧栏是收起的，得给个入口把它们临时叫出来
        // （手机档更窄，这一对挪进右端的「⋮」，见下面的 phoneMoreMenu）
        if (!this.isWide() && !this.isPhone()) {
          Text('左栏')
            .fontSize(10)
            .fontColor(this.leftShown ? T.accent : T.dim)
            .padding({ left: 6, right: 6 })
            .onClick(() => { this.leftShown = !this.leftShown; })
          Text('右栏')
            .fontSize(10)
            .fontColor(this.rightShown ? T.accent : T.dim)
            .padding({ left: 6, right: 6 })
            .onClick(() => { this.rightShown = !this.rightShown; })
        }
        Text('打开')
          .fontSize(10)
          .fontColor(this.busy ? T.dim : T.text)
          .backgroundColor(T.rule)
          .borderRadius(3)
          .padding({ left: 9, right: 9, top: 2, bottom: 2 })
          .bindMenu(this.openMenuItems())
        // 图库/编辑：手机上挪进「⋮」
        if (!this.isPhone()) {
          Text(this.view === 'library' ? '图库' : '编辑')
            .fontSize(10)
            .fontColor(T.dim)
            .backgroundColor(T.ruleRegion)
            .borderRadius(3)
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .onClick(() => { this.view = this.view === 'library' ? 'edit' : 'library'; })
        }
        if (!this.isTight()) {
          Text('sRGB')
            .fontSize(10)
            .fontColor(T.dim)
            .padding({ right: 2 })
        }
        // 撤销 / 重做 / 预览边长 / 缩放 / 对照 / 原图：手机上全部挪进「⋮」
        if (!this.isPhone()) {
        Text('↶')
          .fontSize(14)
          .fontColor(this.canUndo ? T.text : T.dim)
          .opacity(this.canUndo ? 1 : T.disabled)
          .padding({ left: 8, right: 8 })
          .onClick(() => { this.undo(); })
        Text('↷')
          .fontSize(14)
          .fontColor(this.canRedo ? T.text : T.dim)
          .opacity(this.canRedo ? 1 : T.disabled)
          .padding({ left: 4, right: 8 })
          .onClick(() => { this.redo(); })
        Text(`${this.edge}p`)
          .fontSize(10)
          .fontColor(this.edge < PREVIEW_EDGE ? T.accent : T.dim)
          .padding({ left: 6, right: 6 })
        // 捏合放大过时显示倍数，点一下回「适应」；否则照旧在适应 / 100% 之间切
        Text(this.zoom100 ? '100%' : (this.tbZoom > 1.01 ? `${Math.round(this.tbZoom * 100)}%` : '适应'))
          .fontSize(10)
          .fontColor(!this.zoom100 && this.tbZoom > 1.01 ? T.accent : T.dim)
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            if (!this.zoom100 && this.tbZoom > 1.01) {
              this.tbResetZoom(true);
              return;
            }
            this.tbResetZoom(false);
            this.zoom100 = !this.zoom100;
          })
        Text('对照')
          .fontSize(10)
          .fontColor(this.comparing ? T.accent : T.dim)
          .padding({ left: 6, right: 6 })
          .onClick(() => { this.toggleCompare(); })
        Text('原图')
          .fontSize(10)
          .fontColor(this.showOriginal ? T.accent : T.dim)
          .padding({ left: 6, right: 6 })
          .onClick(() => { this.toggleOriginal(); })
        }
        Text('关于')
          .fontSize(10)
          .fontColor(T.dim)
          .padding({ left: 6, right: 6 })
          .onClick(() => { this.aboutOpen = true; })
        Text('配方')
          .fontSize(10)
          .fontColor(T.dim)
          .padding({ left: 6, right: 6 })
          .bindMenu(this.presetMenuItems())
        Button(this.exporting ? '导出中' : '导出')
          .height(24)
          .fontSize(10)
          .fontColor(T.onSelection)
          .backgroundColor(this.exporting ? T.dim : T.accent)
          .enabled(!this.busy && this.hasPhoto)
          .onClick(() => { this.captureParams(); this.exportOpen = true; })
        // 手机档：放不下的入口全收在这里
        if (this.isPhone()) {
          Text('⋮')
            .fontSize(16)
            .fontColor(T.dim)
            .padding({ left: 10, right: 2 })
            .bindMenu(this.phoneMoreMenu())
        }
      }
      .width('100%')
      .height(38)
      .padding({ left: 10, right: 10 })
      .backgroundColor(T.ruleRegion)

      if (this.exportOpen) {
        this.exportPage()
      } else if (this.view === 'library') {
        this.libraryGrid()
      } else {
        Row() {
          // ======================= 左栏 254
          // 窄屏时收起（见 isNarrow）；展开后插在画布左边，画布让位
          if (this.leftVisible()) {
          Column() {
            Scroll() {
              Column() {
                this.headLeft(0)
                if (this.lOpen[0]) {
                  Column() {
                    // 导航图：点/拖它就是把画布挪到那一点（原版 `pan`）。
                    // 直方图原来也挂在这一段里，已经挪去曲线面板背后了 ——
                    // 原版它本来就在那儿（`CurveEditor.tsx`），这一段只放这一张图。
                    Stack({ alignContent: Alignment.BottomEnd }) {
                      if (this.pixmap !== undefined) {
                        Image(this.pixmap).objectFit(ImageFit.Contain).width('100%').height(120)
                      } else {
                        Column()
                          .width('100%')
                          .height(120)
                          .backgroundColor(T.navigatorWell)
                      }
                      // 右下角那颗：显示当前缩放，点一下回「适合窗口」。
                      // 原版这里是个 button，`{view.fit ? helpFit : zoom*100 %}`。
                      Text(this.zoom100 ? '100 %'
                        : (this.tbZoom > 1.01 ? `${Math.round(this.tbZoom * 100)} %` : '适合窗口'))
                        .fontSize(8.5)
                        .fontColor(T.secondary)
                        .backgroundColor(T.card)
                        .borderRadius(2)
                        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                        .margin({ right: 3, bottom: 3 })
                        .onClick(() => {
                          this.zoom100 = false;
                          this.tbResetZoom(true);
                        })
                    }
                    .width('100%')
                    .height(120)
                    .onAreaChange((_o: Area, n: Area) => {
                      this.navW = Number(n.width);
                      this.navH = Number(n.height);
                    })
                    .onClick((e: ClickEvent) => { this.navGoto(e.x, e.y); })
                  }
                  .width('100%')
                  .padding({ left: 8, right: 8, bottom: 6 })
                }

                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(1)
                if (this.lOpen[1]) {
                  Column() {
                    ForEach(CLIP_GROUPS, (g: string) => {
                      Row() {
                        Text(g).fontSize(10).fontColor(T.text).layoutWeight(1)
                        Toggle({ type: ToggleType.Checkbox, isOn: this.clipGroups.indexOf(g) >= 0 })
                          .width(18)
                          .height(18)
                          .selectedColor(T.accent)
                          // 点按交给整行：小方块自己不再接收触摸，否则行和方块
                          // 各响一次，等于点了两下
                          .hitTestBehavior(HitTestMode.None)
                      }
                      .width('100%')
                      .height(36)
                      .padding({ left: 8, right: 8 })
                      .onClick(() => { this.toggleClipGroup(g); })
                    }, (g: string) => g)

                    Row({ space: 6 }) {
                      Button('复制').layoutWeight(1).height(22).fontSize(9)
                        .fontColor(T.text).backgroundColor(T.rule)
                        .enabled(this.photos.length > 0)
                        .onClick(() => { this.copySettings(); })
                      Button('粘贴').layoutWeight(1).height(22).fontSize(9)
                        .fontColor(T.text).backgroundColor(T.rule)
                        .enabled(this.clipValues.length > 0 && this.hasPhoto)
                        .onClick(() => { this.pasteSettings(false); })
                      Button('同步').layoutWeight(1).height(22).fontSize(9)
                        .fontColor(T.text).backgroundColor(T.rule)
                        .enabled(this.clipValues.length > 0 && this.photos.length > 1)
                        .onClick(() => { this.pasteSettings(true); })
                    }
                    .width('100%')
                    .padding({ left: 8, right: 8, top: 4 })

                    Text(this.clipValues.length > 0 ? `内容：${this.clipSource} · ${this.clipGroups.length} 组` : '剪贴板为空。')
                      .fontSize(9)
                      .fontColor(T.dim)
                      .width('100%')
                      .padding({ left: 8, right: 8, top: 4, bottom: 6 })
                  }
                  .width('100%')
                }

                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(2)
                if (this.lOpen[2]) {
                  Column() {
                    Text('正片').fontSize(9).fontColor(T.dim).width('100%').padding({ left: 8, top: 2 })
                    ForEach(this.stocks.filter((s: Stock): boolean => s.stage === 'filming' && s.type === 'positive'),
                      (s: Stock) => {
                        this.stockRow(s.name, s.stock === this.filmStock, s.stock, true, false)
                      }, (s: Stock) => `p-${s.stock}-${s.stock === this.filmStock}`)
                    Text('负片').fontSize(9).fontColor(T.dim).width('100%').padding({ left: 8, top: 2 })
                    ForEach(this.stocks.filter((s: Stock): boolean =>
                      s.stage === 'filming' && s.type !== 'positive' && s.channelModel !== 'bw'),
                      (s: Stock) => {
                        this.stockRow(s.name, s.stock === this.filmStock, s.stock, true, false)
                      }, (s: Stock) => `n-${s.stock}-${s.stock === this.filmStock}`)
                    // 黑白片单独一组，跟桌面版一致 —— 原先混在「负片」里，
                    // Neopan / HP5 / T-Max / Tri-X 排在彩负中间，看着很别扭。
                    Text('黑白').fontSize(9).fontColor(T.dim).width('100%').padding({ left: 8, top: 2 })
                    ForEach(this.stocks.filter((s: Stock): boolean =>
                      s.stage === 'filming' && s.channelModel === 'bw'),
                      (s: Stock) => {
                        this.stockRow(s.name, s.stock === this.filmStock, s.stock, true, false)
                      }, (s: Stock) => `b-${s.stock}-${s.stock === this.filmStock}`)
                  }
                  .width('100%')
                }

                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(3)
                if (this.lOpen[3]) {
                  this.disabledNote('片边需要 overscan 渲染，引擎在非 Apple 平台未提供。')
                }

                this.headLeft(4)
                if (this.lOpen[4]) {
                  this.disabledNote('日期后背需要 date_imprint，引擎在非 Apple 平台未提供。')
                }

                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(5)
                if (this.lOpen[5]) {
                  Column() {
                    ForEach(this.stocks.filter((s: Stock): boolean => s.stage === 'printing'),
                      (s: Stock) => {
                        this.stockRow(s.name, s.stock === this.printStock, s.stock, false, this.noPrint())
                      }, (s: Stock) => `pr-${s.stock}-${s.stock === this.printStock}-${this.noPrint()}`)
                  }
                  .width('100%')
                  if (this.noPrint()) {
                    this.disabledNote(`${this.filmName} 是反转片：它是被扫描的，不是被印的。相纸在等一张负片。`)
                  }
                }

                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(6)
                if (this.lOpen[6]) {
                  Column() {
                    Row({ space: 4 }) {
                      Button('↺ 左转').layoutWeight(1).height(24).fontSize(9)
                        .fontColor(T.text).backgroundColor(T.rule)
                        .onClick(() => {
                          this.pushUndo('geo');
                          this.quarterTurns = (this.quarterTurns + 3) % 4;
                          this.applyGeometry();
                        })
                      Button('↻ 右转').layoutWeight(1).height(24).fontSize(9)
                        .fontColor(T.text).backgroundColor(T.rule)
                        .onClick(() => {
                          this.pushUndo('geo');
                          this.quarterTurns = (this.quarterTurns + 1) % 4;
                          this.applyGeometry();
                        })
                    }
                    .width('100%')
                    .padding({ left: 8, right: 8, top: 2 })

                    Row({ space: 4 }) {
                      Button(this.flipH ? '水平 ✓' : '水平').layoutWeight(1).height(24).fontSize(9)
                        .fontColor(this.flipH ? T.onSelection : T.text)
                        .backgroundColor(this.flipH ? T.selection : T.rule)
                        .onClick(() => {
                          this.pushUndo('geo');
                          this.flipH = !this.flipH;
                          this.applyGeometry();
                        })
                      Button(this.flipV ? '垂直 ✓' : '垂直').layoutWeight(1).height(24).fontSize(9)
                        .fontColor(this.flipV ? T.onSelection : T.text)
                        .backgroundColor(this.flipV ? T.selection : T.rule)
                        .onClick(() => {
                          this.pushUndo('geo');
                          this.flipV = !this.flipV;
                          this.applyGeometry();
                        })
                    }
                    .width('100%')
                    .padding({ left: 8, right: 8, top: 4 })

                    // 比例
                    Row({ space: 4 }) {
                      ForEach(ASPECTS, (label: string, i: number) => {
                        Text(label)
                          .fontSize(9)
                          .fontColor(this.cropAspect === i ? T.onSelection : T.text)
                          .backgroundColor(this.cropAspect === i ? T.selection : T.rule)
                          .borderRadius(2)
                          .padding({ left: 5, right: 5, top: 3, bottom: 3 })
                          .onClick(() => {
                            this.pushUndo('geo');
                            this.cropAspect = i;
                            this.applyGeometry();
                          })
                      }, (label: string, i: number) => `asp-${i}-${this.cropAspect === i}`)
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.SpaceBetween)
                    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                  }
                  .width('100%')
                }

                // 相框（2026-11-23）：和裁切一样是"画面外面"的事，放在它下面
                Divider().color(T.rule).strokeWidth(0.5)
                this.headBorder()
                if (this.borderOpen) {
                  this.borderSectionTablet()
                }
                Divider().color(T.rule).strokeWidth(0.5)

                this.headLeft(7)
                if (this.lOpen[7]) {
                  if (this.noPrint()) {
                    this.disabledNote('扫描的胶片不印相：亮度、滤色片、预曝光、耀光都用不上。')
                  }
                  Column() {
                    ForEach(this.knobs.filter((k: KnobCell): boolean => k.group === 2),
                      (k: KnobCell) => {
                        this.knobRow(k, this.noPrint())
                      }, (k: KnobCell) => `g2-${k.key}-${this.noPrint()}`)
                    Row() {
                      Text(SWITCHES[4].label).fontSize(10).fontColor(T.text).layoutWeight(1)
                      Toggle({ type: ToggleType.Switch, isOn: this.sw[4] })
                        .width(34)
                        .height(18)
                        .selectedColor(T.accent)
                        // 点按交给整行，理由同左边剪贴板
                        .hitTestBehavior(HitTestMode.None)
                        .enabled(!this.noPrint())
                    }
                    .width('100%')
                    .height(36)
                    .padding({ left: 8, right: 8, bottom: 4 })
                    .opacity(this.noPrint() ? 0.45 : 1)
                    .onClick(() => {
                      if (this.noPrint()) {
                        return;
                      }
                      this.toggleEffect(4);
                    })
                  }
                  .width('100%')
                }
              }
              .width('100%')
            }
            .layoutWeight(1)
            .width('100%')
            // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
            .edgeEffect(EdgeEffect.Spring)
            .scrollBar(BarState.Off)
            .align(Alignment.TopStart)
          }
          .width(this.leftW())
          .height('100%')
          .backgroundColor(T.card)
          }

          // ======================= 画布
          Column() {
            Stack({ alignContent: Alignment.Center }) {
              if (this.zoom100 && this.pixmap !== undefined) {
                // 绑上 scroller：点导航图时要把视口推到那一点（`navGoto`）
                Scroll(this.canvasScroller) {
                  Image(this.pixmap)
                    .objectFit(ImageFit.Fill)
                    .width(this.pmW * this.density)
                    .height(this.pmH * this.density)
                    .interpolation(ImageInterpolation.None)
                }
                .width('100%')
                .height('100%')
                .scrollable(ScrollDirection.Free)
                // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
                .edgeEffect(EdgeEffect.Spring)
                .scrollBar(BarState.Auto)
              } else if (this.comparing && this.compareBase !== undefined && this.pixmap !== undefined) {
                // 分屏对照：底层铺成片，上层是原图裁到分割线为止。
                //
                // 裁切用「外层窄、内层满」的办法：外层 Column 只有分割线那么宽
                // 并 clip，里面那张图仍然按整个画布来 Contain——要是内层图也跟着
                // 变窄，Contain 会把它缩成半个画幅，比例就废了。
                Stack({ alignContent: Alignment.Center }) {
                  Image(this.pixmap)
                    .objectFit(ImageFit.Contain)
                    .width('100%')
                    .height('100%')
                  Column() {
                    Image(this.compareBase)
                      .objectFit(ImageFit.Contain)
                      .width(this.canvasW)
                      .height(this.canvasH)
                  }
                  .width(this.canvasW * this.comparePos)
                  .height(this.canvasH)
                  .clip(true)
                  .alignItems(HorizontalAlign.Start)
                  .position({ x: 0, y: 0 })

                  // 分割线：1px 的线 + 居中的把手 + 两侧标签
                  Stack({ alignContent: Alignment.Center }) {
                    Row().width(1).height('100%').backgroundColor(T.accent)
                    Row()
                      .width(13)
                      .height(26)
                      .borderRadius(7)
                      .backgroundColor(T.accent)
                    Text('之前')
                      .fontSize(9)
                      .fontColor(T.text)
                      .width(30)
                      .textAlign(TextAlign.End)
                      .textShadow({ radius: 3, color: '#000000' })
                      .position({ x: -40, y: 8 })
                    Text('之后')
                      .fontSize(9)
                      .fontColor(T.text)
                      .width(30)
                      .position({ x: 10, y: 8 })
                      .textShadow({ radius: 3, color: '#000000' })
                  }
                  .width(1)
                  .height('100%')
                  .position({ x: this.canvasW * this.comparePos, y: 0 })
                  // 线只有 1px，手指够不着；把响应区左右各放宽 10px
                  .responseRegion({ x: -10, y: 0, width: 21, height: '100%' })
                  .gesture(
                    PanGesture({ fingers: 1, distance: 1 })
                      .onActionStart(() => { this.compareStart = this.comparePos; })
                      .onActionUpdate((e: GestureEvent) => {
                        if (this.canvasW <= 0) {
                          return;
                        }
                        const p: number = this.compareStart + e.offsetX / this.canvasW;
                        this.comparePos = Math.max(0.02, Math.min(0.98, p));
                      })
                  )
                }
                .width('100%')
                .height('100%')
              } else if (this.showOriginal && this.compareBase !== undefined) {
                // 用 compareBase 而不是 original：后者没套几何，转了 90°
                // 或裁过之后方向/范围都和成片对不上，看着像换了张照片。
                if (this.borderKind !== 0) {
                  this.tabletBordered(true)
                } else {
                  Image(this.compareBase).objectFit(ImageFit.Contain).width('100%').height('100%')
                    // 平板双指缩放（2026-11-23）：原片和成片用同一套缩放 / 平移，按住对比时位置不跳
                    .translate({ x: this.tbTx(), y: this.tbTy() })
                    .scale({ x: this.tbZ(), y: this.tbZ() })
                }
              } else if (this.pixmap !== undefined) {
                if (this.borderKind !== 0) {
                  this.tabletBordered(false)
                } else {
                  Image(this.pixmap)
                    .objectFit(ImageFit.Contain)
                    .width('100%')
                    .height('100%')
                    .opacity(this.loading ? 0.55 : 1)
                    .translate({ x: this.tbTx(), y: this.tbTy() })
                    .scale({ x: this.tbZ(), y: this.tbZ() })
                }
              } else {
                Column({ space: 8 }) {
                  Button('打开文件夹…')
                    .height(32)
                    .fontSize(12)
                    .fontColor(T.onSelection)
                    .backgroundColor(T.accent)
                    .enabled(!this.busy)
                    .bindMenu(this.openMenuItems())
                  Text('也可以将照片或文件夹拖到这里')
                    .fontSize(10)
                    .fontColor(T.dim)
                  Text('或载入示例色卡')
                    .fontSize(10)
                    .fontColor(T.accent)
                    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                    .onClick(() => { this.openSample(); })
                }
              }
            }
            .width('100%')
            .layoutWeight(1)
            .backgroundColor(T.navigatorWell)
            // 放大后照片会超出画布，裁掉，别盖到两侧栏上
            .clip(true)
            .allowDrop([uniformTypeDescriptor.UniformDataType.FILE,
              uniformTypeDescriptor.UniformDataType.IMAGE])
            .onDrop((event: DragEvent, extraParams?: string) => {
              this.handleDrop(event, extraParams);
            })
            .onAreaChange((_o: Area, n: Area) => {
              const w: number = Number(n.width);
              const h: number = Number(n.height);
              if (w !== this.canvasW) {
                this.canvasW = w;
              }
              if (h !== this.canvasH) {
                this.canvasH = h;
              }
            })
            // 双指缩放 / 放大后单指拖 / 双击放大还原（2026-11-23）。
            // 只管「适合窗口」那一档：「100%」那档是 Scroll 自己滚，分屏对照时分割线
            // 自己拖 —— 这两种情况下面的处理函数都直接让开。
            .gesture(
              GestureGroup(GestureMode.Parallel,
                PinchGesture({ fingers: 2 })
                  .onActionStart(() => {
                    if (!this.tbCanZoom()) {
                      return;
                    }
                    this.tbPinching = true;
                    this.tbZStart = this.tbZoom;
                    this.tbXStart = this.tbTx();
                    this.tbYStart = this.tbTy();
                  })
                  .onActionUpdate((e: GestureEvent) => {
                    if (!this.tbPinching) {
                      return;
                    }
                    const nz: number = Math.max(1, Math.min(PH_ZOOM_MAX, this.tbZStart * e.scale));
                    const r: number = this.tbZStart > 0 ? nz / this.tbZStart : 1;
                    this.tbZoom = nz;
                    this.tbOffX = this.tbXStart * r;
                    this.tbOffY = this.tbYStart * r;
                  })
                  .onActionEnd(() => { this.tbEndPinch(); })
                  .onActionCancel(() => { this.tbEndPinch(); }),
                PanGesture({ fingers: 1, distance: 5 })
                  .onActionStart(() => {
                    if (!this.tbCanZoom() || this.tbZoom <= 1.001) {
                      this.tbPanning = false;
                      return;
                    }
                    this.tbPanning = true;
                    this.tbXStart = this.tbTx();
                    this.tbYStart = this.tbTy();
                  })
                  .onActionUpdate((e: GestureEvent) => {
                    if (!this.tbPanning || this.tbPinching) {
                      return;
                    }
                    this.tbOffX = this.tbXStart + e.offsetX;
                    this.tbOffY = this.tbYStart + e.offsetY;
                  })
                  .onActionEnd(() => { this.tbEndPan(); })
                  .onActionCancel(() => { this.tbEndPan(); }),
                TapGesture({ count: 2 })
                  .onAction((e: GestureEvent) => { this.tbDoubleTap(e); })
              )
            )
            .parallelGesture(
              LongPressGesture({ repeat: false, duration: 220 })
                .onAction(() => {
                  // 分屏时按住画布不再切原图——否则一拖分割线就跳成整屏；
                  // 正在捏合 / 拖动时也不切
                  if (this.pixmap !== undefined && !this.comparing &&
                    !this.tbPinching && !this.tbPanning) {
                    this.showOriginal = true;
                  }
                })
                .onActionEnd(() => { this.showOriginal = false; })
                .onActionCancel(() => { this.showOriginal = false; })
            )

            Row({ space: 8 }) {
              Text(this.renderNote.length > 0 ? this.renderNote : '—')
                .fontSize(9).fontColor(T.dim)
              Text('·').fontSize(9).fontColor(T.rule)
              Text(this.filmName).fontSize(9).fontColor(T.text).maxLines(1)
              Text('·').fontSize(9).fontColor(T.rule)
              Text(this.printName).fontSize(9).fontColor(T.text).maxLines(1)
              Blank()
              Text(this.meta).fontSize(9).fontColor(T.dim).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.sourceNote).fontSize(9).fontColor(T.dim).margin({ left: 8 })
              Text(this.showLog ? '收起' : '日志').fontSize(9).fontColor(T.dim)
                .onClick(() => { this.showLog = !this.showLog; })
            }
            .width('100%')
            .height(22)
            .padding({ left: 10, right: 10 })
            .backgroundColor(T.card)

            if (this.showLog) {
              // 不做滚动容器：面板只有 80 高，装得下 9 行，直接把最新的摆进去。
              // （用 Scroll 的话它会记住上一次的滚动位置，新行从上面进来时
              //  反而被顶出可视区，看着像"日志不更新"。）
              Column({ space: 1 }) {
                ForEach(this.logReversed().slice(0, 9), (line: string, i: number) => {
                  Text(line)
                    .fontSize(8)
                    .fontColor(i === 0 ? T.text : T.dim)
                    .width('100%')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }, (line: string, i: number) => `lg-${this.logLines.length - i}-${line.length}`)
              }
              .height(80)
              .width('100%')
              .padding(6)
              .alignItems(HorizontalAlign.Start)
              .justifyContent(FlexAlign.Start)
              .backgroundColor(T.ruleRegion)
              .clip(true)
            }
          }
          .layoutWeight(1)
          .height('100%')

          // ======================= 右栏 288
          // 窄屏时收起；展开后插在画布右边，画布让位
          if (this.rightVisible()) {
          Column() {
            // 页签钉在顶部：滚动时也跟着走，否则滑到一半就切不了层。
            // 显影前 = SHOOT 层（改任何一项都要重跑整条显影，900 长边 ~574ms），
            // 显影后 = PRINT 层（只重印，~166ms）—— 分成两页不只是排版好看，
            // 原版就是按引擎图层分的。
            Row({ space: 4 }) {
              ForEach(TAB_LABELS, (label: string, i: number) => {
                Row({ space: 4 }) {
                  Text(label)
                    .fontSize(10.5)
                    .fontColor(i === this.rightTab ? T.onSelection : T.secondary)
                  // 「显影后」带橙点 = 调色层不是中性（色温/曝光/曲线/平衡动过）。
                  // 点在选中页签上用底色画，否则跟橙底糊成一片。
                  if (i === 1 && this.gradeTouched) {
                    Circle({ width: 4, height: 4 })
                      .fill(this.rightTab === 1 ? T.onSelection : T.accent)
                  }
                }
                .justifyContent(FlexAlign.Center)
                .layoutWeight(1)
                .height(24)
                .backgroundColor(i === this.rightTab ? T.accent : T.ruleRegion)
                .borderRadius(3)
                .onClick(() => { this.rightTab = i; })
              }, (label: string, i: number) => `tab-${i}-${this.rightTab === i}`)
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 6, bottom: 4 })

            Scroll() {
              Column() {
                // key 带 rightTab 与 rOpen：切页签换分组、展开收起都要重建子树。
                // （这里只放"哪一页、开没开"这种低频量，不能带滑杆数值，
                //   否则拖动时组件被销毁重建，手势会断。）
                ForEach(this.rightTab === 0 ? PRE_SECTIONS : POST_SECTIONS,
                  (i: number) => {
                    this.rightSection(i)
                  }, (i: number) => `sec-${this.rightTab}-${i}-${this.rOpen[i]}`)
              }
              .width('100%')
            }
            .layoutWeight(1)
            .width('100%')
            // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
            .edgeEffect(EdgeEffect.Spring)
            .scrollBar(BarState.Off)
            .align(Alignment.TopStart)
          }
          .width(this.rightW())
          .height('100%')
          .backgroundColor(T.card)
          }
        }
        .width('100%')
        .layoutWeight(1)

        // ======================= 底部胶片条
        Column() {
          if (this.photos.length === 0) {
            // 空状态只放提示。画布中央已经有「打开文件夹…」大按钮，这里再塞
            // 一个 94vp 高的「＋添加」是多余的 —— 而本容器只有 44vp，装不下，
            // 多出的部分会被画到屏幕外（沉浸式全屏后正好切掉半个「添加」）。
            Text('将文件夹或图像拖拽到此，或点「打开」')
              .fontSize(10)
              .fontColor(T.dim)
          } else {
            Scroll() {
              Row({ space: 4 }) {
                // 常驻的「＋」：载入第一张之后画布上的大按钮就消失了，没有这个
                // 入口就再也加不进第二张照片。
                Column() {
                  Text('＋').fontSize(20).fontColor(T.dim)
                  Text('添加').fontSize(8).fontColor(T.dim).margin({ top: 2 })
                }
                .width(56)
                .height(94)
                .justifyContent(FlexAlign.Center)
                .backgroundColor(T.ruleRegion)
                .border({ width: 1, color: T.rule })
                .borderRadius(3)
                .bindMenu(this.openMenuItems())

                ForEach(this.photos, (p: Photo, i: number) => {
                  Column() {
                    // 删除做成常驻的「×」：长按菜单放在 Scroll 里会被滚动手势抢走
                    // （bindContextMenu 的 LongPress 永远不触发），点按才靠得住。
                    Stack({ alignContent: Alignment.TopEnd }) {
                      Image(p.thumb).objectFit(ImageFit.Cover).width('100%').height(76).borderRadius(2)
                      Text('×')
                        .fontSize(11)
                        .fontColor(T.text)
                        .backgroundColor('#000000A0')
                        .borderRadius(9)
                        .width(18)
                        .height(18)
                        .textAlign(TextAlign.Center)
                        .margin({ top: 1, right: 1 })
                        .onClick(() => { this.confirmRemove(i); })
                    }
                    .width('100%')
                    .height(76)

                    Text(p.name).fontSize(8)
                      .fontColor(i === this.activeIndex ? T.onSelection : T.dim)
                      .maxLines(1)
                      .margin({ top: 2 })
                  }
                  .width(104)
                  .padding(3)
                  .backgroundColor(i === this.activeIndex ? T.selection : T.ruleRegion)
                  .border({ width: i === this.activeIndex ? 2 : 1, color: i === this.activeIndex ? T.accent : T.rule })
                  .borderRadius(3)
                  .onClick(() => { this.switchTo(i); })
                }, (p: Photo, i: number) => `strip-${i}-${p.name}-${i === this.activeIndex}`)
              }
              .width('100%')
              .justifyContent(FlexAlign.Start)
              .padding({ left: 6, right: 6, top: 4 })
            }
            .layoutWeight(1)
            .width('100%')
            .scrollable(ScrollDirection.Horizontal)
            // 滚到两端要有回弹反馈（AGC「滑动动效」项要求边界有反馈）
            .edgeEffect(EdgeEffect.Spring)
            .scrollBar(BarState.Off)
            .align(Alignment.TopStart)
          }
        }
        .width('100%')
        .height(this.photos.length === 0 ? 44 : 116)
        .justifyContent(this.photos.length === 0 ? FlexAlign.Center : FlexAlign.Start)
        .padding({ top: 2 })
        .backgroundColor(T.card)
      }

      // ---- 最底下一行：帮助与反馈（2026-11-23）。
      // 单独一条满宽的窄栏、文字靠右：不管左右栏开没开、导出页还是编辑页，
      // 都落在屏幕最右下角。只在平板 / 电脑界面里有。
      Row() {
        Blank()
        Text(`帮助与反馈：${FEEDBACK_EMAIL}`)
          .fontSize(9)
          .fontColor(T.dim)
          .maxLines(1)
          .copyOption(CopyOptions.LocalDevice)
      }
      .width('100%')
      .height(18)
      .padding({ left: 10, right: 10 })
      .backgroundColor(T.card)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(T.card)
    // 系统栏避让**必须挂在根节点上**。
    //
    // 上一版写到了 `exportPage()` 里面，那是子视图 —— 顶栏在根节点里，
    // 一点没让，真机上顶栏照旧压在状态栏底下。背景色画的是整块 border box，
    // 所以加了 padding 之后，状态栏/导航条底下依然是应用自己的底色（沉浸还在），
    // 只有内容整体往里缩。
    .padding({ top: this.topInset, bottom: this.bottomInset })
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((e: KeyEvent) => { this.onKey(e); })
    .onBlur(() => { this.clearModifiers(); })
    .onAreaChange((_o: Area, n: Area) => {
      // 根节点宽度 = 窗口可用宽度，旋转屏和电脑上拖窗口都会触发
      this.onWinResize(Number(n.width));
    })
  }
}
