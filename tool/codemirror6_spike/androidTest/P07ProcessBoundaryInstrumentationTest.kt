package com.example.observant

import android.content.Intent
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

@RunWith(AndroidJUnit4::class)
class P07ProcessBoundaryInstrumentationTest {
    private lateinit var device: UiDevice
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val targetContext get() = instrumentation.targetContext
    private val packageName get() = targetContext.packageName

    @Before
    fun setUp() {
        device = UiDevice.getInstance(instrumentation)
    }

    @Test
    fun forceStopBeforeCommitRollsBackUncommittedMarkdown() {
        runForceStop("Force Stop قبل Commit", "PRE_COMMIT_WAITING", "FORCE_STOP_BEFORE_COMMIT_RECOVERY_PASS")
    }

    @Test
    fun forceStopAfterCommitRetainsCommittedMarkdown() {
        runForceStop("Force Stop بعد Commit", "POST_COMMIT_WAITING", "FORCE_STOP_AFTER_COMMIT_RECOVERY_PASS")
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
        device.executeShellCommand("am force-stop $packageName")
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
        val intent = targetContext.packageManager.getLaunchIntentForPackage(packageName)
            ?: throw AssertionError("P07 QA launcher activity not found")
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        targetContext.startActivity(intent)
        assertTrue("P07 home screen did not open", device.wait(Until.hasObject(By.text("Observant P07 QA")), 20_000))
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
        assertTrue("Expected UI status not found: $label", device.wait(Until.hasObject(By.textContains(label)), 20_000))
    }

    private fun assertProcessStopped() {
        val deadline = SystemClock.uptimeMillis() + 15_000
        while (SystemClock.uptimeMillis() < deadline) {
            if (device.executeShellCommand("pidof $packageName").trim().isEmpty()) return
            SystemClock.sleep(250)
        }
        throw AssertionError("P07 app process did not terminate")
    }
}
