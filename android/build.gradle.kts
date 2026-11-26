buildscript {
    repositories {
        google()
        jcenter()
        mavenCentral()
    }
    dependencies {
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:1.6.21")
        classpath("com.android.tools.build:gradle:8.13.2")
        classpath("com.beust:klaxon:5.5")
    }
}

allprojects {
    repositories {
        google()
        jcenter()
        mavenCentral()
        // Where the SDKs live together, sdk-android's own Maven bundle — built by
        // scripts/build-android.sh from ../../android, in that project's Gradle,
        // which is newer than Solar2D's — so an unreleased change is what the
        // plugin runs against. Before maven.togohq.ai, so it wins over a published copy.
        // A release build (scripts/build-android.sh --release) leaves it out, and so
        // compiles against what maven.togohq.ai serves a game.
        val localSdk = rootDir.resolve("../../android/togo/build/maven-bundle")
        if (localSdk.exists() && System.getenv("TOGO_RELEASED_SDK_ONLY") == null) {
            maven { url = localSdk.toURI() }
        }
        // Where ai.togohq:sdk-android is published.
        maven { url = uri("https://maven.togohq.ai") }
        // CORONA_NATIVE picks a Solar2D install (scripts/build-android.sh sets it);
        // otherwise the one Solar2D's "Setup Corona Native" points at.
        val nativeDir = System.getenv("CORONA_NATIVE") ?: if (System.getProperty("os.name").lowercase().contains("windows")) {
            System.getenv("CORONA_ROOT")
        } else {
            "${System.getenv("HOME")}/Library/Application Support/Corona/Native/"
        }
        flatDir {
            dirs("$nativeDir/Corona/android/lib/gradle", "$nativeDir/Corona/android/lib/Corona/libs")
        }
    }
}

// The sdk-android version the plugin is built and shipped against: the
// SDK_VERSION of ../../android where the SDKs live together, else -PtogoSdkAndroidVersion.
val togoSdkAndroidVersion: String = (findProperty("togoSdkAndroidVersion") as String?)
    ?: file("../../android/core/src/main/kotlin/ai/togohq/core/Envelope.kt").takeIf { it.exists() }?.readText()
        ?.let { Regex("""internal const val SDK_VERSION = "(\d+\.\d+\.\d+)"""").find(it)?.groupValues?.get(1) }
    ?: throw GradleException("Set -PtogoSdkAndroidVersion: no ../../android to read it from.")
extra["togoSdkAndroidVersion"] = togoSdkAndroidVersion

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory.asFile.get())
}
