/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#include "OpenTelemetryAgentAutoStartLoader.h"

// Runs when the image loads, before main. It only arms a launch observer; the agent itself
// starts on the main thread once the app has finished launching.
__attribute__((constructor)) static void otel_agent_autostart_load(void) {
  otel_agent_autostart_arm();
}
