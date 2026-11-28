import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.jmmanga.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.jmmanga.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val keyPropertiesFile = rootProject.file("key.properties")
    val hasReleaseSigning = keyPropertiesFile.exists()

    signingConfigs {
        create("release") {
            // 从 key.properties 读取正式签名配置；未提供文件时回退到 debug 签名，
            // 避免未配置 keystore 的 CI/新环境失败；但一旦提供则严格校验。
            if (hasReleaseSigning) {
                val keyProperties = Properties()
                keyPropertiesFile.inputStream().use { keyProperties.load(it) }
                val alias = keyProperties.getProperty("keyAlias")?.trim()
                val keyPass = keyProperties.getProperty("keyPassword")?.trim()
                val storePath = keyProperties.getProperty("storeFile")?.trim()
                val storePass = keyProperties.getProperty("storePassword")?.trim()
                if (alias.isNullOrEmpty() || keyPass.isNullOrEmpty() || storePath.isNullOrEmpty() || storePass.isNullOrEmpty()) {
                    throw GradleException("android/key.properties must define keyAlias, keyPassword, storeFile, and storePassword.")
                }
                val keystore = rootProject.file(storePath)
                if (!keystore.exists()) {
                    throw GradleException("Keystore configured in android/key.properties does not exist: ${keystore.path}")
                }
                keyAlias = alias
                keyPassword = keyPass
                storeFile = keystore
                storePassword = storePass
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(
                if (hasReleaseSigning) "release" else "debug"
            )
            // 当前默认关闭代码压缩与资源压缩；若发布压缩包需开启并配合 proguard-rules.pro。
            isMinifyEnabled = false
            isShrinkResources = false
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
