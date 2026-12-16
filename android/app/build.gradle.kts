plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.finderapp.finder"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Needed by flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "com.finderapp.finder"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Read by MainActivity: when true the window is not marked secure, so screenshots work (see gradle.properties).
        val allowScreenshots = (project.findProperty("vouby.allowScreenshots") as String? ?: "false").toBoolean()
        buildConfigField("boolean", "ALLOW_SCREENSHOTS", allowScreenshots.toString())
    }

    buildFeatures {
        buildConfig = true
    }

    // The ZEGOCLOUD package bundles web-only scripts (about 6 MB) that an Android app never runs.
    androidResources {
        ignoreAssetsPattern =
            "!.svn:!.git:!.ds_store:!*.scc:.*:!CVS:!thumbs.db:!picasa.ini:!*~:" +
                "!ZegoExpressWebFlutterWrapper.js:!copyrighted-music.js:!voice-changer.js"
    }

    // `demo`: offline sample data (built with --dart-define=DEMO=true) and the
    // assets/demo/ portraits. `prod`: the real app; demo code and assets are
    // excluded. Both can be installed side by side.
    flavorDimensions += "mode"
    productFlavors {
        create("demo") {
            dimension = "mode"
            applicationIdSuffix = ".demo"
            versionNameSuffix = "-demo"
            manifestPlaceholders["appName"] = "Vouby Demo"
        }
        create("prod") {
            dimension = "mode"
            manifestPlaceholders["appName"] = "Vouby"
        }
    }

    // Release signing uses one permanent key supplied by CI (KEYSTORE_FILE plus
    // KEYSTORE_PASSWORD / KEY_ALIAS from repository secrets), so
    // every new build installs over the previous one and keeps the user's data.
    // Without those variables (local builds) it falls back to the debug key.
    val releaseKeystore = System.getenv("KEYSTORE_FILE")?.takeIf { it.isNotBlank() }?.let { file(it) }
    signingConfigs {
        if (releaseKeystore != null && releaseKeystore.exists()) {
            create("release") {
                storeFile = releaseKeystore
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                // PKCS12 keystores use one password for the store and the key.
                keyPassword = System.getenv("KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

// The live APK is built for 64-bit phones only. Without this, plugins (ZEGOCLOUD calls, face detection) ship their
// 32-bit and x86 copies as well, which made the file about twice as big. (The demo build splits by CPU on its own.)
androidComponents {
    onVariants(selector().withFlavor("mode" to "prod")) { variant ->
        variant.packaging.jniLibs.excludes.addAll("**/armeabi-v7a/**", "**/x86/**", "**/x86_64/**")
    }
}
