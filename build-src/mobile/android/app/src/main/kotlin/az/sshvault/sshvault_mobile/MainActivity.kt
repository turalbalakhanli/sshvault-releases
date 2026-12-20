package az.sshvault.sshvault_mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sshvault/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "rdpTls" -> {
                    val host = call.argument<String>("host")!!; val port = call.argument<Int>("port")!!
                    val pcb = call.argument<ByteArray>("pcb"); val x224 = call.argument<ByteArray>("x224")!!
                    Thread {
                        val r = RdpTls.open(host, port, pcb, x224)
                        runOnUiThread { result.success(r) }
                    }.start()
                }
                "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                "openInstallSettings" -> {
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    result.success(true)
                }
                "install" -> {
                    val file = File(call.argument<String>("path")!!)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success(true)
                }
                "openRdp" -> {
                    // 1) hand the .rdp file to an installed RDP client, 2) try the rdp:// URI, 3) open the store page
                    val file = File(call.argument<String>("path")!!)
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    val view = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/x-rdp")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    try { startActivity(view); result.success("file") } catch (e: ActivityNotFoundException) {
                        val host = call.argument<String>("host") ?: ""; val port = call.argument<String>("port") ?: "3389"; val user = call.argument<String>("user") ?: ""
                        val rdpUri = Uri.parse("rdp://full%20address=s:" + Uri.encode("$host:$port") + (if (user.isNotEmpty()) "&username=s:" + Uri.encode(user) else ""))
                        try { startActivity(Intent(Intent.ACTION_VIEW, rdpUri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); result.success("uri") } catch (e2: ActivityNotFoundException) {
                            val pkg = "com.microsoft.rdc.androidx"
                            try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pkg")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                            catch (e3: ActivityNotFoundException) { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pkg")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                            result.success("store")
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
