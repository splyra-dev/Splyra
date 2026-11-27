package com.kulipai.splyra.stub

import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import com.kulipai.splyra.bridge.JavaBridge
import io.github.libxposed.service.XposedService
import org.json.JSONObject
import java.io.BufferedReader
import java.io.File
import java.io.InputStreamReader
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream

/**
 * 独立 Xposed 模块设置页（由 LSPosed「模块设置 / 模块详情」或可选桌面图标打开）。
 *
 * 采用「约定优先、按需启动」混合架构：
 * - 项目未配置 page 脚本时，纯原生 Framework View 渲染实时激活状态、模块信息与作用域（零 LuaJIT 启动开销）；
 * - 项目存在 src/page.lua(c) 或 splyra.json "page" 时，按需以纯 UI + 反射模式启动 LuaJIT 渲染自定义 Ui.Page。
 */
class StubInfoActivity : Activity() {

    companion object {
        private const val TAG = "SplyraStubPage"
    }

    private var pageEngineStarted = false
    private var statusBadgeView: TextView? = null
    private var statusDetailView: TextView? = null
    private var scopeContainerView: LinearLayout? = null
    private var metaSnapshot: JSONObject? = null
    private var fallbackScopes: List<String> = emptyList()

    private val serviceListener: (XposedService?) -> Unit = { svc ->
        if (!pageEngineStarted && !isFinishing && !isDestroyed) {
            updateNativeStatusAndScope(svc)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (hasEmbeddedPageScript() && tryStartLuaPage()) {
            pageEngineStarted = true
            return
        }

        renderNativeInfoPage()
    }

    override fun onResume() {
        super.onResume()
        if (pageEngineStarted) {
            JavaBridge.attachPageActivity(this)
            try {
                JavaBridge.nativeDispatchPageLifecycle("onPageResume", this)
            } catch (t: Throwable) {
                Log.w(TAG, "onPageResume dispatch failed", t)
            }
        } else {
            StubApp.addServiceListener(serviceListener, notifyImmediately = true)
        }
    }

    override fun onPause() {
        super.onPause()
        if (!pageEngineStarted) {
            StubApp.removeServiceListener(serviceListener)
        }
    }

    override fun onDestroy() {
        StubApp.removeServiceListener(serviceListener)
        if (pageEngineStarted) {
            try {
                JavaBridge.nativeDispatchPageLifecycle("onPageDestroy", this)
            } catch (t: Throwable) {
                Log.w(TAG, "onPageDestroy dispatch failed", t)
            }
            if (JavaBridge.getTopActivity() === this) {
                JavaBridge.updateTopActivity(null)
            }
        }
        super.onDestroy()
    }

    private fun tryStartLuaPage(): Boolean {
        return try {
            System.loadLibrary("splyra")
            JavaBridge.attachPageActivity(this)
            val apkPath = applicationInfo.sourceDir
            val apkFd = ParcelFileDescriptor.open(
                File(apkPath),
                ParcelFileDescriptor.MODE_READ_ONLY,
            ).detachFd()
            // nativeStartPageEngine 内嵌 bundle.mountEmbeddedFromApkFd 会接管并关闭 apkFd
            val ok = JavaBridge.nativeStartPageEngine(apkFd, packageName, this)
            if (!ok) {
                Log.w(TAG, "nativeStartPageEngine returned false; falling back to native info page")
            }
            ok
        } catch (t: Throwable) {
            Log.e(TAG, "Failed to boot Lua page engine; falling back to native info page", t)
            false
        }
    }

    private fun hasEmbeddedPageScript(): Boolean {
        return try {
            assets.open("splyra_code.sly").use { input ->
                ZipInputStream(input).use { zis ->
                    val entries = HashSet<String>()
                    var manifestPage: String? = null
                    while (true) {
                        val entry = zis.nextEntry ?: break
                        val norm = entry.name.trimStart('/')
                        if (norm.isNotEmpty() && !entry.isDirectory) {
                            entries.add(norm)
                            if (norm == "splyra.json") {
                                val text = zis.bufferedReader(Charsets.UTF_8).readText()
                                manifestPage = runCatching {
                                    JSONObject(text).optString("page", "").trim().trimStart('/')
                                }.getOrNull()?.takeIf { it.isNotEmpty() }
                            }
                        }
                        zis.closeEntry()
                    }
                    if (!manifestPage.isNullOrEmpty()) {
                        val luacCand = if (manifestPage.endsWith(".lua")) "${manifestPage}c" else null
                        if (luacCand != null && luacCand in entries) return true
                        if (manifestPage in entries) return true
                    }
                    listOf("src/page.luac", "src/page.lua", "page.luac", "page.lua").any { it in entries }
                }
            }
        } catch (_: Throwable) {
            false
        }
    }

    // ==================== 纯原生默认详情页 ====================

    private fun renderNativeInfoPage() {
        val meta = readJsonAsset("splyra_standalone.json")
        metaSnapshot = meta
        fallbackScopes = readScopeList()

        val title = meta?.optString("name")?.takeIf { it.isNotBlank() }
            ?: runCatching { applicationInfo.loadLabel(packageManager).toString() }.getOrElse { "Splyra Module" }
        val pkgId = meta?.optString("id")?.takeIf { it.isNotBlank() } ?: packageName
        val version = meta?.optString("version")?.takeIf { it.isNotBlank() } ?: "1.0.0"
        val versionCode = meta?.optInt("versionCode", 1) ?: 1
        val author = meta?.optString("author")?.takeIf { it.isNotBlank() } ?: "未填写"
        val desc = meta?.optString("description")?.takeIf { it.isNotBlank() }
            ?: "由 Splyra 构建的独立 LibXposed 102 Lua 模块。"
        val debugRepl = meta?.optBoolean("debugRepl", false) ?: false
        val sessionLog = meta?.optBoolean("sessionLog", false) ?: false

        val bgColor = Color.parseColor("#0D1117")
        val cardBgColor = Color.parseColor("#161B22")
        val borderColor = Color.parseColor("#30363D")
        val textPrimary = Color.parseColor("#E6EDF3")
        val textSecondary = Color.parseColor("#8B949E")

        window?.apply {
            statusBarColor = bgColor
            navigationBarColor = bgColor
        }

        val scroll = ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(bgColor)
            clipToPadding = false
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(20), dp(18), dp(28))
        }
        scroll.addView(
            root,
            ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        applySystemBarInsets(scroll)

        fun createCard(parent: LinearLayout): LinearLayout {
            val card = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(16), dp(14), dp(16), dp(14))
                background = GradientDrawable().apply {
                    setColor(cardBgColor)
                    cornerRadius = dp(12).toFloat()
                    setStroke(dp(1), borderColor)
                }
            }
            val lp = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            lp.bottomMargin = dp(12)
            parent.addView(card, lp)
            return card
        }

        fun addLabel(parent: LinearLayout, text: String, sizeSp: Float, color: Int, bold: Boolean = false, bottomDp: Int = 6): TextView {
            val tv = TextView(this).apply {
                this.text = text
                textSize = sizeSp
                setTextColor(color)
                if (bold) typeface = Typeface.DEFAULT_BOLD
            }
            val lp = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            lp.bottomMargin = dp(bottomDp)
            parent.addView(tv, lp)
            return tv
        }

        // 标题与包名
        addLabel(root, title, 23f, textPrimary, bold = true, bottomDp = 4)
        addLabel(root, "$pkgId  ·  v$version ($versionCode)", 13f, textSecondary, bottomDp = 14)

        // 卡片 1：实时 Xposed / LSPosed 激活状态
        val statusCard = createCard(root)
        addLabel(statusCard, "模块激活状态", 13f, textSecondary, bold = true, bottomDp = 8)
        statusBadgeView = TextView(this).apply {
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(10), dp(6), dp(10), dp(6))
        }.also { tv ->
            val lp = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
            lp.bottomMargin = dp(8)
            statusCard.addView(tv, lp)
        }
        statusDetailView = addLabel(statusCard, "", 12.5f, textSecondary, bottomDp = 2)

        // 卡片 2：模块元数据
        val infoCard = createCard(root)
        addLabel(infoCard, "模块信息", 13f, textSecondary, bold = true, bottomDp = 6)
        addLabel(infoCard, "作者: $author", 13.5f, textPrimary, bottomDp = 4)
        addLabel(infoCard, desc, 13.5f, textSecondary, bottomDp = 8)
        addLabel(
            infoCard,
            "运行时策略: REPL=${if (debugRepl) "开启" else "关闭"}  |  落盘日志=${if (sessionLog) "开启" else "关闭"}  |  架构=LibXposed 102",
            12f,
            textSecondary,
            bottomDp = 0,
        )

        // 卡片 3：作用域列表 + 快捷启动
        val scopeCard = createCard(root)
        addLabel(scopeCard, "作用域目标", 13f, textSecondary, bold = true, bottomDp = 8)
        scopeContainerView = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }.also {
            scopeCard.addView(
                it,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
        }

        // 提示卡片：如何自定义设置页
        val tipCard = createCard(root)
        addLabel(tipCard, "页面扩展提示", 13f, textSecondary, bold = true, bottomDp = 4)
        addLabel(
            tipCard,
            "当前为原生默认信息页（未启动 LuaJIT）。在项目中添加 src/page.lua 并使用 Ui.Page(...) 后重新 splyra build，即可替换为自定义图形设置界面，并通过 Ui.state(..., key) 与目标进程联动配置。",
            12.5f,
            textSecondary,
            bottomDp = 0,
        )

        updateNativeStatusAndScope(StubApp.xposedService)
        setContentView(scroll)
        scroll.requestApplyInsets()
    }

    private fun updateNativeStatusAndScope(svc: XposedService?) {
        val badge = statusBadgeView ?: return
        val detail = statusDetailView ?: return
        val scopeBox = scopeContainerView ?: return

        if (svc != null) {
            badge.text = "● 已激活 · ${svc.frameworkName} ${svc.frameworkVersion} (API ${svc.apiVersion})"
            badge.setTextColor(Color.parseColor("#3FB950"))
            badge.background = GradientDrawable().apply {
                setColor(Color.parseColor("#1B2E22"))
                cornerRadius = dp(8).toFloat()
                setStroke(dp(1), Color.parseColor("#2EA043"))
            }
            val remoteSupported = (svc.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
            detail.text = if (remoteSupported) {
                "RemotePreferences 跨进程配置同步可用，作用域变更将实时同步至目标进程。"
            } else {
                "当前框架不支持 RemotePreferences，将仅使用本地配置或静态作用域。"
            }
        } else {
            badge.text = "○ 未绑定 XposedService"
            badge.setTextColor(Color.parseColor("#D29922"))
            badge.background = GradientDrawable().apply {
                setColor(Color.parseColor("#2B2314"))
                cornerRadius = dp(8).toFloat()
                setStroke(dp(1), Color.parseColor("#9E6A03"))
            }
            detail.text = "请在 LSPosed 管理器中启用本模块并勾选目标作用域应用；若已激活请稍候或重开本页。"
        }

        val activeScopes = runCatching { svc?.scope }.getOrNull()?.takeIf { it.isNotEmpty() }
        val displayScopes = activeScopes ?: fallbackScopes
        scopeBox.removeAllViews()
        if (displayScopes.isEmpty()) {
            val emptyTv = TextView(this).apply {
                text = "未声明推荐作用域（请在 LSPosed 模块作用域手动勾选目标应用）"
                textSize = 13f
                setTextColor(Color.parseColor("#8B949E"))
            }
            scopeBox.addView(emptyTv)
            return
        }

        val sourceHint = if (activeScopes != null) "来自 LSPosed 已勾选作用域" else "来自模块打包 scope.list"
        val hintTv = TextView(this).apply {
            text = sourceHint
            textSize = 11.5f
            setTextColor(Color.parseColor("#8B949E"))
        }
        val hintLp = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        )
        hintLp.bottomMargin = dp(8)
        scopeBox.addView(hintTv, hintLp)

        for (pkg in displayScopes) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(0, dp(4), 0, dp(4))
            }
            val pkgTv = TextView(this).apply {
                text = "• $pkg"
                textSize = 13.5f
                setTextColor(Color.parseColor("#E6EDF3"))
            }
            row.addView(
                pkgTv,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
            )
            val launchBtn = Button(this).apply {
                text = "启动"
                textSize = 12f
                isAllCaps = false
                setTextColor(Color.parseColor("#FFFFFF"))
                setPadding(dp(12), dp(4), dp(12), dp(4))
                minHeight = 0
                minimumHeight = 0
                background = GradientDrawable().apply {
                    setColor(Color.parseColor("#1F6FEB"))
                    cornerRadius = dp(6).toFloat()
                }
                setOnClickListener { launchTargetPackage(pkg) }
            }
            row.addView(
                launchBtn,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
            scopeBox.addView(row)
        }
    }

    private fun launchTargetPackage(pkg: String) {
        val intent = try {
            packageManager.getLaunchIntentForPackage(pkg)
        } catch (_: PackageManager.NameNotFoundException) {
            null
        }
        if (intent == null) {
            Toast.makeText(this, "未安装或无启动入口: $pkg", Toast.LENGTH_SHORT).show()
            return
        }
        try {
            startActivity(intent)
        } catch (t: Throwable) {
            Toast.makeText(this, "启动失败: ${t.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun applySystemBarInsets(target: View) {
        if (Build.VERSION.SDK_INT >= 30) {
            target.setOnApplyWindowInsetsListener { v, insets ->
                val bars = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()
                )
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        } else {
            @Suppress("DEPRECATION")
            target.setOnApplyWindowInsetsListener { v, insets ->
                @Suppress("DEPRECATION")
                v.setPadding(
                    insets.systemWindowInsetLeft,
                    insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight,
                    insets.systemWindowInsetBottom,
                )
                insets
            }
        }
    }

    private fun readJsonAsset(name: String): JSONObject? {
        return try {
            assets.open(name).use { stream ->
                val text = BufferedReader(InputStreamReader(stream)).readText()
                JSONObject(text)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun readScopeList(): List<String> {
        return try {
            ZipFile(applicationInfo.sourceDir).use { zf ->
                val entry = zf.getEntry("META-INF/xposed/scope.list") ?: return emptyList()
                zf.getInputStream(entry).bufferedReader(Charsets.UTF_8).useLines { lines ->
                    lines.map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }.toList()
                }
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()
}
