#version 460 core

// 液态玻璃面板（Liquid Glass）—— 由 `Paint.shader` 驱动，采样**我们自己截下来的**背景纹理。
//
// 对齐 FlClash（prism_ui/shaders/liquid_glass.frag）：
//   * 玻璃不是「半透明色块 + 模糊」，而是一块**有厚度的透镜**：
//     - uRefraction >= 0：凹面斜面把背后画面往里折（圆弧剖面，边缘陡、中央平）；
//     - uRefraction < 0：凸起透镜沿法线向外扩，适合底部浮动胶囊的指示透镜；
//   * 色散（chromatic dispersion）：5 个光谱采样点沿法线/切向合成连续 R/G/B 彩虹边，
//     边缘再叠加一层波长分离的焦散高光（uCaustic）；
//   * 自适应对比染色（uContrast）+ 鲜艳度（uSaturation）+ 端面压暗（uEndShade）；
//   * 定向镜面高光 + 0.67 dp 轮廓暗线 + 双纹理（内容叠背景）合成。

#include <flutter/runtime_effect.glsl>

precision highp float;

// 面板尺寸（dp）
uniform vec2 uSize;

// 主纹理：像素尺寸、面板在纹理坐标系里的原点（dp）、设备像素比
uniform vec2 uTexSize;
uniform vec2 uOrigin;
uniform float uDpr;

// 背景纹理（垫在主纹理透明处下面）：像素尺寸、原点（dp）、设备像素比、是否启用
uniform vec2 uBackSize;
uniform vec2 uBackOrigin;
uniform float uBackDpr;
uniform float uHasBack;

// 四角圆角（左上、右上、右下、左下）+ 斜面宽度（dp）
uniform vec4 uCorners;
uniform float uBevel;

// 折射深度（dp，负值表示凸起透镜）、色散（dp）、磨砂半径（dp）
uniform float uRefraction;
uniform float uDispersion;
uniform float uFrost;

// 镜面强度、边缘暗线强度、饱和度、亮度
uniform float uRim;
uniform float uLine;
uniform float uSaturation;
uniform float uBrightness;

// 玻璃底色（直通 alpha：rgb + a）
uniform vec4 uTint;

// 光的方向（指向光源的单位向量，屏幕坐标，y 向下）+ 斜面内的柔光强度
uniform vec2 uLight;
uniform float uGlow;

// 端面压暗（圆形胶囊两端）、波长分离焦散高光强度、对比度自适应染色增厚
uniform float uEndShade;
uniform float uCaustic;
uniform float uContrast;
uniform float uScreenDpr;

uniform sampler2D uTexture;
uniform sampler2D uBack;

out vec4 fragColor;

const float kGolden = 2.39996323;
const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);
// 暗线宽度（dp），取自 FlClash 在 iOS 上量出来的 0.67。
const float kLine = 0.67;
// 色散沿边缘收拢的保持与衰减距离（dp）。
const float kPartHold = 7.0;
const float kPartReach = 14.0;
const float kEndShade = 3.0;

vec4 backTap(vec2 dp) {
  vec2 safeSize = max(uBackSize, vec2(1.0));
  vec2 px = (uBackOrigin + dp) * uBackDpr;
  return texture(uBack, clamp(px, vec2(0.5), safeSize - 0.5) / safeSize);
}

/// 取一个点：主纹理（预乘 alpha）叠在背景纹理之上。
vec4 tap(vec2 dp) {
  vec2 safeSize = max(uTexSize, vec2(1.0));
  vec2 px = (uOrigin + dp) * uDpr;
  vec4 front = texture(uTexture, clamp(px, vec2(0.5), safeSize - 0.5) / safeSize);
  if (uHasBack > 0.5 && front.a < 0.999) {
    front += backTap(dp) * (1.0 - front.a);
  }
  return front;
}

