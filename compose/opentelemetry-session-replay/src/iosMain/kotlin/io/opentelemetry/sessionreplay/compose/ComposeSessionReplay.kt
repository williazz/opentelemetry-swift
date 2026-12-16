// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0

@file:OptIn(kotlin.experimental.ExperimentalNativeApi::class)

package io.opentelemetry.sessionreplay.compose

import androidx.compose.runtime.snapshots.ObserverHandle
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.platform.isDebugInspectorInfoEnabled
import kotlinx.cinterop.BetaInteropApi
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.addressOf
import kotlinx.cinterop.usePinned
import platform.Foundation.NSData
import platform.Foundation.NSMutableDictionary
import platform.Foundation.NSNotificationCenter
import platform.Foundation.NSNumber
import platform.Foundation.NSProcessInfo
import platform.Foundation.NSThread
import platform.Foundation.create
import platform.UIKit.UIView
import platform.darwin.DISPATCH_TIME_NOW
import platform.darwin.dispatch_after
import platform.darwin.dispatch_async
import platform.darwin.dispatch_get_main_queue
import platform.darwin.dispatch_time
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong
import kotlin.native.ref.WeakReference

/**
 * Schedules walks of one Compose layout tree and hands their encoded wireframes to the native
 * bridge, following the native scheduler's rules: only after Compose state changed, no sooner
 * than [minimumInterval] seconds after the last walk, and within [mainThreadBudget] of main-thread
 * time. While no native replay draws the content, walks slow to one per [IDLE_INTERVAL] seconds.
 */
