import java.awt.RenderingHints
import java.awt.image.BufferedImage
import javax.imageio.ImageIO

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Both clients share these literal settings. Local overrides must not change the Kotlin package.
val settings = buildMap {
    for (name in listOf("Config.xcconfig", "Local.xcconfig")) {
        val file = rootProject.file("../$name")
        if (name == "Local.xcconfig" && !file.exists()) continue
        for (line in file.readLines()) {
            val parts = line.substringBefore("//").split('=', limit = 2)
            if (parts.size == 2) put(parts.first().trim(), parts.last().trim())
        }
    }
}

abstract class LauncherIcons : DefaultTask() {
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE)
    abstract val sourceImage: RegularFileProperty
    @get:OutputDirectory abstract val resources: DirectoryProperty

    @TaskAction fun generate() {
        val image = ImageIO.read(sourceImage.get().asFile)
        for ((density, size) in mapOf("mdpi" to 48, "hdpi" to 72, "xhdpi" to 96, "xxhdpi" to 144, "xxxhdpi" to 192)) {
            val scaled = BufferedImage(size, size, BufferedImage.TYPE_INT_ARGB)
            val g = scaled.createGraphics()
            try {
                g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC)
                g.drawImage(image, 0, 0, size, size, null)
            } finally {
                g.dispose()
            }
            val dest = resources.file("mipmap-$density/ic_launcher.png").get().asFile
            dest.parentFile.mkdirs()
            ImageIO.write(scaled, "png", dest)
        }
    }
}

android {
    namespace = "org.cardputer.zero"
    compileSdk = 35
    buildToolsVersion = "35.0.0"
    defaultConfig {
        applicationId = settings.getValue("ANDROID_APPLICATION_ID")
        versionCode = settings.getValue("CURRENT_PROJECT_VERSION").toInt()
        versionName = settings.getValue("MARKETING_VERSION")
        minSdk = 26
        targetSdk = 35
        resValue("string", "app_name", settings.getValue("APP_NAME"))
    }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
kotlin { compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }

val originalIcon = rootProject.file("../ios/CardputerZero/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
androidComponents.onVariants { variant ->
    val icons = tasks.register<LauncherIcons>("${variant.name}LauncherIcons") {
        sourceImage.set(originalIcon)
    }
    variant.sources.res!!.addGeneratedSourceDirectory(icons, LauncherIcons::resources)
}

// Do not reuse a run that skipped the loopback tests when a fixture becomes available.
// Only track availability: endpoints and secrets never enter the Gradle input snapshot.
tasks.withType<Test>().configureEach {
    testLogging { exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
    val fixtures = listOf("ZERO_MOCK_PORT", "ZERO_MOCK_BETA_PORT", "ZERO_MOCK_OK_PORT").map {
        providers.environmentVariable(it).isPresent
    }
    inputs.property("loopbackAvailable", fixtures)
    outputs.upToDateWhen { fixtures.none { it } }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.04.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20261213")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.2")
}
