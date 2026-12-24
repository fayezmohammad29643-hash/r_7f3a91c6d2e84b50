# P07 Android process-boundary instrumentation

This suite exercises the real Android app process and SQLite transaction
boundary. It targets only the isolated package `com.example.observant.p07qa`,
which has a separate Android sandbox and database from production.

## What is tested

A separate controller application runs the UIAutomator suite. Its process is
not part of the QA app, so the QA app can be force-stopped or killed without
terminating the test runner.

1. Force Stop while the Markdown update is still inside the SQLite transaction.
   After relaunch, the previous committed body must remain.
2. Force Stop after the SQLite transaction future has completed. After relaunch,
   the new body must remain.
3. Abruptly kill the QA app process from the QA-only native Android channel
   before transaction completion. After relaunch, the previous committed body
   must remain.
4. Abruptly kill the QA app process after SQLite COMMIT has completed. After
   relaunch, the new body must remain.

Every recovery case also runs `PRAGMA integrity_check` and requires `ok`.
The instrumentation result is PASS only when both the exact expected body and
SQLite integrity check match. The in-app P07 JSON/HTML report imports all four
instrumentation outcomes after the app is opened again and the regular P07
repository suite is run.

## CI

The pull-request Android workflow builds:
- The ARM32 P07 QA APK for physical devices.
- An x86_64 P07 QA APK for the emulator.
- A separate Android instrumentation controller app and test APK.

It installs the x86_64 QA APK on an API 35 Google APIs emulator, runs
`:p07controller:connectedDebugAndroidTest`, and uploads JUnit results and the
controller APKs as `Observant-P07-Instrumentation-Results`. If the hosted
runner has no KVM device, CI explicitly enables the emulator's TCG software
CPU fallback rather than silently skipping the destructive suite.

## Physical Android device

A normal Android application cannot start instrumentation or force-stop another
package by itself. Android enforces this security boundary. For a physical device,
download these APKs from the CI artifacts:

- `Observant-P07-QA-32bit.apk`
- `p07controller-debug.apk`
- `p07controller-debug-androidTest.apk`

With USB debugging enabled and the device connected to a computer:

```bash
adb install -r Observant-P07-QA-32bit.apk
adb install -r p07controller-debug.apk
adb install -r p07controller-debug-androidTest.apk
adb shell am instrument -w -r \
  com.example.observant.p07controller.test/androidx.test.runner.AndroidJUnitRunner
```

The independent controller opens the QA app, executes all four process-death
scenarios, relaunches the QA app, and fails if recovery or SQLite integrity
checks fail. After it completes, open **Observant P07 QA** and run **Run P07
Tests** to create the combined JSON/HTML report. The destructive cases remain
NOT_RUN until the controller has actually completed them.

Do not install the QA package over production. It uses a separate application ID
and database sandbox by design.
