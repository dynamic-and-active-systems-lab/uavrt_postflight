import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release signing key lives outside every repository, in the hub's
// PRIVATE/keys/ (git-ignored): uavrt_field_review_release.jks and
// uavrt_field_review_key.properties (storeFile, storePassword, keyPassword,
// keyAlias). Found through UAVRT_FIELD_REVIEW_KEY_PROPERTIES (an environment
// variable or a Gradle property, the properties file's absolute path), else
// at <hub>/PRIVATE/keys/ beside this repository. Without it a release build
// is signed with the debug key, and says so: such an APK cannot update one
// signed with the release key.
val keyPropertiesFile: File? = run {
    val named = (project.findProperty("UAVRT_FIELD_REVIEW_KEY_PROPERTIES") as String?)
        ?: System.getenv("UAVRT_FIELD_REVIEW_KEY_PROPERTIES")
    val candidates = listOfNotNull(
        named?.let { File(it) },
        rootProject.projectDir.resolve("../../../PRIVATE/keys/uavrt_field_review_key.properties"),
    )
    candidates.firstOrNull { it.isFile }
}
val keyProperties = Properties().apply {
    keyPropertiesFile?.let { load(FileInputStream(it)) }
}

android {
    namespace = "edu.nau.uavrt_field_review"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "edu.nau.uavrt_field_review"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyPropertiesFile != null) {
            create("release") {
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keyPropertiesFile != null) {
                signingConfigs.getByName("release")
            } else {
                logger.warn(
                    "WARNING: no release signing key (UAVRT_FIELD_REVIEW_KEY_PROPERTIES " +
                        "or <hub>/PRIVATE/keys/); signing this release build with the " +
                        "DEBUG key. It cannot update an install signed with the release key."
                )
                signingConfigs.getByName("debug")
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
