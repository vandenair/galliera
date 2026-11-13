package com.example.galliera

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Izinkan konten digambar di area poni/punch-hole pada sisi pendek
        // layar, baik system bar tampil maupun tersembunyi. Tanpa ini, mode
        // default membuat jendela menyusut di bawah poni saat status bar
        // disembunyikan (viewer video imersif) dan melebar lagi saat bar
        // muncul, sehingga video naik-turun di posisi portrait.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }
}
