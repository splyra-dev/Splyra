package com.kulipai.splyra.ui.navigation

enum class SplyraTab(
    val label: String,
    val isEnabled: Boolean,
) {
    HOME("主页", true),
    PROJECTS("项目", true),
    REPO("仓库", false),
    LOGS("日志", true),
    SETTINGS("设置", true);

    companion object {
        val visibleTabs: List<SplyraTab> = entries.filter { it.isEnabled }
    }
}
