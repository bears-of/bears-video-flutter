package com.bearsof.bears_video

import android.content.Context
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val TV_IME_CHANNEL = "com.bearsof.bears_video/tv_ime"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val pendingImeTasks = mutableListOf<Runnable>()
    private var warmupEditText: EditText? = null
    private var imeWarmedUp = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyEdgeToEdgeWindow()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TV_IME_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "showIme" -> {
                    val forceWarmup = call.argument<Boolean>("forceWarmup") ?: false
                    result.success(showTvSoftInput(forceWarmup))
                }
                "hideIme" -> {
                    cancelPendingImeTasks(restoreFlutterFocus = true)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyEdgeToEdgeWindow()
        }
    }

    override fun onDestroy() {
        cancelPendingImeTasks(restoreFlutterFocus = false)
        super.onDestroy()
    }

    private fun findFlutterView(root: View?): FlutterView? {
        if (root is FlutterView) return root
        if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                val found = findFlutterView(root.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun forceShowOnView(
        imm: InputMethodManager,
        view: View,
        restart: Boolean = true,
    ): Boolean {
        view.isFocusable = true
        view.isFocusableInTouchMode = true
        if (!view.hasFocus()) {
            view.requestFocus()
        }
        if (restart) {
            imm.restartInput(view)
        }
        return imm.showSoftInput(view, InputMethodManager.SHOW_FORCED)
    }

    private fun scheduleImeTask(delayMs: Long, action: () -> Unit) {
        val runnable = Runnable {
            if (!isFinishing && !isDestroyed) {
                action()
            }
        }
        pendingImeTasks.add(runnable)
        mainHandler.postDelayed(runnable, delayMs)
    }

    private fun removeWarmupEditText(restoreFlutterFocus: Boolean) {
        val editText = warmupEditText ?: return
        warmupEditText = null
        // Transfer focus back to FlutterView BEFORE removing the EditText so
        // Android 5.1 does not treat the removal as a focus loss and dismiss IME.
        if (restoreFlutterFocus) {
            findFlutterView(window.decorView)?.apply {
                isFocusable = true
                isFocusableInTouchMode = true
                requestFocus()
            }
        }
        (editText.parent as? ViewGroup)?.removeView(editText)
    }

    private fun cancelPendingImeTasks(restoreFlutterFocus: Boolean) {
        for (task in pendingImeTasks) {
            mainHandler.removeCallbacks(task)
        }
        pendingImeTasks.clear()
        removeWarmupEditText(restoreFlutterFocus)
    }

    private fun runColdStartWarmup(
        imm: InputMethodManager,
        flutterView: FlutterView,
    ): Boolean {
        val contentRoot = findViewById<ViewGroup>(android.R.id.content) ?: return false
        val editText = EditText(this).apply {
            alpha = 0f
            background = null
            setTextColor(Color.TRANSPARENT)
            isCursorVisible = false
            isFocusable = true
            isFocusableInTouchMode = true
            inputType = InputType.TYPE_CLASS_TEXT
            imeOptions =
                EditorInfo.IME_ACTION_SEARCH or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        }
        warmupEditText = editText
        contentRoot.addView(
            editText,
            FrameLayout.LayoutParams(1, 1),
        )
        forceShowOnView(imm, editText, restart = true)

        scheduleImeTask(260L) {
            imeWarmedUp = true
            removeWarmupEditText(restoreFlutterFocus = true)
            forceShowOnView(imm, flutterView, restart = true)
        }
        scheduleImeTask(650L) {
            if (flutterView.hasWindowFocus() && !imm.isAcceptingText) {
                forceShowOnView(imm, flutterView, restart = true)
            }
        }
        return true
    }

    /**
     * Legacy Android TV ROMs (e.g. Skyworth Android 5.1 with TianciImms) leave
     * the system IME service unbound until a native View whose
     * onCheckIsTextEditor() returns true focuses and requests input.
     * FlutterView does not override onCheckIsTextEditor(), so cold-starting
     * TianciImms via Flutter's default showSoftInput(view, 0) silently fails.
     *
     * When TianciImms has not been bound yet, we briefly focus an invisible 1x1
     * native EditText once to trigger IMMS binding, transfer focus back to
     * FlutterView BEFORE removing the EditText, and then show the IME on
     * FlutterView. Once warmed up, subsequent requests call SHOW_FORCED
     * directly on FlutterView without touching the view hierarchy.
     */
    private fun showTvSoftInput(forceWarmup: Boolean): Boolean {
        val flutterView = findFlutterView(window.decorView) ?: return false
        val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            ?: return false

        cancelPendingImeTasks(restoreFlutterFocus = true)

        val needsColdWarmup = forceWarmup || (!imeWarmedUp && !imm.isAcceptingText)
        if (needsColdWarmup && runColdStartWarmup(imm, flutterView)) {
            return true
        }

        val accepting = imm.isAcceptingText
        val shown = forceShowOnView(imm, flutterView, restart = !accepting)
        if (!shown) {
            // If the IME service died in the background (e.g. SkyLowMem),
            // re-run the native EditText warmup once.
            imeWarmedUp = false
            if (runColdStartWarmup(imm, flutterView)) {
                return true
            }
        }
        return shown
    }

    private fun applyEdgeToEdgeWindow() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }
}
