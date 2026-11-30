package com.kulipai.splyra.ui.navigation

import androidx.annotation.StringRes
import com.kulipai.splyra.R

enum class SplyraTab(
    @StringRes val labelRes: Int,
    val isEnabled: Boolean,
) {
    HOME(R.string.tab_home, true),
    PROJECTS(R.string.tab_projects, true),
    REPO(R.string.tab_repo, false),
    LOGS(R.string.tab_logs, true),
    SETTINGS(R.string.tab_settings, true);

    companion object {
        val visibleTabs: List<SplyraTab> = entries.filter { it.isEnabled }
    }
}
