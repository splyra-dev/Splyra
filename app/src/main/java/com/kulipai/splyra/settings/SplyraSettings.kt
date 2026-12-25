package com.kulipai.splyra.settings

import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.content.res.Resources
import android.os.LocaleList
import androidx.annotation.StringRes
import com.kulipai.splyra.R
import com.kulipai.splyra.ui.editor.SymbolBarRepository
import com.kulipai.splyra.ui.theme.SplyraUiStyle
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.util.Locale

enum class AppLanguage(
    val label: String,
    val tag: String,
    @StringRes val labelRes: Int,
) {
    FOLLOW_SYSTEM("跟随系统", "", R.string.lang_follow_system),
    ZH_CN("简体中文", "zh-CN", R.string.lang_zh_cn),
    EN("English", "en", R.string.lang_en),
    ;

    fun displayLabel(context: Context): String = context.getString(labelRes)

    companion object {
        fun fromName(raw: String?): AppLanguage =
            entries.firstOrNull { it.name == raw } ?: FOLLOW_SYSTEM
    }
}

enum class AppThemeMode(@StringRes val labelRes: Int) {
    FOLLOW_SYSTEM(R.string.theme_follow_system),
    LIGHT(R.string.theme_light),
    DARK(R.string.theme_dark),
    ;

    fun displayLabel(context: Context): String = context.getString(labelRes)

    companion object {
        fun fromName(raw: String?): AppThemeMode =
            entries.firstOrNull { it.name == raw } ?: FOLLOW_SYSTEM
    }
}

enum class StorageChannelMode(
    @StringRes val labelRes: Int,
    @StringRes val summaryRes: Int,
) {
    AUTO(R.string.storage_auto_label, R.string.storage_auto_summary),
    REMOTE_ONLY(R.string.storage_remote_only_label, R.string.storage_remote_only_summary),
    MEDIA_SAF_ONLY(R.string.storage_media_saf_label, R.string.storage_media_saf_summary),
    ;

    fun displayLabel(context: Context): String = context.getString(labelRes)
    fun displaySummary(context: Context): String = context.getString(summaryRes)

    companion object {
        fun fromName(raw: String?): StorageChannelMode =
            entries.firstOrNull { it.name == raw } ?: AUTO
    }
}

enum class PrivilegeMode(@StringRes val labelRes: Int) {
    ROOTLESS(R.string.privilege_rootless),
    ROOT(R.string.privilege_root),
    ;

    fun displayLabel(context: Context): String = context.getString(labelRes)

    companion object {
        fun fromName(raw: String?): PrivilegeMode =
            entries.firstOrNull { it.name == raw } ?: ROOTLESS
    }
}

data class SplyraSettingsState(
    val language: AppLanguage = AppLanguage.FOLLOW_SYSTEM,
    val uiStyle: SplyraUiStyle = SplyraUiStyle.FUSION,
    val themeMode: AppThemeMode = AppThemeMode.FOLLOW_SYSTEM,
    val dynamicColor: Boolean = true,
    val storageChannel: StorageChannelMode = StorageChannelMode.AUTO,
    val privilegeMode: PrivilegeMode = PrivilegeMode.ROOTLESS,
    val rootGranted: Boolean = false,
    val rootDetail: String = "",
    val maxLogFiles: Int = 30,
)

object SplyraSettings {
    const val DEFAULT_MAX_LOG_FILES = 30
    private const val PREFS_NAME = "splyra_settings"
    private const val KEY_LANGUAGE = "language"
    private const val KEY_UI_STYLE = "ui_style"
    private const val KEY_THEME_MODE = "theme_mode"
    private const val KEY_DYNAMIC_COLOR = "dynamic_color"
    private const val KEY_STORAGE_CHANNEL = "storage_channel"
    private const val KEY_PRIVILEGE_MODE = "privilege_mode"
    private const val KEY_ROOT_GRANTED = "root_granted"
    private const val KEY_ROOT_DETAIL = "root_detail"
    private const val KEY_MAX_LOG_FILES = "max_log_files"
    private const val KEY_SYMBOL_BAR_CONFIG = "symbol_bar_config"

    @Volatile
    private var initialized = false

    private val _state = MutableStateFlow(SplyraSettingsState())
    val state: StateFlow<SplyraSettingsState> = _state.asStateFlow()

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun readFromPrefs(sp: SharedPreferences): SplyraSettingsState {
        val styleRaw = sp.getString(KEY_UI_STYLE, null)
        val style = SplyraUiStyle.entries.firstOrNull { it.name == styleRaw } ?: SplyraUiStyle.FUSION
        return SplyraSettingsState(
            language = AppLanguage.fromName(sp.getString(KEY_LANGUAGE, null)),
            uiStyle = style,
            themeMode = AppThemeMode.fromName(sp.getString(KEY_THEME_MODE, null)),
            dynamicColor = sp.getBoolean(KEY_DYNAMIC_COLOR, true),
            storageChannel = StorageChannelMode.fromName(sp.getString(KEY_STORAGE_CHANNEL, null)),
            privilegeMode = PrivilegeMode.fromName(sp.getString(KEY_PRIVILEGE_MODE, null)),
            rootGranted = sp.getBoolean(KEY_ROOT_GRANTED, false),
            rootDetail = sp.getString(KEY_ROOT_DETAIL, "") ?: "",
            maxLogFiles = sp.getInt(KEY_MAX_LOG_FILES, DEFAULT_MAX_LOG_FILES).coerceIn(0, 10000),
        )
    }

