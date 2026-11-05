package com.nexo.player.baselineprofile

import androidx.benchmark.macro.junit4.BaselineProfileRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Direction
import androidx.test.uiautomator.Until
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BaselineProfileGenerator {
    @get:Rule
    val baselineProfileRule = BaselineProfileRule()

    @Test
    fun generate() {
        val targetPackage = InstrumentationRegistry.getArguments()
            .getString("targetPackage", "com.nexo.player.dev")

        baselineProfileRule.collect(
            packageName = targetPackage,
            includeInStartupProfile = true,
        ) {
            pressHome()
            startActivityAndWait()

            // El recorrido demo es local y determinista: perfila inicio,
            // navegación, tarjetas y desplazamiento sin credenciales.
            val demo = device.wait(
                Until.findObject(By.text("Explorar modo demostración")),
                15_000,
            )
            demo?.click()
            device.waitForIdle()

            device.findObject(By.scrollable(true))?.apply {
                repeat(4) {
                    fling(Direction.DOWN)
                    device.waitForIdle()
                }
            }

            val content = device.wait(
                Until.findObject(By.text("Contenido demo")),
                5_000,
            )
            content?.click()
            device.waitForIdle()
        }
    }
}
