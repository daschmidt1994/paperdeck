import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProperties = Properties()
val keyFile = rootProject.file("key.properties")
if (keyFile.isFile) keyFile.inputStream().use { keyProperties.load(it) }

fun signingValue(variable: String, property: String): String? =
    (System.getenv(variable) ?: keyProperties.getProperty(property))?.takeIf { it.isNotBlank() }

val releaseStore = signingValue("PAPERDECK_KEYSTORE_FILE", "storeFile")?.let { rootProject.file(it) }
val releaseStorePassword = signingValue("PAPERDECK_KEYSTORE_PASSWORD", "storePassword")
val releaseAlias = signingValue("PAPERDECK_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = signingValue("PAPERDECK_KEY_PASSWORD", "keyPassword")
val signingReady = releaseStore != null && releaseStorePassword != null &&
    releaseAlias != null && releaseKeyPassword != null
val allowDebugSigning = System.getenv("PAPERDECK_ALLOW_DEBUG_SIGNING") == "true" &&
    System.getenv("CI") != "true"

// Keep IDE sync, debug and profile tasks usable without distribution credentials.
if (!signingReady && !allowDebugSigning) {
    val requireReleaseKey = tasks.register("requireReleaseKey") {
        doLast {
            throw GradleException(
                "Missing release credentials. Set PAPERDECK_KEYSTORE_FILE, PAPERDECK_KEYSTORE_PASSWORD, " +
                    "PAPERDECK_KEY_ALIAS and PAPERDECK_KEY_PASSWORD or complete android/key.properties."
            )
        }
    }
    tasks.matching { it.name == "preReleaseBuild" }.configureEach {
        dependsOn(requireReleaseKey)
    }
}

android {
    namespace = "at.daschmidt.paperdeck"
    // flutter_local_notifications 23 requires SDK 37 and core library desugaring.
    compileSdk = maxOf(37, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "at.daschmidt.paperdeck"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    // The language can be changed inside the app, so Play must not leave the other language out of an install.
    bundle {
        language {
            enableSplit = false
        }
    }

    // Two distributions of the same app (same applicationId and signing key) plus a dev test build, see docs/dev/ci.md.
    // `github` ships the self-updater (src/github); `play` must not (src/play). Flutter needs --flavor with these names.
    flavorDimensions += "distribution"
    productFlavors {
        create("github") {
            dimension = "distribution"
            isDefault = true
        }
        create("play") {
            dimension = "distribution"
        }
        // Test build of a branch or PR: own applicationId, so it installs next to the regular app and keeps its own
        // data. No self-updater (src/dev), own label and icon colour (src/dev/res). CI signs it with a separate dev key
        // passed through the same PAPERDECK_KEYSTORE_* variables; the release key never reaches PR runs.
        create("dev") {
            dimension = "distribution"
            applicationIdSuffix = ".dev"
        }
    }

    signingConfigs {
        if (signingReady) {
            create("release") {
                storeFile = releaseStore
                storePassword = releaseStorePassword
                keyAlias = releaseAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            when {
                signingReady -> signingConfig = signingConfigs.getByName("release")
                allowDebugSigning -> signingConfig = signingConfigs.getByName("debug")
            }
            // Revisit after release-mode plugin testing (docs/dev/decisions.md).
            isShrinkResources = false
            isMinifyEnabled = false
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Play Integrity: proves a genuine install when registering with "Paperdeck Push" (MainActivity).
    implementation("com.google.android.play:integrity:1.7.0")
}

// The UnifiedPush connector depends on com.google.crypto.tink:tink (full Java artifact) while
// flutter_secure_storage pulls com.google.crypto.tink:tink-android. Both ship the same classes, so the build fails
// with duplicate classes. Keep the newer full artifact (it runs on Android) and drop tink-android.
configurations.configureEach {
    exclude(group = "com.google.crypto.tink", module = "tink-android")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
