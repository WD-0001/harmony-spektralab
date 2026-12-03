/**
 * SpektraLab 引擎的原生接口（libspektra.so）。
 *
 * 说明：引擎本身是 C++ 的 C ABI（spk_*），这里是 NAPI 桥暴露给 ArkTS 的薄封装。
 * 所有会失败的方法都抛 Error，message 就是引擎自己的错误文本，可直接显示。
 */

/** 引擎的编译期标识（版本、编译时间、数学模式）。 */
export const buildInfo: () => string;

/**
 * 把 HAP 里 rawfile/engine 解压到应用沙箱。
 * @param resMgr 来自 context.resourceManager
 * @param dstDir 目标目录，通常是 context.filesDir + '/engine'
 * @returns 本次实际写入的文件数（首启约 60+，之后为 0）
 */
export const prepareResources: (resMgr: object, dstDir: string) => number;

/**
 * 创建引擎：枚举 Vulkan 设备、跑数学探针、加载 SPIR-V、收缩光谱表。
 * @returns capabilities JSON（含 backend、math_mode、unsupported_features）
 */
export const createEngine: (resourcesDir: string) => string;

/** 引擎当前的内存占用（JSON），用于渲染前的预算检查。 */
export const memoryReport: () => string;

/** 引擎能力（JSON）：device、math_mode、unsupported_features 等。 */
export const capabilities: () => string;

/** 一次测试渲染的结果。 */
export interface RenderResult {
  width: number;
  height: number;
  /** sRGB 编码的 RGBA8 像素，可直接交给 image.createPixelMap 显示。 */
  data: ArrayBuffer;
  /** 引擎自报的渲染耗时（毫秒）。 */
  elapsedMs: number;
  /** 含建图与取回像素的墙钟耗时（毫秒）。 */
  wallMs: number;
  /** 整个调用（含开图）的耗时（毫秒）。 */
  totalMs: number;
  /** 1 表示复用了已算好的负片（reprint）。 */
  reprint: number;
  /** 1 表示本次改动只动了印相层（可走快速重印）。 */
  printOnly: number;
  /** 1 表示 `autoExposureEv` 有效（测光表这一次真的给了补偿）。 */
  hasAutoExposureEv: number;
  /** 测光表给这一帧的曝光补偿（EV）。`hasAutoExposureEv` 为 0 时无意义。 */
  autoExposureEv: number;
  /** 直方图：768 个 uint32（R/G/B 各 256 个 bin）。 */
  histogram: ArrayBuffer;
  /** {"mean":..,"clip_high":..,"clip_low":..,"px":..} */
  stats: string;
}

/**
 * 跑一次测试渲染：程序生成确定性图案，走完整胶片+相纸管线。
 * @param tier "live" | "preview" | "full"
 * @param film 胶片 stock，留空用默认
 * @param print 相纸 stock，留空用默认
 */
export const renderTest: (width: number, height: number, tier: string, film: string,
                          print: string) => RenderResult;

/** 一张照片的会话信息。 */
export interface PhotoOpenResult {
  /** 实际交给引擎的尺寸（可能已降采样）。 */
  width: number;
  height: number;
  openMs: number;
  /** 输入采样换算回 sRGB 的 9 组值，用于确认解码没有把 RGB 弄反。 */
  inputProbe: string;
  /** 引擎 open 的回复（含 resolved params）。 */
  reply: string;
}

/** 可用的胶片/相纸。 */
export interface Stock {
  stock: string;
  name: string;
  /** "filming"（胶片）或 "printing"（相纸）。 */
  stage: string;
  /** "negative" / "positive" */
  type: string;
}

/**
 * 打开一张照片并建立会话。
 * @param buffer sRGB 编码的 8 位像素
 * @param channels 3 或 4
 * @param maxEdge 长边上限（超过则降采样）
 * @param paramsJson 形如 {"film_stock":"..","print_stock":"..","output_color_space":"sRGB"}
 */
export const openPhoto: (buffer: ArrayBuffer, width: number, height: number, channels: number,
                         maxEdge: number, paramsJson: string) => PhotoOpenResult;

/**
 * 在渲染结果上就地做 Layer 2 调色（冲印之后的色调调整）。
 * params 顺序：曝光、对比度、亮度、饱和、高光、阴影、黑场、白场。
 */
export const applyGrading: (buffer: ArrayBuffer, width: number, height: number,
                            params: number[]) => void;

/**
 * 面积平均降采样，返回新的 BGRA8 缓冲（给胶片条缩略图用）。
 * 尺寸按长边等比推算：宽图 width=target，高图 height=target。
 */
export const makeThumb: (buffer: ArrayBuffer, width: number, height: number,
                         targetLongEdge: number) => ArrayBuffer;

/** 发参数增量，返回引擎的 {"invalidated":..,"params":{..}}。 */
export const setParams: (deltaJson: string) => string;

/** 渲染当前会话。 */
export const renderPhoto: (tier: string) => RenderResult;

/** 关闭当前会话。 */
export const closePhoto: () => void;

/**
 * 自动配光（原版顶栏的 Process）。
 *
 * 只测不写：返回引擎测出的曝光 EV 与这卷纸的中性滤色包，参数不会被改动 ——
 * 曝光由 `auto_exposure` 每次渲染自己套用，滤色包由相纸数据库给出。
 *
 * @param target "exposure" | "filter_pack" | "both"
 * @returns {"solved_params":{...},"exposure_ev_by_method":{...}}
 */
export const solvePhoto: (target: string) => string;

/**
 * 场景宽容度（RFC-023）：只测不渲染。
 *
 * @param request 可空；给 `{"highlight_pull_back":x,"shadow_pull_back":y}` 就是"如果这样拉"。
 * @returns `{"medium":{"shadow_ev","highlight_ev","latitude_stops"},"scene":{"histogram":{...}},...}`
 */
export const sceneLatitude: (request: string) => string;

/** 列出全部胶片与相纸（JSON 字符串）。 */
export const listStocks: () => string;

/** 最近一次失败的原始错误文本。 */
export const lastError: () => string;

/** 释放引擎。 */
export const destroyEngine: () => void;
