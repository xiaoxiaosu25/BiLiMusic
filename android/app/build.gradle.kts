import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val verificationBuild =
    providers.environmentVariable("BILIMUSIC_ANDROID_VERIFICATION").orNull == "true"

// Release distribution builds require a protected signing identity and never
// fall back to the debug key. android/key.properties is ignored by Git; a
// protected file outside the repository can be selected with
// BILIMUSIC_ANDROID_KEY_PROPERTIES. Secrets are never printed.
val signingPropertiesFile = providers.environmentVariable("BILIMUSIC_ANDROID_KEY_PROPERTIES")
    .orNull
    ?.takeIf { it.isNotBlank() }
    ?.let { file(it) }
    ?: rootProject.file("key.properties")
val signingProperties = Properties().apply {
    if (signingPropertiesFile.isFile) {
        try {
            signingPropertiesFile.inputStream().use { load(it) }
        } catch (error: Exception) {
            throw GradleException(
                "Cannot read Android release signing properties: ${signingPropertiesFile.path}: ${error.message}",
            )
        }
    }
}
val requiredSigningKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val missingSigningKeys = requiredSigningKeys.filter {
    signingProperties.getProperty(it).isNullOrBlank()
}
val configuredStoreFile = signingProperties.getProperty("storeFile")
    ?.takeIf { it.isNotBlank() }
    ?.let { raw ->
        val candidate = File(raw)
        if (candidate.isAbsolute) candidate else File(signingPropertiesFile.absoluteFile.parentFile, raw)
    }
val releaseSigningConfigured = signingPropertiesFile.isFile &&
    missingSigningKeys.isEmpty() &&
    configuredStoreFile?.isFile == true
val releaseSigningProblem = when {
    verificationBuild -> null
    !signingPropertiesFile.isFile ->
        "Android release signing is not configured: ${signingPropertiesFile.path} was not found. " +
            "Create android/key.properties (ignored by Git) or set BILIMUSIC_ANDROID_KEY_PROPERTIES " +
            "to a protected properties file containing storeFile, storePassword, keyAlias and keyPassword. " +
            "Release builds never fall back to the debug signing key."
    missingSigningKeys.isNotEmpty() ->
        "Android release signing is incomplete in ${signingPropertiesFile.path}: missing " +
            "${missingSigningKeys.joinToString(", ")}. Release builds never fall back to the debug signing key."
    configuredStoreFile == null || !configuredStoreFile.isFile ->
        "Android release signing storeFile was not found: ${configuredStoreFile?.path ?: "(unset)"} " +
            "(configured in ${signingPropertiesFile.path})."
    else -> null
}

android {
    namespace = "app.bilimusic.bilimusic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.bilimusic.bilimusic"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Only the verification entry point enables this variant. Its APK and
    // OS-managed app data use a separate identity from regular builds, and it
    // stays debug-signed because it is never a distribution artifact.
    if (verificationBuild) {
        flavorDimensions += "purpose"
        productFlavors {
            create("verification") {
                dimension = "purpose"
                applicationIdSuffix = ".verification"
            }
        }
    }

    signingConfigs {
        if (!verificationBuild && releaseSigningConfigured && configuredStoreFile != null) {
            create("release") {
                storeFile = configuredStoreFile
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                verificationBuild -> signingConfigs.getByName("debug")
                releaseSigningConfigured -> signingConfigs.getByName("release")
                else -> null
            }
            isMinifyEnabled = true
            isShrinkResources = true
            if (proguardFiles.none { it.name == "proguard-android-optimize.txt" }) {
                proguardFile(getDefaultProguardFile("proguard-android-optimize.txt"))
            }
            if (proguardFiles.none { it.name == "proguard-rules.pro" }) {
                proguardFile("proguard-rules.pro")
            }
        }
    }
}

gradle.taskGraph.whenReady {
    if (releaseSigningProblem != null && allTasks.any { it.name.contains("Release") }) {
        throw GradleException(releaseSigningProblem)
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
