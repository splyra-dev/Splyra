package com.kulipai.splyra.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp
import top.yukonga.miuix.kmp.basic.Icon
import top.yukonga.miuix.kmp.icon.MiuixIcons
import top.yukonga.miuix.kmp.icon.extended.File as MiuixFileIcon
import top.yukonga.miuix.kmp.theme.MiuixTheme

object SplyraEditorIcons {
    val Save: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraSave",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            // Outer floppy body outline
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.9f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(5f, 3f)
                lineTo(16.5f, 3f)
                lineTo(21f, 7.5f)
                lineTo(21f, 19f)
                curveTo(21f, 20.1f, 20.1f, 21f, 19f, 21f)
                lineTo(5f, 21f)
                curveTo(3.9f, 21f, 3f, 20.1f, 3f, 19f)
                lineTo(3f, 5f)
                curveTo(3f, 3.9f, 3.9f, 3f, 5f, 3f)
                close()
            }
            // Top shutter slot
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(8f, 3f)
                lineTo(8f, 8.5f)
                lineTo(15.5f, 8.5f)
                lineTo(15.5f, 3f)
            }
            // Bottom label pocket
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(7f, 21f)
                lineTo(7f, 14f)
                lineTo(17f, 14f)
                lineTo(17f, 21f)
            }
        }.build()
    }

    val ArrowUp: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraArrowUp",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(12f, 19f)
                lineTo(12f, 5f)
                moveTo(6f, 11f)
                lineTo(12f, 5f)
                lineTo(18f, 11f)
            }
        }.build()
    }

    val ArrowDown: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraArrowDown",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(12f, 5f)
                lineTo(12f, 19f)
                moveTo(6f, 13f)
                lineTo(12f, 19f)
                lineTo(18f, 13f)
            }
        }.build()
    }

    val WordWrap: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraWordWrap",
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
                // Top line
                moveTo(4f, 6f)
                lineTo(20f, 6f)
                // Middle line curving right and wrapping left
                moveTo(4f, 12f)
                lineTo(16.5f, 12f)
                curveTo(19f, 12f, 20.5f, 13.3f, 20.5f, 15f)
                curveTo(20.5f, 16.7f, 19f, 18f, 16.5f, 18f)
                lineTo(12.5f, 18f)
                // Left arrowhead
                moveTo(15f, 15.5f)
                lineTo(12.5f, 18f)
                lineTo(15f, 20.5f)
                // Bottom short line
                moveTo(4f, 18f)
                lineTo(8.5f, 18f)
            }
        }.build()
    }

    val DragHandle: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraDragHandle",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.0f,
                strokeLineCap = StrokeCap.Round,
            ) {
                moveTo(4f, 7f)
                lineTo(20f, 7f)
                moveTo(4f, 12f)
                lineTo(20f, 12f)
                moveTo(4f, 17f)
                lineTo(20f, 17f)
            }
        }.build()
    }

    val ExpandMore: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraExpandMore",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(6f, 9f)
                lineTo(12f, 15f)
                lineTo(18f, 9f)
            }
        }.build()
    }

    val ExpandLess: ImageVector by lazy {
        ImageVector.Builder(
            name = "SplyraExpandLess",
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(6f, 15f)
                lineTo(12f, 9f)
                lineTo(18f, 15f)
            }
        }.build()
    }
}

private val LuaIcon: ImageVector by lazy {
    ImageVector.Builder("LangLua", 24.dp, 24.dp, 24f, 24f).apply {
        // Dashed orbit arc (simplified sleek ring)
        path(
            stroke = SolidColor(Color(0xFF7B9CFF)),
            strokeLineWidth = 1.1f,
            strokeLineCap = StrokeCap.Round,
        ) {
            moveTo(19.5f, 12f)
            arcTo(7.5f, 7.5f, 0f, isMoreThanHalf = false, isPositiveArc = true, 12f, 19.5f)
            arcTo(7.5f, 7.5f, 0f, isMoreThanHalf = false, isPositiveArc = true, 4.5f, 12f)
            arcTo(7.5f, 7.5f, 0f, isMoreThanHalf = false, isPositiveArc = true, 12f, 4.5f)
        }
        // Main Lua planet circle (#2C2D72 / vibrant blue #3D5AFE)
        path(fill = SolidColor(Color(0xFF3F51B5))) {
            moveTo(12f, 5.5f)
            arcTo(6.5f, 6.5f, 0f, true, true, 11.99f, 5.5f)
            close()
        }
        // Bright inner hole / crescent circle
        path(fill = SolidColor(Color.White)) {
            moveTo(14.3f, 8.2f)
            arcTo(1.8f, 1.8f, 0f, true, true, 14.29f, 8.2f)
            close()
        }
        // Outer satellite moon
        path(fill = SolidColor(Color(0xFF64B5F6))) {
            moveTo(19.2f, 3.2f)
            arcTo(1.7f, 1.7f, 0f, true, true, 19.19f, 3.2f)
            close()
        }
    }.build()
}

