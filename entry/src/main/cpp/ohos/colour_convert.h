#ifndef SPK_OHOS_COLOUR_CONVERT_H
#define SPK_OHOS_COLOUR_CONVERT_H

/**
 * 引擎的输入/输出色彩契约。
 *
 * 输入：**线性 ProPhoto RGB，float32**（`io.input_color_space` 默认值）。
 * 输出：引擎按 `io.output_color_space` 编码后给出 16 位整数。
 *
 * 鸿蒙给的每一张照片都是 sRGB 编码的 8 位整数，中间差着三步：
 *   sRGB 传递函数解码 -> XYZ(D65) -> Bradford 到 D50 -> ProPhoto 线性
 * 这三步必须与引擎自己的色彩空间定义一致，否则整体偏色。矩阵用
 * IEC 61966-2-1 / ROMM RGB 的标准值，与引擎 `core/colour.cpp` 的同名空间一致。
 */

#include <cmath>

namespace spkohos {

/// sRGB 编码值 [0,1] -> 线性值。
inline double srgb_decode(double v) {
  return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
}

/// 线性值 -> sRGB 编码值。
inline double srgb_encode(double v) {
  if (v <= 0.0) return 0.0;
  return v <= 0.0031308 ? v * 12.92 : 1.055 * std::pow(v, 1.0 / 2.4) - 0.055;
}

/// sRGB（编码）-> 线性 ProPhoto RGB。
inline void srgb_to_linear_prophoto(const double srgb[3], float out[3]) {
  const double r = srgb_decode(srgb[0]);
  const double g = srgb_decode(srgb[1]);
  const double b = srgb_decode(srgb[2]);

  // sRGB 线性 -> XYZ (D65)
  const double X = 0.4124564 * r + 0.3575761 * g + 0.1804375 * b;
  const double Y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b;
  const double Z = 0.0193339 * r + 0.1191920 * g + 0.9503041 * b;

  // Bradford D65 -> D50
  const double Xd = 1.0478112 * X + 0.0228866 * Y - 0.0501270 * Z;
  const double Yd = 0.0295424 * X + 0.9904844 * Y - 0.0170491 * Z;
  const double Zd = -0.0092345 * X + 0.0150436 * Y + 0.7521316 * Z;

  // XYZ (D50) -> 线性 ProPhoto
  out[0] = static_cast<float>(1.3459433 * Xd - 0.2556075 * Yd - 0.0511118 * Zd);
  out[1] = static_cast<float>(-0.5445989 * Xd + 1.5081673 * Yd + 0.0205351 * Zd);
  out[2] = static_cast<float>(0.0 * Xd + 0.0 * Yd + 1.2118128 * Zd);
}

/// 线性 ProPhoto RGB -> sRGB（编码）。用于把输入采样换算回可读的 sRGB 值。
inline void linear_prophoto_to_srgb(const float in[3], double out[3]) {
  const double R = in[0], G = in[1], B = in[2];

  // ProPhoto 线性 -> XYZ (D50)
  const double Xd = 0.7976749 * R + 0.1351917 * G + 0.0313534 * B;
  const double Yd = 0.2880402 * R + 0.7118741 * G + 0.0000857 * B;
  const double Zd = 0.0 * R + 0.0 * G + 0.8252100 * B;

  // Bradford D50 -> D65
  const double X = 0.9555766 * Xd - 0.0230393 * Yd + 0.0631636 * Zd;
  const double Y = -0.0282895 * Xd + 1.0099416 * Yd + 0.0210077 * Zd;
  const double Z = 0.0122982 * Xd - 0.0204830 * Yd + 1.3299098 * Zd;

  // XYZ (D65) -> sRGB 线性
  const double r = 3.2404542 * X - 1.5371385 * Y - 0.4985314 * Z;
  const double g = -0.9692660 * X + 1.8760108 * Y + 0.0415560 * Z;
  const double b = 0.0556434 * X - 0.2040259 * Y + 1.0572252 * Z;

  out[0] = srgb_encode(r);
  out[1] = srgb_encode(g);
  out[2] = srgb_encode(b);
}

}  // namespace spkohos

#endif  // SPK_OHOS_COLOUR_CONVERT_H
