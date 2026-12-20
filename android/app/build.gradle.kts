import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.expense_tracker"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Set per flavor below.
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // 26 (Android 8) is needed for PBKDF2-HMAC-SHA256 in the key vault.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // The phone is 64-bit ARM; the on-device model engine is built for it.
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        externalNativeBuild {
            cmake {
                val llamaDir = (project.findProperty("katgaya.llamaDir") as String?)
                    ?: error("Set katgaya.llamaDir in android/gradle.properties")
                arguments += listOf(
                    "-DLLAMA_DIR=$llamaDir",
                    "-DCMAKE_BUILD_TYPE=Release",
                    "-DANDROID_STL=c++_static",
                )
                abiFilters += listOf("arm64-v8a")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    // The SMS model ships inside the APK, stored (not zipped) so it can be
    // copied out quickly. It's copied in at build time from outside the
    // source tree, so the 530 MB file never sits in the project.
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("generated/katgaya-model").get().asFile)
    androidResources {
        noCompress += listOf("gguf")
    }
    // The app's name differs between the two flavors.
    buildFeatures {
        resValues = true
    }

    // Your own signing key, for the app you keep: android/key.properties
    // (storeFile, storePassword, keyAlias, keyPassword) and the .jks next to
    // it. Both stay out of git (.gitignore).
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.isFile) f.inputStream().use { load(it) }
    }
    signingConfigs {
        if (keyProps.getProperty("storeFile") != null) {
            create("katgaya") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    // Two apps that sit side by side on the phone:
    // - dev: the one we build and test with ("KatGaya dev"), debug-signed,
    //   with the USB data copy for looking at your data.
    // - prod: the one you keep ("KatGaya"), signed with your own key, with
    //   no debug tools.
    flavorDimensions += "app"
    productFlavors {
        create("dev") {
            dimension = "app"
            applicationId = "com.example.expense_tracker"
            resValue("string", "app_name", "KatGaya dev")
            signingConfig = signingConfigs.getByName("debug")
        }
        create("prod") {
            dimension = "app"
            applicationId = "com.katgaya.app"
            resValue("string", "app_name", "KatGaya")
        }
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Signing comes from the flavor (a build type's would win over it).
        }
    }
    // The app you keep is never debug-signed: without key.properties it
    // doesn't build.
    productFlavors.getByName("prod").signingConfig = signingConfigs.findByName("katgaya")
        ?: signingConfigs.getByName("debug").also {
            gradle.taskGraph.whenReady {
                if (allTasks.any { t -> t.name.contains("ProdRelease") }) {
                    error("The KatGaya release build needs your signing key: android/key.properties wasn't found.")
                }
            }
        }
}

val copyModel by tasks.registering(Copy::class) {
    val model = (project.findProperty("katgaya.modelFile") as String?)
        ?: error("Set katgaya.modelFile in android/gradle.properties")
    if (!file(model).isFile) error("SMS model not found: $model")
    from(model)
    into(layout.buildDirectory.dir("generated/katgaya-model/models"))
    rename { "paisa.gguf" }
}
tasks.named("preBuild") { dependsOn(copyModel) }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Fingerprint/face prompt bound to a Keystore key (KeyVault.kt).
    implementation("androidx.biometric:biometric:1.1.0")
    // Text of bank statement PDFs (with their password), read on the phone.
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
}
