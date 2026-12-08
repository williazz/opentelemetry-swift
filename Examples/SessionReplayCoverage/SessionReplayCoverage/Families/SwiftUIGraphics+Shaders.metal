/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 sbStripes(float2 position, half4 color, float width) {
  return (int(position.x / width) % 2 == 0) ? color : half4(color.rgb * 0.45h, color.a);
}

[[ stitchable ]] float2 sbWave(float2 position, float amplitude) {
  return float2(position.x, position.y + amplitude * sin(position.x / 10.0));
}

[[ stitchable ]] half4 sbPixelate(float2 position, SwiftUI::Layer layer, float size) {
  float2 cell = floor(position / size) * size + size * 0.5;
  return layer.sample(cell);
}

[[ stitchable ]] half4 sbChecker(float2 position, half4 a, half4 b, float size) {
  int2 cell = int2(floor(position / size));
  return ((cell.x + cell.y) % 2 == 0) ? a : b;
}
