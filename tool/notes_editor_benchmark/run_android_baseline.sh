#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

: "${DEVICE_ID:?Set DEVICE_ID to the connected physical Android device ID (adb devices)}"
EXPECTED_DEVICE_MODEL="${EXPECTED_DEVICE_MODEL:-RMX3231}"
EXPECTED_ANDROID_RELEASE="${EXPECTED_ANDROID_RELEASE:-11}"
ANDROID_APP_ID="${ANDROID_APP_ID:-com.example.observant}"
OUTPUT_ROOT="${OUTPUT_ROOT:-${TMPDIR:-/tmp}/observant-textfield-baseline}"
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)"
OUTPUT_DIR="$OUTPUT_ROOT/$RUN_ID"
mkdir -p "$OUTPUT_DIR"

for executable in git adb flutter dart node npm python3 java; do
  command -v "$executable" >/dev/null 2>&1 || {
    echo "Required executable not found: $executable" >&2
    exit 1
  }
done

FLUTTER_VERSION_LINE="$(flutter --version | head -n 1)"
DART_VERSION_LINE="$(dart --version 2>&1)"
if [[ "$FLUTTER_VERSION_LINE" != *"Flutter 3.47.5"* ]]; then
  echo "Expected Flutter 3.47.5 stable; got: $FLUTTER_VERSION_LINE" >&2
  exit 1
fi
if [[ "$DART_VERSION_LINE" != *"Dart SDK version: 3.13.4"* ]]; then
  echo "Expected Dart 3.13.4; got: $DART_VERSION_LINE" >&2
  exit 1
fi
JAVA_VERSION_LINE="$(java -version 2>&1 | head -n 1)"
if [[ "$JAVA_VERSION_LINE" != *'"17.'* ]]; then
  echo "Expected JDK 17; got: $JAVA_VERSION_LINE" >&2
  exit 1
fi
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
if [[ "$NODE_MAJOR" != "22" ]]; then
  echo "Expected Node.js 22; got: $(node --version)" >&2
  exit 1
fi

if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
  echo "Run the benchmark from a clean checkout. It creates a disposable Git worktree." >&2
  exit 1
fi

COMMIT_SHA="$(git rev-parse HEAD)"
WORKTREE_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/observant-baseline-worktree.XXXXXX")"
WORKTREE="$WORKTREE_PARENT/source"

cleanup() {
  cd "$REPO_ROOT"
  git worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
  rm -rf "$WORKTREE_PARENT"
}
trap cleanup EXIT

adb -s "$DEVICE_ID" get-state | grep -qx device

MANUFACTURER="$(adb -s "$DEVICE_ID" shell getprop ro.product.manufacturer | tr -d '\r')"
MODEL="$(adb -s "$DEVICE_ID" shell getprop ro.product.model | tr -d '\r')"
ANDROID_RELEASE="$(adb -s "$DEVICE_ID" shell getprop ro.build.version.release | tr -d '\r')"
ANDROID_API="$(adb -s "$DEVICE_ID" shell getprop ro.build.version.sdk | tr -d '\r')"
FINGERPRINT="$(adb -s "$DEVICE_ID" shell getprop ro.build.fingerprint | tr -d '\r')"
DEFAULT_IME="$(adb -s "$DEVICE_ID" shell settings get secure default_input_method | tr -d '\r')"
IME_PACKAGE="${DEFAULT_IME%%/*}"
IME_VERSION="unavailable"
if [[ -n "$IME_PACKAGE" && "$IME_PACKAGE" != "null" ]]; then
  IME_VERSION="$(adb -s "$DEVICE_ID" shell dumpsys package "$IME_PACKAGE" 2>/dev/null \
    | sed -n 's/^[[:space:]]*versionName=//p' | head -n 1 | tr -d '\r')"
  IME_VERSION="${IME_VERSION:-unavailable}"
fi
POWER_SAVE_MODE="$(adb -s "$DEVICE_ID" shell settings get global low_power | tr -d '\r')"
FONT_SCALE="$(adb -s "$DEVICE_ID" shell settings get system font_scale | tr -d '\r')"
WINDOW_SIZE="$(adb -s "$DEVICE_ID" shell wm size | tr -d '\r')"
WINDOW_DENSITY="$(adb -s "$DEVICE_ID" shell wm density | tr -d '\r')"