private val JsonIcon: ImageVector by lazy {
    ImageVector.Builder("LangJson", 24.dp, 24.dp, 24f, 24f).apply {
        // Left curly brace {
        path(
            stroke = SolidColor(Color(0xFFF5A623)),
            strokeLineWidth = 2.1f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(9f, 5f)
            curveTo(7f, 5f, 6.5f, 6f, 6.5f, 7.5f)
            lineTo(6.5f, 10f)
            curveTo(6.5f, 11.2f, 5.5f, 12f, 4.2f, 12f)
            curveTo(5.5f, 12f, 6.5f, 12.8f, 6.5f, 14f)
            lineTo(6.5f, 16.5f)
            curveTo(6.5f, 18f, 7f, 19f, 9f, 19f)
        }
        // Right curly brace }
        path(
            stroke = SolidColor(Color(0xFFFFCA28)),
            strokeLineWidth = 2.1f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(15f, 5f)
            curveTo(17f, 5f, 17.5f, 6f, 17.5f, 7.5f)
            lineTo(17.5f, 10f)
            curveTo(17.5f, 11.2f, 18.5f, 12f, 19.8f, 12f)
            curveTo(18.5f, 12f, 17.5f, 12.8f, 17.5f, 14f)
            lineTo(17.5f, 16.5f)
            curveTo(17.5f, 18f, 17f, 19f, 15f, 19f)
        }
        // Center dots
        path(fill = SolidColor(Color(0xFFFFB300))) {
            moveTo(10.8f, 11.2f)
            horizontalLineTo(12.2f)
            verticalLineTo(12.8f)
            horizontalLineTo(10.8f)
            close()
            moveTo(12.8f, 11.2f)
            horizontalLineTo(14.2f)
            verticalLineTo(12.8f)
            horizontalLineTo(12.8f)
            close()
        }
    }.build()
}

private val XmlIcon: ImageVector by lazy {
    ImageVector.Builder("LangXml", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFFFF7043)),
            strokeLineWidth = 2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(8f, 7.5f)
            lineTo(3.5f, 12f)
            lineTo(8f, 16.5f)
            moveTo(16f, 7.5f)
            lineTo(20.5f, 12f)
            lineTo(16f, 16.5f)
            moveTo(13.5f, 5.5f)
            lineTo(10.5f, 18.5f)
        }
    }.build()
}

private val MarkdownIcon: ImageVector by lazy {
    ImageVector.Builder("LangMarkdown", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFF42A5F5)),
            strokeLineWidth = 1.8f,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(3.5f, 6f)
            horizontalLineTo(20.5f)
            verticalLineTo(18f)
            horizontalLineTo(3.5f)
            close()
        }
        path(
            stroke = SolidColor(Color(0xFF42A5F5)),
            strokeLineWidth = 1.8f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(6.5f, 15f)
            lineTo(6.5f, 9f)
            lineTo(9.2f, 12.2f)
            lineTo(11.9f, 9f)
            lineTo(11.9f, 15f)
            moveTo(16.2f, 9f)
            lineTo(16.2f, 15f)
            moveTo(14.3f, 13f)
            lineTo(16.2f, 15f)
            lineTo(18.1f, 13f)
        }
    }.build()
}

