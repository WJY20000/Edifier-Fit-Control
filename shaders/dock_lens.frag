#version 460 core

// Liquid Glass 26 底部胶囊浮动透镜着色器 —— 参考 AuraPlayer LiquidBottomTabs。
//
// 职责：
//   * 采样胶囊的高亮图标层（透明底），围绕透镜中心随按压/拖拽平滑放大（uMagnify）；
//   * 边缘使用 Liquid Glass 26 1.5x 扩展法线 + circleMap 光学折射（uBend / uBevel）；
//   * 按光学角部公式 (c.x * c.y) / (halfSize.x * halfSize.y) 施加克制的真实棱镜色散，
//     去掉廉价的整圈假彩虹焦散；
//   * 叠加干净的 45° 双瓣镜面高光与柔和的晶透底色。

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;        // 透镜尺寸（dp）
uniform vec2 uTexSize;     // 纹理尺寸（px）
uniform vec2 uSource;      // 透镜左上角在纹理坐标系里的位置（dp）
uniform float uScale;      // dp -> 纹理 px 倍率

uniform float uMagnify;    // 中心放大倍率（>= 1.0）
uniform float uBend;       // 边缘折射深度（dp）
uniform float uBevel;      // 斜面宽度（dp）
uniform float uDispersion; // 色散强度（0..1）
uniform float uRadius;     // 透镜圆角（dp）

uniform vec4 uTint;        // 透镜表面底色（直通 alpha：rgb + a）
uniform float uBrightness; // 图标提亮
uniform float uRim;        // 45° 双瓣镜面高光强度
uniform float uDpr;        // 设备像素比（抗锯齿）

uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - (b - vec2(r));
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec2 gradSdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - (b - vec2(r));
  vec2 s = vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
  if (q.x >= 0.0 || q.y >= 0.0) {
    return s * normalize(max(q, vec2(0.0)) + vec2(1e-5));
  }
  float gx = step(q.y, q.x);
  return s * vec2(gx, 1.0 - gx);
}

float circleMap(float x) {
  return 1.0 - sqrt(max(0.0, 1.0 - x * x));
}

/// 按透镜局部 dp 坐标采样（纹理为预乘 alpha），越界返回全透明避免边缘拉伸。
vec4 tapDp(vec2 localDp) {
  vec2 safeSize = max(uTexSize, vec2(1.0));
  vec2 px = (uSource + localDp) * uScale;
  if (any(lessThan(px, vec2(0.5))) || any(greaterThan(px, safeSize - 0.5))) {
    return vec4(0.0);
  }
  return texture(uTexture, px / safeSize);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 halfSize = uSize * 0.5;
  float halfMinor = max(min(halfSize.x, halfSize.y), 1e-3);
  vec2 c = p - halfSize;

  float radius = min(uRadius, halfMinor);
  float sd = sdRoundBox(c, halfSize, radius);
  float inset = max(-sd, 0.0);
  float gradRadius = min(radius * 1.5, halfMinor);
  vec2 grad = gradSdRoundBox(c, halfSize, gradRadius);

  // —— 1. 中心放大 + circleMap 光学斜面折射 ——
  float bevel = max(min(uBevel, halfMinor), 1e-3);
  float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);
  float depth = uBend > 0.01 ? min(uBend, halfMinor) * circleMap(rise) : 0.0;
  vec2 zoomed = halfSize + c / max(uMagnify, 0.05);
  vec2 shift = -grad * depth;
  vec2 at = zoomed + shift;

  // —— 2. 光学角部色散（仅在抬起折射且处于弯曲弧面时出现） ——
  vec4 base = tapDp(at);
  vec3 spectral = base.rgb;
  float avgA = base.a;

  if (uDispersion > 0.01 && depth > 0.15 && inset < bevel) {
    float cornerField = (c.x * c.y) / max(halfSize.x * halfSize.y, 1.0);
    vec2 disp = shift * (uDispersion * (0.20 * sign(cornerField + 1e-5) * rise + 0.80 * cornerField)) * 0.45;
    if (dot(disp, disp) > 0.04) {
      vec4 sR = tapDp(at + disp);
      vec4 sY = tapDp(at + disp * 0.45);
      vec4 sC = tapDp(at - disp * 0.45);
      vec4 sB = tapDp(at - disp);
      spectral = vec3(
        sR.r * 0.45 + sY.r * 0.35 + base.r * 0.20,
        sY.g * 0.22 + base.g * 0.56 + sC.g * 0.22,
        base.b * 0.20 + sC.b * 0.35 + sB.b * 0.45
      );
      float ra = sR.a * 0.45 + sY.a * 0.35 + base.a * 0.20;
      float ga = sY.a * 0.22 + base.a * 0.56 + sC.a * 0.22;
      float ba = base.a * 0.20 + sC.a * 0.35 + sB.a * 0.45;
      avgA = max(base.a, (ra + ga + ba) / 3.0);
    }
  }

  vec3 boosted = spectral * uBrightness;
  float fgA = clamp(max(avgA, max(boosted.r, max(boosted.g, boosted.b))), 0.0, 1.0);
  vec3 fg = min(boosted, vec3(fgA));

  // —— 3. 叠在干净的透镜底色上（预乘 alpha） ——
  float ta = clamp(uTint.a, 0.0, 1.0);
  vec3 outRgb = fg + (uTint.rgb * ta) * (1.0 - fgA);
  float outA = fgA + ta * (1.0 - fgA);

  // —— 4. 45° 双瓣定向镜面边（Liquid Glass 26 Highlight.Default） ——
  if (uRim > 0.001) {
    vec2 lightDir = normalize(vec2(-0.7071, -0.7071));
    float dLight = dot(grad, lightDir);
    float lobe = pow(abs(dLight), 1.35) * (dLight >= 0.0 ? 1.0 : 0.65);
    float strokeCore = 1.0 - smoothstep(0.0, 1.15, inset);
    float strokeBloom = exp(-inset / 2.2) * 0.20;
    float shine = clamp(uRim * (lobe * (strokeCore * 0.92 + strokeBloom) + 0.12 * strokeCore), 0.0, 1.0);
    outRgb += vec3(shine) * (1.0 - outRgb);
    outA = outA + shine * (1.0 - outA);
  }

  // —— 5. 平滑抗锯齿（预乘输出） ——
  float aa = clamp(-sd * max(uDpr, 1.0) + 0.5, 0.0, 1.0);
  outA = clamp(outA, 0.0, 1.0);
  outRgb = clamp(min(outRgb, vec3(outA)), 0.0, 1.0);
  fragColor = vec4(outRgb, outA) * aa;
}
