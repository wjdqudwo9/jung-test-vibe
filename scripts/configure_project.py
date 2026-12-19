import os
import plistlib
import re

APP_DISPLAY_NAME = "jung test"


def configure_android_manifest():
    path = "android/app/src/main/AndroidManifest.xml"
    if not os.path.exists(path):
        return

    with open(path, "r", encoding="utf-8") as f:
        content = f.read()

    content = re.sub(
        r'android:label="[^"]*"',
        f'android:label="{APP_DISPLAY_NAME}"',
        content,
        count=1,
    )

    permissions = [
        '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />',
        '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />',
        '<uses-permission android:name="android.permission.CAMERA" />',
        '<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />',
        '<uses-permission android:name="android.permission.VIBRATE" />',
        '<uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />',
        '<uses-feature android:name="android.hardware.camera" android:required="false" />',
        '<uses-feature android:name="android.hardware.sensor.barometer" android:required="false" />',
    ]

    missing = [p for p in permissions if p not in content]
    if missing:
        block = "\n    ".join(missing) + "\n    "
        content = content.replace("<application", f"{block}<application", 1)

    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print("Configured AndroidManifest.xml")


def write_proguard_rules():
    path = "android/app/proguard-rules.pro"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    rules = """# Flutter wrapper
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

# flutter_local_notifications & Gson
-keep class com.dexterous.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.google.gson.** { *; }

# WorkManager & home_widget (release crash prevention)
-keep class * extends androidx.work.Worker
-keep class * extends androidx.work.ListenableWorker
-keep class * extends androidx.work.InputMerger
-keep class * extends androidx.work.WorkerParameters
-keep class androidx.work.** { *; }
-keep class es.antonborri.home_widget.** { *; }
"""
    with open(path, "w", encoding="utf-8") as f:
        f.write(rules)
    print("Created android/app/proguard-rules.pro")


def configure_android_gradle():
    kts_path = "android/app/build.gradle.kts"
    groovy_path = "android/app/build.gradle"

    if os.path.exists(kts_path):
        with open(kts_path, "r", encoding="utf-8") as f:
            c = f.read()

        c = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", c)

        if "checkReleaseBuilds" not in c:
            c = c.replace(
                "compileOptions {",
                "lint {\n        checkReleaseBuilds = false\n        abortOnError = false\n    }\n\n    compileOptions {",
                1,
            )

        if "isCoreLibraryDesugaringEnabled" not in c:
            c = c.replace(
                "compileOptions {",
                "compileOptions {\n        isCoreLibraryDesugaringEnabled = true",
                1,
            )

        if "proguard-rules.pro" not in c:
            c = re.sub(
                r"(release\s*\{)",
                r'\1\n            isMinifyEnabled = true\n            isShrinkResources = true\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")',
                c,
                count=1,
            )

        if "desugar_jdk_libs" not in c:
            if "dependencies {" in c:
                c = c.replace(
                    "dependencies {",
                    'dependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")',
                    1,
                )
            else:
                c += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'

        with open(kts_path, "w", encoding="utf-8") as f:
            f.write(c)
        print("Configured android/app/build.gradle.kts")

    elif os.path.exists(groovy_path):
        with open(groovy_path, "r", encoding="utf-8") as f:
            c = f.read()

        c = re.sub(
            r"minSdk(?:Version)?\s*=?\s*flutter\.minSdkVersion",
            "minSdk = 24",
            c,
        )

        if "checkReleaseBuilds" not in c:
            c = c.replace(
                "compileOptions {",
                "lint {\n        checkReleaseBuilds false\n        abortOnError false\n    }\n\n    compileOptions {",
                1,
            )

        if "coreLibraryDesugaringEnabled" not in c:
            c = c.replace(
                "compileOptions {",
                "compileOptions {\n        coreLibraryDesugaringEnabled true",
                1,
            )

        if "proguard-rules.pro" not in c:
            c = re.sub(
                r"(release\s*\{)",
                r"\1\n            minifyEnabled true\n            shrinkResources true\n            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'",
                c,
                count=1,
            )

        if "desugar_jdk_libs" not in c:
            if "dependencies {" in c:
                c = c.replace(
                    "dependencies {",
                    "dependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'",
                    1,
                )
            else:
                c += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"

        with open(groovy_path, "w", encoding="utf-8") as f:
            f.write(c)
        print("Configured android/app/build.gradle")


def configure_ios_plist():
    path = "ios/Runner/Info.plist"
    if not os.path.exists(path):
        return

    with open(path, "rb") as f:
        plist = plistlib.load(f)

    plist["CFBundleDisplayName"] = APP_DISPLAY_NAME
    plist["CFBundleName"] = APP_DISPLAY_NAME
    plist["NSLocationWhenInUseUsageDescription"] = (
        "독서한 장소의 GPS 위치를 책 기록에 저장하기 위해 위치 접근 권한이 필요합니다."
    )
    plist["NSCameraUsageDescription"] = (
        "책 표지나 인상 깊은 페이지를 촬영하여 기록에 첨부하기 위해 카메라 접근 권한이 필요합니다."
    )
    plist["NSPhotoLibraryUsageDescription"] = (
        "기기에 저장된 책 표지 사진을 불러오기 위해 사진 보관함 접근 권한이 필요합니다."
    )
    plist["NSMotionUsageDescription"] = (
        "독서 당시의 대기압(기압계) 정보를 기록하기 위해 동작 및 기압 센서 접근 권한이 필요합니다."
    )

    with open(path, "wb") as f:
        plistlib.dump(plist, f)
    print("Configured ios/Runner/Info.plist")


def configure_ios_deployment_target():
    pbx = "ios/Runner.xcodeproj/project.pbxproj"
    if os.path.exists(pbx):
        with open(pbx, "r", encoding="utf-8") as f:
            c = f.read()
        c = re.sub(
            r"IPHONEOS_DEPLOYMENT_TARGET = 1[0-2]\.\d;",
            "IPHONEOS_DEPLOYMENT_TARGET = 13.0;",
            c,
        )
        with open(pbx, "w", encoding="utf-8") as f:
            f.write(c)
        print("Updated iOS deployment target to 13.0")


if __name__ == "__main__":
    configure_android_manifest()
    write_proguard_rules()
    configure_android_gradle()
    configure_ios_plist()
    configure_ios_deployment_target()
