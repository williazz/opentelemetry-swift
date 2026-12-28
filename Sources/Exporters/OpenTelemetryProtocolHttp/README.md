# OTLP/HTTP exporters

`OtlpHttpTraceExporter`, `OtlpHttpLogExporter` and `OtlpHttpMetricExporter` send spans, logs and metrics to an OTLP/HTTP endpoint as protobuf.

## Retries

Each export retries transient failures under `OtlpConfiguration.retryPolicy`, which follows the [OTLP exporter retry guidance](https://opentelemetry.io/docs/specs/otel/protocol/exporter/#retry). It retries connection failures, the [retryable response codes](https://github.com/open-telemetry/opentelemetry-proto/blob/main/docs/specification.md#retryable-response-codes) and `Retry-After`, with jittered exponential backoff. No attempt or backoff runs past the export's timeout. Set `retryPolicy` to `nil` to make one attempt per export.

When an export fails with a retryable error, the exporter keeps the batch in memory and sends it again at the front of the next export. The queue holds at most 2048 signals, and past that the oldest are dropped. Pass `requeueOnFailure: false` to drop a failed batch instead, for example when the `PersistenceExporter` already retries from disk.

## Delivery is at least once

A retry can deliver the same span, log or metric point more than once. When an attempt times out or its connection drops, the exporter cannot tell whether the server received the request before the failure. It sends the data again rather than risk losing it, so the backend may store a duplicate.

A flush works the same way, with one difference: if the flush times out but its request is delivered after all, the exporter then drops those signals from the queue.

Deduplicate where it matters: a span by its trace ID and span ID, and a log record by its content and timestamp. To make duplicates rarer, set a timeout longer than the endpoint's slowest response.
