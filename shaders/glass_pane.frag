#version 460 core

// Liquid Glass 26 面板着色器 —— 参考 AuraPlayer (Liquid Glass 26 / Kyant0 Backdrop)。
//
// 光学管线（按物理顺序）：
//   1. 圆角矩形 SDF + 平滑扩展法线（gradRadius = min(r * 1.5, halfMinor)），消除直边到圆角的折痕；
//   2. 圆弧斜面折射（circleMap: 1 - sqrt(1 - x^2)）+ 可选深度透视弯折（uDepth）；
//   3. 9 点 Vogel 盘轻磨砂（uFrost <= 0.05 时单点直采，配合降采样纹理无伪影且极低 GPU 开销）；
//   4. 光学角部色散（按 (c.x * c.y)/(halfSize.x * halfSize.y) 调制，只在弧面折角产生真实棱镜分光，
//      不做全周假彩虹描边，且仅增加 4 次单点采样而非 32 次模糊采样）；
//   5. 鲜艳度提色（vibrancy ~1.5x）+ 通透玻璃底色混合 + 斜面柔和厚度光；
//   6. Liquid Glass 26 双瓣 45° 定向镜面高光（pow(abs(dot(grad, light)), falloff)）+ 极细环境边线。

#include <flutter/runtime_effect.glsl>

precision highp float;

// 面板尺寸（dp）
uniform vec2 uSize;

// 主纹理：像素尺寸、面板在纹理坐标系里的原点（dp）、纹理像素比
uniform vec2 uTexSize;
uniform vec2 uOrigin;
uniform float uDpr;

// 背景纹理（垫在主纹理透明处下面）：像素尺寸、原点（dp）、纹理像素比、是否启用
uniform vec2 uBackSize;
uniform vec2 uBackOrigin;
uniform float uBackDpr;
uniform float uHasBack;

// 四角圆角（左上、右上、右下、左下）+ 斜面宽度（dp）
uniform vec4 uCorners;
uniform float uBevel;

// 折射深度（dp，负值表示凸起透镜）、深度透视系数（0..1）、色散系数（0..1）、磨砂半径（dp）
uniform float uRefraction;
uniform float uDepth;
uniform float uDispersion;
uniform float uFrost;

// 镜面高光强度、外缘暗线强度、鲜艳度（饱和度）、亮度
uniform float uRim;
uniform float uLine;
uniform float uSaturation;
uniform float uBrightness;

// 玻璃底色（直通 alpha：rgb + a）
uniform vec4 uTint;

// 光源方向（单位向量，屏幕坐标 y 向下）+ 斜面内柔光强度 + 屏幕像素比
uniform vec2 uLight;
uniform float uGlow;
uniform float uScreenDpr;

uniform sampler2D uTexture;
uniform sampler2D uBack;

out vec4 fragColor;

const float kGolden = 2.39996323;
const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);

vec4 backTap(vec2 dp) {
  vec2 safeSize = max(uBackSize, vec2(1.0));
  vec2 px = (uBackOrigin + dp) * uBackDpr;
  return texture(uBack, clamp(px, vec2(0.5), safeSize - 0.5) / safeSize);
}

/// 单点采样：主纹理（预乘 alpha）叠在背景纹理之上。
vec4 tap(vec2 dp) {
  vec2 safeSize = max(uTexSize, vec2(1.0));
  vec2 px = (uOrigin + dp) * uDpr;
  vec4 front = texture(uTexture, clamp(px, vec2(0.5), safeSize - 0.5) / safeSize);
  if (uHasBack > 0.5 && front.a < 0.999) {
    front += backTap(dp) * (1.0 - front.a);
  }
  return front;
}

/// 9 点黄金角 Vogel 圆盘轻磨砂（配合低分辨率离屏纹理的双线性预滤波，平滑且省 GPU）。
vec4 frosted(vec2 dp, float radius) {
  if (radius < 0.05) return tap(dp);
  vec2 turn = vec2(cos(kGolden), sin(kGolden));
  vec2 ray = vec2(1.0, 0.0);
  vec4 sum = tap(dp) * 1.15;
  float total = 1.15;
  for (int i = 0; i < 8; i++) {
    float t = (float(i) + 0.5) / 8.0;
    float w = exp(-2.0 * t);
    sum += tap(dp + ray * sqrt(t) * radius) * w;
    total += w;
    ray = vec2(ray.x * turn.x - ray.y * turn.y, ray.x * turn.y + ray.y * turn.x);
  }
  return sum / total;
}

float cornerOf(vec2 p) {
  if (p.x >= 0.0) {
    return p.y <= 0.0 ? uCorners.y : uCorners.z;
  }
  return p.y <= 0.0 ? uCorners.x : uCorners.w;
}

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - (b - vec2(r));
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

