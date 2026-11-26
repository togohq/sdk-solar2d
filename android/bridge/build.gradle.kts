plugins { id("com.android.library") }

// The conversions plugin.togohq's LuaLoader makes into the Togo Android SDK —
// compiled into the plugin itself (plugin/build.gradle), and built here alone so
// they are tested without Solar2D.
android {
    namespace = "plugin.togohq.bridge"
    // Solar2D 3731 compiles games against 35, so nothing here may ask for more.
    compileSdk = 35
    defaultConfig { minSdk = 21 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    testOptions { unitTests.isReturnDefaultValues = true }
}

dependencies {
    implementation("ai.togohq:sdk-android:${rootProject.extra["togoSdkAndroidVersion"]}")
    testImplementation("junit:junit:4.13.2")
}
