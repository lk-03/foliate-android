#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uProgress;   // 0.0 = flat current page, 1.0 = turned to target page
uniform float uDirection;  // 1.0 = forward (right-to-left), -1.0 = backward
uniform vec2 uTouch;       // normalized pointer/drag point (0..1, 0..1)
uniform vec4 uConeParams;  // x=radius, y=coneTilt, z=apexOffsetY, w=shadowStrength
uniform vec3 uPaperColor;  // active theme background RGB for realistic sheet backface
uniform sampler2D uFrontTex;
uniform sampler2D uNextTex;

out vec4 fragColor;

const float PI = 3.14159265359;

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = clamp(fragCoord / max(uSize, vec2(1.0)), 0.0, 1.0);

  float t = clamp(uProgress, 0.0, 1.0);
  if (t <= 0.001) {
    fragColor = texture(uFrontTex, uv);
    return;
  }
  if (t >= 0.999) {
    fragColor = texture(uNextTex, uv);
    return;
  }

  // Conical fold axis: tilts based on vertical drag coordinate and settles upright near t=1
  float cornerTilt = clamp((uTouch.y - 0.5) * uConeParams.y, -0.32, 0.32) * (1.0 - t * 0.72);
  vec2 n = normalize(vec2(cos(cornerTilt), sin(cornerTilt)));

  // Mirror coordinate space when turning backward
  vec2 p = vec2(uDirection > 0.0 ? uv.x : (1.0 - uv.x), uv.y);

  // Cone apex above spine shifts fold sweep smoothly from leading corner across page
  float apexBias = (uv.y - uConeParams.z) * sin(cornerTilt) * 0.25;
  float foldPos = (1.08 - t * 1.24) + apexBias * (1.0 - t);
  float dist = dot(p - vec2(foldPos, 0.5), n);

  // Dynamic curl radius swells mid-turn and tapers cleanly at endpoints
  float curlRadius = uConeParams.x * (0.55 + 0.65 * sin(t * PI));

  if (dist < -curlRadius) {
    vec4 frontCol = texture(uFrontTex, uv);
    float bendAO = smoothstep(-curlRadius * 2.4, -curlRadius, dist) * 0.14;
    fragColor = vec4(frontCol.rgb * (1.0 - bendAO), frontCol.a);
    return;
  }

  if (dist <= curlRadius) {
    float angle = ((dist + curlRadius) / (2.0 * curlRadius)) * PI;
    vec2 curledP = p - n * (dist - sin(angle) * curlRadius * 0.52);
    vec2 sampleUv = clamp(
      vec2(uDirection > 0.0 ? curledP.x : (1.0 - curledP.x), curledP.y),
      0.0,
      1.0
    );

    if (angle > PI * 0.5) {
      // Back-face of turning sheet tinted with active reader paper palette
      vec4 frontCol = texture(uFrontTex, sampleUv);
      vec3 backTint = mix(frontCol.rgb, uPaperColor, 0.78);
      float specular = sin(angle) * 0.12;
      float creaseAO = (1.0 - sin(angle)) * 0.12;
      fragColor = vec4(clamp(backTint + specular - creaseAO, 0.0, 1.0), 1.0);
    } else {
      vec4 frontCol = texture(uFrontTex, sampleUv);
      float curvatureShade = (1.0 - cos(angle)) * 0.20;
      fragColor = vec4(frontCol.rgb * (1.0 - curvatureShade), frontCol.a);
    }
    return;
  }

  // Revealed underlying page with conical edge drop shadow
  vec4 nextCol = texture(uNextTex, uv);
  float shadowDist = dist - curlRadius;
  float dropShadow = exp(-shadowDist * 13.0) * uConeParams.w * (1.0 - t * 0.35);
  fragColor = vec4(nextCol.rgb * (1.0 - dropShadow), nextCol.a);
}
