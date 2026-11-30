package com.kulipai.splyra.ui.components.contributors

import android.content.Context
import androidx.annotation.StringRes
import androidx.compose.ui.graphics.Color
import com.kulipai.splyra.R
import org.json.JSONArray

internal data class ContributorRole(
    val key: String,
    val label: String,
    val tint: Color,
)

internal data class ContributorSnapshot(
    val login: String,
    val name: String,
    val profileUrl: String,
    val avatarAssetPath: String?,
    val summaryKey: String?,
    val summaryFallback: String?,
    val contributions: Int,
    val roleKeys: List<String>,
)

internal data class ContributorProfile(
    val login: String,
    val name: String,
    val profileUrl: String,
    val avatarAssetPath: String?,
    val summary: String,
    val contributions: Int,
    val roles: List<ContributorRole>,
)

internal fun loadContributorSnapshots(context: Context): List<ContributorSnapshot> {
    val payload = runCatching {
        context.assets.open(CONTRIBUTORS_ASSET_FILE_NAME)
            .bufferedReader(Charsets.UTF_8)
            .use { it.readText() }
    }.getOrNull() ?: return emptyList()

    return runCatching {
        val array = JSONArray(payload)
        buildList(array.length()) {
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val login = item.optString("login").trim()
                if (login.isBlank()) continue
                val name = item.optString("name").trim().ifBlank { login }
                val profileUrl = if (item.has("profileUrl")) {
                    item.optString("profileUrl").trim()
                } else {
                    "https://github.com/$login"
                }
                add(
                    ContributorSnapshot(
                        login = login,
                        name = name,
                        profileUrl = profileUrl,
                        avatarAssetPath = item.optString("avatarAssetPath").trim().ifBlank { null },
                        summaryKey = item.optString("summaryKey").trim().ifBlank { null },
                        summaryFallback = item.optString("summary").trim().ifBlank { null },
                        contributions = item.optInt("contributions", 0).coerceAtLeast(0),
                        roleKeys = item.optJSONArray("roleKeys").toStringList(),
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())
}

@StringRes
internal fun resolveContributorSummaryRes(summaryKey: String?): Int? = when (summaryKey) {
    "contributor_summary_kulipai" -> R.string.contributor_summary_kulipai
    else -> null
}

internal fun contributorRoleForKey(key: String): ContributorRole = when (key.lowercase()) {
    "zig" -> ContributorRole("zig", "Zig", Color(0xFFF7A41D))
    "lua" -> ContributorRole("lua", "LuaJIT", Color(0xFF3B82F6))
    "kotlin" -> ContributorRole("kotlin", "Kotlin", Color(0xFF7F52FF))
    "ui" -> ContributorRole("ui", "UI", Color(0xFFF24E1E))
    "xposed" -> ContributorRole("xposed", "Xposed", Color(0xFF10B981))
    "cpp" -> ContributorRole("cpp", "C++", Color(0xFF00599C))
    "security" -> ContributorRole("security", "Security", Color(0xFFD32F2F))
    "docs" -> ContributorRole("docs", "Docs", Color(0xFF6366F1))
    "i18n" -> ContributorRole("i18n", "i18n", Color(0xFFEC4899))
    "tester", "qa" -> ContributorRole("qa", "QA", Color(0xFF14B8A6))
    "bug", "bug_report" -> ContributorRole("bug_report", "Bug Hunter", Color(0xFFF97316))
    "design", "idea" -> ContributorRole("design", "Design", Color(0xFFA855F7))
    "community" -> ContributorRole("community", "Community", Color(0xFF06B6D4))
    else -> ContributorRole(key.lowercase(), key, Color(0xFF64748B))
}

private fun JSONArray?.toStringList(): List<String> {
    if (this == null) return emptyList()
    return buildList(length()) {
        for (index in 0 until length()) {
            val value = optString(index).trim()
            if (value.isNotEmpty()) add(value)
        }
    }
}

private const val CONTRIBUTORS_ASSET_FILE_NAME = "splyra_contributors.json"
