package com.kulipai.splyra.stub

import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject

/**
 * 独立 Xposed 模块的极简模块设置/信息页（由 LSPosed 模块详情点击跳转）。
 * 不依赖 AndroidX / Compose，也不注册桌面 LAUNCHER 图标。
 */
class StubInfoActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val meta = readJsonAsset("assets/splyra_standalone.json")
        val appLabel = packageManager.getApplicationLabel(applicationInfo).toString()
        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        val verCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.versionCode.toLong()
        }
        val verName = pkgInfo.versionName ?: "1.0.0"

        val author = meta.optString("author", "").ifBlank { "-" }
        val desc = meta.optString("description", "").ifBlank { "Built with Splyra" }
        val debugRepl = meta.optBoolean("debugRepl", false)
        val sessionLog = meta.optBoolean("sessionLog", false)
        val scopeLines = readScopeList()

        val root = ScrollView(this).apply {
            setBackgroundColor(Color.parseColor("#0F1117"))
            setPadding(dp(20), dp(28), dp(20), dp(28))
        }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            )
        }

        val titleView = TextView(this).apply {
            text = appLabel
            textSize = 22f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.parseColor("#F4F6FB"))
        }
        val subView = TextView(this).apply {
            text = "$packageName  •  v$verName ($verCode)"
            textSize = 13f
            setTextColor(Color.parseColor("#9BA3B4"))
            setPadding(0, dp(4), 0, dp(16))
        }
        container.addView(titleView)
        container.addView(subView)

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(16), dp(16), dp(16))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#181C26"))
                cornerRadius = dp(14).toFloat()
                setStroke(dp(1), Color.parseColor("#2A3040"))
            }
        }

        addRow(card, "简介", desc)
        addRow(card, "作者", author)
        addRow(card, "推荐作用域", if (scopeLines.isEmpty()) "未指定（在 LSPosed 手动勾选目标）" else scopeLines.joinToString("\n"))
        addRow(card, "安全策略", "内置包只读加载 | REPL: ${if (debugRepl) "开启" else "关闭"} | 落盘日志: ${if (sessionLog) "开启" else "关闭"}")

        container.addView(card)

        val footer = TextView(this).apply {
            text = "Powered by Splyra Standalone Engine (LibXposed API 102)"
            textSize = 11.5f
            gravity = Gravity.CENTER_HORIZONTAL
            setTextColor(Color.parseColor("#6E7687"))
            setPadding(0, dp(20), 0, 0)
        }
        container.addView(footer)

        root.addView(container)
        setContentView(root)
    }

    private fun addRow(parent: LinearLayout, label: String, value: String) {
        val lbl = TextView(this).apply {
            text = label
            textSize = 12f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.parseColor("#7AA2F7"))
            setPadding(0, dp(8), 0, dp(2))
        }
        val valView = TextView(this).apply {
            text = value
            textSize = 14f
            setTextColor(Color.parseColor("#E1E6F0"))
            setPadding(0, 0, 0, dp(6))
        }
        parent.addView(lbl)
        parent.addView(valView)
    }

    private fun readJsonAsset(entryName: String): JSONObject {
        val assetPath = entryName.removePrefix("assets/")
        return try {
            val text = assets.open(assetPath).bufferedReader().use { it.readText() }
            JSONObject(text)
        } catch (_: Throwable) {
            JSONObject()
        }
    }

    private fun readScopeList(): List<String> {
        return try {
            java.util.zip.ZipFile(applicationInfo.sourceDir).use { zip ->
                val e = zip.getEntry("META-INF/xposed/scope.list") ?: return emptyList()
                zip.getInputStream(e).bufferedReader().useLines { lines ->
                    lines.map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }.toList()
                }
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()
}
