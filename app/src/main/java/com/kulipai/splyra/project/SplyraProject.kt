package com.kulipai.splyra.project

import android.content.Context
import androidx.annotation.StringRes
import com.kulipai.splyra.R

import java.io.File

data class SplyraProject(
    val id: String,
    val dir: File,
    val name: String,
    val version: String,
    val targetPackage: String,
    val entry: String,
    val description: String,
    val lastModified: Long,
    val fileCount: Int,
    val logEnabled: Boolean = true,
)

enum class ProjectTemplate(
    val id: String,
    @StringRes val titleRes: Int,
    @StringRes val summaryRes: Int,
) {
    BASIC("basic", R.string.template_basic_title, R.string.template_basic_summary),
    UI("ui", R.string.template_ui_title, R.string.template_ui_summary),
    DEX("dex", R.string.template_dex_title, R.string.template_dex_summary),
    IL2CPP("il2cpp", R.string.template_il2cpp_title, R.string.template_il2cpp_summary),
    ;

    fun title(context: Context): String = context.getString(titleRes)
    fun summary(context: Context): String = context.getString(summaryRes)
}

data class ProjectFileNode(
    val file: File,
    val relativePath: String,
    val name: String,
    val isDirectory: Boolean,
    val depth: Int,
)

data class PushResult(
    val success: Boolean,
    val channel: String,
    val message: String,
)
