#ifndef SPK_OHOS_GRADING_H
#define SPK_OHOS_GRADING_H

/**
 * Layer 2 —— 冲印之后的调色层。
 *
 * 引擎的产物是"相纸上的染料密度"，扫描之后才是照片。原版在这里再走一道
 * 调色，这一层在 SpektraLab 里叫 Layer 2，实现于
 * `desktop/src/shared/adjustments.ts`。
 *
 * 本文件是那份 TypeScript 数学的逐行 C++ 直译，步骤顺序与原版一致：
 *
 *   白平衡 → 曝光/对比度/亮度 → 高光/阴影 → 黑白场 → 饱和度 → 鲜艳度
 *   → 8 段 HSL → 色彩平衡（四区） → 曲线（五通道） → 通道混色 → 暗角
 *
 * 「鲜艳度 / 8 段 HSL / 通道混色」这三项是照手机端「编辑」页补的，原版
 * 桌面 TS 里没有对应实现 —— 那三页在原版是另一套（Lightroom 式）的
 * 编辑面板，这里按同一套逐像素管线的位置插进来。
 *
 * 作用对象是渲染出来、已经 sRGB 编码的 8 位像素，所以 midGrey 用 0.4614
 * （sRGB 编码下的中灰），不是 ProPhoto 的 0.3857。
 *
 * 曲线用的是 Fritsch–Carlson 单调三次插值（原版 `evaluateCurve`），
 * 保证曲线不会在两个控制点之间反向抖动。
 */

#include <cmath>
#include <cstdint>
#include <vector>

namespace spkohos {

// ---------------------------------------------------------------- 曲线

struct CurvePoint {
  double x = 0.0;
  double y = 0.0;
};

struct Curve {
  std::vector<CurvePoint> points;

  static Curve identity() {
    Curve c;
    c.points.push_back({0.0, 0.0});
    c.points.push_back({1.0, 1.0});
    return c;
  }
};

inline bool curve_is_identity(const Curve& c) {
  if (c.points.size() != 2) return false;
  return c.points[0].x == 0.0 && c.points[0].y == 0.0 &&
         c.points[1].x == 1.0 && c.points[1].y == 1.0;
}

inline double clamp01(double v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }

/**
 * 单调三次插值求值。逐行对应原版 `evaluateCurve`：
 * 先算各段斜率，再把切线削到不超调（Fritsch–Carlson 的 9 判据），
 * 最后用 Hermite 基函数求 y。
 */
inline double evaluate_curve(const Curve& c, double x) {
  const size_t n = c.points.size();
  if (n < 2) return x;
  if (x <= c.points[0].x) return c.points[0].y;
  if (x >= c.points[n - 1].x) return c.points[n - 1].y;

  std::vector<double> d(n - 1);
  for (size_t i = 0; i + 1 < n; ++i) {
    double dx = c.points[i + 1].x - c.points[i].x;
    if (dx < 1e-6) dx = 1e-6;
    d[i] = (c.points[i + 1].y - c.points[i].y) / dx;
  }
  std::vector<double> m(n, 0.0);
  m[0] = d[0];
  m[n - 1] = d[n - 2];
  for (size_t i = 1; i + 1 < n; ++i) {
    m[i] = (d[i - 1] * d[i] <= 0.0) ? 0.0 : (d[i - 1] + d[i]) / 2.0;
  }
  for (size_t i = 0; i + 1 < n; ++i) {
    if (d[i] == 0.0) continue;
    const double a = m[i] / d[i];
    const double b = m[i + 1] / d[i];
    const double s = a * a + b * b;
    if (s > 9.0) {
      const double t = 3.0 / std::sqrt(s);
      m[i] = t * a * d[i];
      m[i + 1] = t * b * d[i];
    }
  }

  size_t i = 0;
  while (i + 2 < n && x > c.points[i + 1].x) ++i;
  double h = c.points[i + 1].x - c.points[i].x;
  if (h < 1e-6) h = 1e-6;
  const double t = (x - c.points[i].x) / h;
  const double t2 = t * t;
  const double t3 = t2 * t;
  const double y = (2 * t3 - 3 * t2 + 1) * c.points[i].y +
                   (t3 - 2 * t2 + t) * h * m[i] +
                   (-2 * t3 + 3 * t2) * c.points[i + 1].y +
                   (t3 - t2) * h * m[i + 1];
  return clamp01(y);
}

constexpr int CURVE_TABLE_SIZE = 256;
constexpr int CURVE_CHANNELS = 5;   ///< rgb, luma, red, green, blue（着色器的行序）

inline void build_curve_tables(const Curve curves[CURVE_CHANNELS], float* out) {
  for (int ch = 0; ch < CURVE_CHANNELS; ++ch) {
    for (int i = 0; i < CURVE_TABLE_SIZE; ++i) {
      out[ch * CURVE_TABLE_SIZE + i] = static_cast<float>(
          evaluate_curve(curves[ch], static_cast<double>(i) / (CURVE_TABLE_SIZE - 1)));
    }
  }
}

// ---------------------------------------------------------------- 参数

struct ColorZone {
  double hue = 0.0;         ///< 角度
  double saturation = 0.0;  ///< -1…1
  double luminance = 0.0;   ///< -1…1
};

/**
 * HSL 面板里的一段颜色（红/橙/黄/绿/青/蓝/紫/品红）。
 *
 * 三个分量都是界面上的 -100…100，和 ColorZone 的 -1…1 不同 —— 这一层
 * 直接照抄 Lightroom 的刻度，省得在界面上再折一次。
 */
struct HslBand {
  double hue = 0.0;
  double saturation = 0.0;
  double luminance = 0.0;
};

/** HSL 的 8 个段中心（度）。最后一段 320° 和第一段 0° 之间绕回来。 */
constexpr int HSL_BANDS = 8;
inline const double* hsl_centers() {
  static const double kC[HSL_BANDS] = {0.0, 30.0, 60.0, 120.0, 180.0, 240.0, 280.0, 320.0};
  return kC;
}

struct Grade {
  bool enabled = true;        ///< 调色总开关（原版 `a.enabled`）

