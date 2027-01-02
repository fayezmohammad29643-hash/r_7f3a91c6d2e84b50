package com.example.observant

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.res.AssetManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.InputMethodManager
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import android.annotation.TargetApi
import java.io.ByteArrayInputStream
import java.io.IOException
import java.security.MessageDigest

internal class NotesEditorWebViewPlatformViewFactory(
    private val messenger: BinaryMessenger,
    private val assets: AssetManager,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    companion object {
        const val VIEW_TYPE = "observant/notes-editor-webview"
    }

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return NotesEditorWebViewPlatformView(context, viewId, messenger, assets)
    }
}

@SuppressLint("SetJavaScriptEnabled")
internal class NotesEditorWebViewPlatformView(
    context: Context,
    viewId: Int,
    messenger: BinaryMessenger,
    private val assets: AssetManager,
) : PlatformView, MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL_PREFIX = "observant/note_editor_webview_"
        private const val ASSET_ORIGIN = "flutter-asset"
        private const val ENTRY_URL =
            "https://flutter-asset/assets/notes_editor/codemirror6/index.html"
        private const val ENTRY_PATH = "/assets/notes_editor/codemirror6/index.html"
        private const val MERMAID_RUNTIME_PATH =
            "/assets/notes_editor/codemirror6/generated/mermaid.runtime.js"
        private const val MERMAID_RUNTIME_MANIFEST_KEY = "generated/mermaid.runtime.js"
        private const val MANIFEST_ASSET_NAME =
            "flutter_assets/assets/notes_editor/codemirror6/manifest.json"
        private const val ASSET_PACKAGE_NAME =
            "observant-notes-codemirror6-editor-assets"
        private const val ASSET_PACKAGE_VERSION = "0.2.0"
        private const val MAX_MERMAID_RUNTIME_BYTES = 8 * 1024 * 1024
        private val SHA256_PATTERN = Regex("^[a-f0-9]{64}$")
        private val EXPECTED_MANIFEST_ASSETS = setOf(
            "index.html",
            "generated/editor.bundle.js",
            "generated/editor.css",
            "generated/mermaid.runtime.js",
            "generated/mermaid.LICENSE.txt",
        )
        private const val MAX_BRIDGE_MESSAGE_BYTES =
            2 * 1024 * 1024 * 6 + 64 * 1024

        private val ALLOWED_ASSETS = setOf(
            ENTRY_PATH,
            "/assets/notes_editor/codemirror6/manifest.json",
            "/assets/notes_editor/codemirror6/generated/editor.bundle.js",
            "/assets/notes_editor/codemirror6/generated/editor.css",
            MERMAID_RUNTIME_PATH,
            "/assets/notes_editor/codemirror6/generated/mermaid.LICENSE.txt",
        )
    }

    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "$CHANNEL_PREFIX$viewId")
    private val mainHandler = Handler(Looper.getMainLooper())
    private var webView: WebView? = WebView(context)
    private val unavailableView = View(context)
    @Volatile private var destroyed = false
    @Volatile private var rendererCrashTestArmed = false

    init {
        val nativeWebView = checkNotNull(webView)
        channel.setMethodCallHandler(this)
        nativeWebView.setBackgroundColor(Color.TRANSPARENT)
        nativeWebView.isFocusable = true
        nativeWebView.isFocusableInTouchMode = true

        nativeWebView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = false
            allowFileAccess = false
            allowContentAccess = false
            @Suppress("DEPRECATION")
            allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION")
            allowUniversalAccessFromFileURLs = false
            blockNetworkLoads = true
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(false)
            javaScriptCanOpenWindowsAutomatically = false
            builtInZoomControls = false
            displayZoomControls = false
        }

        nativeWebView.addJavascriptInterface(EditorBridge(), "ObservantBridge")
        nativeWebView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest,
            ): Boolean {
                // The editor has one permitted top-level document and no
                // frames. CSS/JS are loaded as subresources through the
                // separate exact-path interception allowlist below.
                if (!request.isForMainFrame) return true
                return !(isAllowedEditorNavigation(request.url) ||
                    (rendererCrashTestArmed &&
                        isRendererCrashTestUrl(request.url)))
            }

            @Suppress("DEPRECATION")
            override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
                val uri = url?.let(Uri::parse) ?: return true
                return !(isAllowedEditorNavigation(uri) ||
                    (rendererCrashTestArmed && isRendererCrashTestUrl(uri)))
            }

            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                if (rendererCrashTestArmed && isRendererCrashTestUrl(request.url)) {
                    return null
                }
                return interceptLocalAsset(request.url)
            }

            @Suppress("DEPRECATION")
            override fun onReceivedError(
                view: WebView?,
                errorCode: Int,
                description: String?,
                failingUrl: String?,
            ) {
                val failedUri = failingUrl?.let(Uri::parse)
                if (failedUri != null && isAllowedEditorNavigation(failedUri)) {
                    notifyMainFrameError(errorCode, description ?: "WebView load failed")
                }
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest,
                error: WebResourceError,
            ) {
                if (request.isForMainFrame) {
                    notifyMainFrameError(
                        error.errorCode,
                        error.description?.toString() ?: "WebView load failed",
                    )
                }
            }

            @TargetApi(Build.VERSION_CODES.O)
            override fun onRenderProcessGone(
                view: WebView,
                detail: RenderProcessGoneDetail,
            ): Boolean {
                if (view === nativeWebView) {
                    // Android requires the affected WebView to be removed and
                    // destroyed when its renderer exits. Returning true marks
                    // the termination as handled instead of crashing the app.
                    rendererCrashTestArmed = false
                    channel.invokeMethod(
                        "onRendererGone",
                        mapOf("didCrash" to detail.didCrash()),
                    )
                    destroyNativeWebView()
                }
                return true
            }
        }
    }

    override fun getView(): View = webView ?: unavailableView

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val currentWebView = webView
        if (destroyed || currentWebView == null) {
            result.error("webview_destroyed", "The editor WebView has been destroyed.", null)
            return
        }

        when (call.method) {
            "loadEditorAsset" -> {
                currentWebView.loadUrl(ENTRY_URL)
                result.success(null)
            }
            "runJavaScript" -> {
                val source = call.argument<String>("source")
                if (source.isNullOrEmpty()) {
                    result.error("invalid_script", "A JavaScript source is required.", null)
                    return
                }
                currentWebView.evaluateJavascript(source, null)
                result.success(null)
            }
            "runJavaScriptReturningResult" -> {
                val source = call.argument<String>("source")
                if (source.isNullOrEmpty()) {
                    result.error("invalid_script", "A JavaScript source is required.", null)
                    return
                }
                currentWebView.evaluateJavascript(source) { raw ->
                    if (destroyed) return@evaluateJavascript
                    val value = try {
                        JSONTokener(raw ?: "null").nextValue()
                    } catch (_: Exception) {
                        raw
                    }
                    val decoded: Any? = when (value) {
                        JSONObject.NULL -> null
                        is JSONObject -> value.toString()
                        is JSONArray -> value.toString()
                        else -> value
                    }
                    result.success(decoded)
                }
            }
            "requestNativeFocus" -> {
                currentWebView.requestFocus()
                currentWebView.requestFocusFromTouch()
                result.success(null)
            }
            "showKeyboard" -> {
                currentWebView.requestFocus()
                currentWebView.requestFocusFromTouch()
                val inputMethodManager =
                    appContext.getSystemService(Context.INPUT_METHOD_SERVICE)
                        as? InputMethodManager
                inputMethodManager?.showSoftInput(
                    currentWebView,
                    InputMethodManager.SHOW_IMPLICIT,
                )
                result.success(null)
            }
            "hideKeyboard" -> {
                val inputMethodManager =
                    appContext.getSystemService(Context.INPUT_METHOD_SERVICE)
                        as? InputMethodManager
                val windowToken = currentWebView.windowToken
                if (windowToken != null) {
                    inputMethodManager?.hideSoftInputFromWindow(windowToken, 0)
                }
                result.success(null)
            }
            "simulateRendererTermination" -> {
                val debuggable =
                    (appContext.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
                if (!debuggable || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    result.error(
                        "renderer_test_hook_unavailable",
                        "Renderer termination simulation is available only in the Android debug QA app (API 26+).",
                        null,
                    )
                } else {
                    // Explicitly allow this one internal URL only after a
                    // debuggable QA build asks for the destructive test.
                    rendererCrashTestArmed = true
                    currentWebView.loadUrl("chrome://crash")
                    result.success(null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun isRendererCrashTestUrl(uri: Uri): Boolean =
        uri.scheme == "chrome" &&
            uri.encodedAuthority == "crash" &&
            uri.encodedPath.isNullOrEmpty() &&
            uri.encodedQuery == null &&
            uri.encodedFragment == null &&
            uri.port == -1

    // Require an exact local origin, authority and encoded path. Credentials,
    // alternate ports, query/fragment suffixes and encoded path tricks fail
    // closed instead of being normalized into an allowed resource.
    private fun isAllowedOrigin(uri: Uri): Boolean =
        uri.scheme == "https" &&
            uri.encodedAuthority == ASSET_ORIGIN &&
            uri.encodedQuery == null &&
            uri.encodedFragment == null &&
            uri.port == -1 &&
            uri.encodedPath in ALLOWED_ASSETS

    private fun isAllowedEditorNavigation(uri: Uri): Boolean =
        isAllowedOrigin(uri) && uri.encodedPath == ENTRY_PATH

    private fun interceptLocalAsset(uri: Uri): WebResourceResponse {
        if (!isAllowedOrigin(uri)) return blockedResponse(403, "Blocked")

        val path = uri.path ?: return blockedResponse(404, "Not Found")
        val assetName = "flutter_assets$path"
        val mimeType = when {
            path.endsWith(".html") -> "text/html"
            path.endsWith(".js") -> "application/javascript"
            path.endsWith(".css") -> "text/css"
            path.endsWith(".json") -> "application/json"
            path.endsWith(".txt") -> "text/plain"
            else -> "application/octet-stream"
        }

        return try {
            val responseStream = if (path == MERMAID_RUNTIME_PATH) {
                val verifiedBytes = readVerifiedMermaidRuntime()
                    ?: return blockedResponse(403, "Blocked")
                ByteArrayInputStream(verifiedBytes)
            } else {
                assets.open(assetName)
            }
            WebResourceResponse(
                mimeType,
                "UTF-8",
                200,
                "OK",
                mapOf("Cache-Control" to "no-store"),
                responseStream,
            )
        } catch (_: IOException) {
            blockedResponse(404, "Not Found")
        }
    }

    /**
     * The large Mermaid runtime is intentionally not read during Flutter's
     * eager editor-manifest check. Verify its exact manifest entry and bytes
     * only when WebView requests the allowlisted same-origin resource.
     */
    private fun readVerifiedMermaidRuntime(): ByteArray? {
        return try {
            val manifestText = assets.open(MANIFEST_ASSET_NAME)
                .bufferedReader(Charsets.UTF_8)
                .use { it.readText() }
            val manifest = JSONObject(manifestText)
            if (manifest.optInt("schemaVersion") != 1 ||
                manifest.optInt("protocolVersion") != 1 ||
                manifest.optString("entrypoint") != "index.html"
            ) return null

            val packageInfo = manifest.optJSONObject("package") ?: return null
            if (packageInfo.optString("name") != ASSET_PACKAGE_NAME ||
                packageInfo.optString("version") != ASSET_PACKAGE_VERSION
            ) return null

            val manifestAssets = manifest.optJSONObject("assets") ?: return null
            if (manifestAssets.length() != EXPECTED_MANIFEST_ASSETS.size ||
                EXPECTED_MANIFEST_ASSETS.any { !manifestAssets.has(it) }
            ) return null

            val runtimeEntry =
                manifestAssets.optJSONObject(MERMAID_RUNTIME_MANIFEST_KEY) ?: return null
            val expectedSize = runtimeEntry.optInt("sizeBytes", -1)
            val expectedSha256 = runtimeEntry.optString("sha256", "")
            if (expectedSize <= 0 ||
                expectedSize > MAX_MERMAID_RUNTIME_BYTES ||
                !SHA256_PATTERN.matches(expectedSha256)
            ) return null

            val runtimeBytes = assets.open("flutter_assets$MERMAID_RUNTIME_PATH")
                .use { it.readBytes() }
            if (runtimeBytes.size != expectedSize) return null

            val actualSha256 = MessageDigest.getInstance("SHA-256")
                .digest(runtimeBytes)
                .joinToString("") { byte ->
                    "%02x".format(byte.toInt() and 0xff)
                }
            if (actualSha256 != expectedSha256) return null
            runtimeBytes
        } catch (_: Exception) {
            null
        }
    }

    private fun blockedResponse(statusCode: Int, reason: String): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "UTF-8",
            statusCode,
            reason,
            emptyMap(),
            ByteArrayInputStream(ByteArray(0)),
        )
    }

    private fun notifyMainFrameError(errorCode: Int, description: String) {
        if (!destroyed) {
            channel.invokeMethod(
                "onMainFrameError",
                mapOf("errorCode" to errorCode, "description" to description),
            )
        }
    }

    private inner class EditorBridge {
        @JavascriptInterface
        fun postMessage(message: String) {
            if (destroyed || message.length > MAX_BRIDGE_MESSAGE_BYTES) return
            // Dart checks the same UTF-8 byte limit. Enforce it before crossing
            // MethodChannel so an oversized native bridge call is dropped early.
            if (message.toByteArray(Charsets.UTF_8).size >
                MAX_BRIDGE_MESSAGE_BYTES
            ) {
                return
            }
            mainHandler.post {
                if (!destroyed) channel.invokeMethod("onMessage", message)
            }
        }
    }

    private fun destroyNativeWebView() {
        if (destroyed) return
        destroyed = true
        val terminatedWebView = webView ?: return
        webView = null
        (terminatedWebView.parent as? ViewGroup)?.removeView(terminatedWebView)
        terminatedWebView.removeJavascriptInterface("ObservantBridge")
        terminatedWebView.destroy()
    }

    override fun dispose() {
        channel.setMethodCallHandler(null)
        destroyNativeWebView()
    }
}