public class ComposeSessionReplay private constructor(
    public val minimumInterval: Double,
    public val maximumInterval: Double,
    public val mainThreadBudget: Double,
) {
    private val walker = ReplayWalker()
    private var root: ReplayRoot? = null
    private var host: WeakReference<UIView>? = null
    private var observer: ObserverHandle? = null
    private var running = false
    private var changed = true
    private var changedAt = 0.0
    private var walkPending = false
    private var observed = true
    private var capturesImages = false
    private var lastWalk = Double.NEGATIVE_INFINITY
    private var earliestWalk = 0.0
    private var credit = BURST_SECONDS
    private var creditTime = 0.0
    private val imageIds = HashMap<Any, Long>()
    private var nextImageId = 0L
    private var imagesThisWalk = 0

    /** Walks so far, with their main-thread time, encoding included, and the last walk's size. */
    public var stats: ReplayWalkStats = ReplayWalkStats()
        private set

    /** Starts walking [root] for the view of the controller hosting it, or stops when `null`. */
    public fun attach(root: ReplayRoot?, host: UIView) {
        this.root = root
        this.host = WeakReference(host)
        if (root == null) return
        running = true
        if (observer == null) {
            observer = Snapshot.registerApplyObserver { _, _ ->
                if (NSThread.isMainThread) stateChanged() else dispatch_async(dispatch_get_main_queue()) { stateChanged() }
            }
        }
        stateChanged()
    }

    /** Stops walking. The native side keeps drawing the last content until replay stops there. */
    public fun stop() {
        running = false
        observer?.dispose()
        observer = null
        walkPending = false
    }

    private fun stateChanged() {
        if (!running) return
        changed = true
        changedAt = now()
        schedule()
    }

    private fun schedule() {
        if (!running || walkPending || !changed) return
        walkPending = true
        val interval = if (observed) minimumInterval else IDLE_INTERVAL
        val delay = max(max(lastWalk + interval, earliestWalk), changedAt + SETTLE_SECONDS) - now()
        val nanos = (max(0.0, delay) * 1e9).roundToLong()
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, nanos), dispatch_get_main_queue()) { walk() }
    }

    private fun walk() {
        walkPending = false
        if (!running || !changed) return
        val root = root ?: return
        val host = host?.get() ?: return
        changed = false
        val start = now()
        imagesThisWalk = 0
        val wireframes = walker.walk(root)
        val message = ReplayCodec.encode(wireframes, 0, null, if (capturesImages) ::imageId else null)
        val duration = now() - start
        val micros = (duration * 1e6).roundToLong()
        ReplayCodec.setWalkMicros(message, micros)
        stats = ReplayWalkStats(stats.walks + 1, stats.micros + micros, max(stats.slowestMicros, micros), wireframes.size)
        spend(start, duration)
        val reply = NSMutableDictionary()
        NSNotificationCenter.defaultCenter.postNotificationName(
            FRAME_NOTIFICATION, host, mapOf<Any?, Any?>("data" to message.toNSData(), "reply" to reply),
        )
        val status = (reply.objectForKey("status") as? NSNumber)?.intValue ?: 0
        observed = status and 1 != 0
        capturesImages = status and 2 != 0
        schedule()
    }

    /**
     * The identifier of [source], drawing it downscaled and posting its pixels the first time, at
     * most [IMAGES_PER_WALK] per walk. The pixels reach the native side before this walk's frame.
     */
    private fun imageId(source: ReplayImageSource): Long? {
        imageIds[source.identity]?.let { return it }
        if (imagesThisWalk >= IMAGES_PER_WALK) return null
        imagesThisWalk += 1
        val bitmap = runCatching { source.render(MAXIMUM_IMAGE_DIMENSION) }.getOrNull() ?: return null
        if (imageIds.size >= MAXIMUM_IMAGES) imageIds.clear()
        nextImageId = (nextImageId + 1) and 0x7FFFFFFF
        val id = nextImageId
        imageIds[source.identity] = id
        val message = ReplayCodec.encodeImage(id, bitmap.width, bitmap.height, rgbaBytes(bitmap))
        NSNotificationCenter.defaultCenter.postNotificationName(
            IMAGE_NOTIFICATION, host?.get(), mapOf<Any?, Any?>("data" to message.toNSData()),
        )
        return id
    }

    /**
     * The budget is a bucket, as in the native scheduler: it fills at [mainThreadBudget] seconds
     * per second up to 100 ms, each walk drains its duration, and its debt is capped at one
     * [maximumInterval] of budget.
     */
    private fun spend(start: Double, duration: Double) {
        credit = max(
            -maximumInterval * mainThreadBudget,
            min(BURST_SECONDS, credit + (start - creditTime) * mainThreadBudget) - duration,
        )
        creditTime = start
        lastWalk = start
        earliestWalk = start + max(0.0, -credit) / mainThreadBudget
    }

    public companion object {
        /** Posted with the host view as object and `data` (codec v1 bytes) and `reply` in userInfo. */
        public const val FRAME_NOTIFICATION: String = "io.opentelemetry.sessionreplay.compose.frame"

        /** Posted with `data`: u32 identifier, u16 width, u16 height, then unpremultiplied RGBA. */
        public const val IMAGE_NOTIFICATION: String = "io.opentelemetry.sessionreplay.compose.image"

        /** The longest edge of a sent image, as `SessionReplayConfig.maximumImageDimension`. */
        public const val MAXIMUM_IMAGE_DIMENSION: Int = 96
        public const val IDLE_INTERVAL: Double = 2.0
        private const val IMAGES_PER_WALK = 4
        private const val MAXIMUM_IMAGES = 512
        private const val BURST_SECONDS = 0.1

        /** How long after a state change a walk waits, so Compose lays out and draws it first. */
        private const val SETTLE_SECONDS = 0.05

        private var instance: ComposeSessionReplay? = null

        /** Starts capture once; later calls return the running instance. */
        public fun start(
            minimumInterval: Double = 0.25,
            maximumInterval: Double = 0.8,
            mainThreadBudget: Double = 0.02,
        ): ComposeSessionReplay {
            isDebugInspectorInfoEnabled = true
            return instance ?: ComposeSessionReplay(minimumInterval, maximumInterval, mainThreadBudget).also { instance = it }
        }

        private fun now(): Double = NSProcessInfo.processInfo.systemUptime
    }
}

/** What [ComposeSessionReplay]'s walks cost so far. */
public data class ReplayWalkStats(
    val walks: Int = 0,
    /** Main-thread time of all walks, encoding included, in microseconds. */
    val micros: Long = 0,
    val slowestMicros: Long = 0,
    val lastWireframes: Int = 0,
)

@OptIn(ExperimentalForeignApi::class, BetaInteropApi::class)
private fun ByteArray.toNSData(): NSData = if (isEmpty()) NSData() else usePinned {
    NSData.create(bytes = it.addressOf(0), length = size.toULong())
}