  double temperature = 0.0;   ///< -100…100
  double tint = 0.0;          ///< -100…100
  double exposure = 0.0;      ///< 档
  double contrast = 0.0;      ///< -100…100
  double brightness = 0.0;    ///< -100…100
  double saturation = 0.0;    ///< -100…100
  double highlights = 0.0;    ///< -100…100
  double shadows = 0.0;       ///< -100…100
  double black_point = 0.0;   ///< -100…100
  double white_point = 0.0;   ///< -100…100

  /**
   * 鲜艳度。和饱和度不是一回事：只推"还不够鲜艳"的像素，
   * 已经很浓的地方几乎不动，所以照片整体不会被推脏。
   */
  double vibrance = 0.0;      ///< -100…100

  ColorZone cb_master;
  ColorZone cb_shadows;
  ColorZone cb_midtones;
  ColorZone cb_highlights;

  /// 按颜色分的 8 段 HSL，顺序和 `hsl_centers()` 一致。
  HslBand hsl[HSL_BANDS];

  /**
   * 通道混色器：输出三通道各由输入 R/G/B 线性混合。
   * 1.0 表示 100%，默认是单位阵（R←R、G←G、B←B）。
   */
  double mixer[3][3] = {{1.0, 0.0, 0.0}, {0.0, 1.0, 0.0}, {0.0, 0.0, 1.0}};

  double vignette_amount = 0.0;    ///< -100…100
  double vignette_midpoint = 50.0; ///< 0…100

