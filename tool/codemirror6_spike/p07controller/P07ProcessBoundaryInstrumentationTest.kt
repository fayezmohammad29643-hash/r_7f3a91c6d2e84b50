package com.example.observant.p07controller

import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Runs in a separate controller package/process. Force-stopping or killing
 * Observant P07 QA therefore cannot kill the test runner itself.
 */
@RunWith(AndroidJUnit4::class)
class P07ProcessBoundaryInstrumentationTest {
    private lateinit var device: UiDevice

    // Keep this target separate from the controller package: force-stop must
    // never terminate the process that is orchestrating the test.
    private val qaPackage = "com.example.observant.p07qa"
    private val qaActivity = "$qaPackage/com.example.observant.MainActivity"

    @Before
    fun setUp() {
        device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    }

    @Test
    fun forceStopBeforeCommitRollsBackUncommittedMarkdown() {
        runForceStop(
            "Force Stop قبل Commit",
            "PRE_COMMIT_WAITING",
            "FORCE_STOP_BEFORE_COMMIT_RECOVERY_PASS",
        )
    }

    @Test
    fun forceStopAfterCommitRetainsCommittedMarkdown() {
        runForceStop(
            "Force Stop بعد Commit",
            "POST_COMMIT_WAITING",
            "FORCE_STOP_AFTER_COMMIT_RECOVERY_PASS",
        )
    }

    @Test
    fun processCrashBeforeCommitRollsBackUncommittedMarkdown() {
        runCrash("Crash قبل Commit", "CRASH_BEFORE_COMMIT_RECOVERY_PASS")
    }

    @Test
    fun processCrashAfterCommitRetainsCommittedMarkdown() {
        runCrash("Crash بعد Commit", "CRASH_AFTER_COMMIT_RECOVERY_PASS")
    }

    private fun runForceStop(button: String, waiting: String, recovered: String) {
        openQa()
        prepareBaseline()
        click(button)
        assertText(waiting)
        device.executeShellCommand("am force-stop $qaPackage")
        assertProcessStopped()
        openQa()
        assertText(recovered)
    }

    private fun runCrash(button: String, recovered: String) {
        openQa()
        prepareBaseline()
        click(button)
        assertProcessStopped()
        openQa()
        assertText(recovered)
    }

    private fun openQa() {
        // Each case starts from a clean task stack, without touching the
        // controller package that is hosting this instrumentation process.
        device.executeShellCommand("am force-stop $qaPackage")
        device.executeShellCommand(
            "am start -a android.intent.action.MAIN " +
                "-c android.intent.category.LAUNCHER -n $qaActivity",
        )
        assertTrue(
            "P07 QA home screen did not open",
            device.wait(Until.hasObject(By.text("Observant P07 QA")), 20_000),
        )
        click("اختبار تحطم العملية (Instrumentation)")
        assertText("P07 Process Crash QA")
        val initialized = device.wait(Until.hasObject(By.textContains("READY")), 20_000) ||
            device.wait(Until.hasObject(By.textContains("RECOVERY_")), 20_000)
        assertTrue("Process QA screen did not finish recovery inspection", initialized)
    }

    private fun prepareBaseline() {
        click("تهيئة سجل الاختبار")
        assertText("BASELINE_READY")
    }

    private fun click(label: String) {
        val selector = By.text(label)
        assertTrue("UI control not found: $label", device.wait(Until.hasObject(selector), 10_000))
        device.findObject(selector).click()
    }

    private fun assertText(label: String) {
        assertTrue(
            "Expected UI status not found: $label",
            device.wait(Until.hasObject(By.textContains(label)), 20_000),
        )
    }

    private fun assertProcessStopped() {
        val deadline = SystemClock.uptimeMillis() + 15_000
        while (SystemClock.uptimeMillis() < deadline) {
            if (device.executeShellCommand("pidof $qaPackage").trim().isEmpty()) return
            SystemClock.sleep(250)
        }
        throw AssertionError("P07 QA app process did not terminate")
    }
}
