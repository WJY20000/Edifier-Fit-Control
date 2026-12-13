#version 460 core

// 底部胶囊的「真透镜」内容层（透明底图标折射 + 放大 + 5 点光谱色散 + 棱镜焦散边）。
//
// 对齐 FlClash（prism_ui/lib/navigation_dock.dart 的 LensContent）：
//   * 纹理是「胶囊自己那排图标」的透明底截图（去掉了以前的白/黑底 ColoredBox），
//     所以只有文字/图标和边缘棱镜反光有不透明度，透镜正中保持通透，
//     底下那层 _DockGlassLens 折出来的页面内容可以直接透过来；
//   * 围绕透镜中心放大（uMagnify），外圈按圆弧斜面（uBend / uBevel）向内弯折；
//   * 5 点光谱采样沿法线/切向分离 R/G/B，在透明边界用「最大覆盖」合成，
//     边缘不会产生黑边；
//   * 边缘再叠加一层定向镜面高光与波长分离焦散，滑过图标时呈水晶水滴质感。

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;        // 透镜尺寸（dp）
uniform vec2 uTexSize;     // 纹理尺寸（px）
uniform vec2 uSource;      // 透镜左上角在纹理坐标系里的位置（dp）
uniform float uScale;      // dp → 纹理 px 的倍率

uniform float uMagnify;    // 中心放大倍率（>1 放大）
uniform float uBend;       // 边缘弯折强度（dp）
uniform float uBevel;      // 斜面宽度（dp）
uniform float uDispersion; // 光谱色散宽度（dp）
uniform float uRadius;     // 透镜圆角（dp）

uniform vec4 uTint;        // 极淡的水晶底色（直通 alpha：rgb + a）
uniform float uBrightness; // 提亮
uniform float uRim;        // 边缘镜面强度
uniform float uDark;       // 底部厚度暗边
uniform float uCaustic;    // 边缘波长分离焦散强度
uniform float uDpr;        // 设备像素比（用于 1px 抗锯齿）

uniform sampler2D uTexture;

out vec4 fragColor;

const float kLine = 0.67;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec2 roundBoxNormal(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  vec2 n = (q.x > 0.0 && q.y > 0.0)
      ? normalize(q)
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  return n * vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
}

/// 按透镜局部 dp 坐标采样（纹理为预乘 alpha），越界处返回全透明避免拉边。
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
  vec2 normal = roundBoxNormal(c, halfSize, radius);

  // —— 1. 中心放大 + 圆弧斜面内折 ——
  float bevel = max(min(uBevel, halfMinor * 0.9), 1e-3);
  float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);
  float depth = min(uBend, halfMinor) * (1.0 - sqrt(max(0.0, 1.0 - rise * rise)));
  vec2 zoomed = halfSize + c / max(uMagnify, 0.05);
  vec2 at = zoomed - normal * depth;

  // —— 2. 5 点光谱色散 ——
  vec4 base = tapDp(at);
  vec3 spectral = base.rgb;
  float avgA = base.a;

  float reach = max(bevel, 12.0);
  if (uDispersion > 0.01 && inset < reach + 2.0) {
    float fall = (0.6 + 0.4 * abs(normal.y) * max(1.0 - inset / 7.0, 0.0))
        * (1.0 - smoothstep(5.5, reach, inset));
    float amount = uDispersion * 0.5 * (0.28 + 0.72 * fall + 0.25 * rise * rise);
    if (amount > 0.04) {
      vec2 dir = normalize(mix(normal, normal.yx, 0.45) + vec2(1e-5));
      vec4 s0 = tapDp(at + dir * amount);
      vec4 s1 = tapDp(at + dir * amount * 0.5);
      vec4 s3 = tapDp(at - dir * amount * 0.5);
      vec4 s4 = tapDp(at - dir * amount);
      spectral = vec3(
        (s0.r + 0.5 * s1.r) / 1.5,
        (0.5 * s1.g + base.g + 0.5 * s3.g) / 2.0,
        (0.5 * s3.b + s4.b) / 1.5
      );
      float ra = (s0.a + 0.5 * s1.a) / 1.5;
      float ga = (0.5 * s1.a + base.a + 0.5 * s3.a) / 2.0;
      float ba = (0.5 * s3.a + s4.a) / 1.5;
      avgA = (ra + ga + ba) / 3.0;
    }
  }

  vec3 boosted = spectral * uBrightness;
  float fgA = clamp(max(avgA, max(boosted.r, max(boosted.g, boosted.b))), 0.0, 1.0);
  vec3 fg = min(boosted, vec3(fgA));

  // —— 3. 叠在极淡的水晶透镜底色上（预乘 alpha） ——
  float ta = clamp(uTint.a, 0.0, 1.0);
  vec3 outRgb = fg + (uTint.rgb * ta) * (1.0 - fgA);
  float outA = fgA + ta * (1.0 - fgA);

  // —— 4. 定向镜面高光 + 波长分离焦散反光 ——
  vec2 light = normalize(vec2(-0.55, -0.83));
  float facing = max(dot(normal, light), 0.0);
  float facingBack = max(dot(normal, -light), 0.0);
  float sharp = 1.0 - smoothstep(0.0, 1.6, max(inset - kLine, 0.0));
  float soft = exp(-inset / max(bevel * 0.36, 1.0));
  float shine = uRim * (
      pow(facing, 1.6) * (sharp * 0.90 + soft * 0.36) +
      pow(facingBack, 2.2) * (sharp * 0.40 + soft * 0.14) +
      0.22 * sharp * normal.y * normal.y);
  shine = clamp(shine, 0.0, 1.0);

  vec3 causticRgb = vec3(0.0);
  if (uCaustic > 0.001 && inset < bevel + 4.0) {
    float edgeMask = smoothstep(0.0, 1.0, inset) * exp(-inset / max(bevel * 0.28, 1.2));
    float angle = atan(normal.y, normal.x);
    float dirFocus = 0.35 + 0.65 * pow(max(facing, facingBack * 0.8), 1.35);
    vec3 phase = 0.5 + 0.5 * cos(angle * 2.0 + vec3(0.0, 2.094, 4.189));
    vec3 rimSplit = vec3(
      exp(-max(inset - 0.65, 0.0) / 1.5),
      exp(-inset / 1.5),
      exp(-max(inset - 0.30, 0.0) / 1.8)
    );
    causticRgb = clamp(
      uCaustic * edgeMask * dirFocus * (0.60 * phase + 0.40 * rimSplit),
      0.0,
      1.0
    );
  }

  vec3 glint = clamp(vec3(shine) + causticRgb, 0.0, 1.0);
  float glintA = max(glint.r, max(glint.g, glint.b));
  outRgb += glint * (1.0 - outRgb);
  outA = outA + glintA * (1.0 - outA);

  // —— 5. 底部厚度暗边（克制，避免遮暗图标） ——
  float low = clamp((p.y / max(uSize.y, 1.0) - 0.65) / 0.35, 0.0, 1.0);
  outRgb *= 1.0 - uDark * low * 0.45;

  // —— 6. 平滑抗锯齿（预乘输出） ——
  float aa = clamp(-sd * max(uDpr, 1.0) + 0.5, 0.0, 1.0);
  outA = clamp(outA, 0.0, 1.0);
  outRgb = clamp(min(outRgb, vec3(outA)), 0.0, 1.0);
  fragColor = vec4(outRgb, outA) * aa;
}