private val AndroidPkgIcon: ImageVector by lazy {
    ImageVector.Builder("LangAndroid", 24.dp, 24.dp, 24f, 24f).apply {
        path(fill = SolidColor(Color(0xFF3DDC84))) {
            moveTo(6f, 14f)
            curveTo(6f, 10.7f, 8.7f, 8f, 12f, 8f)
            curveTo(15.3f, 8f, 18f, 10.7f, 18f, 14f)
            lineTo(18f, 18.5f)
            curveTo(18f, 19.3f, 17.3f, 20f, 16.5f, 20f)
            lineTo(7.5f, 20f)
            curveTo(6.7f, 20f, 6f, 19.3f, 6f, 18.5f)
            close()
        }
        path(
            stroke = SolidColor(Color(0xFF3DDC84)),
            strokeLineWidth = 1.7f,
            strokeLineCap = StrokeCap.Round,
        ) {
            moveTo(8.5f, 8.5f)
            lineTo(6.8f, 5.5f)
            moveTo(15.5f, 8.5f)
            lineTo(17.2f, 5.5f)
        }
        path(fill = SolidColor(Color(0xFF0E291A))) {
            moveTo(9.3f, 12.2f)
            arcTo(0.9f, 0.9f, 0f, true, true, 9.29f, 12.2f)
            close()
            moveTo(14.7f, 12.2f)
            arcTo(0.9f, 0.9f, 0f, true, true, 14.69f, 12.2f)
            close()
        }
    }.build()
}

private val SlyBundleIcon: ImageVector by lazy {
    ImageVector.Builder("LangSly", 24.dp, 24.dp, 24f, 24f).apply {
        path(fill = SolidColor(Color(0xFFD99ECA))) {
            moveTo(12f, 3.5f)
            lineTo(20f, 8f)
            lineTo(20f, 16f)
            lineTo(12f, 20.5f)
            lineTo(4f, 16f)
            lineTo(4f, 8f)
            close()
        }
        path(
            stroke = SolidColor(Color(0xFF281125)),
            strokeLineWidth = 1.6f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(4f, 8f)
            lineTo(12f, 12.2f)
            lineTo(20f, 8f)
            moveTo(12f, 12.2f)
            lineTo(12f, 20.5f)
        }
    }.build()
}

private val NativeLibIcon: ImageVector by lazy {
    ImageVector.Builder("LangNative", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFF26A69A)),
            strokeLineWidth = 1.9f,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(7f, 7f)
            horizontalLineTo(17f)
            verticalLineTo(17f)
            horizontalLineTo(7f)
            close()
        }
        path(fill = SolidColor(Color(0xFF4DB6AC))) {
            moveTo(10f, 10f)
            horizontalLineTo(14f)
            verticalLineTo(14f)
            horizontalLineTo(10f)
            close()
        }
        path(
            stroke = SolidColor(Color(0xFF26A69A)),
            strokeLineWidth = 1.7f,
            strokeLineCap = StrokeCap.Round,
        ) {
            moveTo(10f, 4f)
            lineTo(10f, 7f)
            moveTo(14f, 4f)
            lineTo(14f, 7f)
            moveTo(10f, 17f)
            lineTo(10f, 20f)
            moveTo(14f, 17f)
            lineTo(14f, 20f)
            moveTo(4f, 10f)
            lineTo(7f, 10f)
            moveTo(4f, 14f)
            lineTo(7f, 14f)
            moveTo(17f, 10f)
            lineTo(20f, 10f)
            moveTo(17f, 14f)
            lineTo(20f, 14f)
        }
    }.build()
}

private val KotlinIcon: ImageVector by lazy {
    ImageVector.Builder("LangKotlin", 24.dp, 24.dp, 24f, 24f).apply {
        path(fill = SolidColor(Color(0xFF7F52FF))) {
            moveTo(4f, 4f)
            lineTo(20f, 4f)
            lineTo(12f, 12f)
            lineTo(20f, 20f)
            lineTo(4f, 20f)
            close()
        }
        path(fill = SolidColor(Color(0xFFC711E1))) {
            moveTo(4f, 4f)
            lineTo(12.5f, 4f)
            lineTo(4f, 12.5f)
            close()
        }
    }.build()
}

