package vn.ota.partner_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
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