  Curve curves[CURVE_CHANNELS] = {Curve::identity(), Curve::identity(), Curve::identity(),
                                  Curve::identity(), Curve::identity()};
};

/// 混色器是不是单位阵（没有一项偏中性）。
inline bool mixer_is_identity(const double m[3][3]) {
  for (int i = 0; i < 3; ++i) {
    for (int j = 0; j < 3; ++j) {
      const double want = (i == j) ? 1.0 : 0.0;
      if (m[i][j] != want) return false;
    }
  }
  return true;
}

/// 有没有任何一项偏离中性——没有就整层跳过，省掉一遍全图遍历。
inline bool grade_is_neutral(const Grade& g) {
  if (!g.enabled) return true;
  if (g.temperature != 0.0 || g.tint != 0.0 || g.exposure != 0.0 || g.contrast != 0.0 ||
      g.brightness != 0.0 || g.saturation != 0.0 || g.highlights != 0.0 || g.shadows != 0.0 ||
      g.black_point != 0.0 || g.white_point != 0.0 || g.vignette_amount != 0.0 ||
      g.vibrance != 0.0) {
    return false;
  }
  for (int i = 0; i < HSL_BANDS; ++i) {
    if (g.hsl[i].hue != 0.0 || g.hsl[i].saturation != 0.0 || g.hsl[i].luminance != 0.0) {
      return false;
    }
  }
  if (!mixer_is_identity(g.mixer)) return false;
  for (int i = 0; i < CURVE_CHANNELS; ++i) {
    if (!curve_is_identity(g.curves[i])) return false;
  }
  const ColorZone z[4] = {g.cb_master, g.cb_shadows, g.cb_midtones, g.cb_highlights};
  for (int i = 0; i < 4; ++i) {
    if (z[i].saturation != 0.0 || z[i].luminance != 0.0) return false;
  }
  return true;
}


// ---------------------------------------------------------------- 数学

inline double luma709(double r, double g, double b) {
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// 把线性位置映射到以中灰为 0.5 的"位置"上（原版 `tonePosition`）。
inline double tone_position(double l, double mid_grey) {
  double m = clamp01(mid_grey);
  if (m <= 0.0 || m >= 1.0) m = 0.5;
  return l <= m ? (0.5 * l) / m : 0.5 + (0.5 * (l - m)) / (1.0 - m);
}

inline double smoothstep01(double e0, double e1, double x) {
  const double t = clamp01((x - e0) / (e1 - e0));
  return t * t * (3.0 - 2.0 * t);
}

/// 色相 + 饱和 → 三通道偏移量（原版 `zoneOffset`）。
inline void zone_offset(const ColorZone& z, double out[3]) {
  const double kPi = 3.14159265358979323846;
  const double h = z.hue * kPi / 180.0;
  const double s = z.saturation * 0.25;
  out[0] = std::cos(h) * s;
  out[1] = std::cos(h - 2.0 * kPi / 3.0) * s;
  out[2] = std::cos(h + 2.0 * kPi / 3.0) * s;
}

/// 逐帧统一量：把 Grade 里 -100…100 的界面值折算成数学量。
struct GradeUniforms {
  double wb[3];
  double exposure_gain;
  double contrast;
  double brightness;
  double saturation;
  double highlights;
  double shadows;
  double black_point;
  double white_point;
  double vib;                 ///< -1…1
  double hsl_hue[HSL_BANDS];  ///< -1…1（乘 30° 就是角度）
  double hsl_sat[HSL_BANDS];  ///< -1…1
  double hsl_lum[HSL_BANDS];  ///< -1…1
  double mixer[3][3];
  double cb[4][3];
  double cb_lum[4];
  double vignette_amount;
  double vignette_midpoint;
  double mid_grey;
  bool curves_active;
  bool hsl_active;
  bool mixer_active;
};

inline void grade_uniforms(const Grade& a, double mid_grey, GradeUniforms& u) {
  const double t = a.temperature / 100.0;
  const double g = a.tint / 100.0;
  u.wb[0] = 1.0 + 0.18 * t;
  u.wb[1] = 1.0 - 0.12 * g;
  u.wb[2] = 1.0 - 0.18 * t;
  u.exposure_gain = std::pow(2.0, a.exposure);
  u.contrast = a.contrast / 100.0;
  u.brightness = a.brightness / 100.0;
  u.saturation = 1.0 + a.saturation / 100.0;
  u.highlights = a.highlights / 100.0;
  u.shadows = a.shadows / 100.0;
  u.black_point = a.black_point / 100.0;
  u.white_point = a.white_point / 100.0;
  u.vib = a.vibrance / 100.0;
  u.hsl_active = false;
  for (int i = 0; i < HSL_BANDS; ++i) {
    u.hsl_hue[i] = a.hsl[i].hue / 100.0;
    u.hsl_sat[i] = a.hsl[i].saturation / 100.0;
    u.hsl_lum[i] = a.hsl[i].luminance / 100.0;
    if (a.hsl[i].hue != 0.0 || a.hsl[i].saturation != 0.0 || a.hsl[i].luminance != 0.0) {
      u.hsl_active = true;
    }
  }
  for (int i = 0; i < 3; ++i) {
    for (int j = 0; j < 3; ++j) {
      u.mixer[i][j] = a.mixer[i][j];
    }
  }
  u.mixer_active = !mixer_is_identity(a.mixer);
  zone_offset(a.cb_master, u.cb[0]);
  zone_offset(a.cb_shadows, u.cb[1]);
  zone_offset(a.cb_midtones, u.cb[2]);
  zone_offset(a.cb_highlights, u.cb[3]);
  u.cb_lum[0] = a.cb_master.luminance * 0.25;
  u.cb_lum[1] = a.cb_shadows.luminance * 0.25;
  u.cb_lum[2] = a.cb_midtones.luminance * 0.25;
  u.cb_lum[3] = a.cb_highlights.luminance * 0.25;
  u.vignette_amount = a.vignette_amount / 100.0;

  u.vignette_midpoint = a.vignette_midpoint / 100.0;
  u.mid_grey = mid_grey;
  u.curves_active = false;
  for (int i = 0; i < CURVE_CHANNELS; ++i) {
    if (!curve_is_identity(a.curves[i])) {
      u.curves_active = true;
      break;
    }
  }
}

/// 原版 `layer2Tone` —— 步骤 1–6 + 饱和度 + 色彩平衡。输入输出都是 0…1。
inline void layer2_tone(double& r, double& g, double& b, const GradeUniforms& u) {
  r *= u.wb[0];
  g *= u.wb[1];
  b *= u.wb[2];

  if (u.exposure_gain != 1.0) {
    r = std::pow(std::pow(r > 0.0 ? r : 0.0, 2.2) * u.exposure_gain, 1.0 / 2.2);
    g = std::pow(std::pow(g > 0.0 ? g : 0.0, 2.2) * u.exposure_gain, 1.0 / 2.2);
    b = std::pow(std::pow(b > 0.0 ? b : 0.0, 2.2) * u.exposure_gain, 1.0 / 2.2);
  }
  if (u.contrast != 0.0) {
    const double k = 1.0 + u.contrast * 1.2;
    r = (r - u.mid_grey) * k + u.mid_grey;
    g = (g - u.mid_grey) * k + u.mid_grey;
    b = (b - u.mid_grey) * k + u.mid_grey;
  }
  if (u.brightness != 0.0) {
    const double e = 1.0 / (1.0 + u.brightness * 0.8);
    r = std::pow(r > 0.0 ? r : 0.0, e);
    g = std::pow(g > 0.0 ? g : 0.0, e);
    b = std::pow(b > 0.0 ? b : 0.0, e);
  }

  double l = tone_position(luma709(r, g, b), u.mid_grey);

  if (u.shadows != 0.0) {
    double w = 1.0 - l;
    w = w * w;
    r += u.shadows * 0.25 * w * (1.0 - r);
    g += u.shadows * 0.25 * w * (1.0 - g);
    b += u.shadows * 0.25 * w * (1.0 - b);
  }
  if (u.highlights != 0.0) {
    const double w = l * l;
    const double k = u.highlights * 0.25 * w;
    if (u.highlights > 0.0) {
      r += k * (1.0 - r);
      g += k * (1.0 - g);
      b += k * (1.0 - b);
    } else {
      r += k * r;
      g += k * g;
      b += k * b;
    }
  }

  double span = 1.0 - u.black_point - u.white_point;
  if (span < 0.05) span = 0.05;
  r = (r - u.black_point) / span;
  g = (g - u.black_point) / span;
  b = (b - u.black_point) / span;

  l = luma709(r, g, b);
  r = l + (r - l) * u.saturation;
  g = l + (g - l) * u.saturation;
  b = l + (b - l) * u.saturation;

  // 色彩平衡：按亮度分成阴影/中间调/高光三段加权
  const double ls = clamp01(tone_position(l, u.mid_grey));
  const double wS = (1.0 - ls) * (1.0 - ls);
  const double wH = ls * ls;
  double wM = 1.0 - wS - wH;
  if (wM < 0.0) wM = 0.0;
  const double lum = 1.0 + u.cb_lum[0] + u.cb_lum[1] * wS + u.cb_lum[2] * wM + u.cb_lum[3] * wH;
  double off[3];
  for (int i = 0; i < 3; ++i) {
    off[i] = u.cb[0][i] + u.cb[1][i] * wS + u.cb[2][i] * wM + u.cb[3][i] * wH;
  }
  r = (r + off[0]) * lum;
  g = (g + off[1]) * lum;
  b = (b + off[2]) * lum;
}

// ------------------------------------------------- 鲜艳度 / 8 段 HSL / 通道混色

inline double fmax3(double a, double b, double c) {
  return a > b ? (a > c ? a : c) : (b > c ? b : c);
}
inline double fmin3(double a, double b, double c) {
  return a < b ? (a < c ? a : c) : (b < c ? b : c);
}

/**
 * 鲜艳度：按像素当前饱和度加权。
 *
 * 已经是浓色的地方 (1-s)² 接近 0，几乎不动；灰扑扑的地方推得最狠。
 * 这就是和「饱和度」的区别 —— 后者整幅一起推，推多了皮肤先烂。
 */
inline void apply_vibrance(double& r, double& g, double& b, double vib) {
  const double mx = fmax3(r, g, b);
  const double mn = fmin3(r, g, b);
  const double s = mx > 1e-6 ? (mx - mn) / mx : 0.0;
  const double w = (1.0 - s) * (1.0 - s);
  const double k = 1.0 + vib * w * 1.2;
  if (k == 1.0) return;
  const double l = luma709(r, g, b);
  r = l + (r - l) * k;
  g = l + (g - l) * k;
  b = l + (b - l) * k;
}

/**
 * 色相 `h` 落在哪两段之间、混合比多少。
 *
 * 8 段首尾是循环的：最后一段从 320° 一直铺到 360°（也就是 0° 的红），
 * 所以调到"品红"和"红"交界处不会突然断开。
 */
inline void hsl_band_weight(double h, int& i0, int& i1, double& t) {
  const double* c = hsl_centers();
  for (int i = 0; i < HSL_BANDS; ++i) {
    const double a = c[i];
    const double b = (i == HSL_BANDS - 1) ? 360.0 : c[i + 1];
    if (h >= a && h < b) {
      i0 = i;
      i1 = (i + 1) % HSL_BANDS;
      t = (h - a) / (b - a);
      return;
    }
  }
  i0 = 0;
  i1 = 1;
  t = 0.0;
}

/// HSV → RGB，`h` 用度。
inline void hsv_to_rgb(double h, double s, double v, double& r, double& g, double& b) {
  const double c = v * s;
  const double hp = h / 60.0;
  // 这里不用 std::fmod：hp 一定落在 [0,6)，减两下比调库快得多，
  // 而这段代码在 1200 万像素上是逐像素跑的。
  double m2 = hp;
  while (m2 >= 2.0) m2 -= 2.0;
  const double x = c * (1.0 - std::fabs(m2 - 1.0));
  double rr = 0.0;
  double gg = 0.0;
  double bb = 0.0;
  const int seg = static_cast<int>(hp) % 6;
  if (seg == 0) {
    rr = c;
    gg = x;
  } else if (seg == 1) {
    rr = x;
    gg = c;
  } else if (seg == 2) {
    gg = c;
    bb = x;
  } else if (seg == 3) {
    gg = x;
    bb = c;
  } else if (seg == 4) {
    rr = x;
    bb = c;
  } else {
    rr = c;
    bb = x;
  }
  const double m = v - c;
  r = rr + m;
  g = gg + m;
  b = bb + m;
}

/**
 * 8 段 HSL：按色相找段、和相邻两段线性混合后改色相/饱和/明度。
 *
 * 灰阶（d≈0）没有色相可言，直接跳过 —— 否则纯黑纯白会被染上颜色。
 */
inline void apply_hsl(double& r, double& g, double& b, const GradeUniforms& u) {
  const double mx = fmax3(r, g, b);
  const double mn = fmin3(r, g, b);
  const double d = mx - mn;
  if (d <= 1e-9) return;
  double h;
  if (mx == r) {
    h = 60.0 * (g - b) / d;
  } else if (mx == g) {
    h = 60.0 * ((b - r) / d + 2.0);
  } else {
    h = 60.0 * ((r - g) / d + 4.0);
  }
  if (h < 0.0) h += 360.0;
  if (h >= 360.0) h -= 360.0;
  const double s = d / mx;

  int i0 = 0;
  int i1 = 1;
  double t = 0.0;
  hsl_band_weight(h, i0, i1, t);
  const double dh = u.hsl_hue[i0] * (1.0 - t) + u.hsl_hue[i1] * t;
  const double ds = u.hsl_sat[i0] * (1.0 - t) + u.hsl_sat[i1] * t;
  const double dl = u.hsl_lum[i0] * (1.0 - t) + u.hsl_lum[i1] * t;
  if (dh == 0.0 && ds == 0.0 && dl == 0.0) return;

  // 色相最多推 ±30°（到相邻段的中心），再多就变成换色而不是"偏一点"了
  double h2 = h + dh * 30.0;
  if (h2 < 0.0) h2 += 360.0;
  if (h2 >= 360.0) h2 -= 360.0;
  const double s2 = clamp01(s * (1.0 + ds));
  const double v2 = clamp01(mx * (1.0 + dl * 0.6));
  hsv_to_rgb(h2, s2, v2, r, g, b);
}

/// 通道混色：输出三通道各由输入 R/G/B 线性混合。
inline void apply_mixer(double& r, double& g, double& b, const double m[3][3]) {
  const double nr = m[0][0] * r + m[0][1] * g + m[0][2] * b;
  const double ng = m[1][0] * r + m[1][1] * g + m[1][2] * b;
  const double nb = m[2][0] * r + m[2][1] * g + m[2][2] * b;
  r = nr;
  g = ng;
  b = nb;
}

/// 查表 + 线性插值（原版 `lookup`，对应着色器的线性采样器）。
inline double curve_lookup(const float* tables, double x, int row) {
  const double f = clamp01(x) * (CURVE_TABLE_SIZE - 1);
  int i = static_cast<int>(f);
  int j = i + 1;
  if (j > CURVE_TABLE_SIZE - 1) j = CURVE_TABLE_SIZE - 1;
  const double t = f - i;
  return tables[row * CURVE_TABLE_SIZE + i] * (1.0 - t) + tables[row * CURVE_TABLE_SIZE + j] * t;
}

/// 整条 Layer 2（步骤 1–9）。`sx/sy` 是像素在**相纸**上的归一化位置（暗角用它）。
inline void layer2_pixel(double& r, double& g, double& b, const GradeUniforms& u,
                         const float* tables, double sx, double sy) {
  layer2_tone(r, g, b, u);

  if (u.vib != 0.0) {
    apply_vibrance(r, g, b, u.vib);
  }
  if (u.hsl_active) {
    apply_hsl(r, g, b, u);
  }

  if (tables != nullptr) {
    r = clamp01(r);
    g = clamp01(g);
    b = clamp01(b);
    const double ly = luma709(r, g, b);
    const double ly2 = curve_lookup(tables, ly, 1);   // luma 曲线
    const double k = ly > 1e-4 ? ly2 / ly : 1.0;
    r = clamp01(r * k);
    g = clamp01(g * k);
    b = clamp01(b * k);
    r = curve_lookup(tables, r, 0);   // rgb
    g = curve_lookup(tables, g, 0);
    b = curve_lookup(tables, b, 0);
    r = curve_lookup(tables, r, 2);   // red
    g = curve_lookup(tables, g, 3);   // green
    b = curve_lookup(tables, b, 4);   // blue
  }

  // 通道混色放在曲线之后、暗角之前：它是"换通道"，应该在色调定稿后做，
  // 而暗角是画幅上的东西，必须最后压。
  if (u.mixer_active) {
    apply_mixer(r, g, b, u.mixer);
  }

  if (u.vignette_amount != 0.0) {
    const double dx = (sx - 0.5) * 2.0;
    const double dy = (sy - 0.5) * 2.0;
    const double d = std::sqrt(dx * dx + dy * dy);
    const double fall = smoothstep01(u.vignette_midpoint * 1.2, 1.5, d);
    const double k = 1.0 + u.vignette_amount * fall * 0.9;
    r *= k;
    g *= k;
    b *= k;
  }
  r = clamp01(r);
  g = clamp01(g);
  b = clamp01(b);
}

/**
 * 对整块 BGRA8 像素就地调色。
 *
 * BGRA 是 PixelMap 的缓冲区约定（见 test_render.cpp 里的说明），
 * 所以这里按下标 2/1/0 取 R/G/B。
 */
inline void apply_grade(uint8_t* bgra, uint32_t width, uint32_t height, const Grade& s) {
  if (bgra == nullptr || width == 0 || height == 0 || grade_is_neutral(s)) return;

  GradeUniforms u;
  grade_uniforms(s, 0.4614, u);   // sRGB 编码下的中灰

  float tables[CURVE_TABLE_SIZE * CURVE_CHANNELS];
  const float* tp = nullptr;
  if (u.curves_active) {
    build_curve_tables(s.curves, tables);
    tp = tables;
  }

  for (uint32_t y = 0; y < height; ++y) {
    const double sy = (static_cast<double>(y) + 0.5) / height;
    uint8_t* row = bgra + static_cast<size_t>(y) * width * 4;
    for (uint32_t x = 0; x < width; ++x) {
      const double sx = (static_cast<double>(x) + 0.5) / width;
      uint8_t* p = row + static_cast<size_t>(x) * 4;
      double r = p[2] / 255.0;
      double g = p[1] / 255.0;
      double b = p[0] / 255.0;
      layer2_pixel(r, g, b, u, tp, sx, sy);
      p[2] = static_cast<uint8_t>(r * 255.0 + 0.5);
      p[1] = static_cast<uint8_t>(g * 255.0 + 0.5);
      p[0] = static_cast<uint8_t>(b * 255.0 + 0.5);
    }
  }
}

// ---------------------------------------------------------------- 线格式

/**
 * `applyGrading(buffer, width, height, params)` 里 `params` 的数字布局。
 *
 * 曲线是变长的（2…8 个控制点），所以先用一段定长槽位：
 * 每个通道最多 8 个点，放不满的用 (0,0) 补。这样 NAPI 侧不用解析 JSON，
 * ArkTS 侧也不用拼字符串。
 *
 *   0        enabled            (0/1)
 *   1        temperature
 *   2        tint
 *   3        exposure
 *   4        contrast
 *   5        brightness
 *   6        saturation
 *   7        highlights
 *   8        shadows
 *   9        blackPoint
 *   10       whitePoint
 *   11..22   色彩平衡 4 区 × 3   (master, shadows, midtones, highlights)
 *   23       vignette.amount
 *   24       vignette.midpoint
 *   25..29   曲线点数 5 通道      (rgb, luma, red, green, blue)
 *   30..109  曲线控制点 5×8×2
 *   110      vibrance
 *   111..134 HSL 8 段 × 3       (hue, saturation, luminance)
 *   135..143 通道混色 3×3       (R←RGB, G←RGB, B←RGB)
 *
 * 新增的三项一律**追加在尾部**，不改前面任何槽位 —— 前面那 110 个位置
 * 已经是既定的线格式，动一个就要同时改 ArkTS 侧和已存的工程文件。
 */
constexpr int GW_ENABLED = 0;
constexpr int GW_TEMPERATURE = 1;
constexpr int GW_TINT = 2;
constexpr int GW_EXPOSURE = 3;
constexpr int GW_CONTRAST = 4;
constexpr int GW_BRIGHTNESS = 5;
constexpr int GW_SATURATION = 6;
constexpr int GW_HIGHLIGHTS = 7;
constexpr int GW_SHADOWS = 8;
constexpr int GW_BLACK_POINT = 9;
constexpr int GW_WHITE_POINT = 10;
constexpr int GW_COLOR_ZONES = 11;
constexpr int GW_VIGNETTE_AMOUNT = 23;
constexpr int GW_VIGNETTE_MIDPOINT = 24;
constexpr int GW_CURVE_COUNTS = 25;
constexpr int GW_CURVE_POINTS = 30;
constexpr int GW_MAX_POINTS = 8;
constexpr int GW_VIBRANCE = 110;
constexpr int GW_HSL = 111;
constexpr int GW_MIXER = 135;
constexpr int GW_LENGTH = 144;

/// 从扁平数组读出一份 Grade。越界的槽位保留默认值。
inline Grade grade_from_wire(const double* v, int count) {
  Grade g;
  auto at = [&](int i, double dflt) { return (i < count) ? v[i] : dflt; };
  g.enabled = at(GW_ENABLED, 1.0) != 0.0;
  g.temperature = at(GW_TEMPERATURE, 0.0);
  g.tint = at(GW_TINT, 0.0);
  g.exposure = at(GW_EXPOSURE, 0.0);
  g.contrast = at(GW_CONTRAST, 0.0);
  g.brightness = at(GW_BRIGHTNESS, 0.0);
  g.saturation = at(GW_SATURATION, 0.0);
  g.highlights = at(GW_HIGHLIGHTS, 0.0);
  g.shadows = at(GW_SHADOWS, 0.0);
  g.black_point = at(GW_BLACK_POINT, 0.0);
  g.white_point = at(GW_WHITE_POINT, 0.0);
  ColorZone* zones[4] = {&g.cb_master, &g.cb_shadows, &g.cb_midtones, &g.cb_highlights};
  for (int z = 0; z < 4; ++z) {
    zones[z]->hue = at(GW_COLOR_ZONES + z * 3 + 0, 0.0);
    zones[z]->saturation = at(GW_COLOR_ZONES + z * 3 + 1, 0.0);
    zones[z]->luminance = at(GW_COLOR_ZONES + z * 3 + 2, 0.0);
  }
  g.vignette_amount = at(GW_VIGNETTE_AMOUNT, 0.0);
  g.vignette_midpoint = at(GW_VIGNETTE_MIDPOINT, 50.0);
  g.vibrance = at(GW_VIBRANCE, 0.0);
  for (int i = 0; i < HSL_BANDS; ++i) {
    g.hsl[i].hue = at(GW_HSL + i * 3 + 0, 0.0);
    g.hsl[i].saturation = at(GW_HSL + i * 3 + 1, 0.0);
    g.hsl[i].luminance = at(GW_HSL + i * 3 + 2, 0.0);
  }
  // 混色器默认必须读成单位阵：老工程文件没有这 9 个槽位，
  // 读成 0 的话整张图会变成全黑。
  for (int i = 0; i < 3; ++i) {
    for (int j = 0; j < 3; ++j) {
      g.mixer[i][j] = at(GW_MIXER + i * 3 + j, (i == j) ? 1.0 : 0.0);
    }
  }
  for (int ch = 0; ch < CURVE_CHANNELS; ++ch) {
    int n = static_cast<int>(at(GW_CURVE_COUNTS + ch, 0.0));
    if (n < 2) { g.curves[ch] = Curve::identity(); continue; }
    if (n > GW_MAX_POINTS) n = GW_MAX_POINTS;
    Curve c;
    for (int i = 0; i < n; ++i) {
      const int base = GW_CURVE_POINTS + (ch * GW_MAX_POINTS + i) * 2;
      CurvePoint p;
      p.x = clamp01(at(base, 0.0));
      p.y = clamp01(at(base + 1, 0.0));
      c.points.push_back(p);
    }
    g.curves[ch] = c;
  }
  return g;
}


/**
 * 把一块 BGRA8 图像按面积平均缩到指定长边，返回新缓冲。
 *
 * 胶片条的缩略图要显示"显影后的样子"，但不能为每张照片留一份全尺寸帧
 * （900×675 就是 2.4 MB）。所以每次渲染完顺手缩一张 180 px 的存着。
 * 面积平均而不是抽点：胶片颗粒很细，抽点会让缩略图出现摩尔纹。
 */
inline std::vector<uint8_t> downscale_bgra(const uint8_t* src, uint32_t width, uint32_t height,
                                           uint32_t target_long_edge) {
  std::vector<uint8_t> out;
  if (src == nullptr || width == 0 || height == 0 || target_long_edge == 0) return out;
  const uint32_t long_edge = width > height ? width : height;
  if (long_edge <= target_long_edge) {
    out.assign(src, src + static_cast<size_t>(width) * height * 4);
    return out;
  }
  const double s = static_cast<double>(target_long_edge) / long_edge;
  const uint32_t ow = (width < height) ? static_cast<uint32_t>(width * s + 0.5) : target_long_edge;
  const uint32_t oh = (width < height) ? target_long_edge : static_cast<uint32_t>(height * s + 0.5);
  const uint32_t tw = ow > 0 ? ow : 1;
  const uint32_t th = oh > 0 ? oh : 1;
  out.assign(static_cast<size_t>(tw) * th * 4, 0);
  const double sx = static_cast<double>(width) / tw;
  const double sy = static_cast<double>(height) / th;
  for (uint32_t y = 0; y < th; ++y) {
    const uint32_t y0 = static_cast<uint32_t>(y * sy);
    const uint32_t y1 = static_cast<uint32_t>((y + 1) * sy);
    for (uint32_t x = 0; x < tw; ++x) {
      const uint32_t x0 = static_cast<uint32_t>(x * sx);
      const uint32_t x1 = static_cast<uint32_t>((x + 1) * sx);
      uint32_t acc[4] = {0, 0, 0, 0};
      uint32_t n = 0;
      for (uint32_t yy = y0; yy < (y1 > y0 ? y1 : y0 + 1) && yy < height; ++yy) {
        const uint8_t* row = src + (static_cast<size_t>(yy) * width) * 4;
        for (uint32_t xx = x0; xx < (x1 > x0 ? x1 : x0 + 1) && xx < width; ++xx) {
          for (int c = 0; c < 4; ++c) acc[c] += row[xx * 4 + c];
          ++n;
        }
      }
      if (n == 0) n = 1;
      for (int c = 0; c < 4; ++c) {
        out[(static_cast<size_t>(y) * tw + x) * 4 + c] = static_cast<uint8_t>(acc[c] / n);
      }
    }
  }
  return out;
}

}  // namespace spkohos

#endif  // SPK_OHOS_GRADING_H
