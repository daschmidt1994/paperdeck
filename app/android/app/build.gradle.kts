import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing – secrets in CI or key.properties (local dev)
// ---------------------------------------------------------------------------
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(java.io.FileInputStream(keystorePropertiesFile))
}

// CI env-var overrides (preferred path):
//   PAPERDECK_KEYSTORE_BASE64  → decoded to a .p12 file at runtime
//   PAPERDECK_KEYSTORE_PASSWORD, PAPERDECK_KEY_ALIAS, PAPERDECK_KEY_PASSWORD
val ciStoreBase64 = System.getenv("PAPERDECK_KEYSTORE_BASE64") ?: ""
val ciStorePass   = System.getenv("PAPERDECK_KEYSTORE_PASSWORD") ?: ""
val ciKeyAlias    = System.getenv("PAPERDECK_KEY_ALIAS") ?: ""
val ciKeyPass     = System.getenv("PAPERDECK_KEY_PASSWORD") ?: ""

val useReleaseSigning = ciStoreBase64.isNotBlank() || keystorePropertiesFile.exists()

fun createReleaseSigningConfig(): Any? {
    if (!useReleaseSigning) return null
    val storeType = when {
        ciStoreBase64.isNotBlank() -> {
            val tempFile = java.io.File(System.getenv("RUNNER_TEMP") ?: "/tmp", "paperdeck-release.p12")
            if (ciStoreBase64.isNotBlank() && !tempFile.exists()) {
                java.util.Base64.getDecoder().decode(ciStoreBase64).also {
                    tempFile.writeBytes(it)
                }
            }
            "PKCS12"
        }
        else -> "jks"
    }
    android.signingConfigs.create("release") {
        storeFile = when {
            ciStoreBase64.isNotBlank() -> java.io.File(System.getenv("RUNNER_TEMP") ?: "/tmp", "paperdeck-release.p12")
            else -> rootProject.file(keystoreProperties.getProperty("storeFile", "../keystore/release.keystore"))
        }
        storePassword = ciStorePass.ifEmpty { keystoreProperties.getProperty("storePassword", "") }
        keyAlias = ciKeyAlias.ifEmpty { keystoreProperties.getProperty("keyAlias", "") }
        keyPassword = ciKeyPass.ifEmpty { keystoreProperties.getProperty("keyPassword", "") }
        storeType = storeType
    }
    return null
}

createReleaseSigningConfig()

android {
    namespace = "at.daschmidt.paperdeck"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "at.daschmidt.paperdeck"
        // Plugins requiring Android 26+: mobile_scanner, cunning_document_scanner,
        // local_auth, pdfrx, flutter_local_notifications.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Strip native-debug symbols / info from APK/AAB to reduce size.
    packaging {
        jniLibs {
            exclude("**/libsolver.so.debuginfo")
            exclude("**/*.d")
        }
    }

    buildTypes {
        release {
            if (useReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // CI release builds MUST NOT silently fall back to debug signing.
                throw RuntimeException(
                    """No release keystore found.
                     |Set one of:
                     |  • PAPERDECK_KEYSTORE_BASE64 / PAPERDECK_KEY_ALIAS / PAPERDECK_KEY_PASSWORD (CI secrets), OR
                     |  • app/key.properties (local dev, gitignored)
                     """.trimMargin()
                )
            }
            // R8 / shrinker — keep conservative until plugin conflicts are audited.
            // If crashes appear due to ProGuard, add keep-rules per plugin docs.
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            // Only allow debug signing when explicitly requested from CLI:
            //   flutter build apk --debug -Ppaperdeck.allowDebugSigning=true
            val allowDebug = project.findProperty("paperdeck.allowDebugSigning") as String? ?: ""
            if (allowDebug != "true") {
                throw RuntimeException(
                    "Debug builds without `-Ppaperdeck.allowDebugSigning=true` are blocked.\n" +
                    "Local development requires explicit opt-in: `flutter build apk --debug -Ppaperdeck.allowDebugSigning=true`."
                )
            }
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