/// Kyant0 Liquid Glass 26 解析梯度（指向外）。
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

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 halfSize = uSize * 0.5;
  float halfMinor = max(min(halfSize.x, halfSize.y), 1e-3);
  vec2 c = p - halfSize;

  float radius = min(cornerOf(c), halfMinor);
  float sd = sdRoundBox(c, halfSize, radius);
  float inset = max(-sd, 0.0);

  // Liquid Glass 26 核心：法线用 1.5x 扩展圆角半径，转角过渡像一整块吹制玻璃，没有硬折痕。
  float gradRadius = min(radius * 1.5, halfMinor);
  vec2 grad = gradSdRoundBox(c, halfSize, gradRadius);

  // —— 1. 折射（circleMap 光学斜面 + 可选深度透视） ——
  bool isLens = uRefraction < 0.0;
  float bevel = max(min(uBevel, halfMinor), 1e-3);
  float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);
  vec2 radialDir = length(c) > 1e-3 ? normalize(c) : vec2(0.0);
  vec2 lensGrad = normalize(grad + uDepth * radialDir + vec2(1e-5));

  vec2 shift = vec2(0.0);
  if (isLens) {
    float outerSpan = max(halfMinor, bevel + 1e-3);
    float profile = smoothstep(0.0, bevel, inset)
        * (1.0 - smoothstep(bevel, outerSpan, inset));
    shift = lensGrad * (-uRefraction) * profile;
  } else if (uRefraction > 0.01 && inset < bevel) {
    float d = circleMap(rise) * min(uRefraction, halfMinor * 1.25);
    shift = -lensGrad * d;
  }

  // —— 2. 轻磨砂主采样 ——
  float frost = uFrost * (1.0 + 0.18 * rise * rise);
  vec2 sampleAt = p + shift;
  vec4 base = frosted(sampleAt, frost);

  // —— 3. 光学角部色散（Liquid Glass 26：仅在曲面折角产生自然棱镜分光） ——
  if (uDispersion > 0.01 && inset < bevel) {
    float cornerField = (c.x * c.y) / max(halfSize.x * halfSize.y, 1.0);
    // 保留少量径向基础色散，保证正圆胶囊两端也有细微晶透感，同时角部最明显。
    float dispScale = uDispersion * (0.22 * sign(cornerField + 1e-5) * rise + 0.85 * cornerField);
    vec2 disp = shift * dispScale * 0.55;
    if (dot(disp, disp) > 0.06) {
      vec4 sR = tap(sampleAt + disp);
      vec4 sY = tap(sampleAt + disp * 0.45);
      vec4 sC = tap(sampleAt - disp * 0.45);
      vec4 sB = tap(sampleAt - disp);
      vec3 dispersed = vec3(
        (sR.r * 0.45 + sY.r * 0.35 + base.r * 0.20),
        (sY.g * 0.22 + base.g * 0.56 + sC.g * 0.22),
        (base.b * 0.20 + sC.b * 0.35 + sB.b * 0.45)
      );
      float dispAlpha = max(base.a, max(max(sR.a, sY.a), max(sC.a, sB.a)));
      // 按边缘权重自然融回中心，避免内部色彩发散。
      float mixAmt = clamp(rise * 0.9, 0.0, 1.0);
      base = vec4(mix(base.rgb, dispersed, mixAmt), mix(base.a, dispAlpha, mixAmt));
    }
  }

  // —— 4. 鲜艳度（Vibrancy）+ 玻璃底色（预乘空间） ——
  float alpha = base.a;
  vec3 rawStraight = base.rgb / max(alpha, 1e-4);
  float luma = dot(rawStraight, kLuma);
  vec3 vibrant = mix(vec3(luma), rawStraight, uSaturation) * uBrightness;
  vibrant = clamp(vibrant, 0.0, 1.0);

  float ta = clamp(uTint.a, 0.0, 1.0);
  vec4 glass = vec4(vibrant * alpha, alpha) * (1.0 - ta) + vec4(uTint.rgb * ta, ta);

  // —— 5. 斜面内柔光：轻微的光学厚度体亮感 ——
  if (uGlow > 0.001) {
    float bevelGlow = uGlow * rise * rise * 0.26;
    glass.rgb += (vec3(glass.a) - glass.rgb) * bevelGlow;
  }

  // —— 6. Liquid Glass 26 双瓣 45° 定向镜面边（Kyant0 Highlight.Default） ——
  float screenDpr = max(uScreenDpr, 1.0);
  if (uRim > 0.001) {
    vec2 lightDir = normalize(uLight + vec2(1e-5));
    float dLight = dot(grad, lightDir);
    // 主光瓣（左上）稍强，对角折射回光瓣（右下）略柔，形成通透的双瓣玻璃高光。
    float lobe = pow(abs(dLight), 1.35) * (dLight >= 0.0 ? 1.0 : 0.62);
    // 1.0 dp 锐利边线 + 2.2 dp 微光羽化（仅贴边，不洗脏内容）。
    float strokeCore = 1.0 - smoothstep(0.0, 1.15, inset);
    float strokeBloom = exp(-inset / 2.6) * 0.24;
    // 极淡环境轮廓，保证非受光边也有清晰玻璃界线。
    float ambientRim = 0.14 * strokeCore;
    float specular = clamp(uRim * (lobe * (strokeCore * 0.92 + strokeBloom) + ambientRim), 0.0, 1.0);
    glass.rgb += (vec3(glass.a) - glass.rgb) * specular;
  }

  // —— 7. 极细外轮廓暗线（0.5 dp，仅用于亮色背景下勾勒边界） ——
  if (uLine > 0.001) {
    float hairline = clamp((0.55 - inset) * screenDpr + 0.5, 0.0, 1.0);
    glass.rgb *= 1.0 - uLine * hairline;
  }

  // —— 8. 抗锯齿（预乘输出） ——
  float aa = clamp(-sd * screenDpr + 0.5, 0.0, 1.0);
  fragColor = clamp(glass, 0.0, 1.0) * aa;
}