if [[ "$MODEL" != *"$EXPECTED_DEVICE_MODEL"* ]]; then
  echo "Expected physical model containing '$EXPECTED_DEVICE_MODEL'; got '$MODEL'." >&2
  echo "Override EXPECTED_DEVICE_MODEL only when intentionally changing the baseline device." >&2
  exit 1
fi
if [[ "$ANDROID_RELEASE" != "$EXPECTED_ANDROID_RELEASE" ]]; then
  echo "Expected Android $EXPECTED_ANDROID_RELEASE; got '$ANDROID_RELEASE'." >&2
  echo "Override EXPECTED_ANDROID_RELEASE only when intentionally changing the baseline platform." >&2
  exit 1
fi
if [[ "$(adb -s "$DEVICE_ID" shell getprop ro.kernel.qemu | tr -d '\r')" == "1" ]]; then
  echo "A physical Android device is required; emulator runs are not accepted." >&2
  exit 1
fi

{
  echo "run_id=$RUN_ID"
  echo "commit=$COMMIT_SHA"
  echo "device_id=$DEVICE_ID"
  echo "manufacturer=$MANUFACTURER"
  echo "model=$MODEL"
  echo "android_release=$ANDROID_RELEASE"
  echo "android_api=$ANDROID_API"
  echo "build_fingerprint=$FINGERPRINT"
  echo "default_ime=$DEFAULT_IME"
  echo "ime_package=$IME_PACKAGE"
  echo "ime_version=$IME_VERSION"
  echo "power_save_mode=$POWER_SAVE_MODE"
  echo "font_scale=$FONT_SCALE"
  echo "window_size=$WINDOW_SIZE"
  echo "window_density=$WINDOW_DENSITY"
  echo
  echo "=== Flutter / Dart / Node / npm / Java ==="
  flutter --version
  dart --version
  node --version
  npm --version
  java -version
  echo
  echo "=== Battery ==="
  adb -s "$DEVICE_ID" shell dumpsys battery || true
  echo
  echo "=== Thermal ==="
  adb -s "$DEVICE_ID" shell dumpsys thermalservice || true
} > "$OUTPUT_DIR/device-profile.txt" 2>&1

git worktree add --detach "$WORKTREE" "$COMMIT_SHA"
cd "$WORKTREE"

# Build the registered local WebView assets inside the disposable worktree
# before Flutter resolves pubspec.yaml. No CDN or network asset is required.
(
  cd tool/codemirror6_spike
  npm ci --no-audit --no-fund
  npm run build
)
test -s assets/codemirror6_spike/generated/editor.bundle.js
test -s assets/codemirror6_spike/generated/editor.css

# This repository intentionally generates Android Gradle project files in CI.
# Generate them only inside this disposable worktree; nothing is written back
# to the developer's checkout or committed to the repository.
cp android/app/src/main/AndroidManifest.xml "$OUTPUT_DIR/AndroidManifest.original.xml"
flutter create --empty --platforms=android .
cp "$OUTPUT_DIR/AndroidManifest.original.xml" android/app/src/main/AndroidManifest.xml

python3 - <<'PY'
import re
from pathlib import Path

settings_candidates = [
    Path("android/settings.gradle.kts"),
    Path("android/settings.gradle"),
]
settings_path = next((path for path in settings_candidates if path.exists()), None)
if settings_path is None:
    raise SystemExit("Flutter did not generate Android settings.gradle")

settings = settings_path.read_text(encoding="utf-8")
for plugin, version in {
    "com.android.application": "8.11.1",
    "org.jetbrains.kotlin.android": "2.3.20",
}.items():
    pattern = (
        rf'(id\s*\(?\s*["\']{re.escape(plugin)}["\']'
        rf'\s*\)?\s+version\s+["\'])[^"\']+'
        rf'(["\']\s+apply\s+false)'
    )
    settings, count = re.subn(pattern, rf'\g<1>{version}\2', settings)
    if count != 1:
        raise SystemExit(f"Could not pin {plugin}; matches={count}")
settings_path.write_text(settings, encoding="utf-8")