    fun init(context: Context) {
        if (initialized) return
        synchronized(this) {
            if (initialized) return
            _state.value = readFromPrefs(prefs(context))
            initialized = true
        }
    }

    fun current(context: Context): SplyraSettingsState {
        init(context)
        return _state.value
    }

    private fun update(
        context: Context,
        synchronous: Boolean = false,
        transform: (SplyraSettingsState) -> SplyraSettingsState,
    ) {
        init(context)
        val next = transform(_state.value)
        _state.value = next
        val editor = prefs(context).edit()
            .putString(KEY_LANGUAGE, next.language.name)
            .putString(KEY_UI_STYLE, next.uiStyle.name)
            .putString(KEY_THEME_MODE, next.themeMode.name)
            .putBoolean(KEY_DYNAMIC_COLOR, next.dynamicColor)
            .putString(KEY_STORAGE_CHANNEL, next.storageChannel.name)
            .putString(KEY_PRIVILEGE_MODE, next.privilegeMode.name)
            .putBoolean(KEY_ROOT_GRANTED, next.rootGranted)
            .putString(KEY_ROOT_DETAIL, next.rootDetail)
            .putInt(KEY_MAX_LOG_FILES, next.maxLogFiles.coerceIn(0, 10000))
        if (synchronous) {
            editor.commit()
        } else {
            editor.apply()
        }
    }

    fun setLanguage(context: Context, language: AppLanguage) {
        update(context, synchronous = true) { it.copy(language = language) }
    }

    fun setUiStyle(context: Context, style: SplyraUiStyle) {
        update(context) { it.copy(uiStyle = style) }
    }

    fun setThemeMode(context: Context, mode: AppThemeMode) {
        update(context) { it.copy(themeMode = mode) }
    }

    fun setDynamicColor(context: Context, enabled: Boolean) {
        update(context) { it.copy(dynamicColor = enabled) }
    }

    fun setStorageChannel(context: Context, channel: StorageChannelMode) {
        update(context) { it.copy(storageChannel = channel) }
    }

    fun setPrivilegeMode(context: Context, mode: PrivilegeMode) {
        update(context) { it.copy(privilegeMode = mode) }
    }

    fun setRootStatus(context: Context, granted: Boolean, detail: String) {
        update(context) { it.copy(rootGranted = granted, rootDetail = detail) }
    }

    fun setMaxLogFiles(context: Context, maxFiles: Int) {
        update(context) { it.copy(maxLogFiles = maxFiles.coerceIn(0, 10000)) }
    }

    fun exportJson(context: Context): String {
        val cur = current(context)
        return JSONObject().apply {
            put(KEY_LANGUAGE, cur.language.name)
            put(KEY_UI_STYLE, cur.uiStyle.name)
            put(KEY_THEME_MODE, cur.themeMode.name)
            put(KEY_DYNAMIC_COLOR, cur.dynamicColor)
            put(KEY_STORAGE_CHANNEL, cur.storageChannel.name)
            put(KEY_PRIVILEGE_MODE, cur.privilegeMode.name)
            put(KEY_MAX_LOG_FILES, cur.maxLogFiles)
            put(KEY_SYMBOL_BAR_CONFIG, SymbolBarRepository.exportJson(context))
        }.toString(2)
    }

    fun importJson(context: Context, rawJson: String): Boolean {
        return runCatching {
            val obj = JSONObject(rawJson)
            val lang = AppLanguage.fromName(obj.optString(KEY_LANGUAGE, null))
            val styleRaw = obj.optString(KEY_UI_STYLE, null)
            val style = SplyraUiStyle.entries.firstOrNull { it.name == styleRaw } ?: SplyraUiStyle.FUSION
            val theme = AppThemeMode.fromName(obj.optString(KEY_THEME_MODE, null))
            val dynamic = obj.optBoolean(KEY_DYNAMIC_COLOR, true)
            val channel = StorageChannelMode.fromName(obj.optString(KEY_STORAGE_CHANNEL, null))
            val priv = PrivilegeMode.fromName(obj.optString(KEY_PRIVILEGE_MODE, null))
            val maxLog = obj.optInt(KEY_MAX_LOG_FILES, DEFAULT_MAX_LOG_FILES).coerceIn(0, 10000)
            update(context) { cur ->
                cur.copy(
                    language = lang,
                    uiStyle = style,
                    themeMode = theme,
                    dynamicColor = dynamic,
                    storageChannel = channel,
                    privilegeMode = priv,
                    maxLogFiles = maxLog,
                )
            }
            val symbolBarRaw = obj.optString(KEY_SYMBOL_BAR_CONFIG, "")
            if (symbolBarRaw.isNotBlank()) {
                SymbolBarRepository.importJson(context, symbolBarRaw)
            }
            true
        }.getOrDefault(false)
    }

    fun wrapLocaleContext(base: Context): Context {
        return runCatching {
            val langName = base.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_LANGUAGE, null)
            val lang = AppLanguage.fromName(langName)
            val locale = if (lang == AppLanguage.FOLLOW_SYSTEM) {
                val systemLocales = Resources.getSystem().configuration.locales
                if (!systemLocales.isEmpty) systemLocales.get(0) else Locale.getDefault()
            } else {
                Locale.forLanguageTag(lang.tag)
            }
            Locale.setDefault(locale)
            val config = Configuration(base.resources.configuration)
            config.setLocales(LocaleList(locale))
            config.setLayoutDirection(locale)
            base.createConfigurationContext(config)
        }.getOrDefault(base)
    }
}
