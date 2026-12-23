package vn.ota.partner_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** Giữ lại để không bị dọn giữa chừng, và để không chồng tiếng khi chuông gọi lại. */
    private var bell: Ringtone? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vn.ota.partner_app/alarm")
            .setMethodCallHandler { call, result ->
                if (call.method == "play") {
                    playBell()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    /** Âm thông báo mặc định của máy, theo âm lượng thông báo (như thông báo FCM). */
    private fun playBell() {
        val sound = bell ?: RingtoneManager.getRingtone(
            applicationContext,
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
        ) ?: return
        if (bell == null) {
            sound.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
        }
        bell = sound
        if (!sound.isPlaying) sound.play()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNewBookingChannel()
    }

    /**
     * Kênh "Đơn mới" mức cao (kêu, hiện trên màn hình). Máy chủ gửi FCM vào kênh này
     * (ANDROID_CHANNEL_ID trong backend/src/push/fcm.client.ts). Tạo lại nhiều lần không sao.
     */
    private fun createNewBookingChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            "new_bookings",
            "Đơn mới",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply { description = "Báo khi có khách đặt phòng trên app" }
        getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }
}