wrapper_path = Path("android/gradle/wrapper/gradle-wrapper.properties")
wrapper_text = wrapper_path.read_text(encoding="utf-8")
wrapper_text, count = re.subn(
    r"^distributionUrl=.*$",
    "distributionUrl=https\\://services.gradle.org/distributions/gradle-8.14.3-all.zip",
    wrapper_text,
    count=1,
    flags=re.MULTILINE,
)
if count != 1:
    raise SystemExit("Could not pin Gradle wrapper distribution URL")
wrapper_path.write_text(wrapper_text, encoding="utf-8")
PY

cat <<'EOF' >> android/gradle.properties
android.useAndroidX=true
android.enableJetifier=true
android.suppressUnsupportedCompileSdk=36
org.gradle.jvmargs=-Xmx3072M -Dfile.encoding=UTF-8
org.gradle.parallel=true
org.gradle.caching=true
EOF

cat <<'EOF' > android/build.gradle.kts
allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
    afterEvaluate {
        if (project.hasProperty("android")) {
            val android = project.extensions.findByName("android")
            if (android is com.android.build.gradle.BaseExtension) {
                android.compileSdkVersion(36)
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
EOF

cat <<'EOF' > android/app/build.gradle.kts
plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.observant"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.example.observant"
        minSdk = 21
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
EOF

SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [[ -z "$SDK_ROOT" ]]; then
  echo "Set ANDROID_SDK_ROOT (or ANDROID_HOME) to a valid Android SDK." >&2
  exit 1
fi
SDKMANAGER="$SDK_ROOT/cmdline-tools/latest/bin/sdkmanager"
if [[ ! -x "$SDKMANAGER" ]]; then
  echo "Android sdkmanager not found: $SDKMANAGER" >&2
  exit 1
fi

set +e
set +o pipefail
yes | "$SDKMANAGER" --install \
  "platforms;android-36" \
  "build-tools;36.0.0" \
  "ndk;28.2.13676358" \
  --sdk_root="$SDK_ROOT"
SDKMANAGER_STATUS=${PIPESTATUS[1]}
set -o pipefail
set -e
if [[ "$SDKMANAGER_STATUS" -ne 0 ]]; then
  echo "Android SDK/NDK installation failed (sdkmanager status $SDKMANAGER_STATUS)." >&2
  exit "$SDKMANAGER_STATUS"
fi

flutter pub get --enforce-lockfile

set +e
flutter drive \
  --no-pub \
  --profile \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/notes_textfield_baseline_test.dart \
  --device-id="$DEVICE_ID" \
  --dart-define="OBSERVANT_BENCHMARK_GIT_SHA=$COMMIT_SHA" \
  --dart-define="OBSERVANT_DEVICE_MANUFACTURER=$MANUFACTURER" \
  --dart-define="OBSERVANT_DEVICE_MODEL=$MODEL" \
  --dart-define="OBSERVANT_ANDROID_RELEASE=$ANDROID_RELEASE" \
  --dart-define="OBSERVANT_ANDROID_API=$ANDROID_API" \
  --dart-define="OBSERVANT_DEVICE_IME=$DEFAULT_IME" \
  --dart-define="OBSERVANT_DEVICE_IME_VERSION=$IME_VERSION" \
  2>&1 | tee "$OUTPUT_DIR/flutter-drive.log"
DRIVE_STATUS=${PIPESTATUS[0]}
set -e

if [[ "$DRIVE_STATUS" -ne 0 ]]; then
  echo "Profile integration run failed. See $OUTPUT_DIR/flutter-drive.log" >&2
  exit "$DRIVE_STATUS"
fi

sed -n 's/^.*OBSERVANT_TEXTFIELD_BASELINE_JSON=//p' "$OUTPUT_DIR/flutter-drive.log" \
  | tail -n 1 > "$OUTPUT_DIR/baseline.jsonl"

if [[ ! -s "$OUTPUT_DIR/baseline.jsonl" ]]; then
  echo "Integration test completed without emitting its machine-readable baseline." >&2
  exit 1
fi

PID="$(adb -s "$DEVICE_ID" shell pidof "$ANDROID_APP_ID" | tr -d '\r' | awk '{print $1}')"
if [[ -n "$PID" ]]; then
  adb -s "$DEVICE_ID" shell dumpsys meminfo "$PID" \
    > "$OUTPUT_DIR/android-process-meminfo.txt" || true
fi

echo "Baseline output: $OUTPUT_DIR"
echo "Machine-readable report: $OUTPUT_DIR/baseline.jsonl"
