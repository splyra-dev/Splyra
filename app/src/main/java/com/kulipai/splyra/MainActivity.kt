package com.kulipai.splyra

import android.app.Activity
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.kulipai.splyra.app.App
import com.kulipai.splyra.storage.MediaSafStorage
import com.kulipai.splyra.ui.theme.SplyraTheme
import io.github.libxposed.service.XposedService

class MainActivity : ComponentActivity() {

    companion object {
        init {
            System.loadLibrary("splyra")
        }
    }

    external fun stringFromZig(): String

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val nativeBanner = runCatching { stringFromZig() }.getOrElse { "Unavailable: ${it.message}" }
        setContent {
            SplyraTheme {
                Scaffold(modifier = Modifier.fillMaxSize()) { innerPadding ->
                    SplyraHomeScreen(
                        nativeBanner = nativeBanner,
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(innerPadding),
                    )
                }
            }
        }
    }
}

@Composable
fun SplyraHomeScreen(
    nativeBanner: String,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    var lsposedService by remember { mutableStateOf(App.mService) }
    var mediaTreeUri by remember { mutableStateOf(MediaSafStorage.getAuthorizedTreeUri(context)) }
    var safMessage by remember { mutableStateOf<String?>(null) }

    DisposableEffect(Unit) {
        val listener = object : App.ServiceStateListener {
            override fun onServiceStateChanged(service: XposedService?) {
                lsposedService = service
            }
        }
        App.addServiceStateListener(listener, notifyImmediately = true)
        onDispose {
            App.removeServiceStateListener(listener)
        }
    }

    val mediaLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            val uri = result.data?.data
            if (uri != null && MediaSafStorage.saveGrantedTree(context, uri)) {
                mediaTreeUri = MediaSafStorage.getAuthorizedTreeUri(context)
                safMessage = "已保存 Android/media 持久化读写授权"
            } else {
                safMessage = "保存 SAF 持久化授权失败，请重试"
            }
        } else {
            safMessage = "已取消文件夹授权"
        }
    }

    Column(
        modifier = modifier.padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = "Splyra",
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
        )
        Text(
            text = nativeBanner,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )

        Card(modifier = Modifier.fillMaxWidth()) {
            Column(
                modifier = Modifier.padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = "LSPosed / LibXposed 状态 (Tier 1 首选通道)",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                val svc = lsposedService
                if (svc == null) {
                    Text(
                        text = "未绑定 XposedService（请在 LSPosed 中启用模块；或使用下方 Android/media 免 Root 通道）",
                        style = MaterialTheme.typography.bodySmall,
                    )
                } else {
                    val hasRemote = (svc.frameworkProperties and XposedService.PROP_CAP_REMOTE) != 0L
                    val remoteFiles = if (hasRemote) runCatching { svc.listRemoteFiles().size }.getOrNull() else null
                    Text(
                        text = "框架: ${svc.frameworkName} ${svc.frameworkVersion} (API ${svc.apiVersion})",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    Text(
                        text = "RemoteFile: " + if (hasRemote) "受支持 (${remoteFiles ?: "?"} 个文件)" else "不支持（将自动回退 Android/media）",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    Text(
                        text = "作用域 (${svc.scope.size}): " + (svc.scope.takeIf { it.isNotEmpty() }?.joinToString(", ") ?: "空"),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        }

        Card(modifier = Modifier.fillMaxWidth()) {
            Column(
                modifier = Modifier.padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = "Android/media 免 Root 通道 (SAF Tier 2)",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    text = if (mediaTreeUri != null) {
                        "状态: 已授权 ($mediaTreeUri)"
                    } else {
                        "状态: 未授权（仅需点一次「授权 Android/media」，即可免 Root 读写任意包下的 .splyra/）"
                    },
                    style = MaterialTheme.typography.bodySmall,
                )
                safMessage?.let { msg ->
                    Text(
                        text = msg,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary,
                    )
                }
                Spacer(modifier = Modifier.height(4.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = { mediaLauncher.launch(MediaSafStorage.buildMediaTreeIntent()) },
                    ) {
                        Text(if (mediaTreeUri == null) "授权 Android/media" else "重新授权")
                    }
                    if (mediaTreeUri != null) {
                        OutlinedButton(
                            onClick = {
                                MediaSafStorage.clearAuthorization(context)
                                mediaTreeUri = null
                                safMessage = "已清除 SAF 授权"
                            },
                        ) {
                            Text("清除授权")
                        }
                    }
                }
            }
        }
    }
}
