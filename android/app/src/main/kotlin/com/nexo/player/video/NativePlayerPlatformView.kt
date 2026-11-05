package com.nexo.player.video

import android.content.Context
import android.graphics.Color
import android.os.Looper
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import kotlin.math.roundToInt

class NativePlayerPlatformViewFactory :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        NativePlayerPlatformView(context)
}

private class NativePlayerPlatformView(context: Context) :
    PlatformView,
    SurfaceHolder.Callback {

    companion object {
        private const val TAG = "NexoNativeView"
    }

    private var videoWidth = 0
    private var videoHeight = 0
    private var videoSarNum = 1
    private var videoSarDen = 1
    private var resizeMode = "fit"

    private val container = object : FrameLayout(context) {
        override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) {
            super.onSizeChanged(width, height, oldWidth, oldHeight)
            applyVideoLayout()
        }
    }.apply {
        setBackgroundColor(Color.BLACK)
        clipChildren = true
        isFocusable = false
        isFocusableInTouchMode = false
        descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
    }

    private val surfaceView = SurfaceView(context).apply {
        isFocusable = false
        isFocusableInTouchMode = false
        holder.addCallback(this@NativePlayerPlatformView)
    }

    private val resumeCover = View(context).apply {
        setBackgroundColor(Color.BLACK)
        isFocusable = false
        isClickable = false
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        visibility = View.GONE
    }
    private val resumeCoverListener: (Boolean) -> Unit = { blocked ->
        val update = { resumeCover.visibility = if (blocked) View.VISIBLE else View.GONE }
        if (Looper.myLooper() == Looper.getMainLooper()) update() else container.post { update() }
    }

    private val videoLayoutListener: (Int, Int, Int, Int, String) -> Unit =
        { width, height, sarNum, sarDen, mode ->
            videoWidth = width
            videoHeight = height
            videoSarNum = sarNum.coerceAtLeast(1)
            videoSarDen = sarDen.coerceAtLeast(1)
            resizeMode = mode
            container.post { applyVideoLayout() }
        }

    init {
        NexoVideoEngine.instance.claimPlatformDisplay(surfaceView.holder)
        container.addView(
            surfaceView,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
                Gravity.CENTER,
            ),
        )
        NexoVideoEngine.instance.attachPlatformVideoLayoutListener(videoLayoutListener)
        container.addView(resumeCover, FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
        ))
        NexoVideoEngine.instance.attachPlatformResumeCoverListener(resumeCoverListener)
    }

    override fun getView(): View = container

    override fun dispose() {
        NexoVideoEngine.instance.detachPlatformVideoLayoutListener(videoLayoutListener)
        NexoVideoEngine.instance.detachPlatformResumeCoverListener(resumeCoverListener)
        surfaceView.holder.removeCallback(this)
        NexoVideoEngine.instance.releasePlatformDisplay(surfaceView.holder)
    }

    override fun surfaceCreated(holder: SurfaceHolder) {
        NexoVideoEngine.instance.attachPlatformDisplay(
            holder,
            surfaceView.width,
            surfaceView.height,
            created = true,
        )
    }

    override fun surfaceChanged(
        holder: SurfaceHolder,
        format: Int,
        width: Int,
        height: Int,
    ) {
        NexoVideoEngine.instance.attachPlatformDisplay(holder, width, height)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) {
        NexoVideoEngine.instance.detachPlatformDisplay(holder)
    }

    private fun applyVideoLayout() {
        val parentWidth = container.width
        val parentHeight = container.height
        if (parentWidth <= 0 || parentHeight <= 0) return

        if (resizeMode == "match_parent" || videoWidth <= 0 || videoHeight <= 0) {
            updateSurfaceLayout(parentWidth, parentHeight)
            return
        }

        val sourceAspect = when (resizeMode) {
            "16_9" -> 16.0 / 9.0
            "4_3" -> 4.0 / 3.0
            else ->
                (videoWidth.toDouble() * videoSarNum.toDouble()) /
                    (videoHeight.toDouble() * videoSarDen.toDouble())
        }.takeIf { it.isFinite() && it > 0.0 } ?: (16.0 / 9.0)
        val parentAspect = parentWidth.toDouble() / parentHeight.toDouble()
        val cover = resizeMode == "aspect_fill"

        val targetWidth: Int
        val targetHeight: Int
        if ((sourceAspect > parentAspect) xor cover) {
            targetWidth = parentWidth
            targetHeight = (parentWidth / sourceAspect).roundToInt()
        } else {
            targetHeight = parentHeight
            targetWidth = (parentHeight * sourceAspect).roundToInt()
        }
        updateSurfaceLayout(
            targetWidth.coerceAtLeast(1),
            targetHeight.coerceAtLeast(1),
        )
    }

    private fun updateSurfaceLayout(width: Int, height: Int) {
        val params = surfaceView.layoutParams as? FrameLayout.LayoutParams
            ?: FrameLayout.LayoutParams(width, height, Gravity.CENTER)
        if (params.width == width &&
            params.height == height &&
            params.gravity == Gravity.CENTER) {
            return
        }
        params.width = width
        params.height = height
        params.gravity = Gravity.CENTER
        surfaceView.layoutParams = params
        SafePlaybackLog.i(
            TAG,
            "video layout=${width}x$height container=${container.width}x${container.height} " +
                "source=${videoWidth}x$videoHeight sar=$videoSarNum:$videoSarDen mode=$resizeMode",
        )
    }
}