private val JavaIcon: ImageVector by lazy {
    ImageVector.Builder("LangJava", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFFEA2D2E)),
            strokeLineWidth = 1.8f,
            strokeLineCap = StrokeCap.Round,
        ) {
            moveTo(10.5f, 4f)
            curveTo(9f, 5.5f, 12f, 6.5f, 10.5f, 8.5f)
            moveTo(14f, 4.5f)
            curveTo(12.5f, 6f, 15.2f, 7f, 13.8f, 9f)
        }
        path(
            stroke = SolidColor(Color(0xFF5382A1)),
            strokeLineWidth = 1.9f,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(6.5f, 11f)
            horizontalLineTo(16.5f)
            verticalLineTo(15f)
            curveTo(16.5f, 17.8f, 14.5f, 19.5f, 11.5f, 19.5f)
            curveTo(8.5f, 19.5f, 6.5f, 17.8f, 6.5f, 15f)
            close()
            moveTo(16.5f, 12f)
            horizontalLineTo(18.5f)
            curveTo(19.6f, 12f, 20.2f, 12.8f, 20.2f, 13.8f)
            curveTo(20.2f, 14.8f, 19.6f, 15.5f, 18.5f, 15.5f)
            horizontalLineTo(16.5f)
        }
    }.build()
}

private val ShellIcon: ImageVector by lazy {
    ImageVector.Builder("LangShell", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFF4EAA25)),
            strokeLineWidth = 1.8f,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(3.5f, 5f)
            horizontalLineTo(20.5f)
            verticalLineTo(19f)
            horizontalLineTo(3.5f)
            close()
        }
        path(
            stroke = SolidColor(Color(0xFF66BB6A)),
            strokeLineWidth = 1.9f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(7f, 9.5f)
            lineTo(10.2f, 12f)
            lineTo(7f, 14.5f)
            moveTo(12f, 14.5f)
            lineTo(16.5f, 14.5f)
        }
    }.build()
}

private val ZigIcon: ImageVector by lazy {
    ImageVector.Builder("LangZig", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFFF7A41D)),
            strokeLineWidth = 2.2f,
            strokeLineCap = StrokeCap.Round,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(6f, 7f)
            horizontalLineTo(17.5f)
            lineTo(6.5f, 17f)
            horizontalLineTo(18f)
            moveTo(4f, 10f)
            verticalLineTo(18f)
            moveTo(20f, 6f)
            verticalLineTo(14f)
        }
    }.build()
}

private val ImageFileIcon: ImageVector by lazy {
    ImageVector.Builder("LangImage", 24.dp, 24.dp, 24f, 24f).apply {
        path(
            stroke = SolidColor(Color(0xFFAB47BC)),
            strokeLineWidth = 1.8f,
            strokeLineJoin = StrokeJoin.Round,
        ) {
            moveTo(4f, 5f)
            horizontalLineTo(20f)
            verticalLineTo(19f)
            horizontalLineTo(4f)
            close()
        }
        path(fill = SolidColor(Color(0xFFCE93D8))) {
            moveTo(6f, 17f)
            lineTo(10.5f, 11.5f)
            lineTo(14f, 15f)
            lineTo(16f, 13f)
            lineTo(18.5f, 17f)
            close()
        }
        path(fill = SolidColor(Color(0xFFE1BEE7))) {
            moveTo(15.5f, 9.5f)
            arcTo(1.3f, 1.3f, 0f, true, true, 15.49f, 9.5f)
            close()
        }
    }.build()
}

@Composable
fun FileTypeIcon(
    fileName: String,
    modifier: Modifier = Modifier,
) {
    val ext = fileName.substringAfterLast('.', "").lowercase()
    val vector = when (ext) {
        "lua", "luac" -> LuaIcon
        "json" -> JsonIcon
        "md", "markdown" -> MarkdownIcon
        "xml" -> XmlIcon
        "apk", "dex", "jar" -> AndroidPkgIcon
        "sly" -> SlyBundleIcon
        "so", "a", "c", "cpp", "cc", "h", "hpp" -> NativeLibIcon
        "kt", "kts" -> KotlinIcon
        "java" -> JavaIcon
        "sh", "bash", "zsh" -> ShellIcon
        "zig" -> ZigIcon
        "png", "jpg", "jpeg", "webp", "svg", "gif" -> ImageFileIcon
        else -> null
    }
    if (vector != null) {
        Icon(
            imageVector = vector,
            contentDescription = null,
            modifier = modifier,
            tint = Color.Unspecified,
        )
    } else {
        Icon(
            imageVector = MiuixIcons.MiuixFileIcon,
            contentDescription = null,
            modifier = modifier,
            tint = MiuixTheme.colorScheme.onSurfaceVariantSummary,
        )
    }
}
