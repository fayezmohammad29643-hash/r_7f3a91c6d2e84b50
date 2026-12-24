# P07 Android process-boundary instrumentation

This suite exercises the actual Android app process and the SQLite transaction
boundary. It is intentionally limited to the isolated package
`com.example.observant.p07qa`; it does not target the production application.

## What is tested

The instrumentation runner performs four independent destructive cases:

1. Force Stop while the Markdown update is still inside the SQLite transaction.
   After relaunch, the previous committed body must remain.
2. Force Stop after the SQLite transaction future has completed. After relaunch,
   the new body must remain.
3. Abruptly kill the app process from the QA-only native Android channel before
   transaction completion. After relaunch, the previous committed body must remain.
4. Abruptly kill the app process after SQLite COMMIT has completed. After relaunch,
   the new body must remain.

Every recovery case also runs `PRAGMA integrity_check` and requires `ok`.
The instrumentation result is PASS only when both the exact expected body and
SQLite integrity check match. The in-app P07 JSON/HTML report imports the four
instrumentation outcomes after the app is opened again and the regular P07
repository suite is run.

## CI

The pull-request Android workflow builds the P07 QA APK, installs an API 35
Google APIs emulator image, runs `connectedDebugAndroidTest`, and uploads the
JUnit results plus the Android test APK as
`Observant-P07-Instrumentation-Results`.

## Physical Android device

A normal Android application cannot start instrumentation or force-stop another
package by itself. This is enforced by Android's security model. For a physical
device, install both APKs from the CI artifacts:

- `Observant-P07-QA-32bit.apk`
- `app-debug-androidTest.apk` (inside `Observant-P07-Instrumentation-Results`)

With USB debugging enabled and the device connected to a computer:

```bash
adb install -r Observant-P07-QA-32bit.apk
adb install -r app-debug-androidTest.apk
adb shell am instrument -w -r \
  com.example.observant.p07qa.test/androidx.test.runner.AndroidJUnitRunner
```

The runner opens the QA app, executes all four process-death scenarios, relaunches
the app, and fails the instrumentation run if recovery or SQLite integrity fails.
After it completes, open **Observant P07 QA** and run **Run P07 Tests** to create
the combined JSON/HTML report. The four destructive cases remain NOT_RUN until
the instrumentation runner has actually completed them.

Do not install this QA package over the production app. It has a separate
application ID and database sandbox by design.
