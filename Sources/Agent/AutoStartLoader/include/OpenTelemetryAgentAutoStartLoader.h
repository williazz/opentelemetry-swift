/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#ifndef OPENTELEMETRY_AGENT_AUTOSTART_LOADER_H
#define OPENTELEMETRY_AGENT_AUTOSTART_LOADER_H

/// Defined by the OpenTelemetryAgentAutoStart Swift target, called once when the image loads.
void otel_agent_autostart_arm(void);

#endif