/// Vogel 圆盘上的近似高斯模糊（中心权重高、外圈衰减）。
/// SkSL 要求循环次数是常量，所以和 FlClash 一样用宏展开出两个版本。
#define FROST_DISC(taps)                                                       \
  if (radius < 0.05) return tap(dp);                                           \
  vec2 turn = vec2(cos(kGolden), sin(kGolden));                                \
  vec2 ray = vec2(1.0, 0.0);                                                   \
  vec4 sum = vec4(0.0);                                                        \
  float total = 0.0;                                                           \
  for (int i = 0; i < taps; i++) {                                             \
    float t = (float(i) + 0.5) / float(taps);                                  \
    float w = exp(-2.2 * t);                                                   \
    sum += tap(dp + ray * sqrt(t) * radius) * w;                               \
    total += w;                                                                \
    ray = vec2(ray.x * turn.x - ray.y * turn.y, ray.x * turn.y + ray.y * turn.x); \
  }                                                                            \
  return sum / total;

vec4 frosted(vec2 dp, float radius) {
  FROST_DISC(16)
}

/// 色散用的轻量版本：边缘那一圈本来就被拉伸过，8 个样本足够。
vec4 frostedLite(vec2 dp, float radius) {
  FROST_DISC(8)
}

float cornerOf(vec2 p) {
  if (p.x > 0.0) {
    return p.y > 0.0 ? uCorners.z : uCorners.y;
  }
  return p.y > 0.0 ? uCorners.w : uCorners.x;
}

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

/// 圆角矩形的解析法线（指向外），比数值梯度稳定，转角处不会抖。
vec2 roundBoxNormal(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  vec2 n = (q.x > 0.0 && q.y > 0.0)
      ? normalize(q)
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  return n * vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
}

