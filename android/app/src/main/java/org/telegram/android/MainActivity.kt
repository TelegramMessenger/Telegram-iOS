package org.telegram.android

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import org.telegram.android.theme.TelegramAppTheme
import org.telegram.android.ui.RootView

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The app is edge to edge; the system bars take their icons from the theme. The theme
        // follows the system, so the bars are resolved per theme, like `UIViewController`'s
        // `preferredStatusBarStyle` on iOS.
        setUpEdgeToEdge()
        setContent {
            TelegramAppTheme {
                RootView()
            }
        }
    }

    private fun setUpEdgeToEdge() {
        val night = resources.configuration.isNightModeActive()
        enableEdgeToEdge(
            statusBarStyle = if (night) {
                SystemBarStyle.dark(Color.TRANSPARENT)
            } else {
                SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
            },
            navigationBarStyle = if (night) {
                SystemBarStyle.dark(Color.TRANSPARENT)
            } else {
                SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
            },
        )
    }
}

/** `Configuration.isNightModeActive`, for the system bar style. */
private fun android.content.res.Configuration.isNightModeActive(): Boolean =
    (uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
        android.content.res.Configuration.UI_MODE_NIGHT_YES
