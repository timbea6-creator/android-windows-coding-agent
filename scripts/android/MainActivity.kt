package com.example.android_windows_coding_agent

import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "local_coding_agent/runtime_handoff"
        ).setMethodCallHandler { call, result ->
            if (call.method == "scanInstalledAgents") {
                val knownPackages = listOf(
                    "com.openai.chatgpt",
                    "com.anthropic.claude",
                    "com.google.android.apps.bard",
                    "com.microsoft.copilot",
                    "ai.perplexity.app.android",
                    "ai.poe.android"
                )
                val installed = knownPackages.mapNotNull { packageName ->
                    try {
                        val app = packageManager.getApplicationInfo(packageName, 0)
                        mapOf(
                            "package" to packageName,
                            "label" to app.loadLabel(packageManager).toString()
                        )
                    } catch (_: android.content.pm.PackageManager.NameNotFoundException) {
                        null
                    }
                }
                result.success(installed)
                return@setMethodCallHandler
            }

            if (call.method != "handoffCodeFile") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val sourcePath = call.argument<String>("path")
            val mimeType = call.argument<String>("mimeType")
            if (sourcePath == null || mimeType == null) {
                result.error("invalid_arguments", "A source path and MIME type are required.", null)
                return@setMethodCallHandler
            }

            try {
                val source = File(sourcePath)
                if (!source.isFile) {
                    result.error("missing_file", "The selected source file does not exist.", null)
                    return@setMethodCallHandler
                }
                val handoffDirectory = File(cacheDir, "runtime-handoff")
                if (!handoffDirectory.exists() && !handoffDirectory.mkdirs()) {
                    result.error("handoff_failed", "Could not create a temporary handoff folder.", null)
                    return@setMethodCallHandler
                }
                val safeName = source.name.replace(Regex("[^A-Za-z0-9._-]"), "_")
                val sharedFile = File(handoffDirectory, safeName)
                source.copyTo(sharedFile, overwrite = true)
                val uri = FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    sharedFile
                )
                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                    type = mimeType
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newUri(contentResolver, safeName, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                startActivity(Intent.createChooser(sendIntent, "Open with installed runtime"))
                result.success(true)
            } catch (error: Exception) {
                result.error("handoff_failed", error.message, null)
            }
        }
    }
}
