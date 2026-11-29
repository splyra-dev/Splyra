package com.kulipai.splyra.settings

import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import com.kulipai.splyra.ui.theme.SplyraUiStyle
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONObject
import java.util.Locale

enum class AppLanguage(val label: String, val tag: String) {
    FOLLOW_SYSTEM("跟随系统", ""),
    ZH_CN("简体中文", "zh-CN"),
    EN("English", "en"),
    ;

    companion object {
        fun fromName(raw: String?): AppLanguage =
            entries.firstOrNull { it.name == raw } ?: FOLLOW_SYSTEM
    }
}

enum class AppThemeMode(val label: String) {
    FOLLOW_SYSTEM("跟随系统"),
    LIGHT("浅色模式"),
    DARK("深色模式"),
    ;

    companion object {
        fun fromName(raw: String?): AppThemeMode =
            entries.firstOrNull { it.name == raw } ?: FOLLOW_SYSTEM
    }
}

enum class StorageChannelMode(val label: String, val summary: String) {
    AUTO("自动优先", "优先使用 RemoteFile，不可用时回退 Android/media"),
    REMOTE_ONLY("仅 RemoteFile", "始终通过 LibXposed RemoteFile 传输"),
    MEDIA_SAF_ONLY("仅 Android/media", "始终写入 Android/media 目录，免 Root 通用"),
    ;

    companion object {
        fun fromName(raw: String?): StorageChannelMode =
            entries.firstOrNull { it.name == raw } ?: AUTO
    }
}

enum class PrivilegeMode(val label: String) {
    ROOTLESS("免 Root 模式"),
    ROOT("Root 提权模式"),
    ;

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
)

object SplyraSettings {
    private const val PREFS_NAME = "splyra_settings"
    private const val KEY_LANGUAGE = "language"
    private const val KEY_UI_STYLE = "ui_style"
    private const val KEY_THEME_MODE = "theme_mode"
    private const val KEY_DYNAMIC_COLOR = "dynamic_color"
    private const val KEY_STORAGE_CHANNEL = "storage_channel"
    private const val KEY_PRIVILEGE_MODE = "privilege_mode"
    private const val KEY_ROOT_GRANTED = "root_granted"
    private const val KEY_ROOT_DETAIL = "root_detail"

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

    private fun update(context: Context, transform: (SplyraSettingsState) -> SplyraSettingsState) {
        init(context)
        val next = transform(_state.value)
        _state.value = next
        prefs(context).edit()
            .putString(KEY_LANGUAGE, next.language.name)
            .putString(KEY_UI_STYLE, next.uiStyle.name)
            .putString(KEY_THEME_MODE, next.themeMode.name)
            .putBoolean(KEY_DYNAMIC_COLOR, next.dynamicColor)
            .putString(KEY_STORAGE_CHANNEL, next.storageChannel.name)
            .putString(KEY_PRIVILEGE_MODE, next.privilegeMode.name)
            .putBoolean(KEY_ROOT_GRANTED, next.rootGranted)
            .putString(KEY_ROOT_DETAIL, next.rootDetail)
            .apply()
    }

    fun setLanguage(context: Context, language: AppLanguage) {
        update(context) { it.copy(language = language) }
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

    fun exportJson(context: Context): String {
        val cur = current(context)
        return JSONObject().apply {
            put(KEY_LANGUAGE, cur.language.name)
            put(KEY_UI_STYLE, cur.uiStyle.name)
            put(KEY_THEME_MODE, cur.themeMode.name)
            put(KEY_DYNAMIC_COLOR, cur.dynamicColor)
            put(KEY_STORAGE_CHANNEL, cur.storageChannel.name)
            put(KEY_PRIVILEGE_MODE, cur.privilegeMode.name)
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
            update(context) { cur ->
                cur.copy(
                    language = lang,
                    uiStyle = style,
                    themeMode = theme,
                    dynamicColor = dynamic,
                    storageChannel = channel,
                    privilegeMode = priv,
                )
            }
            true
        }.getOrDefault(false)
    }

    fun wrapLocaleContext(base: Context): Context {
        return runCatching {
            val langName = base.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_LANGUAGE, null)
            val lang = AppLanguage.fromName(langName)
            if (lang == AppLanguage.FOLLOW_SYSTEM) return base
            val locale = Locale.forLanguageTag(lang.tag)
            Locale.setDefault(locale)
            val config = Configuration(base.resources.configuration)
            config.setLocale(locale)
            base.createConfigurationContext(config)
        }.getOrDefault(base)
    }
}
