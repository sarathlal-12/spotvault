group = "com.spotvault.widgets"
version = "1.0"

plugins {
    id("com.android.library")
}

android {
    namespace = "com.spotvault.widgets"
    compileSdk = 36

    defaultConfig {
        minSdk = 24
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
