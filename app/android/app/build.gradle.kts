import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 读取签名配置（key.properties 不入库）
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.example.muse_app"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.muse_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // d3 是独立 productFlavor，挂在现有 release buildType 上，产物是 d3Release。
    // standard 不带源集，只为了让不传 --flavor 的 assembleRelease 仍然是无钩子生产包。
    // 两个 flavor 都不改 applicationId。非 release 的 d3 变体在下面关掉。
    flavorDimensions += "entrypoint"
    productFlavors {
        create("standard") {
            dimension = "entrypoint"
            isDefault = true
        }
        create("d3") {
            dimension = "entrypoint"
            testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
            proguardFiles("src/d3/proguard-rules.pro")
        }
    }
    testBuildType = "release"

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // 正式签名：保证手机可安装；无 key.properties 时回退 debug 签名
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                signingConfig = signingConfigs.getByName("debug")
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

dependencies {
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:core:1.6.1")
}

androidComponents {
    beforeVariants(selector().withFlavor("entrypoint" to "d3")) { variantBuilder ->
        if (variantBuilder.buildType != "release") {
            variantBuilder.enable = false
        }
    }
}

fun registerUnflavoredAlias(taskName: String, producedName: String, aliasName: String) =
    tasks.register(taskName) {
        doLast {
            val outDir = layout.buildDirectory.dir("outputs/flutter-apk").get().asFile
            val produced = File(outDir, producedName)
            val alias = File(outDir, aliasName)
            if (!produced.exists()) {
                throw GradleException("missing $produced")
            }
            produced.copyTo(alias, overwrite = true)
        }
    }

val publishStandardReleaseApk = registerUnflavoredAlias(
    "publishStandardReleaseApk",
    "app-standard-release.apk",
    "app-release.apk",
)
val publishStandardDebugApk = registerUnflavoredAlias(
    "publishStandardDebugApk",
    "app-standard-debug.apk",
    "app-debug.apk",
)
val publishStandardProfileApk = registerUnflavoredAlias(
    "publishStandardProfileApk",
    "app-standard-profile.apk",
    "app-profile.apk",
)

afterEvaluate {
    mapOf(
        "assembleRelease" to ("assembleStandardRelease" to publishStandardReleaseApk),
        "assembleDebug" to ("assembleStandardDebug" to publishStandardDebugApk),
        "assembleProfile" to ("assembleStandardProfile" to publishStandardProfileApk),
    ).forEach { (assembleName, wiring) ->
        val (standardAssemble, publishTask) = wiring
        tasks.findByName(assembleName)?.apply {
            // The aggregate task's dependency is one list containing every flavor.
            // Filtering that list by a "D3" substring drops the standard flavor too.
            setDependsOn(listOf(tasks.named(standardAssemble)))
            finalizedBy(publishTask)
        }
    }
}
