package com.kulipai.splyra.ui.components

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.Folder
import top.yukonga.miuix.kmp.icon.extended.FolderFill
import top.yukonga.miuix.kmp.icon.extended.Home
import top.yukonga.miuix.kmp.icon.extended.Notes
import top.yukonga.miuix.kmp.icon.extended.NotesFill
import top.yukonga.miuix.kmp.icon.extended.Settings
import top.yukonga.miuix.kmp.icon.extended.Store

object SplyraTabIcons {

    val HomeOutlined: ImageVector by lazy {
        ImageVector.Builder(
            name = "TabHomeOutlined",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.9f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(3.2f, 10.6f)
                lineTo(10.8f, 4.1f)
                curveTo(11.5f, 3.5f, 12.5f, 3.5f, 13.2f, 4.1f)
                lineTo(20.8f, 10.6f)
                curveTo(21.25f, 11.0f, 21.5f, 11.55f, 21.5f, 12.15f)
                lineTo(21.5f, 18.2f)
                curveTo(21.5f, 19.75f, 20.25f, 21f, 18.7f, 21f)
                lineTo(15.2f, 21f)
                lineTo(15.2f, 16.4f)
                curveTo(15.2f, 14.65f, 13.75f, 13.2f, 12f, 13.2f)
                curveTo(10.25f, 13.2f, 8.8f, 14.65f, 8.8f, 16.4f)
                lineTo(8.8f, 21f)
                lineTo(5.3f, 21f)
                curveTo(3.75f, 21f, 2.5f, 19.75f, 2.5f, 18.2f)
                lineTo(2.5f, 12.15f)
                curveTo(2.5f, 11.55f, 2.75f, 11.0f, 3.2f, 10.6f)
                close()
            }
        }.build()
    }

    val HomeFilled: ImageVector
        get() = MiuixIcons.Home

    val ProjectsOutlined: ImageVector
        get() = MiuixIcons.Regular.Folder

    val ProjectsFilled: ImageVector
        get() = MiuixIcons.FolderFill

    val RepoOutlined: ImageVector
        get() = MiuixIcons.Regular.Store

    val RepoFilled: ImageVector by lazy {
        ImageVector.Builder(
            name = "TabStoreFilled",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                fill = SolidColor(Color.Black),
                pathFillType = PathFillType.EvenOdd,
            ) {
                moveTo(4.2f, 6.2f)
                curveTo(4.2f, 4.7f, 5.4f, 3.5f, 6.9f, 3.5f)
                lineTo(17.1f, 3.5f)
                curveTo(18.6f, 3.5f, 19.8f, 4.7f, 19.8f, 6.2f)
                lineTo(20.6f, 17.6f)
                curveTo(20.75f, 19.45f, 19.3f, 21f, 17.45f, 21f)
                lineTo(6.55f, 21f)
                curveTo(4.7f, 21f, 3.25f, 19.45f, 3.4f, 17.6f)
                close()
                // Cutout handle arch
                moveTo(9f, 9f)
                curveTo(9f, 10.65f, 10.35f, 12f, 12f, 12f)
                curveTo(13.65f, 12f, 15f, 10.65f, 15f, 9f)
                lineTo(13.6f, 9f)
                curveTo(13.6f, 9.88f, 12.88f, 10.6f, 12f, 10.6f)
                curveTo(11.12f, 10.6f, 10.4f, 9.88f, 10.4f, 9f)
                close()
            }
        }.build()
    }

    val LogsOutlined: ImageVector
        get() = MiuixIcons.Regular.Notes

    val LogsFilled: ImageVector
        get() = MiuixIcons.NotesFill

    val SettingsOutlined: ImageVector
        get() = MiuixIcons.Regular.Settings

    val SettingsFilled: ImageVector by lazy {
        ImageVector.Builder(
            name = "TabSettingsFilled",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                fill = SolidColor(Color.Black),
                pathFillType = PathFillType.EvenOdd,
            ) {
                // Rounded hexagon body matching Miuix Settings silhouette
                moveTo(10.65f, 2.75f)
                curveTo(11.48f, 2.27f, 12.52f, 2.27f, 13.35f, 2.75f)
                lineTo(19.35f, 6.21f)
                curveTo(20.18f, 6.69f, 20.7f, 7.58f, 20.7f, 8.54f)
                lineTo(20.7f, 15.46f)
                curveTo(20.7f, 16.42f, 20.18f, 17.31f, 19.35f, 17.79f)
                lineTo(13.35f, 21.25f)
                curveTo(12.52f, 21.73f, 11.48f, 21.73f, 10.65f, 21.25f)
                lineTo(4.65f, 17.79f)
                curveTo(3.82f, 17.31f, 3.3f, 16.42f, 3.3f, 15.46f)
                lineTo(3.3f, 8.54f)
                curveTo(3.3f, 7.58f, 3.82f, 6.69f, 4.65f, 6.21f)
                close()
                // Center hollow ring
                moveTo(12f, 8.6f)
                arcTo(3.4f, 3.4f, 0f, isMoreThanHalf = true, isPositiveArc = false, 12.01f, 8.6f)
                close()
            }
        }.build()
    }
}