void main() {
  vec2 p = FlutterFragCoord().xy;          // 面板局部坐标（dp，左上原点）
  vec2 halfSize = uSize * 0.5;
  float halfMinor = max(min(halfSize.x, halfSize.y), 1e-3);
  vec2 c = p - halfSize;

  float radius = min(cornerOf(c), halfMinor);
  float sd = sdRoundBox(c, halfSize, radius);
  float inset = max(-sd, 0.0);             // 距边缘（内部为正，dp）
  vec2 normal = roundBoxNormal(c, halfSize, radius);

  // —— 1. 折射：支持凹面斜面（>=0）与凸起透镜（<0） ——
  bool lens = uRefraction < 0.0;
  float bevel = max(min(uBevel, halfMinor * 0.9), 1e-3);
  float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);
  vec2 shift;
  if (lens) {
    float outerSpan = max(halfMinor, bevel + 1e-3);
    shift = normal * (-uRefraction) * smoothstep(0.0, bevel, inset)
        * (1.0 - smoothstep(bevel, outerSpan, inset));
  } else {
    float depth = min(uRefraction, halfMinor) * (1.0 - sqrt(max(0.0, 1.0 - rise * rise)));
    shift = -normal * depth;
  }

  // 磨砂在边缘多加一点：斜面上的光走得更远，更散。
  float frost = uFrost + 2.0 * rise * rise;
  vec4 base = frosted(p + shift, frost);

  // —— 2. 色散：沿法线/切向混合方向取 5 个光谱点合成 ——
  float reach = max(bevel, kPartReach);
  if (uDispersion > 0.01 && inset < reach) {
    float hold = min(kPartHold, reach * 0.65);
    float fall = (0.6 + 0.4 * abs(normal.y) * max(1.0 - inset / max(hold, 1e-3), 0.0))
        * (1.0 - smoothstep(hold, reach, inset));
    float amount = uDispersion * 0.5 * fall;
    if (amount > 0.04) {
      vec2 dir = normalize(mix(normal, normal.yx, 0.45) + vec2(1e-5));
      vec2 at = p + shift;
      vec4 s0 = frostedLite(at + dir * amount, frost);         // 红
      vec4 s1 = frostedLite(at + dir * amount * 0.5, frost);   // 橙黄
      vec4 s3 = frostedLite(at - dir * amount * 0.5, frost);   // 青
      vec4 s4 = frostedLite(at - dir * amount, frost);         // 蓝紫
      vec3 spectral = vec3(
        (s0.r + 0.5 * s1.r) / 1.5,
        (0.5 * s1.g + base.g + 0.5 * s3.g) / 2.0,
        (0.5 * s3.b + s4.b) / 1.5
      );
      float coverage = max(base.a, max(max(s0.a, s1.a), max(s3.a, s4.a)));
      base = vec4(spectral, coverage);
    }
  }

  // —— 3. 鲜艳度 + 端面压暗 + 自适应对比染色（预乘空间） ——
  float alpha = base.a;
  vec3 rawStraight = base.rgb / max(alpha, 1e-4);
  float behindLuma = dot(rawStraight, kLuma);
  vec3 straight = mix(vec3(behindLuma), rawStraight, uSaturation) * uBrightness;
  straight = clamp(straight, 0.0, 1.0);
  if (uEndShade > 0.001) {
    straight *= 1.0 - uEndShade * abs(normal.x) * exp(-inset / kEndShade);
  }

  float ta = clamp(uTint.a, 0.0, 1.0);
  float clash = 0.0;
  if (abs(uContrast) > 0.001) {
    clash = clamp(
      (sign(uContrast) * (dot(uTint.rgb, kLuma) - behindLuma) - 0.3) / 0.5,
      0.0,
      1.0
    );
  }
  float cover = clamp(ta + (1.0 - ta) * clash * abs(uContrast), 0.0, 1.0);
  vec4 glass = vec4(straight * alpha, alpha) * (1.0 - cover) + vec4(uTint.rgb * cover, cover);

  // —— 4. 斜面柔光：玻璃有厚度，斜面上会透一点亮 ——
  glass.rgb += (vec3(glass.a) - glass.rgb) * (uGlow * rise * rise * 0.35);

  // —— 5. 定向镜面高光（屏幕混合，不会把浅色玻璃洗成一圈死白） ——
  vec2 light = normalize(uLight + vec2(1e-5));
  float facing = max(dot(normal, light), 0.0);
  float facingBack = max(dot(normal, -light), 0.0);
  float sharp = 1.0 - smoothstep(0.0, 1.6, max(inset - kLine, 0.0));
  float soft = exp(-inset / max(bevel * 0.38, 1.0));
  float shine = uRim * (
      pow(facing, 1.6) * (sharp * 0.95 + soft * 0.42) +
      pow(facingBack, 2.2) * (sharp * 0.42 + soft * 0.14));
  // 上下沿始终有一点亮（像 iOS 的胶囊），左右沿更暗。
  shine += uRim * 0.18 * sharp * normal.y * normal.y;
  shine = clamp(shine, 0.0, 1.0);
  glass.rgb += (vec3(glass.a) - glass.rgb) * shine;

  // —— 6. 波长分离焦散高光：沿斜面弯折出的棱镜反光 ——
  if (uCaustic > 0.001 && inset < bevel + 6.0) {
    float edgeMask = smoothstep(0.0, 1.1, inset) * exp(-inset / max(bevel * 0.30, 1.2));
    float angle = atan(normal.y, normal.x);
    float dirFocus = 0.32 + 0.68 * pow(max(facing, facingBack * 0.78), 1.35);
    vec3 phase = 0.5 + 0.5 * cos(angle * 2.0 + vec3(0.0, 2.094, 4.189));
    vec3 rimSplit = vec3(
      exp(-max(inset - 0.75, 0.0) / 1.7),
      exp(-inset / 1.7),
      exp(-max(inset - 0.35, 0.0) / 2.0)
    );
    vec3 caustic = uCaustic * edgeMask * dirFocus * (0.58 * phase + 0.42 * rimSplit);
    glass.rgb += (vec3(glass.a) - glass.rgb) * clamp(caustic, 0.0, 1.0);
  }

  // —— 7. 轮廓暗线：玻璃与背景的分界 ——
  float line = clamp((kLine - inset) * uScreenDpr + 0.5, 0.0, 1.0);
  glass.rgb *= 1.0 - uLine * line * (0.55 + 0.45 * abs(normal.x));

  // —— 8. 抗锯齿：边缘一像素内渐隐（预乘输出） ——
  float aa = clamp(-sd * uScreenDpr + 0.5, 0.0, 1.0);
  fragColor = clamp(glass, 0.0, 1.0) * aa;
}
