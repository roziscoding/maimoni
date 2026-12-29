import java.util.Properties
import java.util.Base64
import java.security.MessageDigest
import java.net.URI

plugins {
    id("com.android.application") version "9.1.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10"
}

// Read credentials from previous installations using only the Android storage library.
val secureStorage = layout.buildDirectory.dir("generated/secure-storage")
val prepareSecureStorage by tasks.registering(Sync::class) {
    val version = "11.2.0"
    val hash = "d4e1fb6b2cb524868929e78dc0282fa000554b22060fb53789dc481c9fc95bb8"
    val name = "flutter_secure_storage-$version"
    val archive = layout.buildDirectory.file("downloads/$name.tar.gz")
    inputs.property("sha256", hash)
    from(provider {
        val file = archive.get().asFile
        val bytes = if (file.isFile) file.readBytes() else URI("https://pub.dev/api/archives/$name.tar.gz").toURL().readBytes()
        check(MessageDigest.getInstance("SHA-256").digest(bytes).toHexString() == hash)
        if (!file.isFile) {
            file.parentFile.mkdirs()
            file.writeBytes(bytes)
        }
        tarTree(resources.gzip(file))
    })
    include("android/src/main/java/**/*.java", "LICENSE")
    exclude("**/FlutterSecureStoragePlugin.java")
    eachFile {
        if (this.name == "LICENSE") path = "assets/licenses/flutter_secure_storage.txt"
    }
    includeEmptyDirs = false
    into(secureStorage)
}

tasks.named("preBuild") { dependsOn(prepareSecureStorage) }

val preview = providers.environmentVariable("MAIMONI_PREVIEW")
val previewAssets = layout.buildDirectory.dir("generated/preview")
val preparePreview by tasks.registering {
    inputs.property("budget", preview)
    outputs.dir(previewAssets)
    doLast {
        val output = previewAssets.get().file("preview.json").asFile
        output.parentFile.mkdirs()
        output.writeBytes(Base64.getDecoder().decode(preview.get()))
    }
}

android {
    namespace = "app.maimoni.android"
    compileSdk = 36
    sourceSets["main"].java.directories.add(secureStorage.get().dir("android/src/main/java").asFile.path)
    sourceSets["main"].assets.directories.add(secureStorage.get().dir("assets").asFile.path)
    if (preview.isPresent) {
        sourceSets["debug"].assets.directories.add(previewAssets.get().asFile.path)
        tasks.matching { it.name == "preDebugBuild" }.configureEach { dependsOn(preparePreview) }
    }

    defaultConfig {
        applicationId = "ninja.roz.maimoni"
        minSdk = 26
        targetSdk = 36
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        versionCode = providers.gradleProperty("versionCode").orElse("1000099").get().toInt()
        versionName = providers.gradleProperty("versionName").orElse("1.0.0").get()
        manifestPlaceholders["appLabel"] = "Maimoni"
        buildConfigField("String", "SERVER_URL", "\"https://maimoni.roz.ninja\"")
    }

    val signingFile = rootProject.file("key.properties")
    if (signingFile.isFile) {
        val keys = Properties().apply { signingFile.inputStream().use { load(it) } }
        signingConfigs.create("release") {
            storeFile = file(keys.getProperty("storeFile"))
            storePassword = keys.getProperty("storePassword")
            keyAlias = keys.getProperty("keyAlias")
            keyPassword = keys.getProperty("keyPassword")
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
        debug {
            applicationIdSuffix = if (preview.isPresent) ".preview" else ".poc"
            manifestPlaceholders["appLabel"] = if (preview.isPresent) "Maimoni Preview" else "Maimoni POC"
            buildConfigField("String", "SERVER_URL", "\"http://10.0.2.2:3001\"")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.4")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
